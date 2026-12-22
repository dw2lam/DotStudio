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
//  LyricsWindowsPolicy decides (pure, tools/lyrics-windows-selftest); LyricsWindows applies it.
//  Main thread only.

import AppKit
import Combine
import IOKit.pwr_mgt
import QuartzCore

// MARK: - Policy

enum LyricsWindowsPolicy {
    enum Mode: Equatable { case desktop, floating, lockScreen }
    enum Words: Equatable { case none, searching, ready }

    struct Input {
        var settings = LyricsSpec()
        var locked = false
        var screensaver = false
        /// The displays or the Mac asleep, or another user's session on screen.
        var away = false
        var lockScreenSupported = true
        var playing = false
        /// Seconds since the song was paused.
        var pausedFor: Double?
        var words = Words.none
        /// What's up now (nil: no windows).
        var showing: Mode?
        /// The connected displays' keys.
        var displays: [String] = []
        /// Those the owner keeps music off (LyricsWindows.withoutMusic).
        var withoutMusic: Set<String> = []
        /// Those whose live wallpaper shows the lyrics already.
        var onWallpaper: Set<String> = []
        /// Every desktop window is behind others: nobody can see the words.
        var covered = false
    }

    struct Plan: Equatable {
        var mode: Mode?
        var displays: [String] = []
        /// The words move: frames are drawn.
        var moving = false
        var awake = false
        /// Follow the music: a window is up, or would be with the right song.
        var follows = false
        /// Windows that go may fade (else they're gone at once: unlocked, locked, asleep…).
        var fades = false
    }

    /// Paused, the line stays up this long before it fades.
    static let pausedHold = 4.0

    static func plan(_ i: Input) -> Plan {
        var p = Plan()
        let s = i.settings
        guard !i.away, !i.screensaver else { return p }
        let possible: Mode? = i.locked ? (s.showsOnLockScreen && i.lockScreenSupported ? .lockScreen : nil)
            : (s.showsWhileUnlocked ? (s.floatsOverWindows ? .floating : .desktop) : nil)
        let allowed = i.displays.filter { s.shows(onDisplay: $0) && !i.withoutMusic.contains($0) }
        guard let possible, !allowed.isEmpty else { return p }
        p.follows = true
        let displays = possible == .desktop ? allowed.filter { !i.onWallpaper.contains($0) } : allowed
        guard !displays.isEmpty else { return p }
        p.fades = i.showing == possible
        let up = i.showing == possible
        let shows: Bool
        switch i.words {
        case .none: shows = false
        // The next song's words are on their way: stay, but never open for a maybe.
        case .searching: shows = up && (i.playing || (i.pausedFor ?? .infinity) < pausedHold)
        case .ready: shows = i.playing || (up && (i.pausedFor ?? .infinity) < pausedHold)
        }
        guard shows else { return p }
        p.mode = possible
        p.displays = displays
        p.moving = i.playing && i.words == .ready
        p.awake = p.moving && s.keepsAwake && !(possible == .desktop && i.covered)
        return p
    }

    /// At most 60 a second; 30 on battery, in Low Power Mode or on a hot Mac.
    static func frameRate(onBattery: Bool, lowPower: Bool, hot: Bool) -> Float {
        onBattery || lowPower || hot ? 30 : 60
    }

    static func words(_ s: MusicSnapshot) -> Words {
        if s.lyrics?.lines.isEmpty == false { return .ready }
        return s.state?.lyricsStatus == .searching ? .searching : .none
    }

    /// Why DotStudio stays in the menu bar once its last window closes (menu-bar mode off), as its
    /// one-time notice puts it; nil: it doesn't, and quits.
    static func stayLine(wallpaper: Bool, lyrics: Bool) -> String? {
        switch (wallpaper, lyrics) {
        case (true, false): return "Your live wallpaper keeps playing from the menu bar. Stop it or quit DotStudio there whenever you like."
        case (false, true): return "Your lyrics keep showing from the menu bar. Turn them off or quit DotStudio there whenever you like."
        case (true, true): return "Your live wallpaper and lyrics keep going from the menu bar. Stop them or quit DotStudio there whenever you like."
        case (false, false): return nil
        }
    }

