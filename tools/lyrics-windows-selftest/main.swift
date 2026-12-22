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
    i.settings.whileUnlocked = true; i.settings.overWindows = true; i.settings.onLockScreen = true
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
    let desk = plan { $0.settings.overWindows = nil }
    check(desk.mode == .desktop && desk.displays == ["A", "B"] && desk.moving && desk.awake, "by default they go on the desktop, not over the windows")
    check(plan { $0.settings.overWindows = nil; $0.onWallpaper = ["A"] }.displays == ["B"], "…not where the live wallpaper shows them already")
    let all = plan { $0.settings.overWindows = nil; $0.onWallpaper = ["A", "B"] }
    check(all.mode == nil && all.follows, "…on every display: no window, still listening for when it stops")
    check(plan { $0.onWallpaper = ["A", "B"] }.displays == ["A", "B"], "floating ones don't mind the wallpaper's")
    let hid = plan { $0.settings.overWindows = nil; $0.covered = true; $0.showing = .desktop }
    check(hid.mode == .desktop && !hid.awake, "every desktop window covered: the screen may sleep")
    check(plan { $0.covered = true }.awake, "…floating ones are never covered")
    for style in LyricsStyle.allCases { for behind in LyricsSpec.WindowBackdrop.allCases {
        let l = LyricsSpec(style: style, windowBackdrop: behind)
        let g = { (m: Policy.Mode) in Policy.ground(m, l) }
        let want: LyricsGround.Kind = behind == .none ? .none : behind == .cover && !style.isItsOwnBackdrop ? .cover : .black
        if g(.floating) != .none || g(.desktop) != want || g(.lockScreen) != want || Policy.fillsScreen(.lockScreen, l) || Policy.fillsScreen(.floating, l)
            || Policy.fillsScreen(.desktop, l) != (behind != .none) { check(false, "backdrop of \(style) with \(behind)") }
    } }
    check(true, "backdrops: never over the owner's windows; only the desktop gives a scene the whole screen")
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
    for m in [Policy.Mode.desktop, .floating, .lockScreen] {
        let off = plan { $0.settings.overWindows = m == .floating; $0.locked = m == .lockScreen; $0.withoutMusic = ["A"] }
        check(off.mode == m && off.displays == ["B"], "\(m): none on a display whose music is off")
    }
    check(plan { $0.withoutMusic = ["A", "B"] } == Policy.Plan(), "music off on every display: nothing, not followed")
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
    check(px.map { $0[3] == 0 && Set($0).max()! <= 26 } == true, "the scrim: nothing at the edges, a tenth at most in the middle")
    check(LyricsGround.vignette.allSatisfy { ($0.at > 1 - Double(Policy.lockClock) + 0.02 || $0.at < Double(Policy.lockPassword) - 0.015) ? $0.strength <= 0.30 : true }
          && LyricsGround.vignette.contains { $0.strength == 1 }, "a backdrop on the lock screen: solid behind the words, faint over the clock and the password")
    let stage = Policy.lockStage(CGSize(width: 1600, height: 1000))
    check(stage == CGRect(x: 0, y: 250, width: 1600, height: 470), "lock screen: only the band between them may be drawn on")

    var m = MusicSpec(); m.lingerMinutes = 0
    let d = Policy.drawn(m, mode: .floating, palette: [])
    let c = d.lyricsSettings.colors(palette: []), std = LyricsColors.standard
    check(c.text == std.text && c.highlight == std.highlight && c.secondary.r > std.secondary.r + 0.2 && d.linger >= 1,
          "drawn settings: same words, the waiting ones lifted, the pause held")
}

