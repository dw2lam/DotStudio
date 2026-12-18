//  tools/lyrics-windows-selftest/main.swift — see run.sh.

import AppKit
import Combine
import IOKit.pwr_mgt

setvbuf(stdout, nil, _IOLBF, 0)
guard ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] != nil else { print("use run.sh"); exit(2) }

/// MusicFeedHub's counter (App/PerfProbe.swift in the app).
enum Perf { static func count(_ key: @autoclosure () -> String) {} }

var passed = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "  ok   " : "  FAIL ") + what)
    if ok { passed += 1 } else { failures += 1 }
}

NSApplication.shared.setActivationPolicy(.prohibited)

typealias Policy = LyricsWindowsPolicy

// MARK: Policy

print("policy")
func input(_ change: (inout Policy.Input) -> Void = { _ in }) -> Policy.Input {
    var i = Policy.Input()
    i.settings.whileUnlocked = true; i.settings.onLockScreen = true
    i.playing = true; i.words = .ready; i.displays = ["A", "B"]
    change(&i)
    return i
}
func plan(_ change: (inout Policy.Input) -> Void = { _ in }) -> Policy.Plan { Policy.plan(input(change)) }
do {
    let p = plan()
    check(p.mode == .floating && p.displays == ["A", "B"] && p.moving && p.awake && p.follows, "unlocked, playing: floating on every display, moving, awake")
    check(plan { $0.locked = true }.mode == .lockScreen, "locked, playing: over the lock screen")
    check(plan { $0.settings = LyricsSpec() } == Policy.Plan(), "both settings off: nothing, the music not followed")
    check(!LyricsSpec().usesWindows, "both are off by default")
    check(plan { $0.settings.whileUnlocked = nil } == Policy.Plan(), "lock screen only, unlocked: nothing, not followed")
    check(plan { $0.settings.onLockScreen = nil; $0.locked = true } == Policy.Plan(), "while unlocked only, locked: nothing, not followed")
    check(plan { $0.locked = true; $0.lockScreenSupported = false } == Policy.Plan(), "no lock-screen route on this macOS: nothing when locked")
    check(plan { $0.lockScreenSupported = false }.mode == .floating, "…and floating still works")
    for locked in [false, true] {
        let w = locked ? "locked" : "unlocked"
        check(plan { $0.locked = locked; $0.screensaver = true; $0.showing = locked ? .lockScreen : .floating } == Policy.Plan(), "\(w), screensaver up: stands down at once")
        check(plan { $0.locked = locked; $0.away = true; $0.showing = locked ? .lockScreen : .floating } == Policy.Plan(), "\(w), asleep or switched out: nothing, at once")
        let m: Policy.Mode = locked ? .lockScreen : .floating
        let held = plan { $0.locked = locked; $0.playing = false; $0.pausedFor = 1; $0.showing = m }
        check(held.mode == m && !held.moving && !held.awake, "\(w), just paused: holds, still, not awake")
        let gone = plan { $0.locked = locked; $0.playing = false; $0.pausedFor = Policy.pausedHold + 0.1; $0.showing = m }
        check(gone.mode == nil && gone.fades && gone.follows, "\(w), paused a while: fades, still following")
    }
    check(plan { $0.playing = false; $0.pausedFor = 1 }.mode == nil, "paused with nothing up: opens nothing")
    check(plan { $0.playing = false; $0.pausedFor = nil; $0.showing = .floating }.mode == nil, "no song: nothing")
    check(plan { $0.words = .none; $0.showing = .floating }.mode == nil, "a song without lyrics: no window")
    check(plan { $0.words = .searching }.mode == nil, "lyrics being looked up: opens nothing yet")
    let s = plan { $0.words = .searching; $0.showing = .floating }
    check(s.mode == .floating && !s.moving && !s.awake, "…but between songs the window stays, not awake")
    let u = plan { $0.showing = .lockScreen }
    check(u.mode == .floating && !u.fades, "unlocked: the lock-screen windows go at once, not faded")
    check(plan { $0.showing = .lockScreen; $0.settings.whileUnlocked = nil } == Policy.Plan(), "unlocked with floating off: nothing left")
    check(plan { $0.settings.hiddenDisplays = ["A"] }.displays == ["B"], "a display turned off has no window")
    check(plan { $0.settings.hiddenDisplays = ["A", "B"] } == Policy.Plan(), "every display off: nothing, not followed")
    check(!plan { $0.settings.keepAwake = false }.awake, "Keep Screen Awake off: never awake")
    check(Policy.frameRate(onBattery: false, lowPower: false, hot: false) == 60, "60 fps on power")
    check(Policy.frameRate(onBattery: true, lowPower: false, hot: false) == 30 && Policy.frameRate(onBattery: false, lowPower: true, hot: false) == 30,
          "30 on battery, 30 in Low Power Mode")
    // Every combination: what must never happen.
    var bad = 0, n = 0
    let bools = [false, true]
    for lockOn in bools { for free in bools { for locked in bools { for saver in bools { for away in bools { for playing in bools {
        for words in [Policy.Words.none, .searching, .ready] { for showing in [Policy.Mode?.none, .floating, .lockScreen] {
            for paused in [0, 3, 10.0] {
                let p = plan { $0.settings.onLockScreen = lockOn; $0.settings.whileUnlocked = free; $0.locked = locked
                    $0.screensaver = saver; $0.away = away; $0.playing = playing; $0.words = words
                    $0.showing = showing; $0.pausedFor = playing ? nil : paused }
                n += 1
                if p.mode == .lockScreen, !locked || !lockOn { bad += 1 }
                if p.mode == .floating, locked || !free { bad += 1 }
                if saver || away, p != Policy.Plan() { bad += 1 }
                if p.awake, !p.moving || !playing || p.mode == nil { bad += 1 }
                if p.mode != nil, words == .none || !p.follows { bad += 1 }
            }
        } }
    } } } } } }
    check(bad == 0, "\(n) combinations: never the wrong mode, never up unseen, never awake unless moving")
}

