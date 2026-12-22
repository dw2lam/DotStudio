//  NowPlayingKey.swift — the song on the Screensaver card: cover, title, Play/Pause and Next.

import SwiftUI

/// Cover · "Song — Artist" · Play/Pause · Next — or, when the player refused Automation,
/// the same "Allow…" fix-it as Settings, the editor and the menu. The song truncates
/// before the controls do. Drawn on a key face, so it lines up with the keys above it.
///
/// The only view on the card that follows the track, and its frame never depends on the
/// track: the key is laid out as an empty face of the line's height, and the song is drawn
/// over it (an overlay can't resize what it's on). So a track change or a play/pause
/// re-renders and re-lays out this line alone — not the card, the row and the gallery's lazy
/// stack around it (a full page layout per song, before).
struct NowPlayingKey: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .callout) private var keyHeight: CGFloat = 30
    /// The line's own height, measured (the same for every song: one line of text).
    @State private var height: CGFloat?

    var body: some View {
        let _ = Perf.body("NowPlayingKey")
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height ?? keyHeight)
            // Console: one more ruled row (its hairline is the line's own, PanelKey.Frame).
            .background(PanelKeyFace(shape: RoundedRectangle(cornerRadius: PanelKey.radius, style: .continuous),
                                     resting: console ? 0 : 0.05))
            .overlay(alignment: .top) {
                NowPlayingLine()
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if height != $0 { height = $0 } }
            }
    }
}

/// What NowPlayingKey shows: the song, and the transport (or the Automation fix-it).
private struct NowPlayingLine: View {
    @Environment(\.layout) private var layout
    @ObservedObject private var now = MusicNow.shared
    @ScaledLength(relativeTo: .callout) private var musicArt: CGFloat = 20

    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var consoleKey: CGFloat = 26

    var body: some View {
        let _ = Perf.body("NowPlayingLine")
        if console { consoleLine } else { classicLine }
    }

    /// Console: the cover, the song in the body face (the artist in the legend grey), and the
    /// transport as small keys in a recessed well — the PLAYBACK row's idiom — or the
    /// Automation fix-it as an orange key.
    private var consoleLine: some View {
        HStack(spacing: Space.xs) {
            MusicArtThumb(image: now.artwork, side: musicArt)
            (Text(now.title).foregroundColor(ConsoleInk.ink)
                + Text(now.artist.isEmpty ? "" : " \u{2014} \(now.artist)").foregroundColor(ConsoleInk.legend))
                .textRole(.consoleBodySmall)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(now.trackLine)
            if now.needsAutomationFix, let source = now.source {
                Button { now.allowControl(source) } label: { HubKeyLabel(text: "Allow\u{2026}") }
                    .buttonStyle(.keycap(.signal, padding: HubMetrics.smallKey))
                    .fixedSize()
                    .padding(.vertical, Space.xxs)
                    .help("Allow DotStudio to control \(source.displayName) — opens System Settings › Privacy & Security › Automation (turn on \(source.automationName) under DotStudio)")
            } else {
                HStack(spacing: ConsoleKeycapStyle.wellSpacing) {
                    transportKey(now.isPlaying ? "pause.fill" : "play.fill", now.isPlaying ? "Pause" : "Play") { now.playPause() }
                    transportKey("forward.fill", "Next") { now.next() }
                }
                .padding(EdgeInsets(top: ConsoleKeycapStyle.wellInset, leading: ConsoleKeycapStyle.wellInset,
                                    bottom: ConsoleKeycapStyle.wellBottomInset - 2, trailing: ConsoleKeycapStyle.wellInset))
                .consoleWell(cornerRadius: HubMetrics.wellRadius)
                .fixedSize()
                .padding(.vertical, Space.xxs)
                .disabled(!now.canControl)
            }
        }
        .modifier(PanelKey.Frame())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now playing: \(now.trackLine)")
    }

    private func transportKey(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .scaledFont { .scaled(points: 10.5, $0, weight: .bold) }
                .frame(width: consoleKey, height: consoleKey)
        }
        .buttonStyle(.keycap(cornerRadius: 2, padding: EdgeInsets()))
        .accessibilityLabel(label)
        .help(now.canControl ? label : "Allow DotStudio to control \(now.sourceName) to use the controls (Settings › Music)")
    }

    private var classicLine: some View {
        HStack(spacing: layout.controlGap) {
            MusicArtThumb(image: now.artwork, side: musicArt)
            (Text(now.title).fontWeight(.medium)
                + Text(now.artist.isEmpty ? "" : " \u{2014} \(now.artist)").foregroundColor(PanelInk.secondary))
                .textRole(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(now.trackLine)
            if now.needsAutomationFix, let source = now.source {
                Button { now.allowControl(source) } label: { Text("Allow\u{2026}").textRole(.callout) }
                    .glassButton()
                    .fixedSize()
                    .help("Allow DotStudio to control \(source.displayName) — opens System Settings › Privacy & Security › Automation (turn on \(source.automationName) under DotStudio)")
            } else {
                MusicTransport(now: now, showsPrevious: false)
                    .fixedSize()
            }
        }
        .adaptiveControlSize(.small)
        .modifier(PanelKey.Frame())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now playing: \(now.trackLine)")
    }
}
