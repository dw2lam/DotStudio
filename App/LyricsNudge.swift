//  LyricsNudge.swift — "Music can show lyrics": said once, on the Screensaver card, while a song
//  plays and nothing shows its words yet. Try Lyrics picks Lyrics as Show music; either answer, or
//  turning lyrics on anywhere, is the end of it.

import Combine
import SwiftUI

@MainActor
final class LyricsNudge: ObservableObject {
    static let shared = LyricsNudge()
    static let answeredKey = "lyricsNudgeAnswered"

    @Published private(set) var isShown = false
    private weak var model: AppModel?
    private var subs: Set<AnyCancellable> = []

    /// Pure: the self-test and `evaluate` share it.
    nonisolated static func shows(_ music: MusicSpec, playing: Bool, answered: Bool) -> Bool {
        playing && !answered && !music.needsLyrics
    }

    func attach(model: AppModel) { self.model = model }

    func start() {
        guard !OffscreenCapture.isActive, subs.isEmpty, let model else { return }
        MusicMonitor.shared.$state
            .map { $0.hasTrack && $0.isPlaying == true }
            .combineLatest(model.$library.map(\.musicSettings).removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] playing, music in MainActor.assumeIsolated { self?.evaluate(playing, music) } }
            .store(in: &subs)
    }

    private func evaluate(_ playing: Bool, _ music: MusicSpec) {
        if music.needsLyrics { answer(); return }
        let on = Self.shows(music, playing: playing, answered: AppPrefs.shared.bool(Self.answeredKey, default: false))
        // (it stays through a pause or the gap between songs)
        if on, !isShown { isShown = true }
    }

    private func answer() {
        if !AppPrefs.shared.bool(Self.answeredKey, default: false) { AppPrefs.shared.set(true, Self.answeredKey) }
        if isShown { isShown = false }
    }

    func tryIt(_ model: AppModel) {
        model.setMusicShow(.lyrics)
        answer()
    }

    func notNow() { answer() }

    /// UI shots (main thread).
    nonisolated func setDemo(_ on: Bool) { MainActor.assumeIsolated { isShown = on } }
}

struct LyricsNudgeBanner: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var nudge = LyricsNudge.shared
    /// One suggestion at a time.
    @ObservedObject private var login = LoginNudge.shared
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLength(relativeTo: .callout) private var pictureWidth: CGFloat = 58

    private static let line = "Fill your screensaver with the words of the song that's playing, lit as they're sung."

    var body: some View {
        Group {
            if nudge.isShown, login.pending == nil {
                content
                    .padding(.top, layout.itemGap)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: nudge.isShown)
    }

    private var content: some View {
        let shape = RoundedRectangle(cornerRadius: console ? 4 : Radius.m, style: .continuous)
        return ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: layout.itemGap) {
                MusicLayoutMiniature(layout: .lyrics, backdrop: .black)
                    .frame(width: pictureWidth, height: pictureWidth / 1.6)
                    .clipShape(RoundedRectangle(cornerRadius: console ? 2 : Radius.s, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("New: lyrics")
                        .textRole(console ? .legend : .calloutEmphasis)
                        .foregroundStyle(console ? ConsoleInk.signalInk : Color.primary)
                    Text(Self.line)
                        .textRole(console ? .consoleBodySmall : .callout)
                        .foregroundStyle(console ? ConsoleInk.ink : Color.primary)
                        .wrapping()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons.fixedSize()
        }
        .padding(console ? Space.s : layout.itemGap)
        .background(shape.fill(console ? ConsoleInk.surface : Color.accentColor.opacity(0.10)))
        .overlay(shape.strokeBorder(console ? ConsoleInk.signal.opacity(0.7) : Color.accentColor.opacity(0.22), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestion: show lyrics on your screensaver")
    }

    @ViewBuilder
    private var buttons: some View {
        let hint = "Shows the song's lyrics full screen on the screensaver. The song's title, artist, album and length are sent to LRCLIB to find them."
        if console {
            HStack(spacing: Space.xs) {
                Button { nudge.notNow() } label: { Text("Not Now").textRole(.consoleKey) }
                    .buttonStyle(.keycap(padding: HubMetrics.smallKey))
                Button { nudge.tryIt(model) } label: { Text("Try Lyrics").textRole(.consoleKey) }
                    .buttonStyle(.keycap(.signal, padding: HubMetrics.smallKey))
                    .help(hint)
            }
        } else {
            HStack(spacing: layout.controlGap) {
                Button { nudge.notNow() } label: { Text("Not Now").textRole(.body) }
                    .buttonStyle(.link)
                Button { nudge.tryIt(model) } label: { Text("Try Lyrics").textRole(.body) }
                    .glassButton(.prominent)
                    .adaptiveControlSize()
                    .help(hint)
            }
        }
    }
}
