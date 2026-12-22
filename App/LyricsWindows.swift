//  LyricsWindows.swift — lyrics outside the screensaver and the wallpaper: windows DotStudio draws
//  itself, one per display the owner allows (LyricsSpec.hiddenDisplays), whatever "Show music" says.
//
//    • desktop    (LyricsSpec.whileUnlocked) — on the desktop, over the wallpaper and under its icons
//                 and every window. Black or the song's cover can fill the screen behind the words
//                 (LyricsSpec.windowBackdrop). A display whose live wallpaper already shows the
//                 lyrics gets none of these.
//    • floating   (…and overWindows) — transparent, above normal windows on every Space and
//                 over full-screen apps, below the menu bar and the Dock (its frame stays inside
//                 them too), hidden in Mission Control. It must stay out of the way of work: scenes
//                 know they're over the desktop (overDesktop: no full-screen pictures), a soft
//                 shadow hugs what they draw, and the rest is dimmed by a tenth at most.
//    • lockScreen (LyricsSpec.onLockScreen)  — over the lock screen, in a SkyLight space of its own
//                 (LockScreenSpace). Nothing behind the words but their own soft shadow, or the
//                 backdrop picked, which fades away over the clock and the password.
//                 Everything here is above loginwindow's own drawing, so a full-screen cover would
//                 hide the password: scenes draw as over the desktop, clipped to the space between.
//
//  Neither ever takes a click, a key or focus. They're up only while a song with lyrics plays;
//  paused, they hold a few seconds and fade. Locked, asleep, another user's session, the
//  screensaver: whatever can't be seen is closed at once, and the music isn't followed either.
//  With both settings off nothing exists: no window, observer, timer or feed.
//
//  LyricsWindowsPolicy decides (pure, tools/lyrics-windows-selftest); LyricsWindows applies it;
//  each display's window is a LyricsWindow.
//  Main thread only.

import AppKit
import Combine
import IOKit.pwr_mgt
import QuartzCore

// MARK: - Keep awake

/// Holds the displays on, under DotStudio's name in `pmset -g assertions`.
final class LyricsKeepAwake {
    private var id: IOPMAssertionID?
    var isHeld: Bool { id != nil }

    func set(_ on: Bool) {
        if on, id == nil {
            var a = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "DotStudio is showing lyrics" as CFString, &a) == kIOReturnSuccess { id = a }
        } else if !on, let a = id {
            IOPMAssertionRelease(a)
            id = nil
        }
    }

    deinit { set(false) }
}

// MARK: - Controller

final class LyricsWindows: ObservableObject {
    static let shared = LyricsWindows()

    /// This macOS lets DotStudio draw over the lock screen (else the setting does nothing).
    static var lockScreenSupported: Bool { LockScreenSpace.supported }

    /// A setting that can show something is on: DotStudio stays running for it (AppPresence).
    @Published private(set) var isRunning = false
    private(set) var windows: [String: LyricsWindow] = [:]
    /// The displays whose live wallpaper is showing lyrics (WallpaperController; set by the app).
    var wallpaperShowsLyrics: () -> Set<String> = { [] }
    private(set) var mode: LyricsWindowsPolicy.Mode?
    /// Fading out (a closing window keeps its space until it's gone).
    private var closing: [ObjectIdentifier: LyricsWindow] = [:]

    private var store: SharedStore?
    private var libraries: AnyPublisher<Library, Never>?
    private var library: AnyCancellable?
    private var settings = MusicSpec()
    /// The displays' setups: their spans.
    private var desk = Library()
    private var desks: AnyCancellable?
    private var started = false
    private let power = WallpaperPowerMonitor()
    private var sessionAway = false
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var feed: MusicFeedHub.Token?
    private var subscribing = false
    private var music = MusicSnapshot.empty
    private var watchdog: Timer?
    private let awake = LyricsKeepAwake()
    private var activity: NSObjectProtocol?

    /// Tests: the session as told instead of the Mac's own, windows built but never ordered in,
    /// and no lock-screen space made.
    private let dryRun: Bool
    var drySession = WallpaperPowerMonitor.State() { didSet { evaluate() } }

    init(dryRun: Bool = false) { self.dryRun = dryRun }

    var followsMusic: Bool { feed != nil }
    var holdsAwake: Bool { awake.isHeld }

    // MARK: Lifecycle

    /// App.init. `library` sends the current one at once, then every change.
    func attach(store: SharedStore, library: some Publisher<Library, Never>) {
        self.store = store
        libraries = library.eraseToAnyPublisher()
    }

    /// applicationDidFinishLaunching.
    func start() {
        guard !started, let libraries else { return }
        started = true
        desks = libraries.removeDuplicates {
            $0.displaySetups == $1.displaySetups && $0.knownDisplays == $1.knownDisplays && $0.musicSettings == $1.musicSettings
        }
            .sink { [weak self] in self?.desk = $0; self?.evaluate() }
        library = libraries.map(\.musicSettings).removeDuplicates()
            .sink { [weak self] in self?.apply($0) }
    }

