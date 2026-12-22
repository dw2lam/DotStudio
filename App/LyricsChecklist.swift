//  LyricsChecklist.swift — Settings › Music: why a player's song has its words on screen, or hasn't.

import SwiftUI

/// Why one player's song does, or doesn't, have its words on screen: is it open, can DotStudio
/// read it, what's playing, and what was found — as far as it gets, with the fix beside the line
/// that needs one.
struct LyricsChecklist: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var markWidth: CGFloat = 14
    let player: MusicPlayerStatus
    @ObservedObject var now: MusicNow
    /// The song shows at all (playing, or paused within the linger).
    let visible: Bool
    /// Full Screen's Lyrics layout is on: a song without words shows as Album there.
    let asAlbum: Bool

    private enum Mark { case yes, no, waiting, warning }
    private struct Step: Identifiable {
        let id: Int
        let mark: Mark
        let text: String
        var fix: (title: String, help: String, run: () -> Void)?
    }

    var body: some View {
        HStack(alignment: .top, spacing: layout.iconGap) {
            MusicAppIcon(source: player.source)
            VStack(alignment: .leading, spacing: layout.labelGap + 2) {
                Text(player.source.displayName)
                    .settingsText(.bodyEmphasis)
                ForEach(steps) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics from \(player.source.displayName)")
    }

    private func row(_ step: Step) -> some View {
        ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                mark(step.mark)
                    .scaledFont { .scaled(.caption, $0, weight: .semibold) }
                    .frame(width: markWidth)
                    .accessibilityHidden(true)
                Text(step.text)
                    .settingsText(.callout)
                    .foregroundStyle(step.mark == .yes ? .primary : .secondary)
                    .wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let fix = step.fix {
                Button(scaled: fix.title, action: fix.run)
                    .help(fix.help)
                    .fixedSize()
            }
        }
    }

    private func mark(_ m: Mark) -> some View {
        let (symbol, color): (String, Color) = switch m {
        case .yes: ("checkmark", console ? ConsoleInk.green : .green)
        case .no: ("xmark", .secondary)
        case .waiting: ("ellipsis", .secondary)
        case .warning: ("exclamationmark.triangle.fill", console ? ConsoleInk.amber : .orange)
        }
        return Image(systemName: symbol).foregroundStyle(color)
    }

    /// Up to the first thing that's missing: what comes after it can't be known yet.
    private var steps: [Step] {
        let name = player.source.displayName
        guard player.isInstalled else { return [Step(id: 0, mark: .no, text: "Not installed")] }
        guard player.isRunning else { return [Step(id: 0, mark: .no, text: "Not open. Open \(name) and play a song.")] }
        var out = [Step(id: 0, mark: .yes, text: "Open")]
        switch player.automation {
        case .allowed: out.append(Step(id: 1, mark: .yes, text: "DotStudio can read it"))
        case .unknown: out.append(Step(id: 1, mark: .waiting, text: "Checking whether DotStudio can read it"))
        case .denied:
            out.append(Step(id: 1, mark: .warning, text: "macOS is blocking it, so the words may drift",
                            fix: ("Allow\u{2026}", "Opens System Settings › Privacy & Security › Automation — turn on \(player.source.automationName) under DotStudio.",
                                  { now.allowControl(player.source) })))
        case .notDetermined:
            out.append(Step(id: 1, mark: .warning, text: "macOS hasn't asked you yet whether DotStudio can read it",
                            fix: ("Ask Now", "macOS asks whether DotStudio may control \(name). Click OK.", { now.allowControl(player.source) })))
        }
        guard player.hasTrack || player.isPlaying else { return out + [Step(id: 2, mark: .no, text: "Nothing playing")] }
        guard now.source == player.source, now.state.hasTrack else {
            let other = now.source.map { ", but DotStudio is following \($0.displayName) (Source, above)" } ?? ""
            return out + [Step(id: 2, mark: .no, text: (player.isPlaying ? "Playing" : "Paused") + other)]
        }
        let song = "\u{201C}\(now.title)\u{201D}" + (now.artist.isEmpty ? "" : " \u{2014} \(now.artist)")
        guard visible else { return out + [Step(id: 2, mark: .no, text: "Paused a while ago: \(song)")] }
        out.append(Step(id: 2, mark: .yes, text: (player.isPlaying ? "Playing " : "Paused: ") + song))
        let again = ("Try Again", "Look this song up once more.", { now.retryLyrics() })
        switch now.lyricsStatus {
        case nil: out.append(Step(id: 3, mark: .waiting, text: "Lyrics not looked up yet"))
        case .searching: out.append(Step(id: 3, mark: .waiting, text: "Looking for lyrics\u{2026}"))
        case .word, .line:
            if now.lyricsTrack?.otherLength == true {
                out.append(Step(id: 3, mark: .warning, text: "Playing at another length than its lyrics were timed for. If they're off, move Timing below."))
            } else {
                out.append(Step(id: 3, mark: .yes, text: now.lyricsStatus == .word ? "Timed word by word" : "Timed line by line, words estimated"))
            }
        case .instrumental: out.append(Step(id: 3, mark: .no, text: "Instrumental" + album))
        case .missing: out.append(Step(id: 3, mark: .no, text: "No lyrics found for this song" + album, fix: again))
        case .offline: out.append(Step(id: 3, mark: .no, text: "Offline" + album, fix: again))
        }
        return out
    }

    private var album: String { asAlbum ? ", so it shows as Album" : "" }
}