print("staying")
check(Policy.stayLine(wallpaper: false, lyrics: false) == nil, "no wallpaper, no lyrics: the last window closing quits")
check(Policy.stayLine(wallpaper: true, lyrics: false)?.hasPrefix("Your live wallpaper keeps playing from the menu bar.") == true, "the wallpaper keeps DotStudio, as before")
check(Policy.stayLine(wallpaper: false, lyrics: true)?.contains("lyrics") == true && Policy.stayLine(wallpaper: true, lyrics: true)?.contains("wallpaper and lyrics") == true,
      "lyrics windows keep it too, and the notice says which")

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
    check(LyricsMenuEdits.offersDisplays(l, connected: ["A", "B"]) && !LyricsMenuEdits.offersDisplays(l, connected: ["A"]), "which displays: asked with several, not with one")
    LyricsMenuEdits.show(&l, false, display: "A")
    check(LyricsMenuEdits.offersDisplays(l, connected: ["A"]), "…with one that's hidden (the other was unplugged): the way to have them back")
    check(!LyricsMenuEdits.offersDisplays(l, connected: ["B"]) && !LyricsMenuEdits.offersDisplays(l, connected: []), "…not for one that isn't connected")
}

// MARK: Across a span (the wallpaper's)

do {
    func panel(_ key: String, _ x: CGFloat, _ y: CGFloat = 0, main: Bool = false) -> SpanDisplay {
        SpanDisplay(key: key, frame: CGRect(x: x, y: y, width: 2560, height: 1440), pixels: CGSize(width: 5120, height: 2880), scale: 2,
                    physicalMM: CGSize(width: 597, height: 336), rotation: 0, isMain: main, mirrorOf: nil, name: key)
    }
    let a = panel("A", 0, main: true), b = panel("B", 2560), c = panel("C", 5120)
    var lib = DefaultPresets.makeLibrary(), setup = DisplaySetup(displays: ["A", "B", "C"], names: [:])
    let gid = setup.span(["A", "B"], style: lib.presets[1].id)!
    lib.displaySetups = [setup]
    let both = LyricsWindows.canvases(lib, displays: [a, b, c], shown: ["A", "B", "C"], insets: [:])
    check(Set(both.keys) == ["A", "B"] && both["A"]?.size == both["B"]?.size, "lyrics go across the wallpaper's span; a display outside it has its own")
    check(abs((both["A"]?.part.maxX ?? 0) - (both["B"]?.part.minX ?? 9)) < 1, "each window has its side of them")
    let i = Policy.lockInsets(height: 1), lock = LyricsWindows.canvases(lib, displays: [a, b, c], shown: ["A", "B", "C"], insets: ["A": i, "B": i])
    if let l = lock["A"] {
        check(l.safe.maxY <= (1 - i.top) * l.size.height && l.safe.minY >= i.bottom * l.size.height, "on the lock screen they keep clear of the clock and the password")
    } else { check(false, "on the lock screen they keep clear of the clock and the password") }
    let alone = LyricsWindows.canvases(lib, displays: [a, b, c], shown: ["A", "C"], insets: [:])
    check(alone["A"].map { $0.part.width == $0.size.width } ?? true, "one of the span's displays alone shows all the words")
    do {        // three across, the lyrics off on one: the other two share them between themselves
        var wide = DisplaySetup(displays: ["A", "B", "C"], names: [:])
        _ = wide.span(["A", "B", "C"], style: lib.presets[1].id)
        var l = lib; l.displaySetups = [wide]
        let two = LyricsWindows.canvases(l, displays: [a, b, c], shown: ["A", "B"], insets: [:])
        check(two["C"] == nil && two["A"] == both["A"] && two["B"] == both["B"], "a display they're off on has no share: the others lay them out without it")
    }
    do {        // one over another: the lock screen's windows would cut the words at the seam
        let up = panel("B", 0, 1440), bands = ["A": i, "B": i]
        func across(_ displays: [SpanDisplay], clipped: Bool) -> [String: LyricsCanvas] {
            LyricsWindows.canvases(lib, displays: displays, shown: ["A", "B", "C"], insets: bands, clipped: clipped)
        }
        check(Set(across([a, up, c], clipped: false).keys) == ["A", "B"], "one display over the other, on the desktop: across both")
        check(across([a, up, c], clipped: true).isEmpty, "…on the lock screen each has all of them, clear of its own clock and password")
        check(across([a, b, c], clipped: true) == lock, "side by side they go across on the lock screen as before")
    }
    // Settings › Displays: music off on one display, or on one display only.
    var own = DefaultPresets.makeLibrary(), pair = DisplaySetup(displays: ["A", "B"], names: [:])
    own.music = MusicSpec(); own.music!.setDisplay(.fullScreen); own.music!.fullLayout = .lyrics; own.music!.cardOnWallpaper = true
    func quiet() -> Set<String> { own.displaySetups = [pair]; return LyricsWindows.withoutMusic(own, displays: [a, b]) }
    check(quiet().isEmpty, "music on every display: lyrics may show on each")
    pair.mode = .custom
    for (music, off) in [(MusicSpec.Display?.none, false), (.off, true), (.corner, true), (.fullScreen, false)] {
        own.knownDisplays = [KnownDisplay(key: "B", name: "B", own: DisplayOverrides(music: music))]
        check(quiet() == (off ? ["B"] : []), "B's own Music \(music?.label ?? "same as others"): \(off ? "no lyrics window there" : "lyrics there")")
    }
    own.knownDisplays = nil
    for others in MusicPlacement.Others.allCases {
        pair.music = MusicPlacement(target: .one("A"), others: others)
        check(quiet() == ["B"], "music on A only, the others \(others.rawValue): no lyrics window on B")
    }
    pair.music = nil
    own.music!.setDisplay(.off)
    check(quiet().isEmpty, "Show music off for all of them: the lyrics windows have their own switches")

    setup.spans[setup.spans.firstIndex { $0.id == gid }!].covers = .screensaver
    lib.displaySetups = [setup]
    check(LyricsWindows.canvases(lib, displays: [a, b, c], shown: ["A", "B", "C"], insets: [:]).isEmpty, "a span of the screensaver only leaves the desktop's alone")
}

