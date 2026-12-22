//  ConsoleMenuSession.swift — Retro's dropdown while it's open (ConsoleMenu.swift): the modal
//  tracking loop, its panels (never key), and the panel as VoiceOver sees it.

import SwiftUI
import AppKit
import Combine

/// One open dropdown: its panels (the root and any submenu), run as a modal tracking loop
/// like NSMenu's — see ConsoleMenu.swift's header.
@MainActor
final class ConsoleMenuSession {
    struct Level {
        let state: ConsoleMenuState
        let panel: ConsoleMenuPanel
        let host: NSHostingView<AnyView>
        let ax: ConsoleMenuAXView
        var watch: AnyCancellable?
    }

    let rootEntries: [MenuEntry]
    let title: String?
    let anchorRect: CGRect
    let edge: HorizontalEdge
    let typeSize: DynamicTypeSize
    let appearance: NSAppearance?
    let screen: NSScreen?
    /// Self-test: panels are laid out but never ordered in.
    var headless = false
    weak var anchor: MenuAnchor?
    private(set) var levels: [Level] = []
    private(set) var done = false
    /// The chosen item's action, run once the panels are gone.
    private var chosen: (() -> Void)?
    /// A ⌘-key that closed the menu, re-posted for the app afterwards.
    private var repost: NSEvent?
    private var keyboard: Bool
    private var typed = ""
    private var typedAt = Date.distantPast
    private var pendingOpen: (level: Int, row: Int, at: Date)?
    private var pendingTrim: (level: Int, at: Date)?
    private var lastPoint: CGPoint?
    private static let wakeSubtype: Int16 = 0x4D45

    init(entries: [MenuEntry], title: String?, anchorRect: CGRect, edge: HorizontalEdge, typeSize: DynamicTypeSize,
         appearance: NSAppearance?, screen: NSScreen?, keyboard: Bool) {
        rootEntries = entries
        self.title = title
        self.anchorRect = anchorRect
        self.edge = edge
        self.typeSize = typeSize
        self.appearance = appearance
        self.screen = screen
        self.keyboard = keyboard
    }

    // MARK: Open / close

    /// Builds and shows the root panel under the control.
    func prepare() {
        anchor?.isOpen = true
        let level = makeLevel(rootEntries, title: title)
        let vis = visibleFrame
        let m = ConsoleMenuMetrics.margin
        let natural = level.host.fittingSize
        let maxW = TypeScale.length(ConsoleMenuMetrics.maxWidth, relativeTo: .body, typeSize)
        let bodyW = min(max(natural.width - 2 * m, anchorRect.width), maxW, vis.width)
        size(level, bodyWidth: bodyW, maxBodyHeight: nil)
        var bodyH = level.host.fittingSize.height - 2 * m
        let gap = ConsoleMenuMetrics.gap
        let below = anchorRect.minY - gap - vis.minY
        let above = vis.maxY - (anchorRect.maxY + gap)
        let up = bodyH > below && above > below
        let room = up ? above : below
        if bodyH > room {
            size(level, bodyWidth: bodyW, maxBodyHeight: max(room - 2 * rowsInset, 60))
            bodyH = level.host.fittingSize.height - 2 * m
        }
        var x = edge == .leading ? anchorRect.minX : anchorRect.maxX - bodyW
        x = min(max(x, vis.minX), vis.maxX - bodyW)
        let top = up ? anchorRect.maxY + gap + bodyH : anchorRect.minY - gap
        place(level, body: CGRect(x: x, y: top - bodyH, width: bodyW, height: bodyH))
        levels = [level]
        if keyboard { level.state.highlighted = level.state.checkedRow; if level.state.highlighted == nil { level.state.highlightFirst() } }
        show(level)
        NSAccessibility.post(element: level.ax, notification: NSAccessibility.Notification(rawValue: "AXMenuOpened"))
        if !headless { NSCursor.arrow.set() }
    }

    /// Closes every panel, then runs the chosen action (and any ⌘-key that closed the menu).
    func finish() {
        for l in levels.reversed() { close(l) }
        levels = []
        anchor?.isOpen = false
        if let repost { NSApp.postEvent(repost, atStart: true) }
        let run = chosen
        chosen = nil
        run?()
    }

    private var visibleFrame: CGRect {
        if let s = screen, !headless { return s.visibleFrame }
        return anchorRect.insetBy(dx: -4000, dy: -4000)
    }

    private var rowsInset: CGFloat { TypeScale.length(4, relativeTo: .body, typeSize) }

