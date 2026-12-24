//  RemoteSelfTest.swift — DEV-ONLY (Debug builds): the remote against a real model, headless.
//
//    DOTSTUDIO_REMOTE_SELFTEST=1   (ALWAYS with DOTSTUDIO_STORE_DIR=<fresh temp dir>)
//        Every op is sent over the socket and has to change exactly what choosing the menu bar
//        menu's own item changes: the menu is built as AppKit builds it (NSHostingMenu, macOS 15) and
//        its item performed, the library and the wallpaper's settings are put back, the op is sent,
//        and the two results are compared. Then the state against the menu's own lines, the stills,
//        the menu bar item's comings and goings, and the clock's changes. No window, no wallpaper on
//        the desktop, no sound, no network; the real library, the login item and the installed
//        screensaver are never touched. Only this process may connect. tools/remote-selftest/app.sh.
//    DOTSTUDIO_REMOTE_SELFTEST=serve
//        The same model and host, answering whoever connects to the throwaway store's socket for two
//        minutes: NotchTune's own end is tried against it (its DotStudioTests).
//    DOTSTUDIO_REMOTE_SELFTEST=launch
//        The start of a launch after NotchTune had the controls: the menu bar item goes away inside
//        App.init, before there is an NSApplication, with debug logging on.

import AppKit
import SwiftUI

enum RemoteSelfTest {
    #if DEBUG
    static let isRequested = ProcessInfo.processInfo.environment["DOTSTUDIO_REMOTE_SELFTEST"] != nil
    #else
    static let isRequested = false
    #endif

    static func runIfRequested() {
        guard isRequested else { return }
        #if DEBUG
        let store = ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] ?? ""
        let folder = URL(fileURLWithPath: store).standardizedFileURL.resolvingSymlinksInPath().path
        guard !store.isEmpty, folder != SharedStore.sharedDir.standardizedFileURL.resolvingSymlinksInPath().path else {
            FileHandle.standardError.write(Data("remote self-test: set DOTSTUDIO_STORE_DIR to a throwaway folder\n".utf8))
            exit(2)
        }
        setenv("DOTSTUDIO_MUSIC_NO_AE", "1", 1)
        setenv("DOTSTUDIO_MUSIC_NO_NETWORK", "1", 1)
        setenv("DOTSTUDIO_MUSIC_NOTIFY_PREFIX", "com.davidlam.DotStudio.remotetest.\(getpid()).", 1)
        AppPrefs.shared.ephemeral()
        // (Before anything here makes the NSApplication: a launch has none yet either.)
        if ProcessInfo.processInfo.environment["DOTSTUDIO_REMOTE_SELFTEST"] == "launch" { launch(store: folder) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        DemoHooks.setupOverride = .ready
        guard #available(macOS 15, *) else { print("remote self-test: needs macOS 15"); exit(3) }
        let serves = ProcessInfo.processInfo.environment["DOTSTUDIO_REMOTE_SELFTEST"] == "serve"
        MainActor.assumeIsolated { serves ? RemoteSelfTestRun().serve() : RemoteSelfTestRun().run() }
        #endif
    }

    #if DEBUG
    private static func launch(store: String) -> Never {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "  ok   " : "  FAIL ") + what)
            if !ok { failures += 1 }
        }
        print("a launch after NotchTune had the controls")
        FileManager.default.createFile(atPath: store + "/debug.enabled", contents: nil)
        AppPrefs.shared.set(true, MenuHold.heldLastKey)
        let model = AppModel()
        WallpaperController.shared.attach(model: model)
        check(model.store.debugEnabled && NSApp == nil, "debug logging is on, and there is no NSApplication yet")
        AppPresence.shared.attach(model: model)                 // away already, where NotchTune is installed
        MenuHold.shared.connected(true, holds: true)            // and anywhere else from here
        check(!AppPresence.shared.showsMenuBarItem, "the menu bar item is away")
        let log = (try? String(contentsOf: model.store.writableDir.appendingPathComponent("debug.log"), encoding: .utf8)) ?? ""
        check(log.contains("menu-bar item hidden"), "and the log says so")
        check(NSApp == nil, "still no NSApplication")
        exit(failures == 0 ? 0 : 1)
    }
    #endif
}