    // MARK: Geometry

    /// Where the words may go (and the floating window is): the screen less the menu bar, the Dock and a notch.
    static func floatingFrame(screen f: CGRect, visible v: CGRect, notch: CGFloat) -> CGRect {
        let r = f.intersection(v)
        guard !r.isNull, r.width > 1, r.height > 1 else { return f }
        let top = min(r.maxY, f.maxY - notch)
        return CGRect(x: r.minX, y: r.minY, width: r.width, height: max(top - r.minY, 1))
    }

    /// The lock screen's own parts, as shares of the screen's height: the date and clock at the
    /// top, the picture, name and password at the bottom. Words stay between them, and the
    /// backdrop is clear over both.
    static let lockClock: CGFloat = 0.28, lockPassword: CGFloat = 0.25

    /// Where anything but the backdrop may draw on the lock screen, in a window of `size`.
    static func lockStage(_ size: CGSize) -> CGRect {
        CGRect(x: 0, y: lockPassword * size.height, width: size.width, height: (1 - lockClock - lockPassword) * size.height)
    }

    static func lockInsets(height: CGFloat) -> MusicOverlayLayer.Insets {
        .init(top: lockClock * height, bottom: lockPassword * height)
    }

    /// What's behind the words in `mode`. An Album Art style has the cover itself, and Sky its sky: black then.
    static func ground(_ mode: Mode, _ s: LyricsSpec) -> LyricsGround.Kind {
        guard mode != .floating else { return .none }
        switch s.windowBackdropPreference {
        case .none: return .none
        case .black: return .black
        case .cover: return s.stylePreference.isItsOwnBackdrop ? .black : .cover
        }
    }

    /// The scene has the whole screen: on the desktop, with something behind it. (Over the lock
    /// screen it never does: the clock and the password are under the window.)
    static func fillsScreen(_ mode: Mode, _ s: LyricsSpec) -> Bool { mode == .desktop && ground(mode, s) != .none }

    /// The settings a window draws with: the waiting words lifted (not over black, the
    /// grey of words to come is too dim), and a pause that lasts as long as the hold.
    static func drawn(_ m: MusicSpec, mode: Mode, palette: [RGBA]) -> MusicSpec {
        var m = m, l = m.lyricsSettings
        var c = l.colors(palette: palette)
        if ground(mode, l) != .black { c.secondary = c.secondary.mixed(RGBA(1, 1, 1), 0.45) }
        l.matchCover = false
        l.text = c.text; l.highlight = c.highlight; l.secondary = c.secondary
        m.lyrics = l
        m.lingerMinutes = max(m.linger, 1)
        return m
    }
}

/// What the menu bar's Lyrics items change.
enum LyricsMenuEdits {
    static let step = 0.1

    static func resize(_ s: inout LyricsSpec, by d: Double) {
        let v = ((s.scale + d) * 100).rounded() / 100
        s.size = min(max(v, LyricsSpec.sizes.lowerBound), LyricsSpec.sizes.upperBound)
    }

    /// Which displays show them is a choice with several, and with one that's hidden: the other may
    /// have been unplugged since, and this is the way to have them back.
    static func offersDisplays(_ s: LyricsSpec, connected: [String]) -> Bool {
        connected.count > 1 || connected.contains { !s.shows(onDisplay: $0) }
    }

    /// Other displays' choices stay, connected or not.
    static func show(_ s: inout LyricsSpec, _ on: Bool, display key: String) {
        var hidden = (s.hiddenDisplays ?? []).filter { $0 != key }
        if !on { hidden.append(key) }
        s.hiddenDisplays = hidden.isEmpty ? nil : hidden
    }
}