    private func makeLevel(_ entries: [MenuEntry], title: String?) -> Level {
        let state = ConsoleMenuState(entries: entries, title: title)
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let ax = ConsoleMenuAXView(frame: .zero)
        let panel = ConsoleMenuPanel(contentRect: CGRect(x: anchorRect.minX, y: anchorRect.minY - 100, width: 100, height: 100),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.appearance = appearance
        panel.contentView = ax
        host.autoresizingMask = [.width, .height]
        host.setAccessibilityElement(false)
        ax.addSubview(host)
        ax.session = self
        ax.state = state
        var level = Level(state: state, panel: panel, host: host, ax: ax)
        size(level, bodyWidth: nil, maxBodyHeight: nil)
        let notify = ax
        level.watch = state.$highlighted.dropFirst().removeDuplicates().sink { [weak notify] i in
            guard let notify else { return }
            DispatchQueue.main.async { notify.highlightChanged(to: i) }
        }
        return level
    }

    private func size(_ level: Level, bodyWidth: CGFloat?, maxBodyHeight: CGFloat?) {
        level.host.rootView = AnyView(
            ConsoleMenuView(state: level.state, width: bodyWidth, maxBodyHeight: maxBodyHeight)
                .environment(\.dynamicTypeSize, typeSize)
                .environment(\.console, true))
    }

    /// The panel's frame for a body rect (the margin around it holds the shadow).
    private func place(_ level: Level, body: CGRect) {
        let frame = body.insetBy(dx: -ConsoleMenuMetrics.margin, dy: -ConsoleMenuMetrics.margin).integral
        level.panel.setFrame(frame, display: false)
        level.ax.frame = CGRect(origin: .zero, size: frame.size)
        level.host.frame = level.ax.bounds
        level.host.layoutSubtreeIfNeeded()
    }

    private func show(_ level: Level) {
        guard !headless else {
            // laid out (row frames reported) without ever ordering a window in
            level.host.layoutSubtreeIfNeeded()
            level.host.display()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            return
        }
        let fade = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        level.panel.alphaValue = fade ? 0 : 1
        level.panel.orderFrontRegardless()
        level.host.layoutSubtreeIfNeeded()
        if fade {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.09
                level.panel.animator().alphaValue = 1
            }
        }
    }

    private func close(_ level: Level) {
        level.panel.orderOut(nil)
        level.panel.contentView = nil
        NSAccessibility.post(element: level.ax, notification: NSAccessibility.Notification(rawValue: "AXMenuClosed"))
    }

    // MARK: Submenus

    func openSubmenu(level li: Int, row: Int, highlightFirst: Bool) {
        guard levels.indices.contains(li), case .submenu(let items)? = levels[li].state.rows[row].entry?.kind,
              levels[li].state.isSelectable(row) else { return }
        trim(to: li + 1)
        let parent = levels[li]
        parent.state.highlighted = row
        parent.state.openSubmenu = row
        let level = makeLevel(items, title: parent.state.rows[row].text)
        let vis = visibleFrame
        let m = ConsoleMenuMetrics.margin
        let natural = level.host.fittingSize
        let maxW = TypeScale.length(ConsoleMenuMetrics.maxWidth, relativeTo: .body, typeSize)
        let bodyW = min(natural.width - 2 * m, maxW, vis.width)
        size(level, bodyWidth: bodyW, maxBodyHeight: nil)
        var bodyH = level.host.fittingSize.height - 2 * m
        if bodyH > vis.height {
            size(level, bodyWidth: bodyW, maxBodyHeight: vis.height - 2 * rowsInset)
            bodyH = level.host.fittingSize.height - 2 * m
        }
        let parentBody = screenRect(parent.state.bodyFrame, in: parent)
        let rowRect = screenRect(parent.state.rowFrames[row] ?? .zero, in: parent)
        var x = parentBody.maxX + 1
        if x + bodyW > vis.maxX { x = parentBody.minX - bodyW - 1 }
        x = min(max(x, vis.minX), vis.maxX - bodyW)
        var top = rowRect.maxY + rowsInset
        top = min(max(top, vis.minY + bodyH), vis.maxY)
        place(level, body: CGRect(x: x, y: top - bodyH, width: bodyW, height: bodyH))
        levels.append(level)
        if highlightFirst { level.state.highlightFirst() }
        show(level)
        NSAccessibility.post(element: level.ax, notification: NSAccessibility.Notification(rawValue: "AXMenuOpened"))
    }

    /// Keep the first `n` levels (closing the submenus past them).
    func trim(to n: Int) {
        guard n >= 1 else { return }
        while levels.count > n { close(levels.removeLast()) }
        levels[n - 1].state.openSubmenu = nil
    }