    /// applicationWillTerminate.
    func stop() {
        started = false
        library = nil
        desks = nil
        halt()
    }

    func apply(_ s: MusicSpec) {
        settings = s
        guard started else { return }
        let l = s.lyricsSettings
        if l.showsWhileUnlocked || (l.showsOnLockScreen && Self.lockScreenSupported) { run(); evaluate() } else { halt() }
    }

    private func run() {
        guard !isRunning else { return }
        isRunning = true
        func on(_ c: NotificationCenter, _ n: Notification.Name, _ body: @escaping () -> Void) {
            tokens.append((c, c.addObserver(forName: n, object: nil, queue: .main) { _ in body() }))
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.evaluate() }
        guard !dryRun else { return }
        // Under other windows lyrics rest, and desktop ones don't keep the screen awake. In sight
        // again, they're where the song is at once.
        tokens.append((.default, NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] n in
                guard let self, self.mode == .desktop || self.mode == .floating, n.object is LyricsPanel else { return }
                self.evaluate()
            }))
        let ws = NSWorkspace.shared.notificationCenter
        on(ws, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.sessionAway = true; self?.evaluate() }
        on(ws, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.sessionAway = false; self?.evaluate() }
        power.onChange = { [weak self] _ in self?.evaluate() }
        power.start()
    }

    /// Nothing left: no window, observer, timer, feed or assertion.
    private func halt() {
        if isRunning { isRunning = false }
        close(fading: false)
        follow(false)
        settle(moving: false, awake: false)
        for (c, t) in tokens { c.removeObserver(t) }
        tokens.removeAll()
        power.onChange = nil
        power.stop()
        sessionAway = false
        music = .empty
    }

    // MARK: Apply the policy

    /// The displays whose wallpaper shows the lyrics aren't the same any more.
    func wallpaperChanged() { evaluate() }

    private func evaluate() {
        guard isRunning, store != nil else { return }
        let s = dryRun ? drySession : power.state
        let keys = DisplayIdentity.keys()
        var screens: [String: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let k = DisplayIdentity.displayID(screen).flatMap({ keys[$0] }) { screens[k] = screen }
        }
        let plan = plan(s, displays: screens.keys.sorted())
        if plan.follows, feed == nil, !subscribing {
            follow(true)                    // reads the song now: decide with it
            evaluate()
            return
        }
        if !plan.follows { follow(false) }

        // Another kind of window, or none: everything up goes — at once unless it's only the song.
        if plan.mode != mode { close(fading: plan.fades) }
        var space: LockScreenSpace?
        if plan.mode == .lockScreen, windows.isEmpty, !dryRun {
            space = LockScreenSpace()
            if space == nil { settle(moving: false, awake: false); return }   // refused: nothing to show
        } else {
            space = lockSpace
        }
        lockSpace = space
        mode = plan.mode
        if let mode = plan.mode {
            for (k, w) in windows where !plan.displays.contains(k) {
                windows[k] = nil
                retire(w, fading: screens[k] != nil)
            }
            let drawn = LyricsWindowsPolicy.drawn(settings, mode: mode, palette: music.palette)
            let fps = LyricsWindowsPolicy.frameRate(onBattery: s.onBattery, lowPower: s.lowPowerMode, hot: s.thermalHot)
            let canvases = canvases(mode, plan.displays)
            for k in plan.displays {
                guard let screen = screens[k] else { continue }
                if let w = windows[k] {
                    w.place(screen)
                    w.update(music, settings: drawn, canvas: canvases[k], fps: fps, animated: true)
                } else {
                    let w = LyricsWindow(mode: mode, screen: screen, space: space)
                    windows[k] = w
                    w.update(music, settings: drawn, canvas: canvases[k], fps: fps, animated: false)
                    if !dryRun { w.open() }
                }
            }
        }
        settle(moving: plan.moving && !windows.isEmpty, awake: plan.awake && !windows.isEmpty)
    }

    private var lockSpace: LockScreenSpace?

    /// Each display's part where the wallpaper spans: the words go across the same displays (those
    /// they're allowed on). Over the owner's windows they stay on each display.
    private func canvases(_ mode: LyricsWindowsPolicy.Mode, _ keys: [String]) -> [String: LyricsCanvas] {
        guard mode != .floating, keys.count > 1, desk.displaySetups?.isEmpty == false else { return [:] }
        return Self.canvases(desk, displays: SpanDisplay.current(), shown: keys,
                             insets: mode == .lockScreen ? Dictionary(uniqueKeysWithValues: keys.map { ($0, LyricsWindowsPolicy.lockInsets(height: 1)) })
                                 : SpanLayout.edges(desktop: true),
                             clipped: mode == .lockScreen)
    }

    /// - clipped: a window shows nothing where its insets are (the lock screen's `lockStage`). With one
    ///   display over another the words would stand across the seam, cut by both: then each display
    ///   has all of them instead.
    static func canvases(_ lib: Library, displays: [SpanDisplay], shown: [String], insets: [String: MusicOverlayLayer.Insets],
                         clipped: Bool = false) -> [String: LyricsCanvas] {
        let plans = SpanHosting.plan(lib, displays: displays), here = displays.filter { shown.contains($0.key) }
        var out: [String: LyricsCanvas] = [:], solved: [UUID: SpanLayout] = [:], cut: Set<UUID> = []
        for k in shown {
            guard let p = plans[k], let layout = solved[p.groupID] ?? SpanGeometry.solve(p.group, displays: here) else { continue }
            solved[p.groupID] = layout
            out[k] = layout.lyricsCanvas(for: k, insets: insets)
            if clipped, let c = out[k], let i = insets[k], !Self.inSight(c, i) { cut.insert(p.groupID) }
        }
        return out.filter { k, _ in plans[k].map { !cut.contains($0.groupID) } ?? true }
    }

    /// This display's share of where the words may go is between its own insets.
    private static func inSight(_ c: LyricsCanvas, _ i: MusicOverlayLayer.Insets) -> Bool {
        let here = c.safe.intersection(c.part)
        guard !here.isNull else { return true }
        return here.minY >= c.part.minY + i.bottom * c.part.height - 1 && here.maxY <= c.part.maxY - i.top * c.part.height + 1
    }

    /// The displays the owner keeps music off in Settings › Displays: their own Music is Off (or
    /// Compact: the card, not the words), or the desk shows music on another display. No lyrics
    /// window opens there: it would only put back what was turned off.
    static func withoutMusic(_ lib: Library, displays: [SpanDisplay]) -> Set<String> {
        let connected = displays.map(\.key)
        return Set(connected.filter { key in
            guard case .foreground = lib.musicRole(display: key, displays: displays, surface: .wallpaper) else { return true }
            let own = lib.effectiveOverrides(display: key, connected: connected, surface: .wallpaper).music
            return own == .off || own == .corner
        })
    }

    private func plan(_ s: WallpaperPowerMonitor.State, displays: [String]) -> LyricsWindowsPolicy.Plan {
        let now = Date()
        let state = music.state
        var i = LyricsWindowsPolicy.Input()
        i.settings = settings.lyricsSettings
        i.locked = s.screenLocked
        i.screensaver = s.screensaverRunning
        i.away = s.displayAsleep || s.systemAsleep || sessionAway
        i.lockScreenSupported = Self.lockScreenSupported
        // (isVisible: a player that died mid-song isn't playing.)
        i.playing = state?.isPlaying == true && state?.isVisible(at: now, lingerMinutes: 1) == true
        if let s = state, s.isPlaying != true { i.pausedFor = (s.pausedAt ?? s.updatedAt).map { now.timeIntervalSince1970 - $0 } }
        i.words = LyricsWindowsPolicy.words(music)
        i.showing = windows.isEmpty ? nil : mode
        i.displays = displays
        i.withoutMusic = desk.displaySetups?.isEmpty == false ? Self.withoutMusic(desk, displays: SpanDisplay.current()) : []
        i.onWallpaper = wallpaperShowsLyrics()
        i.covered = !dryRun && mode == .desktop && !windows.isEmpty
            && !windows.values.contains { $0.panel.occlusionState.contains(.visible) }
        return LyricsWindowsPolicy.plan(i)
    }

    private func follow(_ on: Bool) {
        if on, let store, feed == nil {
            subscribing = true
            feed = MusicFeedHub.shared.subscribe(store: store) { [weak self] snap, _ in
                guard let self else { return }
                self.music = snap
                if !self.subscribing { self.evaluate() }
            }
            subscribing = false
        } else if !on, feed != nil {
            feed = nil
            music = .empty
        }
    }

    /// What goes with windows being up: the assertion, no App Nap while words move, and over the
    /// lock screen a check every second that the Mac really is still locked.
    private func settle(moving: Bool, awake on: Bool) {
        awake.set(on)
        if moving, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Showing lyrics")
        } else if !moving, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
        let watches = !dryRun && mode == .lockScreen && !windows.isEmpty
        if watches, watchdog == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.power.recheckUnlocked() }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            watchdog = t
        } else if !watches, watchdog != nil {
            watchdog?.invalidate()
            watchdog = nil
        }
    }

    private func close(fading: Bool) {
        for w in windows.values { retire(w, fading: fading) }
        windows.removeAll()
        mode = nil
        lockSpace = nil
        // Not only the song: whatever was still fading goes too.
        if !fading {
            let left = closing.values
            closing.removeAll()
            for w in left { w.close(fading: false) }
        }
    }

    private func retire(_ w: LyricsWindow, fading: Bool) {
        guard fading, !dryRun else { w.close(fading: false); return }
        let id = ObjectIdentifier(w)
        closing[id] = w
        w.close(fading: true) { [weak self] in self?.closing[id] = nil }
    }
}