// MARK: - Over the lock screen

/// A window-server space above the lock screen. loginwindow covers every normal window, whatever
/// its level, because its own sits in a space with a higher absolute level; SkyLight lets a space
/// be made above it (as the system does for notifications on the lock screen). Private API, looked
/// up by name: anything missing and the feature is simply off. The space goes with the last
/// reference to it.
final class LockScreenSpace {
    private struct API {
        // Connection and level are Int32, a space is 64-bit, errors are CGError.
        let connection: @convention(c) () -> Int32
        let create: @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
        let destroy: @convention(c) (Int32, UInt64) -> Int32
        let setLevel: @convention(c) (Int32, UInt64, Int32) -> Int32
        let show: @convention(c) (Int32, CFArray) -> Int32
        let hide: @convention(c) (Int32, CFArray) -> Int32
        let addWindows: @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

        static let loaded: API? = {
            guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
            func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: type) } }
            guard let connection = find("SLSMainConnectionID", (@convention(c) () -> Int32).self),
                  let create = find("SLSSpaceCreate", (@convention(c) (Int32, Int32, CFDictionary?) -> UInt64).self),
                  let destroy = find("SLSSpaceDestroy", (@convention(c) (Int32, UInt64) -> Int32).self),
                  let setLevel = find("SLSSpaceSetAbsoluteLevel", (@convention(c) (Int32, UInt64, Int32) -> Int32).self),
                  let show = find("SLSShowSpaces", (@convention(c) (Int32, CFArray) -> Int32).self),
                  let hide = find("SLSHideSpaces", (@convention(c) (Int32, CFArray) -> Int32).self),
                  let addWindows = find("SLSSpaceAddWindowsAndRemoveFromSpaces",
                                        (@convention(c) (Int32, UInt64, CFArray, Int32) -> Int32).self)
            else { return nil }
            return API(connection: connection, create: create, destroy: destroy, setLevel: setLevel,
                       show: show, hide: hide, addWindows: addWindows)
        }()
    }

    /// The lock screen's own space is at 300; notifications on it at 400.
    private static let level: Int32 = 400
    /// macOS refused to make one: not tried again this run.
    private static var refused = false
    static var supported: Bool { API.loaded != nil && !refused }

    private let api: API
    private let connection: Int32
    private let id: UInt64

    init?() {
        guard let api = API.loaded, !Self.refused else { return nil }
        self.api = api
        connection = api.connection()
        id = api.create(connection, 1, nil)
        guard id != 0 else { Self.refused = true; return nil }
        guard api.setLevel(connection, id, Self.level) == 0 else {
            Self.refused = true
            _ = api.destroy(connection, id)
            return nil
        }
        _ = api.show(connection, [NSNumber(value: id)] as CFArray)
    }

    /// Move an ordered-in window here, out of the desktop's Spaces (7: every kind of them).
    func take(_ w: NSWindow) {
        guard w.windowNumber > 0 else { return }
        _ = api.addWindows(connection, id, [NSNumber(value: w.windowNumber)] as CFArray, 7)
    }

    deinit {
        _ = api.hide(connection, [NSNumber(value: id)] as CFArray)
        _ = api.destroy(connection, id)
    }
}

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

// MARK: - One display's window