    // MARK: Geometry

    /// A rect in a level's hosting view (SwiftUI's global, top-left space) on screen.
    func screenRect(_ r: CGRect, in level: Level) -> CGRect {
        let h = level.host
        let local = h.isFlipped ? r : CGRect(x: r.minX, y: h.bounds.height - r.maxY, width: r.width, height: r.height)
        return level.panel.convertToScreen(h.convert(local, to: nil))
    }

    func rowScreenRect(level li: Int, row: Int) -> CGRect? {
        guard levels.indices.contains(li), let r = levels[li].state.rowFrames[row] else { return nil }
        return screenRect(r, in: levels[li])
    }

    /// The deepest level whose body holds `p`.
    private func level(at p: CGPoint) -> Int? {
        levels.indices.reversed().first { screenRect(levels[$0].state.bodyFrame, in: levels[$0]).contains(p) }
    }

    /// The row under `p` in level `li` (any kind), inside the body's visible part.
    private func row(at p: CGPoint, level li: Int) -> Int? {
        let l = levels[li]
        guard screenRect(l.state.bodyFrame, in: l).contains(p) else { return nil }
        return l.state.rows.indices.first { i in l.state.rowFrames[i].map { screenRect($0, in: l).contains(p) } ?? false }
    }

    // MARK: The loop