// MARK: Covered by other windows

print("covered")
do {
    let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false                    // never ordered in: the view's own timer drives it
    let v = MusicOverlayView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
    win.contentView = v
    var covered = false
    v.isCovered = { covered }
    var st = MusicState(); st.title = LyricsDemo.title; st.artist = LyricsDemo.artist; st.trackID = "demo"; st.duration = 600
    st.position = 5; st.positionAt = Date().timeIntervalSince1970; st.updatedAt = st.positionAt; st.isPlaying = true; st.lyricsStatus = .word
    var m = MusicSpec(); m.setShow(.lyrics)
    /// The feed's look, once a second.
    func look() { v.overlay.update(mode: .lyrics, music: MusicSnapshot(state: st, artwork: nil, lyrics: LyricsDemo.track, revision: 1), settings: m, animated: false) }
    func wait(_ s: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }
    look(); wait(0.9); look()
    check(v.isAnimating, "in sight: the words move")
    covered = true
    look(); wait(0.6); look()
    check(v.isAnimating, "covered for a moment, as in a Space switch: they go on")
    wait(1.3)
    check(!v.isAnimating, "covered for longer: no frames")
    look()
    check(!v.isAnimating, "…whatever the song does")
    covered = false; look()
    check(v.isAnimating, "in sight again: they move at once")
    covered = true; look(); wait(0.3); v.isCovered = nil; look(); wait(1.6); look()
    check(v.isAnimating, "a view that isn't told (the screensaver's) never stops for it")
    win.contentView = nil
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

// MARK: The app's music feed between songs (App/MusicFeedHub.swift)

print("feed")
do {
    let now = Date(), t = now.timeIntervalSince1970
    func song(playing: Bool, pausedAgo: Double = 0, heardAgo: Double = 0) -> MusicState {
        var s = MusicState(); s.title = "A"; s.duration = 600; s.isPlaying = playing
        s.positionAt = t - heardAgo; s.updatedAt = t - heardAgo; s.pausedAt = playing ? nil : t - pausedAgo
        return s
    }
    check(MusicFeedHub.rests(nil, at: now), "no song: at rest")
    check(!MusicFeedHub.rests(song(playing: true), at: now), "playing: looks every second")
    check(!MusicFeedHub.rests(song(playing: false, pausedAgo: 14 * 60), at: now), "paused for less than the longest Settings keeps it: still looks")
    check(MusicFeedHub.rests(song(playing: false, pausedAgo: 16 * 60), at: now), "…for longer: at rest")

    write(playing: false, pausedAgo: 3600)
    var looks = 0, title: String?, playing = false
    var token: MusicFeedHub.Token? = MusicFeedHub.shared.subscribe(store: store) { snap, _ in
        looks += 1; title = snap.state?.title; playing = snap.state?.isPlaying == true
    }
    check(looks == 1 && title == LyricsDemo.title && !playing, "a listener hears the current song at once")
    spin(3)
    check(looks <= 2, "paused an hour ago: not every second (\(looks - 1) in 3 s)")
    let before = looks
    try! Data("x".utf8).write(to: store.baseDir.appendingPathComponent("other.json"), options: .atomic)
    spin(0.5)
    check(looks <= before + 1, "another file in the folder isn't a song")
    let began = Date()
    var heard: Double?
    var s = song(playing: true); s.title = "B"
    try! JSONEncoder().encode(s).write(to: store.baseDir.appendingPathComponent(MusicState.fileName), options: .atomic)
    while heard == nil, Date().timeIntervalSince(began) < 5 { spin(0.02); if title == "B" { heard = Date().timeIntervalSince(began) } }
    check(playing && (heard ?? 9) < 1, String(format: "a new song is heard at once (%.0f ms)", (heard ?? 9) * 1000))
    let then = looks
    spin(3.4)
    check(looks >= then + 2, "…and followed every second while it plays (\(looks - then) in 3.4 s)")
    token = nil
    let last = looks
    spin(1.5)
    check(looks == last && token == nil, "no listener: nothing runs")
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
    check(w.mode == .desktop && w.windows.count == screens && w.followsMusic && w.holdsAwake, "on the desktop by default")
    for (_, win) in w.windows {
        let p = win.panel, icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        check(p.level.rawValue > Int(CGWindowLevelForKey(.desktopWindow)) && p.level.rawValue < icons && icons < NSWindow.Level.normal.rawValue,
              "over the wallpaper, under the icons and every window")
        check(NSScreen.screens.contains { $0.frame == p.frame } && p.ignoresMouseEvents && !p.canBecomeKey && !p.collectionBehavior.contains(.fullScreenAuxiliary), "the whole display, click-through, not over full-screen apps")
        check(win.view.overlay.overDesktop && win.ground.kind == .none && win.view.overlay.shadowOpacity > 0, "nothing behind the words but their shadow")
        check(!win.view.overlay.drawsGround, "the window has the backdrop, not the overlay")
        check(win.view.isCovered?() == false && !win.view.timerBacksLink, "rests when it's covered; one that isn't up isn't")
    }
    let kept = w.windows.values.map { ObjectIdentifier($0) }
    set { $0.windowBackdrop = .cover }
    check(w.windows.values.allSatisfy { $0.ground.kind == .cover && !$0.view.overlay.overDesktop && $0.view.overlay.shadowOpacity == 0 }
          && Set(w.windows.values.map { ObjectIdentifier($0) }) == Set(kept), "Album Cover: behind them in the same windows, the scene has the screen, no shadow")
    set { $0.windowBackdrop = .black }
    check(w.windows.values.allSatisfy { $0.ground.kind == .black }, "Black")
    w.wallpaperShowsLyrics = { Set(DisplayIdentity.keys().values) }
    set { $0.windowBackdrop = nil }
    check(w.mode == nil && w.windows.isEmpty && w.followsMusic && !w.holdsAwake, "the live wallpaper shows them: these stand down")
    w.wallpaperShowsLyrics = { [] }
    set { $0.overWindows = true }
    check(w.mode == .floating && w.windows.count == screens && w.followsMusic, "turned on while a song plays: a window per display (\(screens))")
    check(w.holdsAwake && systemAssertions() == 1, "one display assertion held")
    for (_, win) in w.windows {
        let p = win.panel
        check(p.ignoresMouseEvents && !p.canBecomeKey && !p.canBecomeMain && p.styleMask.contains(.nonactivatingPanel), "never a click, key or focus")
        check(p.level == .floating && p.level.rawValue < Int(CGWindowLevelForKey(.dockWindow)), "above normal windows, under the Dock and the menu bar")
        check(p.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]), "every Space, full screen, no cycling, hidden in Mission Control")
        check(!p.isOpaque && !p.hasShadow && !p.canHide && !p.hidesOnDeactivate, "transparent, no shadow, stays through Hide")
        check(win.view.overlay.overDesktop && win.view.overlay.shadowOpacity > 0.5 && win.shaded.layer.map { $0.shadowOpacity > 0.5 && $0.shadowRadius > win.view.overlay.shadowRadius } == true && win.view.frame.size == p.frame.size, "scenes know they're over the desktop; a shadow hugs what they draw")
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
    check(w.isRunning, "…but DotStudio stays running for it")
    set { $0.onLockScreen = true }
    check(w.mode == .lockScreen && w.windows.count == screens && w.holdsAwake, "lock screen on: windows over it")
    check(w.windows.values.allSatisfy { $0.view.isCovered == nil && $0.view.timerBacksLink }, "…which never rest (macOS calls them covered)")
    if let win = w.windows.values.first {
        check(NSScreen.screens.contains { $0.frame == win.panel.frame } && win.panel.ignoresMouseEvents && win.view.timerBacksLink, "they cover the display, click-through")
        check(win.view.overlay.safeInsets == Policy.lockInsets(height: win.panel.frame.height), "words kept off the clock and the password")
    }
    check(w.windows.values.allSatisfy { $0.ground.kind == .none && $0.view.overlay.shadowOpacity > 0 && $0.view.overlay.shadowOpacity < 0.6 }, "no band behind them, a light shadow")
    set { $0.windowBackdrop = .cover }
    check(w.windows.values.allSatisfy { $0.ground.kind == .cover && $0.ground.mask != nil && $0.view.overlay.overDesktop }, "the cover behind them lets the clock and the password through")
    set { $0.windowBackdrop = nil }
    for (_, win) in w.windows {
        let h = win.panel.frame.height, v = win.view, clip = win.stage
        check(v.overlay.overDesktop && clip.layer?.masksToBounds == true && clip.frame == Policy.lockStage(win.panel.frame.size)
              && v.frame.size == win.panel.frame.size && abs(clip.frame.minY + v.frame.minY) < 0.01,
              "no full-screen cover, and nothing a scene draws can reach the clock or the password (\(Int(h)) pt)")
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
        win.update(snap, settings: Policy.drawn(m, mode: .floating, palette: LyricsDemo.palette), fps: 60, animated: false)
        let n = Int(LyricsDemo.duration * 60), a = cpu()
        for i in 0..<n { autoreleasepool { win.view.overlay.lyricsFrame(now: t0.addingTimeInterval(Double(i) / 60)); CATransaction.flush() } }
        let per = (cpu() - a) / Double(n)
        let b = cpu()
        for _ in 0..<60 { autoreleasepool { win.update(snap, settings: Policy.drawn(m, mode: .floating, palette: LyricsDemo.palette), fps: 60, animated: true) } }
        print(String(format: "       %@: %.3f ms a frame (%.1f%% of a core at 60 fps), %.3f ms a second for the 1 Hz update",
                     style.rawValue, per, per * 6, (cpu() - b) / 60))
        win.close(fading: false)
    }
}