final class LyricsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Where it's put, not where AppKit would move it (below the menu bar).
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class LyricsWindow {
    static let fadeSeconds = 0.6

    let mode: LyricsWindowsPolicy.Mode
    let panel: LyricsPanel
    let view: MusicOverlayView
    /// Lock screen: holds the words' view, clipped to `lockStage`.
    let stage: NSView
    /// Around it: casts the wide shadow, which a clipping view can't.
    let shaded: NSView
    let ground = LyricsGround()
    private var space: LockScreenSpace?

    init(mode: LyricsWindowsPolicy.Mode, screen: NSScreen, space: LockScreenSpace?) {
        self.mode = mode
        self.space = space
        let frame = Self.frame(mode, screen)
        let w = LyricsPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // On every Space; floating, over full-screen apps too (Mission Control hides a transient window).
        w.collectionBehavior = mode == .desktop ? [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            : [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary, mode == .floating ? .transient : .stationary]
        w.ignoresMouseEvents = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isFloatingPanel = mode != .desktop
        // Desktop: just over the live wallpaper, below the desktop's icons. Else above normal
        // windows, below the Dock and the menu bar.
        w.level = mode == .desktop ? Self.desktopLevel : .floating
        w.becomesKeyOnlyIfNeeded = true
        w.hidesOnDeactivate = false
        w.canHide = false
        w.isExcludedFromWindowsMenu = true
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.animationBehavior = .none
        w.tabbingMode = .disallowed
        w.title = "DotStudio Lyrics"
        w.alphaValue = 0

        let box = NSView(frame: CGRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        let host = NSView(frame: box.bounds)
        host.autoresizingMask = [.width, .height]
        host.layer = mode == .floating ? Self.scrim() : ground      // layer-hosting: it fills the view
        host.wantsLayer = true
        if mode == .lockScreen { ground.letThrough() }
        box.addSubview(host)
        let v = MusicOverlayView(frame: box.bounds)
        v.overlay.ambientMotion = false
        v.overlay.overDesktop = true
        v.overlay.drawsGround = false
        // The lock screen hides the display link's window from AppKit at times.
        v.timerBacksLink = mode == .lockScreen
        // (Over the lock screen a window is reported covered though it shows.)
        if mode != .lockScreen {
            v.isCovered = { [weak w] in w.map { $0.isVisible && !$0.occlusionState.contains(.visible) } ?? false }
        }
        let clip = NSView(frame: box.bounds)
        clip.wantsLayer = true
        clip.layer?.masksToBounds = mode == .lockScreen
        clip.addSubview(v)
        let around = NSView(frame: box.bounds)
        around.autoresizingMask = [.width, .height]
        around.wantsLayer = true
        around.addSubview(clip)
        box.addSubview(around)
        w.contentView = box
        w.setFrame(frame, display: false)
        panel = w
        view = v
        stage = clip
        shaded = around
        shade(true)
        place(screen)
    }

    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

    /// The words' own soft shadow: what they're read by over a desktop or the lock screen's
    /// picture. Off with a backdrop behind them.
    private var isShaded = false
    private func shade(_ on: Bool) {
        guard on != isShaded else { return }
        isShaded = on
        let h = panel.frame.height
        // Floating, whatever is under the words has to give way to them; a wallpaper asks for less.
        let k: CGFloat = mode == .floating ? 1 : Self.quiet
        Self.shade(view.overlay, Self.edge, height: h)
        view.overlay.shadowOpacity = on ? Float(k) * Self.shadeOpacity : 0
        let wide = NSShadow()               // the same, round the whole of it, by AppKit's own route
        wide.shadowColor = NSColor(white: 0, alpha: k * CGFloat(Self.shadeOpacity))
        wide.shadowBlurRadius = Self.halo * h
        wide.shadowOffset = .zero
        shaded.shadow = on ? wide : nil
    }

    static func frame(_ mode: LyricsWindowsPolicy.Mode, _ s: NSScreen) -> CGRect {
        mode == .floating ? clearFrame(s) : s.frame
    }

    private static func clearFrame(_ s: NSScreen) -> CGRect {
        LyricsWindowsPolicy.floatingFrame(screen: s.frame, visible: s.visibleFrame, notch: max(s.safeAreaInsets.top, 0))
    }

    /// Follow the display: moved, resized, the Dock elsewhere.
    func place(_ screen: NSScreen) {
        let f = Self.frame(mode, screen)
        if panel.frame != f { panel.setFrame(f, display: false) }
        let all = CGRect(origin: .zero, size: f.size)
        let s = mode == .lockScreen ? LyricsWindowsPolicy.lockStage(f.size) : all
        if stage.frame != s { stage.frame = s }
        // The whole window's size whatever the stage shows of it: type and layout go by it.
        let v = all.offsetBy(dx: -s.minX, dy: -s.minY)
        if view.frame != v { view.frame = v }
        switch mode {
        case .lockScreen: view.overlay.safeInsets = LyricsWindowsPolicy.lockInsets(height: f.height)
        case .desktop:
            let c = Self.clearFrame(screen)
            view.overlay.safeInsets = .init(top: f.maxY - c.maxY, left: c.minX - f.minX, bottom: c.minY - f.minY, right: f.maxX - c.maxX)
        case .floating: break
        }
    }

    /// `canvas`: this display's part of lyrics that span (nil: all of them are here).
    func update(_ music: MusicSnapshot, settings: MusicSpec, canvas: LyricsCanvas? = nil, fps: Float, animated: Bool) {
        if view.maxFrameRate != fps { view.maxFrameRate = fps }
        let l = settings.lyricsSettings, behind = LyricsWindowsPolicy.ground(mode, l)
        ground.span = canvas
        view.overlay.lyricsCanvas = canvas
        ground.set(behind, art: music.artwork, animated: animated)
        shade(behind == .none)
        view.overlay.overDesktop = !LyricsWindowsPolicy.fillsScreen(mode, l)
        view.overlay.update(mode: .lyrics, music: music, settings: settings, animated: animated)
    }

    func open() {
        panel.orderFrontRegardless()        // never activates; still invisible
        space?.take(panel)
        fade(to: 1) {}
    }

    func close(fading: Bool, _ done: @escaping () -> Void = {}) {
        guard fading, panel.isVisible else { remove(); done(); return }
        fade(to: 0) { [self] in remove(); done() }
    }

    private func remove() {
        panel.orderOut(nil)
        panel.contentView = nil             // the frame driver stops with its window
        panel.close()
        space = nil
    }

    private func fade(to a: CGFloat, _ done: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = Self.fadeSeconds
            c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = a
        }, completionHandler: done)
    }

    /// The soft dark edge around whatever is drawn, words and cards alike, and nothing elsewhere:
    /// a close one that outlines the letters and a wide one that beds the line. Radii are shares of
    /// the window's height. (White type on a white page reads at over 4.5:1 — the selftest.)
    static let edge: CGFloat = 0.003, halo: CGFloat = 0.012, shadeOpacity: Float = 1
    /// Its strength on the desktop and the lock screen.
    static let quiet: CGFloat = 0.42

    static func shade(_ l: CALayer, _ radius: CGFloat, height: CGFloat) {
        l.shadowColor = CGColor(gray: 0, alpha: 1)
        l.shadowOpacity = shadeOpacity
        l.shadowRadius = radius * height
        l.shadowOffset = .zero
    }

    // MARK: Backdrops — still pictures: nothing to redraw as the words move.

    static let scrimOpacity = 0.10

    /// Black, even across the middle and feathered to nothing at the window's edges.
    private static func scrim() -> CALayer {
        let l = CALayer()
        l.contents = scrimImage
        l.contentsGravity = .resize
        l.magnificationFilter = .linear
        return l
    }

    static let scrimImage: CGImage? = {
        let w = 160, h = 100, feather = 30.0
        var px = [UInt8](repeating: 0, count: w * h * 4)
        func edge(_ i: Int, _ n: Int) -> Double { LyricsEase.smooth(Double(min(i, n - 1 - i)) / feather) }
        for y in 0..<h {
            for x in 0..<w { px[(y * w + x) * 4 + 3] = UInt8((edge(x, w) * edge(y, h) * scrimOpacity * 255).rounded()) }
        }
        return CGDataProvider(data: Data(px) as CFData).flatMap {
            CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }()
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
