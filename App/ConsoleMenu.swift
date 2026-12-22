//  ConsoleMenu.swift — Retro's dropdown: every pop-up / pull-down menu a Retro user opens
//  (the decks' Playlist, Night, When, Music, Style and Displays keys, the header's New, the
//  editor's •••, the hover bar's "…", the inspector's pop-up keys, the rule editor, Settings)
//  drawn in the Retro language instead of as a stock AppKit menu (owner, 2026-11-27: "any
//  dropdown should be a custom dropdown not the native macOS one").
//
//  One list, two renderings. A menu's items are built ONCE, as data (`MenuEntry`, written
//  with `@MenuBuilder` like a ViewBuilder), and shown either
//    • natively — `NativeMenuItems` turns them back into the SwiftUI Buttons / Toggles /
//      Sections / Menus Classic always had (`ActionMenu` into an NSMenu), so Classic's menus
//      are exactly what they were; or
//    • as Retro's dropdown — `ConsoleMenuButton` (or `DropdownMenu`, which picks by
//      `\.console`) opens a panel under its control: the panel colour with a hairline edge,
//      the console text roles, section legends and hairline dividers, the checked row's mark
//      in signal orange, and a keycap-like face under the pointer / keyboard highlight
//      (ConsoleMenuView.swift).
//
//  How it runs (ConsoleMenuSession.swift): like NSMenu, a modal tracking loop. The panel never
//  becomes key, so the window — or the popover — it opened from keeps its key status and
//  focus, and a transient popover (the When rules editor) doesn't close when a row is
//  clicked; every input event goes through the loop, so a click outside dismisses the menu
//  (and is swallowed, as a native menu does), ↑/↓ move, → / ← open and close a submenu,
//  ↩ / space choose, esc dismisses, typing selects by title, ⌘-shortcuts close it and then
//  run. The chosen item's action runs after the panel is gone — the same action as Classic.
//
//  Accessibility: the panel is an AXMenu of AXMenuItems (titles, enabled, the highlighted
//  item as selected, ✓ as the mark character, submenus as children), pressable from
//  VoiceOver. Text follows the app's text size (TextRole / @ScaledLength); light and dark
//  follow the window it opened from; Reduce Motion drops the fade-in.

import SwiftUI
import AppKit

// MARK: - Items

/// One item of a menu, as data: a button (optionally checked, with a leading symbol, disabled
/// or destructive, with a key equivalent), a toggle, one choice of a picker, a submenu, a
/// titled section, a divider or a line of text.
struct MenuEntry {
    enum Kind {
        case action(() -> Void)
        /// Natively a Toggle (a checkmark item).
        case toggle(isOn: Bool, set: (Bool) -> Void)
        /// One option of a pop-up's picker (natively a checkmark item, like a Picker's).
        case choice(selected: Bool, pick: () -> Void)
        case submenu([MenuEntry])
        case section(title: String?, [MenuEntry])
        case divider
        /// A line of text (natively a disabled item).
        case note
    }

    var title: String
    var kind: Kind
    /// `.action` drawn checked (Classic: a checkmark Label, as the menus always drew it).
    var checked = false
    /// `.action`: the item's symbol while it isn't checked (Classic: the Label's image).
    var symbol: String? = nil
    var enabled = true
    var destructive = false
    var shortcut: KeyboardShortcut? = nil

    static func button(_ title: String, checked: Bool = false, symbol: String? = nil, enabled: Bool = true,
                       destructive: Bool = false, shortcut: KeyboardShortcut? = nil,
                       _ action: @escaping () -> Void) -> MenuEntry {
        MenuEntry(title: title, kind: .action(action), checked: checked, symbol: symbol, enabled: enabled,
                  destructive: destructive, shortcut: shortcut)
    }
    static func toggle(_ title: String, isOn: Bool, enabled: Bool = true, _ set: @escaping (Bool) -> Void) -> MenuEntry {
        MenuEntry(title: title, kind: .toggle(isOn: isOn, set: set), enabled: enabled)
    }
    static func choice(_ title: String, selected: Bool, enabled: Bool = true, _ pick: @escaping () -> Void) -> MenuEntry {
        MenuEntry(title: title, kind: .choice(selected: selected, pick: pick), enabled: enabled)
    }
    static func submenu(_ title: String, enabled: Bool = true, @MenuBuilder _ items: () -> [MenuEntry]) -> MenuEntry {
        MenuEntry(title: title, kind: .submenu(items()), enabled: enabled)
    }
    static func submenu(_ title: String, items: [MenuEntry]) -> MenuEntry {
        MenuEntry(title: title, kind: .submenu(items))
    }
    static func section(_ title: String? = nil, @MenuBuilder _ items: () -> [MenuEntry]) -> MenuEntry {
        MenuEntry(title: title ?? "", kind: .section(title: title, items()))
    }
    static var divider: MenuEntry { MenuEntry(title: "", kind: .divider) }
    static func note(_ text: String) -> MenuEntry { MenuEntry(title: text, kind: .note, enabled: false) }

