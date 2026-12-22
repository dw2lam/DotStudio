//  PanelKeys.swift — the destination cards' controls: quiet rows with an icon, a label, a value
//  and, when they open a menu, a chevron.

import SwiftUI

/// The cards' controls as quiet rows: an icon, the label, the current value on the right
/// (dimmer while the feature is off), then a chevron when it opens a menu. No face at rest,
/// a soft wash under the pointer. Every row has the same height, so the two cards' columns
/// share one rhythm.
enum PanelKey {
    static let radius: CGFloat = Radius.s

    /// Between stacked keys.
    static func gap(_ layout: LayoutMetrics) -> CGFloat { layout.scaled(6) }

    /// Console: how far a row's wash reaches past the deck's column on each side.
    static let consoleInset: CGFloat = 6

    /// A key's padding and height (30 at the default text size, grown with it; a step taller in a wide window).
    /// Console: a row of the deck's list — 26 / 28 / 30 pt by width class, unruled (24 pt with
    /// a hairline under each before 2026-11-26), its content inset by `consoleInset` inside
    /// the hover wash.
    struct Frame: ViewModifier {
        @Environment(\.layout) private var layout
        @Environment(\.console) private var console
        @ScaledLength(relativeTo: .callout) private var height: CGFloat = 30

        func body(content: Content) -> some View {
            if console {
                content
                    .padding(.horizontal, PanelKey.consoleInset)
                    .frame(maxWidth: .infinity, minHeight: layout.scaled(layout.widthClass.pick(26, 28, 30)),
                           alignment: .leading)
            } else {
                content
                    .padding(.horizontal, layout.controlGap + Space.xxs)
                    .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            }
        }
    }
}

/// A key's face: nothing at rest (a row of the card, not a box), a soft wash under the
/// pointer, a deeper one pressed or latched. `resting` gives it a quiet fill at rest (the
/// floating SYNC key, the now-playing line). Flat fills only: no shadows, no highlights,
/// nothing for the window server to re-composite as the page scrolls.
struct PanelKeyFace<S: InsettableShape>: View {
    let shape: S
    var hovering = false
    var pressed = false
    var resting: Double = 0

    var body: some View {
        let level = pressed ? 0.12 : hovering ? max(resting + 0.03, 0.06) : resting
        ZStack {
            shape.fill(Color.primary.opacity(level))
            if resting > 0 { shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5) }
        }
    }
}

/// An on/off light (the SYNC key): a quiet bar, accent-coloured when on. `level` fades it.
struct PanelLED: View {
    let level: CGFloat
    var color: Color = .accentColor

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.16))
            .overlay(Capsule().fill(color).opacity(level))
            .accessibilityHidden(true)
    }
}

/// A key as a button: the face, hover and press states, and a focus ring in its shape.
struct PanelKeyStyle: ButtonStyle {
    var radius: CGFloat = PanelKey.radius
    /// A key on its own over the page (the SYNC key on the seam): on glass, with a shadow.
    var floating = false
    /// A latching key that's in (the wallpaper's current Play / Pause / Off): it sits
    /// pressed until another key of its set is pressed.
    var latched = false

    func makeBody(configuration: Configuration) -> some View {
        PanelKeyBody(label: configuration.label, pressed: configuration.isPressed,
                     latched: latched, radius: radius, floating: floating)
    }
}

private struct PanelKeyBody<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.console) private var console
    @State private var hovering = false
    let label: Label
    let pressed: Bool
    var latched = false
    let radius: CGFloat
    let floating: Bool

    var body: some View {
        if console { row } else { key }
    }

    /// Console: a ruled row with no face; under the pointer a faint wash of the high surface,
    /// pressed a deeper one, and its value prints in signal (PanelKeyHot).
    private var row: some View {
        let shape = RoundedRectangle(cornerRadius: HubMetrics.wellRadius, style: .continuous)
        return label
            .environment(\.panelKeyHot, hovering && isEnabled)
            .background(shape.fill(ConsoleInk.surfaceHigh.opacity(pressed ? 0.6 : hovering && isEnabled ? 0.3 : 0)))
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.08), value: hovering)
    }

    private var key: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return label
            .background(PanelKeyFace(shape: shape, hovering: hovering && isEnabled && !latched,
                                     pressed: pressed || latched, resting: floating ? 0.05 : 0))
            .background { if floating { shape.fill(Color(nsColor: .windowBackgroundColor)) } }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// What a key shows: icon · label ···· value  [chevron]. `values` are the value from