    /// Every input event goes through here until the menu closes.
    func runLoop() {
        while !done {
            let deadline = [pendingOpen?.at, pendingTrim?.at].compactMap { $0 }.min() ?? .distantFuture
            if let e = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
                if ProcessInfo.processInfo.environment["DOTSTUDIO_MENU_TRACE"] != nil { print("event", e.type.rawValue, e.description.prefix(160)) }
                handle(e)
            }
            fireTimers(Date())
            if levels.isEmpty { done = true }
        }
    }

    func handle(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let p = screenPoint(e)
            if let li = level(at: p) {
                if let r = row(at: p, level: li), levels[li].state.isSelectable(r) {
                    keyboard = false
                    trimForPointer(in: li, row: r)
                    levels[li].state.highlighted = r
                    if levels[li].state.rows[r].entry?.isSubmenu == true { openSubmenu(level: li, row: r, highlightFirst: false) }
                }
            } else {
                done = true   // outside: dismiss, and swallow the click (as a native menu)
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let p = screenPoint(e)
            if let li = level(at: p), let r = row(at: p, level: li), levels[li].state.isSelectable(r),
               levels[li].state.rows[r].entry?.isSubmenu == false {
                activate(level: li, row: r)
            }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            hover(screenPoint(e))
        case .scrollWheel:
            let p = screenPoint(e)
            if let li = level(at: p) {
                levels[li].panel.sendEvent(e)
                hover(p)
            }
        case .keyDown:
            key(e)
        case .keyUp, .flagsChanged, .mouseEntered, .mouseExited, .cursorUpdate, .magnify, .swipe, .rotate,
             .beginGesture, .endGesture, .smartMagnify, .pressure, .directTouch, .gesture, .tabletPoint, .tabletProximity:
            break   // swallowed while the menu is up
        case .appKitDefined:
            if e.subtype == .applicationDeactivated { done = true }
            NSApp.sendEvent(e)
        case .applicationDefined where e.subtype.rawValue == Self.wakeSubtype:
            break
        default:
            NSApp.sendEvent(e)
        }
    }

    private func screenPoint(_ e: NSEvent) -> CGPoint {
        if let w = e.window { return w.convertPoint(toScreen: e.locationInWindow) }
        return e.locationInWindow
    }

    private func hover(_ p: CGPoint) {
        lastPoint = p
        guard let li = level(at: p) else {
            // outside: the deepest menu lets go of its highlight (parents keep the open row)
            if let last = levels.last, last.state.openSubmenu == nil, !keyboard { last.state.highlighted = nil }
            pendingOpen = nil
            return
        }
        keyboard = false
        if let t = pendingTrim, li > t.level { pendingTrim = nil }
        let st = levels[li].state
        let r = row(at: p, level: li).flatMap { st.isSelectable($0) ? $0 : nil }
        if levels.count > li + 1 {
            // a submenu is open from this menu: keep it a moment while the pointer crosses
            // other rows on its way there
            if r == st.openSubmenu { pendingTrim = nil } else if pendingTrim == nil { pendingTrim = (li, Date().addingTimeInterval(0.3)) }
            return
        }
        st.highlighted = r
        if let r, st.rows[r].entry?.isSubmenu == true {
            if pendingOpen?.row != r || pendingOpen?.level != li { pendingOpen = (li, r, Date().addingTimeInterval(0.15)) }
        } else {
            pendingOpen = nil
        }
    }

    /// A click in level `li` closes any submenu that isn't the clicked row's.
    private func trimForPointer(in li: Int, row: Int) {
        pendingTrim = nil
        if levels.count > li + 1, levels[li].state.openSubmenu != row { trim(to: li + 1) }
    }

    private func fireTimers(_ now: Date) {
        if let t = pendingTrim, now >= t.at {
            pendingTrim = nil
            if levels.count > t.level + 1 { trim(to: t.level + 1) }
            if let p = lastPoint { hover(p) }
        }
        if let o = pendingOpen, now >= o.at {
            pendingOpen = nil
            if levels.indices.contains(o.level), levels[o.level].state.highlighted == o.row, levels.count == o.level + 1 {
                openSubmenu(level: o.level, row: o.row, highlightFirst: false)
            }
        }
    }

    private func key(_ e: NSEvent) {
        guard let li = levels.indices.last else { done = true; return }
        let st = levels[li].state
        keyboard = true
        pendingOpen = nil
        pendingTrim = nil
        let mods = e.modifierFlags.intersection([.command, .control])
        if !mods.isEmpty {
            // a shortcut: close the menu, then let the app have it
            done = true
            if e.modifierFlags.contains(.command) { repost = e }
            return
        }
        switch e.keyCode {
        case 125: st.move(1)                                   // ↓
        case 126: st.move(-1)                                  // ↑
        case 115, 116: st.highlightFirst()                     // home, page up
        case 119, 121: st.highlightLast()                      // end, page down
        case 124:                                              // →
            if let h = st.highlighted, st.rows[h].entry?.isSubmenu == true { openSubmenu(level: li, row: h, highlightFirst: true) }
        case 123:                                              // ←
            if li > 0 { trim(to: li) }
        case 53:                                               // esc
            done = true
        case 36, 76:                                           // return, enter
            if let h = st.highlighted { activate(level: li, row: h) }
        case 49 where typed.isEmpty || Date().timeIntervalSince(typedAt) > 1:   // space
            if let h = st.highlighted { activate(level: li, row: h) }
        case 48:                                               // tab: nothing
            break
        default:
            guard let chars = e.charactersIgnoringModifiers, !chars.isEmpty,
                  chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) else { return }
            if Date().timeIntervalSince(typedAt) > 1 { typed = "" }
            typed += chars
            typedAt = Date()
            st.typeSelect(typed)
        }
    }

    /// Chooses row `row` of level `li`: a submenu opens; anything else closes the menu and runs.
    func activate(level li: Int, row: Int) {
        guard levels.indices.contains(li), levels[li].state.isSelectable(row),
              let e = levels[li].state.rows[row].entry else { return }
        let run: () -> Void
        switch e.kind {
        case .submenu:
            openSubmenu(level: li, row: row, highlightFirst: keyboard)
            return
        case .action(let a): run = a
        case .toggle(let on, let set): run = { set(!on) }
        case .choice(_, let pick): run = pick
        default: return
        }
        let st = levels[li].state
        st.highlighted = row
        st.pressed = row
        if !headless {
            // the row blinks down, as a native menu's does, before the menu goes
            let until = Date().addingTimeInterval(0.07)
            while Date() < until { RunLoop.current.run(mode: .default, before: until) }
        }
        chosen = run
        done = true
    }

    /// VoiceOver pressed an item (outside any event): act, and wake the loop.
    func accessibilityPress(level li: Int, row: Int) -> Bool {
        guard levels.indices.contains(li), levels[li].state.isSelectable(row) else { return false }
        keyboard = true
        activate(level: li, row: row)
        wake()
        return true
    }

    func cancel() { done = true; wake() }

    func levelIndex(of ax: ConsoleMenuAXView) -> Int? { levels.firstIndex { $0.ax === ax } }

    private func wake() {
        if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, subtype: Self.wakeSubtype, data1: 0, data2: 0) {
            NSApp.postEvent(e, atStart: false)
        }
    }

    /// Self-test: the AX view of each open level.
    var accessibilityMenus: [ConsoleMenuAXView] { levels.map(\.ax) }
}

/// The dropdown's window: borderless, transparent, above the app's windows and popovers,
/// never key or main (the loop does the input), out of the window cycle.
final class ConsoleMenuPanel: NSPanel {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
        acceptsMouseMovedEvents = true
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .moveToActiveSpace]
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Accessibility

