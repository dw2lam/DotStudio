//  ConsoleMenuView.swift — what Retro's dropdown (ConsoleMenu.swift) looks like: the panel's
//  rows and their state, its measures and inks, and the views that draw them.

import SwiftUI
import AppKit

// MARK: - The panel's model

/// A row of the panel: an item, a section's legend, a hairline, or a line of text.
enum ConsoleMenuRow {
    case item(MenuEntry)
    case header(String)
    case divider
    case note(String)

    var isDivider: Bool { if case .divider = self { return true } else { return false } }
    var entry: MenuEntry? { if case .item(let e) = self { return e } else { return nil } }
    var text: String {
        switch self {
        case .item(let e): return e.title
        case .header(let t), .note(let t): return t
        case .divider: return ""
        }
    }
}

/// One open menu (the root, or a submenu): its rows and what's highlighted. Keyboard
/// navigation and type-select live here (pure, so the self-test checks them headless).
@MainActor
final class ConsoleMenuState: ObservableObject {
    let title: String?
    let rows: [ConsoleMenuRow]
    @Published var highlighted: Int?
    @Published var pressed: Int?
    @Published var openSubmenu: Int?
    /// The highlighted row to scroll to (keyboard moves in a long list).
    @Published var scrollTarget: Int?
    /// Each row's frame and the panel's body, in its hosting view's coordinates (top-left).
    var rowFrames: [Int: CGRect] = [:]
    var bodyFrame: CGRect = .zero

    init(entries: [MenuEntry], title: String? = nil) {
        self.title = title
        rows = Self.flatten(entries)
    }

    /// Sections become their legend between hairlines; dividers never lead, trail or double;
    /// an empty section shows nothing.
    nonisolated static func flatten(_ entries: [MenuEntry]) -> [ConsoleMenuRow] {
        var out: [ConsoleMenuRow] = []
        func add(_ es: [MenuEntry]) {
            for e in es {
                switch e.kind {
                case .section(let title, let items):
                    let inner = flatten(items)
                    guard !inner.isEmpty else { continue }
                    out.append(.divider)
                    if let title, !title.isEmpty { out.append(.header(title)) }
                    out.append(contentsOf: inner)
                    out.append(.divider)
                case .divider: out.append(.divider)
                case .note: out.append(.note(e.title))
                default: out.append(.item(e))
                }
            }
        }
        add(entries)
        var rows: [ConsoleMenuRow] = []
        for r in out {
            if r.isDivider, rows.isEmpty || rows.last?.isDivider == true { continue }
            rows.append(r)
        }
        while rows.last?.isDivider == true { rows.removeLast() }
        return rows
    }

    func isSelectable(_ i: Int) -> Bool {
        guard rows.indices.contains(i), let e = rows[i].entry else { return false }
        return e.enabled
    }

    /// The first checked row (where a keyboard-opened pop-up starts, as a native one does).
    var checkedRow: Int? { rows.indices.first { isSelectable($0) && rows[$0].entry?.isChecked == true } }

    /// Highlight the next / previous selectable row, wrapping around (as a native menu).
    func move(_ step: Int) {
        guard rows.contains(where: { $0.entry?.enabled == true }) else { highlighted = nil; return }
        var i = highlighted ?? (step > 0 ? -1 : rows.count)
        for _ in 0..<rows.count {
            i = (i + step + rows.count) % rows.count
            if isSelectable(i) { highlighted = i; scrollTarget = i; return }
        }
    }

    func highlightFirst() { highlighted = nil; move(1) }
    func highlightLast() { highlighted = nil; move(-1) }

    /// Type-select: the first selectable row whose title starts with `prefix` (any case), from
    /// the highlighted one on. False when nothing matches.
    @discardableResult
    func typeSelect(_ prefix: String) -> Bool {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return false }
        let start = highlighted ?? 0
        // A new single letter moves past the current match; a longer prefix keeps it.
        let from = p.count == 1 ? start + 1 : start
        for k in 0..<rows.count {
            let i = (from + k) % rows.count
            if isSelectable(i), rows[i].text.lowercased().hasPrefix(p) { highlighted = i; scrollTarget = i; return true }
        }
        return false
    }
}

// MARK: - The panel's look

enum ConsoleMenuMetrics {
    /// Room around the panel for its shadow (the panel window is this much bigger).
    static let margin: CGFloat = 14
    static let radius: CGFloat = HubMetrics.panelRadius
    /// Between the control and the panel's edge.
    static let gap: CGFloat = 4
    /// The widest a panel gets at the default text size (titles truncate past it).
    static let maxWidth: CGFloat = 380
}

enum ConsoleMenuInk {
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? dark : light })
    }
    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// The checked row's mark: the signal orange — its deeper ink on the light panel (≥ 4.5:1
    /// on #F3F3EE), the bright signal on graphite.
    static let check = dynamic(rgb(0xB34B00), rgb(0xFF7300))
    /// A destructive item's title (Delete…, Remove): a red that holds ≥ 4.5:1 on either panel.
    static let destructive = dynamic(rgb(0xC0281B), rgb(0xFF7A6E))
}

