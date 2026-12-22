//  SyncKey.swift — the SYNC key on the seam between the two destination cards.

import SwiftUI

/// The climate-panel SYNC key: a small rounded key with an LED bar over the word "SYNC".
/// `level` lights the LED (0 dark … 1 lit) — it's the morph's progress, so the light comes
/// up with the merge. Same wording as the menu bar, editor and Settings for VoiceOver.
struct SyncKey: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption2) private var ledWidth: CGFloat = 16
    @ScaledLength(relativeTo: .caption2) private var ledHeight: CGFloat = 3
    let level: CGFloat
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        if console { key } else { classic }
    }

    /// Console (the Stitch SYNC key): a keycap with a link glyph over the word; synced, it
    /// stays down and its glyph lights green (ON, as the switches) as the decks merge.
    private var key: some View {
        Button(action: action) {
            VStack(spacing: Space.xxs) {
                Image(systemName: "link")
                    .scaledFont { .scaled(points: 14, $0, weight: .semibold) }
                    .foregroundStyle(level > 0.5 ? ConsoleInk.greenInk : ConsoleInk.legend)   // ON is green, as the switches
                Text("Sync").textRole(.consoleKeySmall)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: layout.scaled(32))
        }
        .buttonStyle(.keycap(latched: isOn, padding: EdgeInsets(top: 11, leading: 10, bottom: 11, trailing: 10)))
        .fixedSize()
        .help("Same as Screensaver — play whatever the screensaver shows, same playlist and night style, so it picks up right where your desktop was. Picking a wallpaper style turns this off.")
        .accessibilityLabel("Same as Screensaver")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }

    private var classic: some View {
        Button(action: action) {
            VStack(spacing: Space.xxs + 1) {
                PanelLED(level: level)
                    .frame(width: ledWidth, height: ledHeight)
                Text("Sync")
                    .textRole(.keycap)
                    .foregroundStyle(Color.primary.opacity(0.62 + 0.38 * level))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, layout.controlGap + Space.xxs)
            .padding(.vertical, layout.controlGap)
        }
        .buttonStyle(PanelKeyStyle(radius: Radius.m, floating: true))
        .fixedSize()
        .help("Same as Screensaver — play whatever the screensaver shows, same playlist and night style, so it picks up right where your desktop was. Picking a wallpaper style turns this off.")
        .accessibilityLabel("Same as Screensaver")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}