    /// Shown with a check (a checked button, a toggle that's on, the chosen option).
    var isChecked: Bool {
        switch kind {
        case .action: return checked
        case .toggle(let on, _): return on
        case .choice(let on, _): return on
        default: return false
        }
    }

    var isSubmenu: Bool { if case .submenu = kind { return true } else { return false } }

    /// The options of a pop-up, as choices (the chosen one checked).
    static func choices<Value: Hashable>(_ options: [(title: String, value: Value)], selection: Binding<Value>) -> [MenuEntry] {
        options.map { o in .choice(o.title, selected: o.value == selection.wrappedValue) { selection.wrappedValue = o.value } }
    }
}

/// Writes `[MenuEntry]` like a ViewBuilder: items, `if`, `if/else`, `for`, and lists.
@resultBuilder
enum MenuBuilder {
    static func buildExpression(_ e: MenuEntry) -> [MenuEntry] { [e] }
    static func buildExpression(_ e: [MenuEntry]) -> [MenuEntry] { e }
    static func buildBlock(_ parts: [MenuEntry]...) -> [MenuEntry] { parts.flatMap { $0 } }
    static func buildOptional(_ part: [MenuEntry]?) -> [MenuEntry] { part ?? [] }
    static func buildEither(first: [MenuEntry]) -> [MenuEntry] { first }
    static func buildEither(second: [MenuEntry]) -> [MenuEntry] { second }
    static func buildArray(_ parts: [[MenuEntry]]) -> [MenuEntry] { parts.flatMap { $0 } }
    static func buildLimitedAvailability(_ part: [MenuEntry]) -> [MenuEntry] { part }
}

// MARK: - Native (Classic)

/// The entries as the SwiftUI menu items Classic always had: Buttons (a checkmark Label while
/// checked), Toggles, Sections, submenus, Dividers and Text — inside any Menu or context menu.
struct NativeMenuItems: View {
    let entries: [MenuEntry]
    init(_ entries: [MenuEntry]) { self.entries = entries }
    init(@MenuBuilder _ build: () -> [MenuEntry]) { entries = build() }

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, e in NativeMenuEntry(entry: e) }
    }
}

private struct NativeMenuEntry: View {
    let entry: MenuEntry

    var body: some View {
        switch entry.kind {
        case .action(let run):
            Button(role: entry.destructive ? .destructive : nil, action: run) { label }
                .disabled(!entry.enabled)
                .keyboardShortcut(entry.shortcut)
        case .toggle(let on, let set):
            Toggle(entry.title, isOn: Binding(get: { on }, set: set))
                .disabled(!entry.enabled)
        case .choice(let on, let pick):
            Toggle(entry.title, isOn: Binding(get: { on }, set: { _ in pick() }))
                .disabled(!entry.enabled)
        case .submenu(let items):
            Menu(entry.title) { NativeMenuItems(items) }
                .disabled(!entry.enabled)
        case .section(let title, let items):
            if let title {
                Section(title) { NativeMenuItems(items) }
            } else {
                Section { NativeMenuItems(items) }
            }
        case .divider:
            Divider()
        case .note:
            Text(entry.title)
        }
    }

    @ViewBuilder private var label: some View {
        if entry.checked {
            Label(entry.title, systemImage: "checkmark")
        } else if let symbol = entry.symbol {
            Label(entry.title, systemImage: symbol)
        } else {
            Text(entry.title)
        }
    }
}

// MARK: - Triggers

