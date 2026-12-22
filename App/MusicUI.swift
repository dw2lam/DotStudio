//  MusicUI.swift — the small music views Settings › Music, the Screensaver card, the menu and the
//  editor share: the cover and the transport. (The renderers have theirs in Shared/Music.)

import SwiftUI

/// The current track's cover (or MissingCover) as a small rounded square.
struct MusicArtThumb: View {
    let image: CGImage?
    let side: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(side * 0.16, 3), style: .continuous)
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Canvas { c, size in
                    c.withCGContext { g in
                        g.translateBy(x: 0, y: size.height); g.scaleBy(x: 1, y: -1)
                        MissingCover.draw(g, side: size.width, dark: scheme == .dark)
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.10)))
        .accessibilityHidden(true)
    }
}

/// Previous · Play/Pause · Next. Glass buttons on the glass cards; borderless in a Form.
/// Console: small square keys in a recessed well (as the wallpaper deck's ▶ ‖ ⏻), Play/Pause a
/// blue key while the song plays.
/// Disabled while the player can't be controlled (not running, or Automation refused).
struct MusicTransport: View {
    @ObservedObject var now: MusicNow
    var showsPrevious = true
    var glass = true
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .callout) private var glyph: CGFloat = 12
    @ScaledLength(relativeTo: .callout) private var hit: CGFloat = 16
    @ScaledLength(relativeTo: .caption) private var key: CGFloat = 26
    @ScaledLength(relativeTo: .caption) private var keyGlyph: CGFloat = 10.5

    var body: some View {
        if console {
            keys
                .padding(EdgeInsets(top: ConsoleKeycapStyle.wellInset, leading: ConsoleKeycapStyle.wellInset,
                                    bottom: ConsoleKeycapStyle.wellBottomInset - 2, trailing: ConsoleKeycapStyle.wellInset))
                .consoleWell(cornerRadius: 4)
                .fixedSize()
        } else {
            keys
        }
    }

    private var keys: some View {
        HStack(spacing: console ? ConsoleKeycapStyle.wellSpacing : glass ? Space.xxs : Space.xs) {
            if showsPrevious {
                control("backward.fill", "Previous") { now.previous() }
            }
            control(now.isPlaying ? "pause.fill" : "play.fill", now.isPlaying ? "Pause" : "Play",
                    lit: now.isPlaying && now.canControl) { now.playPause() }
            control("forward.fill", "Next") { now.next() }
        }
        .disabled(!now.canControl)
    }

    @ViewBuilder
    private func control(_ symbol: String, _ label: String, lit: Bool = false, action: @escaping () -> Void) -> some View {
        let tip = now.canControl ? label : "Allow DotStudio to control \(now.sourceName) to use the controls (Settings › Music)"
        if console {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: keyGlyph, weight: .bold))
                    .frame(width: key, height: key)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.keycap(lit ? .blue : .plain, cornerRadius: 2, padding: EdgeInsets()))
            .accessibilityLabel(label)
            .help(tip)
        } else {
            classicControl(symbol, label, tip: tip, action: action)
        }
    }

    @ViewBuilder
    private func classicControl(_ symbol: String, _ label: String, tip: String, action: @escaping () -> Void) -> some View {
        let b = Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .semibold))
                .frame(minWidth: hit, minHeight: hit)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .help(tip)
        if glass {
            b.glassButton()
        } else {
            b.buttonStyle(.borderless)
        }
    }
}