// MARK: Legible over white, and what the shadow costs the GPU (drawn offscreen by CARenderer)

print("over white")
if let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() {
    let size = CGSize(width: 1600, height: 1000)
    func draw(shade: Bool, scrim: Bool, frames: Int) -> (px: [UInt8], ms: Double) {
        let w = Int(size.width) * 2, h = Int(size.height) * 2
        let root = CALayer(); root.frame = CGRect(x: 0, y: 0, width: w, height: h); root.backgroundColor = .white
        let all = CALayer(); all.bounds = CGRect(origin: .zero, size: size); all.anchorPoint = .zero; all.setAffineTransform(.init(scaleX: 2, y: 2))
        root.addSublayer(all)
        if scrim { let s = CALayer(); s.frame = all.bounds; s.contents = LyricsWindow.scrimImage; all.addSublayer(s) }
        let o = MusicOverlayLayer(); o.contentsScale = 2; o.overDesktop = true
        o.frame = all.bounds
        let stage = CALayer(); stage.frame = all.bounds
        if shade {
            LyricsWindow.shade(o, LyricsWindow.edge, height: size.height)
            LyricsWindow.shade(stage, LyricsWindow.halo, height: size.height)
        }
        stage.addSublayer(o); all.addSublayer(stage)
        // The song's title, before the first word: white type drawn the way scenes draw theirs.
        var track = LyricsDemo.track
        for i in track.lines.indices { track.lines[i].start += 60; track.lines[i].end += 60; for j in track.lines[i].words.indices { track.lines[i].words[j].start += 60; track.lines[i].words[j].end += 60 } }
        var s = MusicState(); s.title = LyricsDemo.title; s.artist = LyricsDemo.artist; s.trackID = "white"; s.isPlaying = false
        s.position = 1; s.pausedAt = Date().timeIntervalSince1970; s.updatedAt = s.pausedAt
        var m = MusicSpec(); m.lyrics = LyricsSpec()
        o.update(mode: .lyrics, music: MusicSnapshot(state: s, artwork: nil, lyrics: track, revision: 1), settings: Policy.drawn(m, mode: .floating, palette: []), animated: false)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        let tex = device.makeTexture(descriptor: d)!
        let r = CARenderer(mtlTexture: tex, options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        r.layer = root; r.bounds = root.bounds
        CATransaction.flush()
        func frame() {
            r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
            let b = queue.makeCommandBuffer()!; b.commit(); b.waitUntilCompleted()
        }
        for _ in 0..<5 { frame() }
        let a = CACurrentMediaTime()
        for _ in 0..<frames { frame() }
        let ms = (CACurrentMediaTime() - a) * 1000 / Double(max(frames, 1))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return (px, ms)
    }
    let w = Int(size.width) * 2, h = Int(size.height) * 2
    let full = draw(shade: true, scrim: true, frames: 120), bare = draw(shade: false, scrim: true, frames: 120)
    // Type = where the unshaded white differs from its scrim; its surroundings = 3–6 px off it.
    func lum(_ v: UInt8) -> Double { let x = Double(v) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
    let naked = draw(shade: true, scrim: false, frames: 0)
    var mask = [Bool](repeating: false, count: w * h)
    let type = draw(shade: false, scrim: false, frames: 0)
    for i in 0..<(w * h) where type.px[i * 4 + 1] < 252 { mask[i] = true }
    var around: [Double] = [], far: UInt8 = 255
    for y in stride(from: 8, to: h - 8, by: 2) { for x in stride(from: 8, to: w - 8, by: 2) where !mask[y * w + x] {
        let near = [(-5, 0), (5, 0), (0, -5), (0, 5)].contains { mask[(y + $0.1) * w + x + $0.0] }
        let v = full.px[(y * w + x) * 4 + 1]
        if near { around.append(lum(v)) } else if abs(y - h / 2) > h / 5 { far = min(far, v) }
    } }
    let mean = around.reduce(0, +) / Double(max(around.count, 1)), contrast = (lum(245) + 0.05) / (mean + 0.05)
    check(around.count > 500 && contrast >= 4.5, String(format: "white type on a white page: %.1f:1 against what's around it", contrast))
    check(far >= 229, String(format: "away from the words the page is dimmed %.0f%%", (1 - Double(far) / 255) * 100))
    print(String(format: "       GPU + CPU per 3200x2000 frame: %.2f ms with the shadow, %.2f without", full.ms, bare.ms))
    if let out = ProcessInfo.processInfo.environment["LYRICS_WINDOWS_PNG"] {
        for (n, p) in [("full", full.px), ("shadow-only", naked.px)] {
            let c = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                            provider: CGDataProvider(data: Data(p) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)-\(n).png"))
        }
    }
} else { check(false, "needs a GPU") }

print(failures == 0 ? "all \(passed) checks passed" : "\(failures) of \(passed + failures) checks FAILED")
exit(failures == 0 ? 0 : 1)