/// A menu in either look: Classic, a SwiftUI `Menu` over the entries (the stock menu, styled
/// by the call site's `.menuStyle` / `.buttonStyle`); Retro, a Button (the same button style)
/// that opens the Retro dropdown under itself. The items are written once, as `MenuEntry`s.
///     DropdownMenu { .button("Edit…") { … }; .divider; … } label: { PanelKeyLabel(…) }
struct DropdownMenu<Label: View>: View {
    @Environment(\.console) private var console
    var title: String?
    var edge: HorizontalEdge
    let entries: () -> [MenuEntry]
    let label: () -> Label

    init(title: String? = nil, edge: HorizontalEdge = .leading, @MenuBuilder entries: @escaping () -> [MenuEntry],
         @ViewBuilder label: @escaping () -> Label) {
        self.title = title
        self.edge = edge
        self.entries = entries
        self.label = label
    }

    var body: some View {
        if console {
            ConsoleMenuButton(title: title, edge: edge, entries: entries, label: label)
        } else {
            Menu { NativeMenuItems(entries()) } label: { label() }
        }
    }
}

/// Retro: a Button that opens the dropdown under itself (aligned to its `edge`, at least as
/// wide as it). Its look is the call site's button style. While its menu is open the label
/// reads as hot (`\.panelKeyHot`: a deck key's value prints in signal).
struct ConsoleMenuButton<Label: View>: View {
    var title: String? = nil
    var edge: HorizontalEdge = .leading
    let entries: () -> [MenuEntry]
    @ViewBuilder let label: () -> Label
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var anchor = MenuAnchor()

    init(title: String? = nil, edge: HorizontalEdge = .leading, @MenuBuilder entries: @escaping () -> [MenuEntry],
         @ViewBuilder label: @escaping () -> Label) {
        self.title = title
        self.edge = edge
        self.entries = entries
        self.label = label
    }

    var body: some View {
        Button {
            ConsoleMenu.present(entries(), title: title, from: anchor, edge: edge, typeSize: typeSize)
        } label: {
            label().transformEnvironment(\.panelKeyHot) { if anchor.isOpen { $0 = true } }
        }
        .background(MenuAnchorView(anchor: anchor).accessibilityHidden(true))
        .accessibilityHint("Opens a menu")
    }
}

/// Where a dropdown hangs from: the control's view (its frame on screen), and whether its menu
/// is open now.
final class MenuAnchor: ObservableObject {
    weak var view: NSView?
    @Published var isOpen = false
}

/// A plain, click-through NSView behind a control, so the dropdown can find the control's frame
/// on screen (toolbar items and popovers are their own hosting views: SwiftUI's global
/// coordinates aren't the window's there). Never an AppKit control — nothing is measured.
struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    final class Spot: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }

    func makeNSView(context: Context) -> Spot {
        let v = Spot()
        anchor.view = v
        return v
    }

    func updateNSView(_ v: Spot, context: Context) { anchor.view = v }
}

// MARK: - Presenting

@MainActor
enum ConsoleMenu {
    /// The session on screen (one at a time).
    private(set) static var current: ConsoleMenuSession?

    /// Opens `entries` under the anchor's control (at the pointer without one). Starts on the
    /// next turn of the run loop, out of the Button's action.
    static func present(_ entries: [MenuEntry], title: String? = nil, from anchor: MenuAnchor?,
                        edge: HorizontalEdge = .leading, typeSize: DynamicTypeSize) {
        guard current == nil, !entries.isEmpty else { return }
        let window = anchor?.view?.window
        var rect = CGRect(origin: NSEvent.mouseLocation, size: .zero)
        if let v = anchor?.view, let window {
            rect = window.convertToScreen(v.convert(v.bounds, to: nil))
        }
        let keyboard = NSApp.currentEvent?.type == .keyDown
        let session = ConsoleMenuSession(entries: entries, title: title, anchorRect: rect, edge: edge,
                                         typeSize: typeSize,
                                         appearance: window?.effectiveAppearance ?? NSApp.effectiveAppearance,
                                         screen: window?.screen ?? NSScreen.main, keyboard: keyboard)
        session.anchor = anchor
        current = session
        RunLoop.main.perform(inModes: [.default, .modalPanel]) {
            MainActor.assumeIsolated {
                session.prepare()
                session.runLoop()
                session.finish()
                current = nil
            }
        }
    }
}