#if DEBUG
@available(macOS 15, *)
@MainActor
private final class RemoteSelfTestRun {
    private struct Snapshot: Equatable {
        var library: Library
        var wallpaper: WallpaperSettings
        var paused: Bool
    }

    private let model = AppModel()
    private let updates = UpdateController()
    private let wallpaper = WallpaperController.shared
    private let host = RemoteHost.shared
    private var fd: Int32 = -1
    private var buffer = Data()
    private var events: [[String: Any]] = []
    private var notes: [String] = []
    private var passes = 0
    private var failures = 0

    private func check(_ ok: Bool, _ what: String) {
        print((ok ? "  ok   " : "  FAIL ") + what)
        if ok { passes += 1 } else { failures += 1 }
    }

    private func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func eventually(_ seconds: Double = 3, _ test: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if test() { return true }
            spin(0.02)
        }
        return test()
    }

    // MARK: NotchTune's end (a non-blocking socket, read between turns of the run loop)

    private func connect(holdsMenu: Bool) -> Bool {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        UnixSocket.ignoreSignals(fd)
        guard UnixSocket.connect(fd, to: RemoteWire.socketURL(model.store.baseDir).path) == 0 else { return false }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        buffer = Data()
        events = []
        send(["op": "hello", "protocol": 1, "client": "Self-test", "version": "0", "holdsMenu": holdsMenu])
        return eventually { state != nil }
    }

    private func hangUp() { close(fd); fd = -1 }

    private func send(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(10)
        data.withUnsafeBytes { _ = write(fd, $0.baseAddress!, $0.count) }
    }

    /// What has come in since, taken in.
    private func receive() {
        var bytes = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let n = read(fd, &bytes, bytes.count)
            guard n > 0 else { break }
            buffer.append(contentsOf: bytes[0..<n])
        }
        while let i = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<i])
            buffer = Data(buffer[(i + 1)...])
            if let e = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] { events.append(e) }
        }
    }

    private func got(_ event: String) -> [[String: Any]] {
        receive()
        return events.filter { $0["event"] as? String == event }
    }

    private var state: RemoteState? {
        guard let last = got("state").last, let data = try? JSONSerialization.data(withJSONObject: last) else { return nil }
        return try? JSONDecoder().decode(RemoteState.self, from: data)
    }

    // MARK: The menu, as MenuBarExtra builds it

    private func menu() -> NSMenu {
        let m = NSHostingMenu(rootView: Group {
            DisplaysMenuItems(); ScreensaverMenu(); Divider(); WallpaperMenu(); Divider(); LyricsMenu()
        }.environmentObject(model))
        m.update()
        return m
    }

    /// Chooses an item by its path of titles, as a click would. False: it isn't there, or is greyed out.
    private func choose(_ path: [String]) -> Bool {
        var m = menu()
        for title in path.dropLast() {
            guard let sub = m.items.first(where: { $0.title == title })?.submenu else { return false }
            sub.update()
            m = sub
        }
        guard let i = m.items.firstIndex(where: { $0.title == path.last }), m.items[i].isEnabled else { return false }
        m.performActionForItem(at: i)
        return true
    }

    /// What's in a submenu, for a failure's sake ("-": greyed out).
    private func outline(_ path: [String].SubSequence) -> String {
        var m = menu()
        for title in path {
            guard let sub = m.items.first(where: { $0.title == title })?.submenu else { return "no \(title)" }
            sub.update()
            m = sub
        }
        return m.items.map { ($0.isEnabled ? "" : "-") + $0.title }.joined(separator: ", ")
    }

    private func titles() -> [String] { menu().items.map(\.title) }

    // MARK: One op against one item

    private var now: Snapshot { Snapshot(library: model.library, wallpaper: wallpaper.settings, paused: wallpaper.userPaused) }

    private func changes(_ a: Snapshot, _ b: Snapshot) -> [String] {
        var out = zip(Mirror(reflecting: a.library).children, Mirror(reflecting: b.library).children).compactMap { x, y in
            "\(x.value)" == "\(y.value)" ? nil : "library.\(x.label ?? "?")"
        }
        if a.wallpaper != b.wallpaper { out.append("wallpaper") }
        if a.paused != b.paused { out.append("paused") }
        return out
    }

    /// The app follows a change a turn or two later (DisplaySetupCenter.sync writes down what it saw).
    private func settle() {
        var last = now
        for _ in 0..<20 {
            spin(0.05)
            let next = now
            if next == last { return }
            last = next
        }
    }

    private func putBack(_ s: Snapshot) {
        if wallpaper.settings.enabled, !s.wallpaper.enabled { wallpaper.stop() }
        wallpaper.update { $0 = s.wallpaper }
        if wallpaper.userPaused != s.paused { wallpaper.togglePause() }
        model.library = s.library
        model.save()
        spin(0.05)
    }

    private func same(_ op: [String: Any], as path: [String]) {
        let name = "\(op["op"] ?? "?") \(op.filter { $0.key != "op" && $0.key != "style" }.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))"
        settle()
        let before = now
        guard choose(path) else {
            check(false, "\(name): the menu has \(path.joined(separator: " ▸ "))")
            print("       it has: \(outline(path.dropLast()))")
            return
        }
        spin(0.05)
        let chosen = now
        putBack(before)
        guard now == before else { check(false, "\(name): put back"); return }
        send(op)
        let matches = eventually { now == chosen }
        check(matches && chosen != before, "\(name) = \(path.joined(separator: " ▸ "))")
    }

    /// Greyed out in the menu: the op changes nothing.
    private func ignored(_ op: [String: Any], _ why: String) {
        settle()
        let before = now
        send(op)
        spin(0.25)
        let after = now
        check(after == before, "\(op["op"] ?? "?"): \(why)")
        if after != before { print("       changed: \(changes(before, after).joined(separator: ", "))") }
    }

    // MARK: Run

    private func attach() {
        model.library.locationLat = 43.65
        model.library.locationLon = -79.38
        model.save()
        wallpaper.attach(model: model)
        DisplaySetupCenter.shared.attach(model: model)
        DisplaySetupCenter.shared.setDemo(chosen: [:])
        AppPresence.shared.attach(model: model)
        host.attach(model: model)
        host.actions = RemoteHost.Actions(open: { [weak self] in self?.notes.append("open \($0)") },
                                          update: { [weak self] _ in self?.notes.append("update") },
                                          quit: { [weak self] in self?.notes.append("quit") },
                                          setUpDisplay: { [weak self] in self?.notes.append("setUp \($0.key)") })
    }

    func serve() {
        attach()
        host.start(allows: { _ in true })
        print("serving \(RemoteWire.socketURL(model.store.baseDir).path)")
        fflush(stdout)
        spin(120)
        host.stop()
        exit(0)
    }

    func run() {
        attach()
        host.start(allows: { RemoteCaller.pid($0) == getpid() })
        spin(0.3)

        print("connecting")
        check(host.isIdle && !host.isConnected, "nobody connected: nothing is watched")
        check(AppPresence.shared.showsMenuBarItem, "the menu bar item is there")
        guard connect(holdsMenu: true) else { check(false, "it answers"); return finish() }
        check(!host.isIdle, "connected: the app is watched")
        stateMatchesTheMenu()
        ops()
        lyrics()
        displays()
        others()
        stills()
        clock()
        presence()
        finish()
    }

    private func finish() {
        host.stop()
        print(failures == 0 ? "remote in the app: PASS (\(passes) checks)" : "remote in the app: FAIL (\(failures) of \(passes + failures))")
        exit(failures == 0 ? 0 : 1)
    }

    private func name(_ id: UUID?) -> String { menuName(model.styleName(id)) }

    private func stateMatchesTheMenu() {
        print("the state")
        let t = titles()
        let s = state!
        check(s.styles.map(\.id) == model.library.presets.map(\.id) && Set(s.styles.map(\.stamp)).count == s.styles.count, "every style, each with a stamp of its own")
        check(t.contains("Screensaver: \(name(s.screensaver.now))"), "the screensaver plays what the menu says")
        check(t.contains("Wallpaper: Off") && !s.wallpaper.isOn, "the wallpaper is off, as the menu says")
        check(t.contains("Set \u{201C}\(menuName(model.styleName(s.wallpaper.style), limit: 24))\u{201D} as Wallpaper"), "…and starts with the style the menu offers")
        check(s.lyrics.styles.count == LyricsStyle.allCases.count && s.lyrics.style == "drift", "every lyrics style")
        let start = Date()
        for _ in 0..<20 { _ = RemoteState(model: model, updates: updates, stamp: { _ in "" }) }
        print(String(format: "  --   reading the state: %.2f ms on the main thread", Date().timeIntervalSince(start) * 50))
        events = []
        spin(0.5)
        check(got("state").isEmpty, "nothing changes: nothing is sent")
        model.objectWillChange.send()
        spin(0.3)
        check(got("state").isEmpty, "something else in the app changes: still nothing is sent")
    }

    private func ops() {
        print("the menu's items")
        let scenes = model.library.presets.filter(\.isScene), looks = model.library.presets.filter { !$0.isScene }
        let a = scenes[3], b = looks[2], c = scenes[5]
        // The menu names styles, so each name here has to be the only one of its kind.
        let set = "Set as Wallpaper", follow = "Same as Screensaver"
        same(["op": "playScreensaver", "style": a.id.uuidString], as: ["Play as Screensaver", menuName(a.name)])
        same(["op": "setWallpaper", "style": b.id.uuidString], as: [set, menuName(b.name)])
        check(eventually { state?.wallpaper.isOn == true && state?.wallpaper.style == b.id }, "the state follows")
        check(titles().contains("Wallpaper: \(menuName(b.name))"), "and so does the menu")
        same(["op": "pauseWallpaper", "on": true], as: ["Pause Wallpaper"])
        ignored(["op": "pauseWallpaper", "on": true], "paused already")
        check(eventually { state?.wallpaper.isPaused == true }, "it says it's paused")
        same(["op": "pauseWallpaper", "on": false], as: ["Resume Wallpaper"])
        same(["op": "followScreensaver", "on": true], as: [follow])
        check(eventually { state?.wallpaper.follows == true && state?.wallpaper.style == state?.screensaver.now }, "in step with the screensaver")
        ignored(["op": "followScreensaver", "on": true], "in step already")
        same(["op": "setWallpaper", "style": c.id.uuidString], as: [set, menuName(c.name)])
        same(["op": "followScreensaver", "on": true], as: [follow])
        same(["op": "followScreensaver", "on": false], as: [follow])
        same(["op": "stopWallpaper"], as: ["Stop Wallpaper"])
        ignored(["op": "pauseWallpaper", "on": true], "off, so there's nothing to pause")
        ignored(["op": "stopWallpaper"], "off already")
        same(["op": "followScreensaver", "on": true], as: [follow])
        same(["op": "stopWallpaper"], as: ["Stop Wallpaper"])
        ignored(["op": "playScreensaver", "style": UUID().uuidString], "a style that isn't there changes nothing")
        let told = eventually { got("failed").last?["op"] as? String == "playScreensaver" }
        check(told && (got("failed").last?["message"] as? String)?.isEmpty == false, "…and its sender is told")
        if !told { print("       it was sent: \(events.map { $0["event"] as? String ?? "?" })") }
    }

    private func lyrics() {
        print("the Lyrics menu")
        func op(_ key: String, _ value: Any) -> [String: Any] { ["op": "lyrics", key: value] }
        model.updateLyrics { $0 = LyricsSpec() }     // (a second launch on the same store: as new)
        ignored(op("overWindows", true), "Float Above Windows is greyed out while they're off the desktop")
        ignored(op("keepsAwake", false), "Keep Screen Awake is greyed out with no lyrics window")
        same(op("style", "sky"), as: ["Lyrics", "All Styles", "Sky"])
        ignored(op("style", "polka"), "a style it doesn't have changes nothing")
        same(op("onScreensaver", true), as: ["Lyrics", "On the Screensaver"])
        same(op("onScreensaver", false), as: ["Lyrics", "On the Screensaver"])
        same(op("onDesktop", true), as: ["Lyrics", "On the Desktop"])
        same(op("overWindows", true), as: ["Lyrics", "Float Above Windows"])
        same(op("overWindows", false), as: ["Lyrics", "Float Above Windows"])
        same(op("keepsAwake", false), as: ["Lyrics", "Keep Screen Awake"])
        if LyricsWindows.lockScreenSupported {
            same(op("onLockScreen", true), as: ["Lyrics", "On the Lock Screen"])
        } else {
            ignored(op("onLockScreen", true), "On the Lock Screen is greyed out here")
        }
        same(op("size", 1.1), as: ["Lyrics", "Text Size", "Larger"])
        same(op("size", 1.0), as: ["Lyrics", "Text Size", "Reset"])
        same(op("size", 0.9), as: ["Lyrics", "Text Size", "Smaller"])
        send(op("size", 40))
        check(eventually { state?.lyrics.size == state?.lyrics.maxSize && state?.lyrics.maxSize == 1.6 }, "a size past the end stops there")
        send(["op": "lyrics", "size": 1, "onDesktop": false, "onLockScreen": false, "style": "drift"])
        check(eventually { state?.lyrics.onDesktop == false && state?.lyrics.size == 1 && state?.lyrics.style == "drift" }, "several at once")
    }

    private func displays() {
        print("displays")
        DisplayRoster.shared.setDemo(true)
        let lg = DisplayRoster.demoDisplay
        let own = model.library.presets.first { $0.id != model.nowPlayingID }!
        spin(0.3)
        send(["op": "lyrics", "onDesktop": true])
        let there = eventually {
            state?.lyrics.onDesktop == true && state?.lyrics.displays?.contains { $0.key == lg.key && $0.isOn } == true
        }
        check(there, "Lyrics ▸ Displays is there with two")
        same(["op": "lyricsDisplay", "display": lg.key, "on": false], as: ["Lyrics", "Displays", menuName(lg.name)])
        same(["op": "lyricsDisplay", "display": lg.key, "on": true], as: ["Lyrics", "Displays", menuName(lg.name)])
        send(["op": "lyrics", "onDesktop": false])
        _ = eventually { state?.lyrics.onDesktop == false }
        ignored(["op": "lyricsDisplay", "display": lg.key, "on": false], "greyed out with no lyrics window")
        check(state?.screensaver.displays == nil, "every display plays the same: no line per display")
        model.setScreensaverStyle(own.id, on: lg)
        check(eventually { state?.screensaver.displays?.contains(.init(name: lg.name, style: own.id)) == true }, "a display with a style of its own: a line each")
        let t = titles()
        check(state!.screensaver.displays!.allSatisfy { t.contains("\(menuName($0.name, limit: 24)): \(menuName(model.styleName($0.style), limit: 26))") }, "the same lines as the menu's")
        model.clearScreensaverPins()

        // A new display: its card, and each answer.
        for (button, title) in [("notNow", "Not Now"), ("sameAsOthers", "Use Same as Others")] {
            model.library.updateDisplayPrefs { $0.newDisplay = .ask; $0.pending[lg.key] = lg.name }
            DisplaySetupCenter.shared.setDemo(chosen: [lg.key: false])
            check(eventually { state?.notices.first?.id == "newDisplay:" + lg.key }, "a new display's notice")
            check(titles().contains("\(menuName(lg.name, limit: 28)) connected") && state?.notices.first?.text == "\(lg.name) connected", "in the menu's words")
            ignored(["op": "answer", "notice": "newDisplay:other", "button": button], "an answer about another display does nothing")
            same(["op": "answer", "notice": "newDisplay:" + lg.key, "button": button], as: [title])
            // (A second launch on the same store may say "Switched to …" meanwhile: that one stays.)
            check(eventually { state?.notices.contains { $0.id.hasPrefix("newDisplay:") } == false }, "answered: it's gone")
        }
        model.library.updateDisplayPrefs { $0.pending[lg.key] = lg.name; $0.notNow = [] }
        DisplaySetupCenter.shared.setDemo(chosen: [lg.key: false])
        _ = eventually { state?.notices.isEmpty == false }
        send(["op": "answer", "notice": "newDisplay:" + lg.key, "button": "setUp"])
        check(eventually { notes.last == "setUp " + lg.key }, "Set Up… opens the guide for that display")
        model.library.updateDisplayPrefs { $0.pending = [:] }
        DisplaySetupCenter.shared.setDemo(chosen: [:])
        DisplaySetupCenter.shared.setDemo(switchNote: "Switched to Home desk")
        check(eventually { state?.notices == [.init(id: "switched:Switched to Home desk", text: "Switched to Home desk")] }, "a setup that came back is a notice with no buttons")
        DisplaySetupCenter.shared.setDemo(switchNote: nil)
        DisplayRoster.shared.setDemo(false)
        spin(0.3)
    }

    private func others() {
        print("windows and quitting")
        notes = []
        send(["op": "open"])
        for page in ["main", "settings", "setup", "lyrics"] { send(["op": "open", "page": page]) }
        send(["op": "quit"])
        check(eventually { notes == ["open main", "open main", "open settings", "open setup", "open lyrics", "quit"] }, "open (each page) and quit reach the app")
        events = []
        send(["op": "update"])
        check(eventually { got("failed").last?["op"] as? String == "update" } && notes.last == "quit", "a local build can't update, and says so")
        DemoHooks.setupOverride = .notChosen
        send(["op": "refresh"])
        check(eventually { state?.setup == "notChosen" }, "refresh: the setup is looked at again")
        check(titles().contains("Screensaver: Not selected"), "as the menu does when it opens")
        DemoHooks.setupOverride = .ready
        send(["op": "refresh"])
        _ = eventually { state?.setup == "ready" }
    }

    private func stills() {
        print("stills")
        let presets = model.library.presets
        let picked = [presets.first(where: \.isScene)!, presets.first { !$0.isScene }!, presets.first { $0.leadKind == .nightSky } ?? presets[1]]
        let missing = UUID().uuidString
        let stamps = Dictionary(uniqueKeysWithValues: state!.styles.map { ($0.id.uuidString, $0.stamp) })
        events = []
        send(["op": "stills", "styles": picked.map(\.id.uuidString) + [missing, picked[0].id.uuidString]])
        var last = Date(), longest = 0.0
        let done = eventually(150) {        // (the first time after a build, the shaders compile)
            longest = max(longest, Date().timeIntervalSince(last))
            last = Date()
            return got("still").count >= 4
        }
        let all = got("still")
        check(done && all.prefix(3).map { $0["style"] as? String } == picked.map(\.id.uuidString), "one each, in the order they were asked for")
        check(all.contains { $0["style"] as? String == missing && $0["jpeg"] == nil }, "a style that isn't there has no picture")
        for s in all.prefix(3) {
            let data = (s["jpeg"] as? String).flatMap { Data(base64Encoded: $0) }
            let image = data.flatMap { NSBitmapImageRep(data: $0) }
            let id = s["style"] as? String ?? ""
            check(image?.pixelsWide == 448 && image?.pixelsHigh == 280 && s["stamp"] as? String == stamps[id],
                  "448 × 280, \((data?.count ?? 0) / 1024) KB, with the state's stamp: \(model.styleName(UUID(uuidString: id)))")
            if let dir = ProcessInfo.processInfo.environment["DOTSTUDIO_REMOTE_STILLS"], let data {
                try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(id).jpg"))
            }
        }
        check(longest < 0.4, String(format: "the main thread stays free meanwhile (%.0f ms at the longest)", longest * 1000))
        check(model.hasThumbnailer && eventually(8) { !model.hasThumbnailer }, "their memory is given back a few seconds later")

        let one = picked[0]
        let stamp = stamps[one.id.uuidString]
        model.library.presets[presets.firstIndex { $0.id == one.id }!].name = "Another name"
        spin(0.3)
        check(state?.styles.first { $0.id == one.id }.map { $0.name == "Another name" && $0.stamp == stamp } == true, "a new name keeps the stamp")
        model.library.presets[presets.firstIndex { $0.id == one.id }!].effects[0].params["__test"] = 1
        check(eventually { state?.styles.first { $0.id == one.id }.map { $0.stamp != stamp } == true }, "an edit changes it")
        model.library.presets = presets
        spin(0.3)
        // Compared by app.sh with the next launch's.
        print("stamps " + state!.styles.map(\.stamp).joined())
    }

    private func clock() {
        print("the clock")
        var lib = model.library
        let day = lib.presets[0].id, night = lib.presets[4].id
        lib.rules = nil
        lib.applyLineup(ScreensaverLineup(playlist: [day], night: night))
        let from = Date(timeIntervalSince1970: 1_800_000_000)
        guard let sun = RemoteClock.nextChange(in: lib, now: from, live: nil) else { check(false, "night falls"); return }
        let before = Playback.isNight(lib, at: sun - 3), after = Playback.isNight(lib, at: sun + 1)
        check(before != after && Playback.isNight(lib, at: from) == before, "the next change is at sunset or sunrise, to the second")
        lib.applyLineup(ScreensaverLineup(playlist: [day], night: nil))
        check(RemoteClock.nextChange(in: lib, now: from, live: nil) == nil, "one style and no night: it never changes by itself")
        lib.applyLineup(ScreensaverLineup(playlist: [day, night], night: nil))
        lib.rotation?.intervalMinutes = 10
        let next = RemoteClock.nextChange(in: lib, now: from, live: nil)
        check(next.map { $0.timeIntervalSince(from) > 0 && $0.timeIntervalSince(from) <= 600 } == true, "a rotation: at its next slot")

        // For real: the shortest rotation there is, and nothing else touching the app.
        let kept = model.library
        model.applyLineup(ScreensaverLineup(playlist: Array(model.library.presets.prefix(5).map(\.id)), night: nil))
        model.library.rotation?.intervalMinutes = 0.25
        spin(0.4)
        let was = state?.screensaver.now
        events = []
        check(eventually(17) { state != nil && state?.screensaver.now != was }, "the rotation moves on: the state says so, unasked")
        model.library = kept
        spin(0.3)
    }

    private func presence() {
        print("the menu bar item")
        let presence = AppPresence.shared, hold = MenuHold.shared
        check(!presence.showsMenuBarItem && hold.isHeld && hold.isConnected, "away while the menu is held")
        hold.hides = false
        check(presence.showsMenuBarItem, "the setting off: it's back at once")
        hold.hides = true
        check(!presence.showsMenuBarItem, "on again: away")
        send(["op": "holdMenu", "on": false])
        check(eventually { presence.showsMenuBarItem && hold.isConnected }, "given back: it's there, still connected")
        check(!AppPrefs.shared.bool(MenuHold.heldLastKey, default: true), "the next launch won't wait for it")
        send(["op": "holdMenu", "on": true])
        check(eventually { !presence.showsMenuBarItem } && AppPrefs.shared.bool(MenuHold.heldLastKey, default: false), "held again: away, and remembered")
        presence.menuBarMode = false
        check(!presence.showsMenuBarItem, "menu-bar mode off changes nothing meanwhile")
        presence.menuBarMode = true
        hangUp()
        check(eventually { presence.showsMenuBarItem && !hold.isConnected }, "it hangs up: the item is back")
        check(eventually { host.isIdle }, "and nothing is watched any more")
        check(AppPrefs.shared.bool(MenuHold.heldLastKey, default: false), "remembered for now")
        spin(2.3)
        check(!AppPrefs.shared.bool(MenuHold.heldLastKey, default: true), "its app still runs, so it was turned off there: forgotten")
        check(connect(holdsMenu: false) && presence.showsMenuBarItem, "one that doesn't hold the menu leaves the item alone")
        hangUp()
    }
}
#endif