/// One open menu, drawn: rows on the panel colour inside a hairline edge, with a soft shadow in
/// the margin around it. The rows (and the body) report their frames to the state, so the
/// tracking loop can hit-test them and VoiceOver can find them.
struct ConsoleMenuView: View {
    @ObservedObject var state: ConsoleMenuState
    /// The body's width (nil: its natural width, at least `minWidth`).
    var width: CGFloat? = nil
    var minWidth: CGFloat? = nil
    /// UIShots: the widest it gets (titles truncate past it), as a session caps it.
    var maxWidth: CGFloat? = nil
    /// Rows taller than this scroll.
    var maxBodyHeight: CGFloat? = nil
    /// UIShots: the row a submenu hangs from (aligned with `.consoleMenuRow`).
    var alignRow: Int? = nil
    /// UIShots: align this panel's first item with `.consoleMenuRow`.
    var alignFirstItem = false
    @Environment(\.colorScheme) private var scheme
    @ScaledLength(relativeTo: .body) private var inset: CGFloat = 4

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ConsoleMenuMetrics.radius, style: .continuous)
        let dark = scheme == .dark
        Group {
            if let maxBodyHeight {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) { rows }
                        .scrollIndicators(.automatic)
                        .frame(height: maxBodyHeight)
                        .onChange(of: state.scrollTarget) { _, t in if let t { proxy.scrollTo(t) } }
                }
            } else {
                rows
            }
        }
        .frame(minWidth: minWidth, maxWidth: maxWidth)
        .frame(width: width)
        .background(shape.fill(ConsoleInk.panel))
        .overlay(shape.strokeBorder(ConsoleInk.hairline, lineWidth: 1))
        .clipShape(shape)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.bodyFrame = $0 }
        // a short contact shadow and a wide soft one: a sheet lifted off the chassis, not glass
        .shadow(color: .black.opacity(dark ? 0.45 : 0.08), radius: 1, y: 1)
        .shadow(color: .black.opacity(dark ? 0.5 : 0.16), radius: 9, y: 4)
        .padding(ConsoleMenuMetrics.margin)
        .accessibilityHidden(true)   // VoiceOver reads the panel's AXMenu (ConsoleMenuAXView)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(state.rows.indices, id: \.self) { i in
                row(i)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.rowFrames[i] = $0 }
                    .modifier(ConsoleMenuRowGuide(on: alignRow == i || (alignFirstItem && i == firstItem)))
                    .id(i)
            }
        }
        .padding(.vertical, inset)
    }

    private var firstItem: Int? { state.rows.firstIndex { $0.entry != nil } }

    @ViewBuilder private func row(_ i: Int) -> some View {
        switch state.rows[i] {
        case .item(let e):
            ConsoleMenuItemRow(entry: e, highlighted: state.highlighted == i, pressed: state.pressed == i,
                               submenuOpen: state.openSubmenu == i)
        case .header(let t):
            ConsoleMenuTextRow(text: t, header: true)
        case .note(let t):
            ConsoleMenuTextRow(text: t, header: false)
        case .divider:
            ConsoleHairline()
                .padding(.horizontal, Space.xs)
                .padding(.vertical, Space.xxs)
        }
    }
}

/// Sets `.consoleMenuRow` on the one row it's `on` for (a stack takes an explicit guide from
/// its children, so the others mustn't set one).
private struct ConsoleMenuRowGuide: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.alignmentGuide(.consoleMenuRow) { $0[.top] } } else { content }
    }
}

extension VerticalAlignment {
    private enum ConsoleMenuRowAlignment: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] }
    }
    /// UIShots: a submenu's first item level with the row it opened from.
    static let consoleMenuRow = VerticalAlignment(ConsoleMenuRowAlignment.self)
}

/// The check column and the title's leading edge, shared by items, legends and notes.
private enum ConsoleMenuRowMetrics {
    static let outerInset: CGFloat = 4     // a row's highlight inside the panel
    static let leading: CGFloat = 6        // inside the highlight, before the check column
    static let checkGap: CGFloat = 6
}

private struct ConsoleMenuItemRow: View {
    let entry: MenuEntry
    let highlighted: Bool
    let pressed: Bool
    let submenuOpen: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLength(relativeTo: .body) private var height: CGFloat = 26
    @ScaledLength(relativeTo: .body) private var checkColumn: CGFloat = 14
    @ScaledLength(relativeTo: .body) private var glyph: CGFloat = 10.5