// MARK: Geometry, colours, menu

print("geometry")
do {
    let screen = CGRect(x: 100, y: 0, width: 1512, height: 982)
    let f = Policy.floatingFrame(screen: screen, visible: CGRect(x: 100, y: 80, width: 1512, height: 864), notch: 38)
    check(f == CGRect(x: 100, y: 80, width: 1512, height: 864), "floating keeps inside the menu bar and the Dock")
    check(Policy.floatingFrame(screen: screen, visible: screen, notch: 38).maxY == 944, "hidden menu bar: still below the notch")
    check(Policy.floatingFrame(screen: screen, visible: .zero, notch: 0) == screen, "no visible frame: the screen's")
    let i = Policy.lockInsets(height: 1000)
    check(i.top == 280 && i.bottom == 250, "lock screen: clear of the clock and the password")
    let px = LyricsWindow.scrimImage?.dataProvider?.data as Data?
    check(px.map { $0[3] == 0 && $0[(50 * 160 + 80) * 4 + 3] == 140 } == true, "the scrim: nothing at the edges, 55% in the middle")

    var m = MusicSpec(); m.lingerMinutes = 0
    let d = Policy.drawn(m, palette: [])
    let c = d.lyricsSettings.colors(palette: []), std = LyricsColors.standard
    check(c.text == std.text && c.highlight == std.highlight && c.secondary.r > std.secondary.r + 0.2 && d.linger >= 1,
          "drawn settings: same words, the waiting ones lifted, the pause held")
}

print("menu")
do {
    var l = LyricsSpec()
    LyricsMenuEdits.resize(&l, by: 0.1); check(l.size == 1.1, "Larger: 1.1")
    for _ in 0..<20 { LyricsMenuEdits.resize(&l, by: 0.1) }; check(l.size == 1.6, "Larger stops at 1.6")
    for _ in 0..<20 { LyricsMenuEdits.resize(&l, by: -0.1) }; check(l.size == 0.6, "Smaller stops at 0.6")
    l.hiddenDisplays = ["gone"]
    LyricsMenuEdits.show(&l, false, display: "A"); LyricsMenuEdits.show(&l, false, display: "A")
    check(l.hiddenDisplays == ["gone", "A"], "a display off, once; an unplugged one keeps its choice")
    LyricsMenuEdits.show(&l, true, display: "A"); LyricsMenuEdits.show(&l, true, display: "gone")
    check(l.hiddenDisplays == nil, "every display back on: nothing stored")
}

// MARK: The lock-screen route's symbols (looked up, never called)