/// The panel's content view: an AXMenu whose children are its items (the SwiftUI drawing
/// under it is hidden from VoiceOver).
final class ConsoleMenuAXView: NSView {
    weak var session: ConsoleMenuSession?
    var state: ConsoleMenuState? { didSet { rebuild() } }
    private(set) var items: [ConsoleMenuItemAX] = []

    private func rebuild() {
        guard let state else { items = []; return }
        items = state.rows.indices.compactMap { i in
            if case .divider = state.rows[i] { return nil }
            return ConsoleMenuItemAX(owner: self, row: i)
        }
    }

    var levelIndex: Int? { session?.levelIndex(of: self) }

    func highlightChanged(to row: Int?) {
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
        if let row, let item = items.first(where: { $0.row == row }) {
            NSAccessibility.post(element: item, notification: NSAccessibility.Notification(rawValue: "AXMenuItemSelected"))
            NSAccessibility.post(element: item, notification: .focusedUIElementChanged)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .menu }
    override func accessibilityLabel() -> String? { state?.title }
    override func accessibilityChildren() -> [Any]? { items }
    override func accessibilityVisibleChildren() -> [Any]? { items }
    override func accessibilitySelectedChildren() -> [Any]? {
        guard let h = state?.highlighted else { return [] }
        return items.filter { $0.row == h }
    }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        items.first { $0.accessibilityFrame().contains(point) } ?? self
    }
    override func accessibilityPerformCancel() -> Bool { session?.cancel(); return true }
}

/// One item (or a section's legend, or a line of text — disabled items) in the AXMenu.
final class ConsoleMenuItemAX: NSAccessibilityElement {
    private weak var owner: ConsoleMenuAXView?
    let row: Int

    init(owner: ConsoleMenuAXView, row: Int) {
        self.owner = owner
        self.row = row
        super.init()
    }

    /// AppKit asks on the main thread; the menu's state lives there.
    private func main<T>(_ body: @MainActor () -> T) -> T { MainActor.assumeIsolated(body) }

    private var rowValue: ConsoleMenuRow? {
        main {
            guard let s = owner?.state, s.rows.indices.contains(row) else { return nil }
            return s.rows[row]
        }
    }
    var entry: MenuEntry? { rowValue?.entry }

    static let markChar = NSAccessibility.Attribute(rawValue: "AXMenuItemMarkChar")
    static let cmdChar = NSAccessibility.Attribute(rawValue: "AXMenuItemCmdChar")

    override func accessibilityRole() -> NSAccessibility.Role? { .menuItem }
    override func accessibilityTitle() -> String? { rowValue?.text }
    override func accessibilityLabel() -> String? { rowValue?.text }
    override func isAccessibilityEnabled() -> Bool { main { owner?.state?.isSelectable(row) ?? false } }
    override func isAccessibilitySelected() -> Bool { main { owner?.state?.highlighted == row } }
    override func isAccessibilityFocused() -> Bool { main { owner?.state?.highlighted == row } }
    override func accessibilityParent() -> Any? { owner }
    override func accessibilityFrame() -> NSRect {
        main {
            guard let owner, let li = owner.levelIndex, let r = owner.session?.rowScreenRect(level: li, row: row) else { return .zero }
            return r
        }
    }
    /// A checked item says so (VoiceOver also reads AXMenuItemMarkChar, below).
    override func accessibilityValue() -> Any? { entry?.isChecked == true ? "checked" : nil }
    override func accessibilityHelp() -> String? {
        guard let e = entry else { return nil }
        if e.isSubmenu { return "Submenu" }
        return e.shortcut?.menuGlyphs
    }
    override func accessibilityChildren() -> [Any]? {
        // an open submenu is this item's child, as a native menu's
        main {
            guard let owner, let li = owner.levelIndex, owner.state?.openSubmenu == row,
                  let menus = owner.session?.accessibilityMenus, menus.count > li + 1 else { return nil }
            return [menus[li + 1]]
        }
    }
    override func accessibilityPerformPress() -> Bool {
        main {
            guard let owner, let li = owner.levelIndex else { return false }
            return owner.session?.accessibilityPress(level: li, row: row) ?? false
        }
    }
    override func accessibilityPerformPick() -> Bool { accessibilityPerformPress() }
    override func accessibilityPerformCancel() -> Bool { main { owner?.session?.cancel() }; return true }

    /// The mark character (✓) and command character, as AppKit's own menu items expose them.
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        switch attribute {
        case Self.markChar: return entry?.isChecked == true ? "\u{2713}" : nil
        case Self.cmdChar: return entry?.shortcut.map { String($0.key.character).uppercased() }
        default: return super.accessibilityAttributeValue(attribute)
        }
    }
}