/// longest to shortest: the longest that fits is shown (the last one truncates).
struct PanelKeyLabel: View {
    enum Indicator: Equatable {
        case none
        /// Opens a menu.
        case menu
        /// A toggle: lit while on.
        case led(Bool)
        /// A menu whose feature is on or off (night style, music).
        case menuLED(Bool)
    }

    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @Environment(\.panelKeyHot) private var hot
    @ScaledLength(relativeTo: .callout) private var iconBox: CGFloat = 16
    @ScaledLength(relativeTo: .caption2) private var legendIconBox: CGFloat = 15
    let symbol: String
    let title: String
    var values: [String] = []
    var indicator: Indicator = .none

    var body: some View {
        if console { row } else { key }
    }

    /// Console (the Stitch legend row): glyph and legend in mono caps on the left, the value
    /// in mono on the right — ink while the feature is on, legend grey while it's off.
    private var row: some View {
        HStack(spacing: Space.xs - 2) {
            Image(systemName: symbol)
                .scaledFont { .scaled(points: 11.5, $0, weight: .medium) }
                .foregroundStyle(ConsoleInk.legend)
                .frame(width: legendIconBox)
            if !title.isEmpty {
                Text(title)
                    .textRole(.legend)
                    .foregroundStyle(ConsoleInk.legend)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: Space.xxs)
            if let last = values.last {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                        consoleValue(v).fixedSize()
                    }
                    consoleValue(last).truncationMode(.tail)
                }
                .layoutPriority(-1)
            }
        }
        .modifier(PanelKey.Frame())
        .contentShape(Rectangle())
    }

    private func consoleValue(_ v: String) -> some View {
        Text(v)
            .textRole(.consoleValue)
            .foregroundStyle(hot ? ConsoleInk.signalInk : isOn ? ConsoleInk.ink : ConsoleInk.legend)
            .lineLimit(1)
    }

    private var key: some View {
        HStack(spacing: layout.controlGap) {
            Image(systemName: symbol)
                .scaledFont { .scaled(.callout, $0, weight: .medium) }
                .foregroundStyle(PanelInk.secondary)
                .frame(width: iconBox)
            if !title.isEmpty {   // empty: the icon names the key (a folded label)
                Text(title)
                    .textRole(.control)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: Space.xxs)
            if let last = values.last {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                        valueText(v).fixedSize()
                    }
                    valueText(last).truncationMode(.tail)
                }
                .layoutPriority(-1)
            }
            switch indicator {
            case .none:
                EmptyView()
            case .menu:
                chevron
            case .led:
                EmptyView()
            case .menuLED:
                chevron
            }
        }
        .modifier(PanelKey.Frame())
        .contentShape(Rectangle())
    }

    /// Off reads quieter than on (the light the keys used to carry).
    private var isOn: Bool {
        switch indicator {
        case .led(let on), .menuLED(let on): return on
        default: return true
        }
    }

    private func valueText(_ v: String) -> some View {
        Text(v)
            .textRole(.callout)
            .foregroundStyle(isOn ? Color.primary.opacity(0.85) : PanelInk.tertiary)
            .lineLimit(1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.up.chevron.down")
            .scaledFont { .scaled(.caption2, $0, weight: .semibold) }
            .foregroundStyle(PanelInk.tertiary)
    }
}

private struct PanelKeyHotKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Console: the panel key around this label is under the pointer (its value prints in signal).
    var panelKeyHot: Bool {
        get { self[PanelKeyHotKey.self] }
        set { self[PanelKeyHotKey.self] = newValue }
    }
}

extension View {
    /// A Menu drawn as a panel key (its label a PanelKeyLabel).
    func panelKeyMenu() -> some View {
        self.menuStyle(.button)
            .buttonStyle(PanelKeyStyle())
            .menuIndicator(.hidden)
            .frame(maxWidth: .infinity)
    }
}
