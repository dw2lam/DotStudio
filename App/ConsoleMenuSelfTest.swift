//  ConsoleMenuSelfTest.swift — DOTSTUDIO_MENU_SELFTEST: Retro's dropdown (ConsoleMenu.swift)
//  checked headless.

import SwiftUI
import AppKit

// MARK: - Self-test

/// DOTSTUDIO_MENU_SELFTEST=1 (with DOTSTUDIO_STORE_DIR): the dropdown's rows, keyboard,
/// type-select, mouse, submenus, dismissal and accessibility, driven headless — every panel
/// laid out offscreen and never ordered in; events are posted to the app's own queue. Exits.
enum ConsoleMenuSelfTest {
    nonisolated static func runIfRequested() {
        guard ProcessInfo.processInfo.environment["DOTSTUDIO_MENU_SELFTEST"] != nil else { return }
        MainActor.assumeIsolated { run() }
    }

    @MainActor private static func run() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("\(ok ? "ok  " : "FAIL") \(what)")
            if !ok { failures += 1 }
        }
        var log: [String] = []
        func entries() -> [MenuEntry] {
            [
                .button("Edit Playlist\u{2026}") { log.append("edit") },
                .section("Change Every") {
                    MenuEntry.button("Minute") { log.append("1") }
                    MenuEntry.button("5 min", checked: true) { log.append("5") }
                    MenuEntry.button("Hour", enabled: false) { log.append("60") }
                },
                .toggle("Shuffle", isOn: false) { log.append("shuffle=\($0)") },
                .divider,
                .submenu("New Scene") {
                    MenuEntry.button("Aurora") { log.append("aurora") }
                    MenuEntry.button("Bubbles") { log.append("bubbles") }
                },
                .note("Add styles to rotate between them"),
                .divider,
                .button("Delete\u{2026}", destructive: true, shortcut: KeyboardShortcut(.delete, modifiers: .command)) { log.append("delete") },
            ]
        }

        // Rows
        let s = ConsoleMenuState(entries: entries())
        let kinds = s.rows.map { r -> String in
            switch r { case .item(let e): return "i:\(e.title)"; case .header(let t): return "h:\(t)"; case .divider: return "-"; case .note: return "n" }
        }
        check(kinds == ["i:Edit Playlist\u{2026}", "-", "h:Change Every", "i:Minute", "i:5 min", "i:Hour", "-", "i:Shuffle", "-",
                        "i:New Scene", "n", "-", "i:Delete\u{2026}"], "rows: sections become legends between hairlines, no double dividers (\(kinds))")
        check(ConsoleMenuState.flatten([.divider, .section("Empty") { [MenuEntry]() }, .button("A") {}, .divider, .divider]).count == 1,
              "leading / trailing / doubled dividers and empty sections drop")
        check(s.checkedRow == 4, "the checked row is found (5 min)")
        s.move(1); check(s.highlighted == 0, "↓ from nothing: the first item")
        s.move(1); check(s.highlighted == 3, "↓ skips the divider and the legend")
        s.move(1); s.move(1); check(s.highlighted == 7, "↓ skips a disabled item (Hour)")
        s.move(1); s.move(1); check(s.highlighted == 12, "↓ skips the note")
        s.move(1); check(s.highlighted == 0, "↓ wraps to the top")
        s.move(-1); check(s.highlighted == 12, "↑ wraps to the bottom")
        s.highlighted = 0
        check(s.typeSelect("n") && s.highlighted == 9, "type-select: n → New Scene")
        check(s.typeSelect("sh") && s.highlighted == 7, "type-select: sh → Shuffle")
        check(!s.typeSelect("zz"), "type-select: no match leaves it")
        check(KeyboardShortcut("n", modifiers: [.shift, .command]).menuGlyphs == "\u{21E7}\u{2318}N", "key equivalent glyphs")

        // Sessions, headless
        let anchor = CGRect(x: -30000, y: -30000, width: 220, height: 28)
        func session(keyboard: Bool = false) -> ConsoleMenuSession {
            let x = ConsoleMenuSession(entries: entries(), title: "Playlist", anchorRect: anchor, edge: .leading,
                                       typeSize: .large, appearance: NSAppearance(named: .darkAqua), screen: nil,
                                       keyboard: keyboard)
            x.headless = true
            return x
        }
        func key(_ code: UInt16, _ chars: String = "", mods: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        func mouse(_ type: NSEvent.EventType, _ x: ConsoleMenuSession, level: Int, row: Int) -> NSEvent? {
            guard let r = x.rowScreenRect(level: level, row: row) else { return nil }
            return NSEvent.mouseEvent(with: type, location: CGPoint(x: r.midX, y: r.midY), modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        func drive(_ x: ConsoleMenuSession, _ events: [NSEvent]) {
            for e in events { x.handle(e); if x.done { break } }
            x.finish()
        }

        var x = session()
        x.prepare()
        let body = x.levels.first.map { x.screenRect($0.state.bodyFrame, in: $0) } ?? .zero
        check(body.width >= anchor.width - 0.5 && abs(body.minX - anchor.minX) < 1, "the panel is at least as wide as its control, under its leading edge (\(body))")
        check(abs(body.maxY - (anchor.minY - ConsoleMenuMetrics.gap)) < 1.5, "the panel hangs just under the control")
        check(x.rowScreenRect(level: 0, row: 0).map { body.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false, "row frames land inside the panel")
        let ax = x.accessibilityMenus.first
        check(ax?.accessibilityRole() == .menu && ax?.accessibilityLabel() == "Playlist", "VoiceOver: the panel is an AXMenu named for its control")
        let axItems = ax?.items ?? []
        check(axItems.count == 9 && axItems.allSatisfy { $0.accessibilityRole() == .menuItem }, "VoiceOver: items, legends and the note are AXMenuItems (\(axItems.count))")
        check(axItems.first { $0.row == 4 }?.accessibilityAttributeValue(ConsoleMenuItemAX.markChar) as? String == "\u{2713}", "VoiceOver: the checked item carries ✓")
        check(axItems.first { $0.row == 5 }?.isAccessibilityEnabled() == false, "VoiceOver: a disabled item reads disabled")
        drive(x, [key(125), key(125), key(125), key(36)])
        check(log == ["5"], "keyboard: ↓↓↓ ↩ chooses 5 min (\(log))")

        log = []; x = session(keyboard: true); x.prepare()
        check(x.levels.first?.state.highlighted == 4, "opened from the keyboard: starts on the checked item")
        drive(x, [key(53)])
        check(log.isEmpty && x.levels.isEmpty, "esc closes without choosing")

        log = []; x = session(); x.prepare()
        drive(x, [key(1, "s"), key(36)])
        check(log == ["shuffle=true"], "type-select then ↩ toggles Shuffle (\(log))")
        log = []; x = session(); x.prepare()
        drive(x, [key(125), key(49, " ")])
        check(log == ["edit"], "space chooses the highlighted item (\(log))")

        log = []; x = session(); x.prepare()
        drive(x, [key(45, "n"), key(124), key(125), key(36)])
        check(log == ["bubbles"], "→ opens the submenu, ↓ ↩ chooses in it (\(log))")

        x = session(); x.prepare()
        var evs: [NSEvent] = [key(45, "n"), key(124)]
        for e in evs { x.handle(e) }
        check(x.levels.count == 2 && x.accessibilityMenus.count == 2, "a submenu is a second panel (and a second AXMenu)")
        check((x.accessibilityMenus[0].items.first { $0.row == 9 }?.accessibilityChildren()?.first as? ConsoleMenuAXView) === x.accessibilityMenus[1],
              "VoiceOver: the open submenu is its item's child")
        x.handle(key(123))
        check(x.levels.count == 1, "← closes the submenu")
        x.handle(key(53)); x.finish()

        log = []; x = session(); x.prepare()
        evs = [mouse(.mouseMoved, x, level: 0, row: 3), mouse(.leftMouseDown, x, level: 0, row: 3), mouse(.leftMouseUp, x, level: 0, row: 3)].compactMap { $0 }
        check(evs.count == 3, "mouse events built")
        x.handle(evs[0])
        check(x.levels.first?.state.highlighted == 3, "the pointer highlights the row under it")
        drive(x, Array(evs.dropFirst()))
        check(log == ["1"], "a click chooses Minute (\(log))")

        log = []; x = session(); x.prepare()
        if let d = mouse(.leftMouseDown, x, level: 0, row: 5), let u = mouse(.leftMouseUp, x, level: 0, row: 5) {
            x.handle(d); x.handle(u)
        }
        check(log.isEmpty && !x.done, "a click on a disabled item does nothing (the menu stays)")
        if let d = mouse(.leftMouseDown, x, level: 0, row: 9) { x.handle(d) }
        check(x.levels.count == 2, "a click on a submenu row opens it")
        if let d = mouse(.leftMouseDown, x, level: 1, row: 0), let u = mouse(.leftMouseUp, x, level: 1, row: 0) {
            drive(x, [d, u])
        }
        check(log == ["aurora"], "a click in the submenu chooses (\(log))")

        log = []; x = session(); x.prepare()
        let outside = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: anchor.minX - 500, y: anchor.minY + 400), modifierFlags: [],
                                         timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        drive(x, [outside])
        check(log.isEmpty && x.levels.isEmpty, "a click outside dismisses without choosing")

        log = []; x = session(); x.prepare()
        x.levels.first?.state.highlighted = 12
        check(x.accessibilityPress(level: 0, row: 12), "VoiceOver can press an item")
        x.finish()
        check(log == ["delete"], "…and it runs (\(log))")

        log = []; x = session(); x.prepare()
        drive(x, [key(51, "\u{7F}", mods: .command)])
        check(log.isEmpty && x.levels.isEmpty, "a ⌘-shortcut closes the menu")
        let next = NSApp.nextEvent(matching: .keyDown, until: Date(), inMode: .default, dequeue: true)
        check(next?.keyCode == 51 && next?.modifierFlags.contains(.command) == true, "…and is re-posted for the app")

        // Real loop: events posted to the queue, the loop drains them and ends.
        log = []; x = session(); x.prepare()
        for e in [key(125), key(36)] { NSApp.postEvent(e, atStart: false) }
        x.runLoop(); x.finish()
        check(log == ["edit"], "the tracking loop takes posted events (\(log))")

        print(failures == 0 ? "menu self-test: PASS" : "menu self-test: \(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