print("lock screen")
check(LyricsWindows.lockScreenSupported, "SkyLight's space functions all resolve on this macOS")

// MARK: A session through the real controller

/// This process's display assertions, as the system sees them.
func systemAssertions() -> Int {
    var all: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let d = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return -1 }
    return (d[NSNumber(value: getpid())] ?? []).filter { $0["AssertType"] as? String == kIOPMAssertionTypePreventUserIdleDisplaySleep }.count
}
func spin(_ s: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

print("controller")
let store = SharedStore(role: .app)
let artDir = store.baseDir.appendingPathComponent(MusicState.artDirName, isDirectory: true)
try! FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)
try! JSONEncoder().encode(LyricsDemo.track).write(to: artDir.appendingPathComponent("lyrics-demo.json"))
func write(playing: Bool, lyrics: Bool = true, pausedAgo: Double = 0) {
    let now = Date().timeIntervalSince1970
    var s = MusicState()
    s.title = LyricsDemo.title; s.artist = LyricsDemo.artist; s.trackID = "demo"; s.duration = 600
    s.position = 5; s.positionAt = now; s.isPlaying = playing; s.updatedAt = now
    s.pausedAt = playing ? nil : now - pausedAgo
    s.lyrics = lyrics ? "lyrics-demo.json" : nil
    s.lyricsStatus = lyrics ? .word : .missing
    try! JSONEncoder().encode(s).write(to: store.baseDir.appendingPathComponent(MusicState.fileName), options: .atomic)
    spin(1.4)                       // the feed looks once a second
}
let screens = NSScreen.screens.count
if screens == 0 {
    check(false, "needs a display connected")
} else {
    let library = CurrentValueSubject<Library, Never>(Library(presets: []))
    func set(_ change: (inout LyricsSpec) -> Void) {
        var lib = library.value, m = lib.musicSettings, l = m.lyricsSettings
        change(&l); m.lyrics = l; lib.music = m
        library.send(lib)
    }
    let w = LyricsWindows(dryRun: true)
    write(playing: true)
    w.attach(store: store, library: library)
    w.start()
    check(!w.isRunning && !w.followsMusic && w.windows.isEmpty && !w.holdsAwake, "both off: no observers, feed, windows or assertion")
    set { $0.whileUnlocked = true }
    check(w.mode == .floating && w.windows.count == screens && w.followsMusic, "turned on while a song plays: a window per display (\(screens))")
    check(w.holdsAwake && systemAssertions() == 1, "one display assertion held")
    for (_, win) in w.windows {
        let p = win.panel
        check(p.ignoresMouseEvents && !p.canBecomeKey && !p.canBecomeMain && p.styleMask.contains(.nonactivatingPanel), "never a click, key or focus")
        check(p.level == .floating && p.level.rawValue < Int(CGWindowLevelForKey(.dockWindow)), "above normal windows, under the Dock and the menu bar")
        check(p.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]), "every Space, full screen, no cycling, hidden in Mission Control")
        check(!p.isOpaque && !p.hasShadow && !p.canHide && !p.hidesOnDeactivate, "transparent, no shadow, stays through Hide")
        check(!p.isVisible && p.alphaValue == 0, "never ordered in here")
        check(p.screen == nil || p.screen!.visibleFrame.insetBy(dx: -1, dy: -1).contains(p.frame), "inside the visible frame")
        check(win.view.overlay.mode == .lyrics && win.view.overlay.wantsFrames && win.view.maxFrameRate == 60, "the lyrics layer runs, at most 60 fps")
    }
    w.drySession.onBattery = true
    check(w.windows.values.allSatisfy { $0.view.maxFrameRate == 30 }, "on battery: 30 fps")
    w.drySession.onBattery = false

    write(playing: false, pausedAgo: 0)
    check(w.mode == .floating && !w.holdsAwake && systemAssertions() == 0, "paused: still up, the assertion released")
    check(w.windows.values.allSatisfy { !$0.view.overlay.wantsFrames }, "…and no frames")
    write(playing: false, pausedAgo: 10)
    check(w.mode == nil && w.windows.isEmpty && w.followsMusic, "paused longer: gone, still listening")
    write(playing: true)
    check(w.mode == .floating && w.holdsAwake, "playing again: back")
    write(playing: true, lyrics: false)
    check(w.mode == nil && !w.holdsAwake, "the next song has no lyrics: gone")
    write(playing: true)

    w.drySession.screenLocked = true
    check(w.mode == nil && w.windows.isEmpty && !w.followsMusic && !w.holdsAwake, "locked, lock screen off: nothing at all")
    set { $0.onLockScreen = true }
    check(w.mode == .lockScreen && w.windows.count == screens && w.holdsAwake, "lock screen on: windows over it")
    if let win = w.windows.values.first {
        check(NSScreen.screens.contains { $0.frame == win.panel.frame } && win.panel.ignoresMouseEvents && win.view.timerBacksLink, "they cover the display, click-through")
        check(win.view.overlay.safeInsets == Policy.lockInsets(height: win.panel.frame.height), "words kept off the clock and the password")
    }
    let old = w.windows.values.map(\.panel)
    w.drySession.screensaverRunning = true
    check(w.windows.isEmpty && !w.followsMusic && !w.holdsAwake, "the screensaver comes up: stands down")
    w.drySession.screensaverRunning = false
    check(w.mode == .lockScreen, "…and returns after it")
    w.drySession.screenLocked = false
    check(w.mode == .floating && old.allSatisfy { $0.contentView == nil && !$0.isVisible }, "unlocked: lock-screen windows closed, floating ones instead")
    w.drySession.displayAsleep = true
    check(w.windows.isEmpty && !w.followsMusic, "display asleep: nothing")
    w.drySession.displayAsleep = false
    check(w.mode == .floating, "awake: back")
    set { $0.keepAwake = false }
    check(w.mode == .floating && systemAssertions() == 0, "Keep Screen Awake off: released at once")
    set { $0.keepAwake = nil }
    set { $0.hiddenDisplays = Array(DisplayIdentity.keys().values) }
    check(w.windows.isEmpty && !w.followsMusic && systemAssertions() == 0, "every display off: nothing")
    set { $0.hiddenDisplays = nil }
    set { $0.whileUnlocked = nil; $0.onLockScreen = nil }
    check(!w.isRunning && !w.followsMusic && w.windows.isEmpty && systemAssertions() == 0, "both off again: everything gone")
    set { $0.whileUnlocked = true }
    weak var leak = w.windows.values.first
    w.stop()
    check(!w.isRunning && w.windows.isEmpty && systemAssertions() == 0, "quit: windows closed, assertion released")
    spin(0.1)
    check(leak == nil, "closed windows are freed")

    // MARK: Cost (CPU on the main thread, styles as this branch draws them)
    print("cost")
    func cpu() -> Double { var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) * 1e3 + Double(t.tv_nsec) / 1e6 }
    var state = MusicState()
    state.title = LyricsDemo.title; state.trackID = "demo"; state.isPlaying = true; state.duration = 600; state.position = 0
    let t0 = Date(); state.positionAt = t0.timeIntervalSince1970; state.updatedAt = state.positionAt
    for style in LyricsStyle.allCases {
        var m = MusicSpec(); m.lyrics = LyricsSpec(); m.lyrics!.style = style
        let snap = MusicSnapshot(state: state, artwork: nil, lyrics: LyricsDemo.track, revision: 1)
        let win = LyricsWindow(mode: .floating, screen: NSScreen.screens[0], space: nil)
        win.update(snap, settings: Policy.drawn(m, palette: LyricsDemo.palette), fps: 60, animated: false)
        let n = Int(LyricsDemo.duration * 60), a = cpu()
        for i in 0..<n { autoreleasepool { win.view.overlay.lyricsFrame(now: t0.addingTimeInterval(Double(i) / 60)); CATransaction.flush() } }
        let per = (cpu() - a) / Double(n)
        let b = cpu()
        for _ in 0..<60 { autoreleasepool { win.update(snap, settings: Policy.drawn(m, palette: LyricsDemo.palette), fps: 60, animated: true) } }
        print(String(format: "       %@: %.3f ms a frame (%.1f%% of a core at 60 fps), %.3f ms a second for the 1 Hz update",
                     style.rawValue, per, per * 6, (cpu() - b) / 60))
        win.close(fading: false)
    }
}

print(failures == 0 ? "all \(passed) checks passed" : "\(failures) of \(passed + failures) checks FAILED")
exit(failures == 0 ? 0 : 1)