    var body: some View {
        let hot = (highlighted || submenuOpen) && entry.enabled
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        let checked = entry.isChecked
        HStack(spacing: ConsoleMenuRowMetrics.checkGap) {
            ZStack {
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: glyph, weight: .bold))
                        .foregroundStyle(ConsoleMenuInk.check)
                } else if let symbol = entry.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: glyph, weight: .medium))
                        .foregroundStyle(ConsoleInk.legend)
                }
            }
            .frame(width: checkColumn)
            Text(entry.title)
                .textRole(checked ? .consoleMenuChecked : .consoleBody)
                .foregroundStyle(entry.destructive ? ConsoleMenuInk.destructive : hot ? ConsoleInk.signalInk : ConsoleInk.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Space.m)
            if let s = entry.shortcut {
                Text(s.menuGlyphs)
                    .textRole(.consoleCaption)
                    .foregroundStyle(ConsoleInk.legend)
                    .fixedSize()
            }
            if entry.isSubmenu {
                Image(systemName: "chevron.right")
                    .font(.system(size: glyph - 1, weight: .semibold))
                    .foregroundStyle(hot ? ConsoleInk.signalInk : ConsoleInk.legend)
            }
        }
        .padding(.leading, ConsoleMenuRowMetrics.leading)
        .padding(.trailing, Space.xs + 2)
        .frame(minHeight: height)
        .offset(y: pressed && !reduceMotion ? 0.75 : 0)
        .background {
            if hot {
                // the keycap's face under the pointer (ConsoleKeyLight): grey face, its wash,
                // the orange hover edge; pressed, the shade inside it
                shape.fill(ConsoleInk.keyFace)
                    .overlay(shape.fill(ConsoleKeyLight.wash(.plain, dark: dark)))
                    .overlay(shape.fill(Color.clear.shadow(.inner(color: ConsoleKeyLight.pressShade(dark: dark, down: pressed), radius: 1, y: 1))))
                    .overlay(shape.strokeBorder(ConsoleKeyLight.edge(hovering: true, dark: dark), lineWidth: ConsoleKeyLight.hoverEdgeWidth))
            } else if checked {
                // the chosen row: a faint wash of the signal
                shape.fill(ConsoleInk.signal.opacity(dark ? 0.12 : 0.09))
            }
        }
        .padding(.horizontal, ConsoleMenuRowMetrics.outerInset)
        .opacity(entry.enabled ? 1 : 0.42)
        .contentShape(Rectangle())
    }
}

/// A section's legend (mono-caps, as the decks' row legends) or a line of text.
private struct ConsoleMenuTextRow: View {
    let text: String
    let header: Bool
    @ScaledLength(relativeTo: .body) private var checkColumn: CGFloat = 14

    var body: some View {
        Text(text)
            .textRole(header ? .legend : .consoleBodySmall)
            .foregroundStyle(ConsoleInk.legend)
            .lineLimit(header ? 1 : 2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, ConsoleMenuRowMetrics.outerInset + ConsoleMenuRowMetrics.leading + checkColumn
                     + ConsoleMenuRowMetrics.checkGap)
            .padding(.trailing, Space.s)
            .padding(.top, header ? Space.xxs + 2 : Space.xxs)
            .padding(.bottom, header ? 3 : Space.xxs)
    }
}

extension TextRole {
    /// The chosen item's title in a Retro dropdown: the body face a step heavier.
    static let consoleMenuChecked = TextRole(style: .body, points: 13, face: ConsoleFace.textMedium)
}

extension KeyboardShortcut {
    /// "⇧⌘N", as a menu prints its key equivalent.
    var menuGlyphs: String {
        var s = ""
        if modifiers.contains(.control) { s += "\u{2303}" }
        if modifiers.contains(.option) { s += "\u{2325}" }
        if modifiers.contains(.shift) { s += "\u{21E7}" }
        if modifiers.contains(.command) { s += "\u{2318}" }
        switch key.character {
        case "\r": s += "\u{21A9}"
        case "\u{1B}": s += "\u{238B}"
        case "\t": s += "\u{21E5}"
        case " ": s += "Space"
        case "\u{7F}", "\u{8}": s += "\u{232B}"
        default: s += String(key.character).uppercased()
        }
        return s
    }
}

/// UIShots: a dropdown as it opens — at least `minWidth` wide (its control's width), a row
/// highlighted as under the pointer, and optionally one submenu open beside it.
struct ConsoleMenuPreview: View {
    let entries: [MenuEntry]
    var minWidth: CGFloat = 0
    var highlight: Int? = nil
    /// The root row whose submenu is open (it shows highlighted), and the submenu's highlight.
    var submenu: Int? = nil
    var submenuHighlight: Int? = nil
    @ScaledLength(relativeTo: .body) private var cap: CGFloat = ConsoleMenuMetrics.maxWidth

    var body: some View {
        let root = ConsoleMenuState(entries: entries)
        root.highlighted = submenu ?? highlight
        root.openSubmenu = submenu
        let child: ConsoleMenuState? = submenu.flatMap { i in
            guard case .submenu(let items)? = root.rows[i].entry?.kind else { return nil }
            let s = ConsoleMenuState(entries: items)
            s.highlighted = submenuHighlight
            return s
        }
        return HStack(alignment: .consoleMenuRow, spacing: -2 * ConsoleMenuMetrics.margin + 2) {
            ConsoleMenuView(state: root, minWidth: minWidth, maxWidth: max(cap, minWidth), alignRow: submenu)
                .fixedSize()
            if let child {
                ConsoleMenuView(state: child, maxWidth: cap, alignFirstItem: true).fixedSize()
            }
        }
        .environment(\.console, true)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
