//  DotSaverView.swift — the universal screensaver. Renders whichever preset is
//  marked active in the shared library, and live-reloads when that changes.
//
//  The host makes one view per display. Each finds its display (window → screen →
//  NSScreenNumber → the display's UUID, DisplayIdentity) and plays that display's own style
//  when it has one (Library.displayStyles), else the lineup every display shares.
//  When the display is in a span group of the connected setup (Library.displaySetups, #5) whose
//  screensaver spans, it draws its part of one picture across the group instead (resolveSpan).
//
//  Settings › Displays can make a display's screensaver a solid colour, a still picture or off
//  (Library.screensaverContent): a colour or a picture is drawn once and then HELD — no frames,
//  the host's timer down to one tick a second for the polls (holdsFrame); off draws nothing at
//  all (this view's black). Where music shows (MusicPlacement, Library.musicRole): on the music
//  display as before; on the others its backdrop or the album art continuing as their part of one
//  picture (MetalRenderer.musicSpan), black, or nothing (they keep playing).

import ScreenSaver
import MetalKit
import QuartzCore
import IOKit.ps
import notify

@objc(DotSaverView)
final class DotSaverView: ScreenSaverView {
#if DOTSTUDIO_PERF
    private let store = SharedStore(role: .app)      // tools/perf: its temp DOTSTUDIO_STORE_DIR
#else
    private let store = SharedStore(role: .saver)
#endif
    private var metalView: MTKView?
    /// The view's CAMetalLayer: each frame draws straight into it (MetalRenderer.draw(to:)).
    private var metalLayer: CAMetalLayer?
    private var renderer: MetalRenderer?
    private var activeID: UUID?
    private var lastModified: FileStamp?
    /// library.json as last decoded, by its stamp: reload() runs every second (rotation and
    /// schedule follow the clock) but decodes only when the file changed.
    private var libraryCache: (stamp: FileStamp, load: SharedStore.LibraryLoad)?
    private lazy var libraryPath = store.libraryURL.path
    private var lastReload: CFTimeInterval = 0
    /// signal-values.json (Shared/Signals): the app's When-rule lease, re-read (one stat) each
    /// reload. The saver never fetches or decides — it plays what the lease says until it runs out.
    private lazy var signalFeed = SignalFeed(baseDir: store.baseDir)
    /// The When rule reload() last played by (nil = the lineup): a change crossfades.
    private var shownRuleID: UUID?
    private var renderScale: CGFloat = 1   // Library.renderScale (1 = full Retina)
    private var presetFPS = 30             // active preset's fps, before power clamps
    private var stepFPS: Double?           // the rate it steps its own time at (FramePacing.steppedFPS)
    private var lastFrameAt = CACurrentMediaTime()
    private var idleWatchdog: Timer?
    /// Each frame's presentation time on the grid of the frame interval (FrameGrid): the scene
    /// time advances by exactly one interval a frame, and displays at the same rate agree.
    private var frameGrid = FrameGrid()
    /// Frame-timing diagnostics (debug.enabled, or DOTSTUDIO_DIAG=1): see noteFrame.
    private var diag = FrameDiag()

    // Music: what's playing (music.json, written by the app), presented over whatever style
    // plays (MusicPresentation — the same decision the wallpaper and the app's previews make):
    // MusicOverlayView draws the foreground at native resolution above the Metal view, the
    // renderer the Full Screen backdrop. Built and torn down with the Metal stack.
    private var musicFeed: MusicFeed?
    private var musicOverlay: MusicOverlayView?
    private var musicSettings = MusicSpec()
    private var lastMusicTick: CFTimeInterval = 0
    private var shownPreset: Preset?           // what reload() last applied (a legacy Now Playing style?)
    private var shownSource: SourceSpec?
    /// The display this view plays on, for its own style (Library.displayStyles): resolved from
    /// the window's screen, which the host may only attach after init — so re-checked on every
    /// frame until known, then each reload (~1 Hz) and when the view moves windows. nil = not
    /// known yet, or the System Settings thumbnail (which shows the shared lineup).
    private var displayNumber: CGDirectDisplayID?
    private var displayKey: String?
    /// The view's screen has been looked at (resolveDisplay), whatever it said.
    private var displayChecked = false
    /// The first style waits for the view's screen (so a display with a style of its own never
    /// loads the shared one first) — at most `firstLoadWait` after the stack was built.
    private var firstLoadPending = false
    private var builtAt: CFTimeInterval = 0
    private static let firstLoadWait: CFTimeInterval = 0.5
    private var fadedIn = false                // the Metal view has started fading in (fadeInIfDrawn)
    /// Spanning (#5): this display is in a span group of the connected setup with its screensaver
    /// spanned — the layout (every member's part). nil = per display.
    private var spanLayout: SpanLayout?
    private var spanKey: String?

    /// What this display's screensaver shows (Settings › Displays): a style (the usual path), a
    /// colour or a picture (DisplayStill), or off (nothing drawn: this view's black).
    private var content: DisplayContent = .style(nil)
    /// Music placement on this desk: this display's part (Library.musicRole), the music
    /// display's own settings (they decide when music shows), and what the others do.
    private var musicRole: MusicRole = .foreground(MusicSpec(), span: nil)
    private var musicKeySpec = MusicSpec()
    private var musicOthers: MusicPlacement.Others = .keepPlaying
    /// The desk places music on one display (Library.musicDisplayKey): a `.foreground` role is
    /// then that display's alone — a span group it shares with others doesn't carry music (#9).
    private var musicPlaced = false
    /// Frames drawn since what's on screen last changed (a new style or source, a resize, a music
    /// backdrop): a held display draws until there is one, then stops.
    private var framesSinceChange = 0
    /// Keep drawing until then whatever holds (a crossfade, a time-base switch).
    private var drawUntil: CFTimeInterval = 0
    /// A crossfade or backdrop ease was running at the last tick (its end draws one more frame).
    private var wasBusy = false

    /// Every live instance in this host process. The host leaks instances (see
    /// teardownMetalStack), so each new activation sweeps the previous ones.
    private static var instances = NSHashTable<DotSaverView>.weakObjects()

    /// Short id for log attribution across leaked instances.
    private let logID = String(UUID().uuidString.prefix(4))

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        // The System Settings thumbnail doesn't need full frame rate.
        animationTimeInterval = 1.0 / (isPreview ? 10.0 : 30.0)
        store.debug("=== [\(logID)] commonInit \(Date()) bounds=\(bounds) isPreview=\(isPreview) ===")

        // A new activation means every earlier instance is a dead husk the host
        // will never drive again (it neither stops nor releases them). Sweep their
        // GPU stacks now — this runs while the process is guaranteed awake, unlike
        // a timer, which App Nap suspends the moment the saver is dismissed.
        for old in DotSaverView.instances.allObjects where old !== self && old.isStale {
            store.debug("[\(logID)] sweeping stale instance [\(old.logID)]")
            old.teardownMetalStack()
        }
        DotSaverView.instances.add(self)

        buildMetalStack()
        // Last-resort cleanup for the final activation (no successor to sweep it).
        // App Nap may delay this timer, but it fires whenever the process next runs.
        idleWatchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.metalView != nil, self.isStale else { return }
            self.store.debug("[\(self.logID)] idle watchdog — no frames for 5s, tearing down")
            self.teardownMetalStack()
        }
        idleWatchdog?.tolerance = 1   // a housekeeping check: let macOS coalesce its wake-ups
    }

    /// True when the host has stopped driving this view. 2s ≈ two poll periods —
    /// a new activation always means the previous one stopped, so err eager.
    private var isStale: Bool { CACurrentMediaTime() - lastFrameAt > 2 }

    /// On dismissal the host detaches leaked views from their window (observed:
    /// teardown sees window=nil superview=nil) without ever calling stopAnimation.
    /// That detach is the reliable, immediate teardown signal — event-driven, so
    /// App Nap can't delay it the way it delays the watchdog timer.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            store.debug("[\(logID)] detached from window — tearing down Metal stack")
            teardownMetalStack()
        } else if metalView != nil {
            reload(force: false)          // a new window may be on another display: its own style
        }
    }

    /// Re-read which display this view is on; true when its key changed (a different style
    /// may belong here — reload cuts to it).
    private func resolveDisplay() -> Bool {
#if DOTSTUDIO_PERF
        if let k = perfDisplayKey {
            displayChecked = true
            guard k != displayKey else { return false }
            displayKey = k
            return true
        }
#endif
        let number: CGDirectDisplayID? = isPreview ? nil : (window?.screen).flatMap(DisplayIdentity.displayID)
        if window?.screen != nil { displayChecked = true }
        // (Asked again even on the same display: identical monitors are told apart by where they
        // stand, so its key can change when another one goes or they are rearranged. One the
        // screens don't list just now keeps the key it had.)
        if let number, number == displayNumber, SaverScreens.current().keys[number] == nil { return false }
        displayNumber = number
        let key = number.flatMap { SaverScreens.key($0) }
        guard key != displayKey else { return false }
        displayKey = key
        store.debug("[\(logID)] display \(number.map(String.init) ?? "-") key=\(key ?? "-")")
        return true
    }

    /// Create the MTKView + renderer. Split out of commonInit because the whole
    /// stack is torn down in stopAnimation() and rebuilt in startAnimation() —
    /// see the host-leak note there.
    private func buildMetalStack() {
        guard metalView == nil else { return }
        let view = MTKView(frame: bounds)
        view.autoresizingMask = [.width, .height]
        view.framebufferOnly = true
        // The screensaver host doesn't run MTKView's display link, so we drive
        // each frame manually from animateOneFrame().
        view.enableSetNeedsDisplay = false
        view.isPaused = true
        // We size the drawable ourselves so Library.renderScale can trade
        // resolution for battery/VRAM (see syncDrawableSize()).
        view.autoResizeDrawable = false
        view.colorPixelFormat = .bgra8Unorm
        view.layer?.isOpaque = true
        // Cap the CAMetalLayer drawable pool. Left uncapped it grew to ~13 in-flight
        // drawables (~33 MB each at 2× Retina ≈ 430 MB); the render loop only needs a
        // couple. 3 gives headroom for the frame WindowServer is compositing plus the
        // 2 we allow in flight (see MetalRenderer.inFlight), without over-allocating.
        if let metalLayer = view.layer as? CAMetalLayer {
            metalLayer.maximumDrawableCount = 3
            self.metalLayer = metalLayer
        }
        // fastStart: the renderer never waits on a shader compile (the first start after an
        // update used to sit ~3.5 s on the desktop while fx_fragment compiled, before this view
        // existed). It builds its pipelines from the app's archive (Shared/PipelineArchive.swift)
        // in milliseconds; without a current one they compile in the background and frames are
        // skipped until they exist. Hidden until it draws (fadeInIfDrawn).
        guard let r = MetalRenderer(pixelFormat: view.colorPixelFormat, store: store, pipelines: .fastStart) else {
            store.debug("MetalRenderer init returned nil — black screen")
            return
        }
        r.loadsMediaAsync = true        // a picture decodes off the thread every display draws on
        view.device = r.device
        view.delegate = r
        view.alphaValue = 0
        fadedIn = false
        renderer = r
        metalView = view
        addSubview(view)
        // The music foreground sits above the (often reduced-resolution) Metal view so its
        // type stays crisp. The feed is polled ~1 Hz from animateOneFrame (a stat, plus a
        // decode only when music.json changes).
        let feed = MusicFeed(baseDir: store.baseDir)
        feed.poll()
        musicFeed = feed
        r.reduceMotion = MusicOverlayLayer.systemReduceMotion
        r.setMusic(feed.snapshot)
        let ov = MusicOverlayView(frame: bounds)
        addSubview(ov, positioned: .above, relativeTo: view)
        musicOverlay = ov
        store.debug("renderer ready, store base=\(store.baseDir.path)")
        if isPreview || window?.screen != nil {
            reload(force: true)
        } else {
            firstLoadPending = true         // animateOneFrame loads it once the screen is known
            builtAt = CACurrentMediaTime()
        }
    }

    override func startAnimation() {
        super.startAnimation()
        buildMetalStack()   // rebuild after a stopAnimation() teardown
    }

    override func stopAnimation() {
        super.stopAnimation()
        // Belt-and-suspenders: observed macOS 15 never actually calls this on
        // dismissal (the idle watchdog is the reliable path), but if it ever does,
        // tear down immediately.
        store.debug("stopAnimation — tearing down Metal stack")
        teardownMetalStack()
    }

    /// Free everything GPU-sized. The legacyScreenSaver host on macOS 14+/15 leaks
    /// every DotSaverView it creates (one per display per activation) without
    /// stopping it — each pinned a CAMetalLayer drawable pool, two full-res
    /// ping-pong textures, and the planet textures (~200-560 MB per activation;
    /// observed 5 GB after two days). After teardown a leaked view is a hollow
    /// shell; buildMetalStack() restores everything in ~100 ms if we're revived.
    private func teardownMetalStack() {
        guard metalView != nil else { return }
        store.debug("[\(logID)] teardown: window=\(window == nil ? "nil" : "alive") superview=\(superview == nil ? "nil" : "alive")")
        metalView?.delegate = nil
        metalView?.releaseDrawables()      // force the CAMetalLayer pool free NOW
        metalView?.removeFromSuperview()
        metalView = nil
        metalLayer = nil
        renderer = nil
        libraryCache = nil
        frameGrid.reset()
        diag = FrameDiag()
        // The overlay holds artwork bitmaps and the feed a decoded cover: a leaked husk keeps neither.
        musicOverlay?.removeFromSuperview()
        musicOverlay = nil
        musicFeed = nil
        MusicArtwork.purge()           // process-wide scaled-cover cache (the host outlives us)
        MusicScrim.purge()             // …and the corner's scrim bitmaps
        MusicText.purge()              // …and the song text's typesetters
        // The clocks' type atlas and the weather pipelines are shared by every view on every
        // display: freed once the last live one goes (a view still drawing would rebuild them).
        if !DotSaverView.instances.allObjects.contains(where: { $0 !== self && $0.metalView != nil }) {
            TextAtlas.purge()
            BounceLogo.purge()
            WeatherLink.purge()
            FXPipelines.purge()
        }
        shownPreset = nil
        shownSource = nil
        spanLayout = nil
        spanKey = nil
        content = .style(nil)
        framesSinceChange = 0
        drawUntil = 0
        wasBusy = false
        activeID = nil
        lastModified = nil
        displayNumber = nil
        displayKey = nil
        displayChecked = false
        firstLoadPending = false
        // The leaked window is hidden, so nothing else commits our layer removal
        // to the render server — without a flush WindowServer keeps the drawable
        // IOSurfaces pinned in this process forever.
        CATransaction.flush()
    }

    /// library.json: one stat, and a decode only when it changed since the last read.
    private func readLibrary() -> (FileStamp?, SharedStore.LibraryLoad) {
        guard let stamp = FileStamp(path: libraryPath) else {
            libraryCache = nil
            return (nil, store.loadLibrary())          // .missing (or a file that just appeared)
        }
        if let c = libraryCache, c.stamp == stamp { return (stamp, c.load) }
        let load = store.loadLibrary()
        libraryCache = (stamp, load)
        // (there, but not readable just now: asked again next time)
        if case .corrupt(backup: nil) = load { libraryCache = nil }
        return (stamp, load)
    }

    private func reload(force: Bool) {
        lastReload = CACurrentMediaTime()
        let (mod, load) = readLibrary()
        let lib: Library
        switch load {
        case .loaded(let l) where !l.presets.isEmpty:
            lib = l
        case .corrupt:
            // A backup was made by loadLibrary(). Keep rendering the last-good
            // preset; only fall back to the gradient if nothing was ever applied.
            if activeID == nil {
                store.debug("reload: library CORRUPT with nothing applied — gradient fallback")
                renderer?.apply(Preset(name: "Default"), source: SourceSpec())
            }
            return
        default:   // .missing, or decoded but zero presets
            if force {
                store.debug("reload: library MISSING/empty at \(store.libraryURL.path) — gradient fallback")
                renderer?.apply(Preset(name: "Default"), source: SourceSpec())
            }
            return
        }
        renderScale = CGFloat(lib.renderScale ?? 1)   // picked up next frame by syncDrawableSize
        let moved = resolveDisplay()
        // The connected displays, from the process-wide cache (SaverScreens): every view on every
        // display reloads each second, and each used to ask CoreGraphics about every screen
        // several times over (~4·N² lookups a second, bunched on the shared main thread).
        let screens = SaverScreens.current()
        let connected = screens.connected
        let key = isPreview ? nil : displayKey
        // What this display's screensaver shows (Settings › Displays): a style, a colour, a
        // picture or off; a span covering the screensaver decides it for its members.
        let nextContent: DisplayContent = key.map { lib.screensaverContent(display: $0, connected: connected) } ?? .style(nil)
        // Music on this display: its own Off / Compact / Full Screen (Settings › Displays ›
        // Customise each display), else the shared setting. A spanned display has no overrides
        // (DisplaySetup.effective): the span's own rule — the foreground on one display — applies.
        // Where the desk places music on one display, the others do what the placement says
        // (Library.musicRole); placed nowhere (the default) every display is `.foreground`.
        musicSettings = lib.musicSpec(display: key, connected: connected)
        musicRole = key == nil ? .foreground(musicSettings, span: nil)
            : lib.musicRole(display: key, displays: screens.displays)
        musicOthers = lib.musicPlacement(connected: connected).others
        let placedKey = isPreview ? nil : lib.musicDisplayKey(displays: screens.displays)
        musicPlaced = placedKey != nil
        musicKeySpec = placedKey.map { lib.musicSpec(display: $0, connected: connected) } ?? musicSettings
        if case .foreground(let spec, _) = musicRole { musicSettings = spec }
        let musicSpans: Bool
        switch musicRole {
        case .backdrop, .artwork: musicSpans = true
        case .foreground(_, let sp): musicSpans = sp != nil && musicOthers == .backdrop
        case .keepPlaying, .off: musicSpans = false
        }
        renderer?.musicLingerMinutes = (musicSpans || musicRole == .off ? musicKeySpec : musicSettings).linger
        signalFeed.poll()
        let now = Date()
        let live = signalFeed.state
        // A span group of the connected displays that spans the screensaver: this view draws its
        // display's part of one picture (every member's saver solves the same layout from the same
        // library.json and screens), on the wall clock so the parts agree.
        let span = resolveSpan(lib, displays: screens.displays)
        var target = Playback.effectivePreset(in: lib, now: now, display: displayKey, connected: connected, live: live)
        var source = lib.source
        let still = span == nil ? DisplayStill.play(nextContent, store: store) : nil
        if let span {
            target = SpanHosting.style(span, in: lib, fallback: Playback.effectivePreset(in: lib, now: now, display: nil, live: live))
        } else if let still {
            target = still.preset
            source = still.source
        }
        // Match Screensaver: the same wall-clock time base as a wallpaper that follows us. A span,
        // or music's backdrop continuing across the desk, is always on the wall clock (one set,
        // not two: a switch crossfades the style for a second).
        let base: MetalRenderer.TimeBase = span != nil || musicSpans ? .wallClock : lib.rendererTimeBase
        if let r = renderer, r.timeBase != base {
            if r.hasDrawnFrame { drawUntil = max(drawUntil, CACurrentMediaTime() + 1.2) }   // its 1 s crossfade
            r.timeBase = base
        }
        if renderer?.span != span?.slice { renderer?.span = span?.slice; framesSinceChange = 0 }
        let spanMoved = span?.layout != spanLayout
        spanLayout = span?.layout
        let contentMoved = nextContent != content
        content = nextContent
        if nextContent == .off {
            // Off: nothing drawn (macOS runs the screensaver on every display; black is our off).
            if contentMoved { showOff() }
            activeID = nil
            shownPreset = nil
            shownSource = nil
            lastModified = mod
            updateInterval()
            updateMusic(animated: false)
            return
        }
        let ownStyle = still != nil || (span == nil && lib.pinnedPreset(display: displayKey, connected: connected) != nil)
        let ruleID = ownStyle ? nil : lib.activeRule(live: live, now: now)?.rule.id
        let ruleMoved = ruleID != shownRuleID
        shownRuleID = ruleID
        // A different display (its own style, or back to the shared one) cuts; same style, nothing.
        let changed = force || target.id != activeID || mod != lastModified || spanMoved || contentMoved
        if force { store.debug("reload active=\(target.name) effects=\(target.effects.count) sourceKind=\(source.kind.rawValue)") }
        if changed {
            // Crossfade on rotation/schedule switches; hard cut on first load and edits.
            // (A When rule starting or ending is automatic too.)
            let automatic = (lib.rotation?.enabled ?? false) || (lib.schedule?.enabled ?? false) || ruleMoved || ruleID != nil
            let fade = !force && !moved && target.id != activeID && automatic
            if target.id != activeID {
                store.debug("[\(logID)] showing \(target.name) on display \(displayKey ?? "-")\(fade ? " (fade)" : "")")
            }
            activeID = target.id
            lastModified = mod
            if let la = lib.locationLat, let lo = lib.locationLon {
                renderer?.location = (la, lo)
            }
            let fadeDuration = lib.rotation?.transitionSeconds ?? 1.5   // schedule-only flips get a default fade
            if fade, fadeDuration > 0 {
                renderer?.transition(to: target, source: source, duration: fadeDuration)
                drawUntil = max(drawUntil, CACurrentMediaTime() + fadeDuration + 0.1)
            } else {
                renderer?.apply(target, source: source)
            }
            // the style's own rate (Auto: the limit), never above Power Saving's limit
            presetFPS = target.playFPS(limit: lib.frameRate ?? 120)
            stepFPS = FramePacing.steppedFPS(target)
            frameGrid.reset()
            // A held display draws again only when what it shows changed (any library edit
            // re-applies; the same colour or picture again keeps its frame up).
            if force || target != shownPreset || source != shownSource || spanMoved || contentMoved { framesSinceChange = 0 }
            updateInterval()
            shownPreset = target
            shownSource = source
            // A new style or a library edit (Show music, corner, backdrop, linger): re-present.
            updateMusic(animated: !force)
        }
    }

    /// The screensaver turned off on this display: the Metal view fades out over this view's
    /// black and nothing more is drawn; music shows nothing here either.
    private func showOff() {
        store.debug("[\(logID)] display \(displayKey ?? "-") off: black")
        if let mv = metalView, mv.alphaValue > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = DotSaverView.fadeInSeconds
                mv.animator().alphaValue = 0
            }
        }
        fadedIn = false
        renderer?.setMusicBackdrop(.none, animated: false)
        renderer?.musicSpan = nil
    }

    // MARK: Spanning (#5)

    /// This display's span, if the connected setup has a group covering the screensaver that has
    /// it and can be drawn now (SpanHosting.saverSpan: re-keyed for members back under a new UUID,
    /// solved on the connected displays from NSScreen + CGDisplayScreenSize — all the sandbox can
    /// see, and all it needs). A member unplugged spans what's left; one display left plays per
    /// display; a wallpaper-only group never spans the screensaver.
    private func resolveSpan(_ lib: Library, displays: [SpanDisplay]) -> SpanHostPlan? {
        guard !isPreview, let key = displayKey, let plan = SpanHosting.saverSpan(lib, key: key, displays: displays) else {
            if spanKey != nil { store.debug("[\(logID)] span off: per display") }
            spanKey = nil
            return nil
        }
        if spanKey != plan.groupID.uuidString {
            spanKey = plan.groupID.uuidString
            store.debug("[\(logID)] spanning \(plan.layout.members.count) displays: this one \(plan.slice.rect), music on \(plan.layout.musicKey ?? "-")")
        }
        return plan
    }

    // MARK: Rotation

    /// Which preset belongs on screen right now (see Shared/Playback.swift, which the
    /// app also uses so the gallery always shows what the saver will play).
    static func effectivePreset(in lib: Library, now: Date, live: SignalState?) -> Preset {
        Playback.effectivePreset(in: lib, now: now, live: live)
    }

    // MARK: Music

    /// ~1 Hz: re-read music.json if it changed, hand new artwork to the renderer, and
    /// present it (progress, times, music starting or stopping, linger expiry).
    private func musicTick() {
        guard let feed = musicFeed else { return }
        if feed.poll() { renderer?.setMusic(feed.snapshot) }
        updateMusic(animated: true)
    }

    /// What MusicPresentation says belongs on screen now: the overlay's mode, and the
    /// renderer's Full Screen backdrop (which eases in and out on its own) — as this display's
    /// part in the desk's music placement says (musicRole → MusicRole.hostPlan, the wallpaper's rule too):
    ///   • foreground: music on every display — as before (on a span, the foreground on one
    ///     member); music placed on this display — its own foreground and backdrop whatever span
    ///     it is in (#9), the backdrop continuing onto the others only when they show it;
    ///   • backdrop / artwork: no foreground; while music shows on the music display, its living
    ///     art (in that display's layout) / the album art blurred, as this display's part;
    ///   • off: black while music shows; keepPlaying: no music here.
    private func updateMusic(animated: Bool) {
        guard let ov = musicOverlay?.overlay, let feed = musicFeed, let r = renderer else { return }
        let snap = feed.snapshot
        // Music shows on the music display now (its own settings: visible, the linger, not Off).
        let shown = MusicPresentation.resolve(settings: musicKeySpec, music: snap, preset: nil)
        let own = MusicPresentation.resolve(settings: musicSettings, music: snap, preset: shownPreset)
        let plan = content == .off ? MusicHostPlan(presentation: .none)
            : musicRole.hostPlan(own: own, shown: shown, placed: musicPlaced, others: musicOthers,
                                 legacyScene: shownPreset?.musicScene != nil) { p in
                guard let l = spanLayout, let key = displayKey else { return p }
                return SpanGeometry.presentation(p, member: key, layout: l)
            }
        let p = plan.presentation, mspan = plan.musicSpan, unspanned = plan.unspanned
        if r.musicSpan != mspan { r.musicSpan = mspan; framesSinceChange = 0 }
        if r.musicUnspanned != unspanned { r.musicUnspanned = unspanned; framesSinceChange = 0 }
        if r.musicBackdrop != p.backdrop { framesSinceChange = 0 }
        r.setMusicBackdrop(p.backdrop, animated: animated)
        ov.lyricsCanvas = p.overlay == .lyrics && !musicPlaced
            ? displayKey.flatMap { spanLayout?.lyricsCanvas(for: $0, insets: SpanLayout.edges(desktop: false)) } : nil
        ov.update(mode: p.overlay, music: snap, settings: musicSettings, animated: animated)
        if framesSinceChange == 0 { updateInterval() }   // a held display draws again
    }

    // MARK: Holding still frames

    /// Nothing on this display moves: a colour or a picture (with no backdrop that moves behind
    /// music), black behind music, or off. It draws until a frame of what's there now is up,
    /// then holds it — no frames, the host's timer at one tick a second for the polls.
    private var holdsFrame: Bool {
        if content == .off { return true }
        guard let r = renderer else { return false }
        switch r.musicBackdrop {
        case .black: return true
        case .none, .veil: return shownPreset.map(DisplayStill.isStill) ?? false
        case .albumArt, .artwork: return false
        }
    }

    /// Whether this tick draws: always, unless the display holds and has its frame up (a
    /// crossfade or a backdrop ease plays out first, and its end is drawn).
    private func shouldDraw(_ now: CFTimeInterval, _ r: MetalRenderer) -> Bool {
        if content == .off { return false }
        let busy = now < drawUntil || r.musicBackdropEasing(at: now)
        defer { wasBusy = busy }
        if wasBusy && !busy { framesSinceChange = 0 }     // the end state, exactly
        guard holdsFrame else { return true }
        return busy || framesSinceChange == 0
    }

    /// Holding its frame now (tools/perf; the interval).
    private var holding: Bool { holdsFrame && (content == .off || framesSinceChange > 0) && !wasBusy }

    // MARK: Frame pacing (preview + power aware)

    /// What power allows the saver right now (re-read ~1 Hz from animateOneFrame).
    struct PowerBudget: Equatable {
        /// Most frames per second (the preset's own fps can be lower).
        var maxFPS: Double
        /// Most rendered pixels per native pixel, per axis; the user's Quality can be lower.
        var maxScale: CGFloat

        /// Plugged in: the preset's fps at the user's Quality.
        static let ac = PowerBudget(maxFPS: .infinity, maxScale: 1)
        /// On battery: 24 fps (an exact 5 refreshes on 120 Hz ProMotion; 20 on a 60 Hz panel —
        /// see divisorFPS) at 0.6× native.
        static let battery = PowerBudget(maxFPS: 24, maxScale: 0.6)
        /// Low Power Mode: 15 fps at half resolution (a crisp 2× nearest-neighbour upscale); a
        /// style stepped at 24 fps (Bloom) draws 12, every other step (effectiveInterval).
        static let lowPower = PowerBudget(maxFPS: 15, maxScale: 0.5)
        /// The System Settings thumbnail: 10 fps, small fixed scale — it's a few hundred points.
        static let preview = PowerBudget(maxFPS: 10, maxScale: 0.35)
    }

    /// The budget in force, set by updateInterval (the drawable follows on the next frame).
    private var budget = PowerBudget.ac

    private func currentBudget() -> PowerBudget {
        if isPreview { return .preview }
        if DotSaverView.lowPowerMode() { return .lowPower }
        if DotSaverView.onBattery() { return .battery }
        return .ac
    }

    /// Set only on a change: the host re-reads it (and may re-arm its timer) on every set.
    /// Also re-reads the power budget, so plugging in or unplugging mid-run takes effect
    /// within a second (fps here, resolution in syncDrawableSize on the next frame).
    private func updateInterval() {
        let b = currentBudget()
        if b != budget {
            store.debug("[\(logID)] power budget fps≤\(b.maxFPS) scale≤\(b.maxScale)")
            budget = b
        }
        let iv = effectiveInterval()
        if iv != animationTimeInterval { animationTimeInterval = iv }
    }

    /// The preset's fps within the power budget, always an exact divisor of THIS view's display
    /// refresh (FramePacing.saverRate): an Auto style plays 60 on a 60 Hz panel beside 120 on a
    /// ProMotion one — never a 120 fps timer on 60 Hz, which backed the drawables up and blocked
    /// the main thread every display shares. A style that steps its own time (Bloom's 24 fps)
    /// follows the live wallpaper's rule (FramePacing.rate): 24 on 120 Hz, 30 on 60 Hz, and under
    /// a budget below its step rate a whole fraction of it that divides the refresh (12).
    private func effectiveInterval() -> TimeInterval {
        // A held frame: one tick a second (the library / music / power polls), never a draw.
        if holding { return 1 }
#if DOTSTUDIO_PERF
        if Self.legacyPacing {                       // tools/perf A/B: the 1.7.1 rule
            var fps = Double(max(presetFPS, 1))
            if let step = stepFPS {
                fps = FramePacing.rate(target: min(fps, budget.maxFPS), step: step, refresh: refreshRate)
            } else if budget.maxFPS < fps {
                fps = DotSaverView.divisorFPS(target: budget.maxFPS, refresh: refreshRate)
            }
            return 1.0 / fps
        }
#endif
        return 1.0 / FramePacing.saverRate(target: Double(max(presetFPS, 1)), budget: budget.maxFPS,
                                           step: stepFPS, refresh: refreshRate)
    }

    /// The display's refresh rate (120 on ProMotion, 60 on most externals).
    private var refreshRate: Double {
#if DOTSTUDIO_PERF
        if let r = perfRefresh { return r }
#endif
        return Double((window?.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60)
    }

    /// The exact divisor of `refresh` at or under `target` (FramePacing.divisorAtMost): every
    /// frame is held for the same number of refreshes (24 on 120 Hz, 20 on 60 Hz).
    static func divisorFPS(target: Double, refresh: Double) -> Double {
        FramePacing.divisorAtMost(target: target, refresh: refresh)
    }

#if DOTSTUDIO_PERF
    /// tools/perf: the display refresh this view paces for (two views, simulated 60 and 120 Hz).
    var perfRefresh: Double?
    /// tools/perf: DOTSTUDIO_SAVER_LEGACY=1 restores 1.7.1's pacing — no refresh snapping
    /// plugged in, blocking draws, time from the encode — for a before/after in one binary.
    static let legacyPacing = ProcessInfo.processInfo.environment["DOTSTUDIO_SAVER_LEGACY"] == "1"
    /// tools/perf: every tick (host time, drew, the frame's t, the tick's wall time on this thread).
    var perfTicks: [(at: Double, drawn: Bool, t: Double, call: Double)] = []
    var perfSkipped: Int { renderer?.skippedFrames ?? 0 }
    var perfRenderer: MetalRenderer? { renderer }
    /// tools/perf: the display this view plays on (several views on one real screen).
    var perfDisplayKey: String?
    var perfHolding: Bool { holding }
    var perfContent: DisplayContent { content }
    var perfMusicRole: MusicRole { musicRole }
    var perfOverlay: MusicOverlayLayer? { musicOverlay?.overlay }
    var perfMusicFeed: MusicFeed? { musicFeed }
    var perfMetalAlpha: CGFloat { metalView?.alphaValue ?? -1 }
#endif

    /// DEV/perf only: DOTSTUDIO_SAVER_FORCE=battery|lowpower|ac pins the power state, to
    /// measure the battery budget on a Mac that's plugged in (tools/perf/run.sh saver).
    private static let forced: String? = {
#if DOTSTUDIO_PERF || DEBUG
        return ProcessInfo.processInfo.environment["DOTSTUDIO_SAVER_FORCE"]?.lowercased()
#else
        return nil
#endif
    }()

    private static func lowPowerMode() -> Bool {
        if let f = forced { return f == "lowpower" }
        return ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// The power-source change notification, checked with notify_check (a read of shared
    /// memory) so the 1 Hz power check asks IOKit (an IPC to powerd) only after a change.
    /// -1 = registration failed: ask every time, as before.
    private static let powerToken: Int32 = {
        var t: Int32 = 0
        return notify_register_check(kIOPSNotifyPowerSource, &t) == NOTIFY_STATUS_OK ? t : -1
    }()
    private static var lastOnBattery: Bool?

    /// True when running on battery. Defensive: any failure reads as AC power.
    private static func onBattery() -> Bool {
        if let f = forced { return f == "battery" }
        if powerToken >= 0, let last = lastOnBattery {
            var changed: Int32 = 0
            if notify_check(powerToken, &changed) == NOTIFY_STATUS_OK, changed == 0 { return last }
        }
        let v = readOnBattery()
        lastOnBattery = v
        return v
    }

    private static func readOnBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        for src in sources {
            if let desc = IOPSGetPowerSourceDescription(snapshot, src)?.takeUnretainedValue() as? [String: Any],
               let state = desc[kIOPSPowerSourceStateKey] as? String {
                return state == kIOPSBatteryPowerValue
            }
        }
        return false
    }

    override func animateOneFrame() {
        // Pool the whole tick: the reload poll (file read + JSON decode) also
        // allocates autoreleased objects, and the host never drains for us.
        autoreleasepool {
            // The leaky host keeps driving detached views after dismissal. Never
            // render — and above all never REBUILD the Metal stack — without a
            // window, or every dismissed activation stays resident forever.
            guard window != nil else {
                teardownMetalStack()   // no-op if already down
                return
            }
            lastFrameAt = CACurrentMediaTime()
            if metalView == nil { buildMetalStack() }   // revive after a teardown
            guard let mv = metalView else { return }
            if mv.frame.size != bounds.size { mv.frame = bounds }   // catch up if we started 0×0
            if let ov = musicOverlay, ov.frame.size != bounds.size { ov.frame = bounds }
            syncDrawableSize()
            if lastFrameAt - lastMusicTick >= 1 {
                lastMusicTick = lastFrameAt
                musicTick()                                         // music.json ~1×/sec (a stat)
            }
            // ~1×/sec whatever the frame rate (it was every 30th frame: 4×/sec at 120 fps):
            // a stat of library.json, a decode only after an edit, the rotation/schedule clock.
            // Until the display is known (the host attaches the window after init), check every
            // frame, so a display with a style of its own never shows the shared one first.
            if firstLoadPending {
                // The first style, once the screen is known (or after a short wait for a view
                // whose screen never resolves, which then plays the shared lineup).
                guard window?.screen != nil || lastFrameAt - builtAt > Self.firstLoadWait else { return }
                firstLoadPending = false
                reload(force: true)
            } else if lastFrameAt - lastReload >= 1 || (!displayChecked && !isPreview && window?.screen != nil) {
                reload(force: false)
                updateInterval()                                    // track battery/power changes
            }
            // Straight into the layer: the same frame MTKView.draw() → draw(in:) made, without
            // its render pass descriptor and drawable bookkeeping every frame. Never blocking:
            // every display's view draws on this one thread, so a frame with no drawable or
            // in-flight slot free is skipped (the last stays up) rather than waited for, and its
            // time is its place on the frame grid, not when this tick happened to run.
            if let layer = metalLayer, let r = renderer {
                var drawn = false
#if DOTSTUDIO_PERF
                let legacy = Self.legacyPacing
#else
                let legacy = false
#endif
                if !shouldDraw(lastFrameAt, r) {
                    // held (a colour, a picture, black) or off: no frame
                } else if legacy {
                    drawn = r.draw(to: layer)
                } else {
                    let at = frameGrid.time(now: lastFrameAt, interval: animationTimeInterval)
                    drawn = r.draw(to: layer, presentAt: at, waits: false)
                }
                if drawn {
                    framesSinceChange += 1
                    if framesSinceChange == 1, holdsFrame { updateInterval() }   // held: down to 1 tick a second
                }
                noteFrame(drawn: drawn, renderer: r)
            } else {
                mv.draw()
            }
            fadeInIfDrawn()
        }
    }

    // MARK: Frame diagnostics

    /// Per-view frame timing, logged every `FrameDiag.period` seconds when debug.enabled is in the
    /// shared folder (store.debug) or DOTSTUDIO_DIAG=1 is set (NSLog): the display, its refresh,
    /// the rate asked of the host, the mean / max interval between drawn frames, the longest
    /// tick on the shared main thread, and the frames skipped rather than blocked on.
    struct FrameDiag {
        static let period: CFTimeInterval = 5
        var since: CFTimeInterval = 0
        var lastDrawn: CFTimeInterval?
        var drawn = 0
        var intervalSum = 0.0
        var intervalMax = 0.0
        var callMax = 0.0
        var skippedBase: Int?
    }

    private static let diagEnv = ProcessInfo.processInfo.environment["DOTSTUDIO_DIAG"] == "1"
    private var diagEnabled: Bool { Self.diagEnv || store.debugEnabled }

    private func noteFrame(drawn: Bool, renderer r: MetalRenderer) {
        let end = CACurrentMediaTime()
#if DOTSTUDIO_PERF
        perfTicks.append((lastFrameAt, drawn, r.lastFrameTime, end - lastFrameAt))
#endif
        guard diagEnabled else { return }
        if diag.since == 0 { diag.since = lastFrameAt; diag.skippedBase = r.skippedFrames }
        diag.callMax = max(diag.callMax, end - lastFrameAt)
        if drawn {
            if let last = diag.lastDrawn {
                let iv = lastFrameAt - last
                diag.intervalSum += iv
                diag.intervalMax = max(diag.intervalMax, iv)
            }
            diag.lastDrawn = lastFrameAt
            diag.drawn += 1
        }
        guard lastFrameAt - diag.since >= FrameDiag.period else { return }
        let n = max(diag.drawn - 1, 1)
        let skipped = r.skippedFrames - (diag.skippedBase ?? r.skippedFrames)
        let line = String(format: "[%@] diag display=%@ refresh=%.0fHz fps=%.1f (style %d, budget %@) drawn=%d "
                          + "interval mean=%.2fms max=%.2fms tick max=%.2fms skipped=%d grid resyncs=%d",
                          logID, displayNumber.map(String.init) ?? "-", refreshRate, 1 / animationTimeInterval,
                          presetFPS, budget.maxFPS.isFinite ? String(format: "%.0f", budget.maxFPS) : "none",
                          diag.drawn, diag.intervalSum / Double(n) * 1000, diag.intervalMax * 1000,
                          diag.callMax * 1000, skipped, frameGrid.resyncs)
        if store.debugEnabled { store.debug(line) } else { NSLog("DotStudio saver %@", line) }
        diag = FrameDiag(since: lastFrameAt, lastDrawn: diag.lastDrawn, skippedBase: r.skippedFrames)
    }

    // MARK: Fade-in

    static let fadeInSeconds: Double = 0.45

    /// The Metal view starts hidden over this view's black and fades in once the renderer has
    /// drawn a frame: never a flash of an empty drawable, and no hitch while pipelines build.
    private func fadeInIfDrawn() {
        guard !fadedIn, content != .off, framesSinceChange > 0, let mv = metalView, renderer?.hasDrawnFrame == true else { return }
        fadedIn = true
        store.debug("[\(logID)] first frame drawn — fading in")
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DotSaverView.fadeInSeconds
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            mv.animator().alphaValue = 1
        }
    }

    /// Black under the Metal view until it fades in (and wherever it doesn't cover).
    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
    }

    /// Manually size the drawable: native pixels × renderScale. With
    /// autoResizeDrawable off this is the single source of truth, and lets the
    /// Quality setting cut VRAM/bandwidth 4× at 0.5 on Retina displays.
    /// The power budget caps it (battery 0.6, Low Power 0.5, the Settings thumbnail 0.35) but
    /// never raises it above the user's own Quality.
    private func syncDrawableSize() {
        guard let mv = metalView, bounds.width > 0, bounds.height > 0 else { return }
        let backing = window?.backingScaleFactor ?? 2
        var capped = budget.maxScale < renderScale
        var scale = capped ? budget.maxScale : renderScale
        // A soft scene's own hint and the 4K pixel cap (Shared/RenderScale.swift, as on the live
        // wallpaper): a moving scene, not behind music's Full Screen backdrop. Upscaled linearly.
        var smooth = false
        if !isPreview, renderScale > 0 {
            let style = RenderScale.Style(shownPreset, moving: !holdsFrame,
                                          backdrop: (renderer?.musicBackdrop ?? .none) != .none)
            let native = Double(bounds.width * backing) * Double(bounds.height * backing)
            let k = RenderScale.scale(style, base: Double(renderScale), budget: Double(scale / renderScale),
                                      nativePixels: native)
            if k.smooth { scale = renderScale * CGFloat(k.scale); smooth = true }
        }
        // A heavy scene on a big screen (Meadow's weather: ~13 ms a 5K frame on an M5 Pro) draws
        // fewer pixels so its GPU time stays near costBudgetMs: the renderer reports the last
        // frame's estimated cost (WeatherLink.costNsPerPixel), which only changes when its
        // pipeline does (a landscape, the weather coming or going), so this settles at once.
        if let ns = renderer?.lastFrameCostNsPerPixel, ns > 0, !isPreview {
            let px = Double(bounds.width * backing * scale) * Double(bounds.height * backing * scale)
            let k = MetalRenderer.costCapScale(nsPerPixel: ns * gpuCostFactor, pixels: px,
                                               budgetMs: DotSaverView.costBudgetMs)
            if k < 1 { scale *= CGFloat(k); capped = true }
        }
        let target = CGSize(width: max((bounds.width * backing * scale).rounded(), 1),
                            height: max((bounds.height * backing * scale).rounded(), 1))
        // MTKView applies its drawableSize to the layer only when it hands out a drawable
        // itself; frames go straight to the layer, so it's sized here too.
        if mv.drawableSize != target || (metalLayer.map { $0.drawableSize != target } ?? false) {
            mv.drawableSize = target
            metalLayer?.drawableSize = target
            if framesSinceChange > 0 { framesSinceChange = 0; updateInterval() }   // a held frame redraws at the new size
            if let layer = mv.layer as? CAMetalLayer {
                // Keep the dot aesthetic crisp when upscaling the user's reduced Quality. A power
                // cap upscales by a whole factor (Low Power's 2×) with nearest too; a fractional
                // one (battery's 1.67×) with linear, which never doubles every other pixel.
                let factor = 1 / scale
                let whole = abs(factor - factor.rounded()) < 0.01
                layer.magnificationFilter = scale < 1 && (!capped || whole) && !smooth ? .nearest : .linear
            }
        }
    }

    /// GPU time a frame of a heavy scene may take (costCapScale): well inside a 120 Hz frame's
    /// 8.3 ms with the compositor's share, and half a 60 Hz one.
    static let costBudgetMs = 6.0

    /// The cost table is an Apple GPU's (measured on an M5 Pro); an Intel or AMD GPU is assumed
    /// 2.5× slower per pixel, so it caps harder.
    private lazy var gpuCostFactor: Double = {
        guard let d = metalLayer?.device ?? MTLCreateSystemDefaultDevice() else { return 1 }
        return d.supportsFamily(.apple7) ? 1 : 2.5
    }()

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
}

// MARK: - Connected displays (process-wide cache)

/// The connected displays as the saver sees them — each one's key (DisplayIdentity) and the
/// span solver's view of it (SpanDisplay) — worked out once per screen configuration and shared
/// by every view in the host process. Each view reloads once a second; without this each asked
/// CoreGraphics (UUIDs, physical sizes, rotation, mirroring) about every screen several times
/// over. Dropped when AppKit says the screens changed (didChangeScreenParametersNotification),
/// and re-checked against a cheap signature of NSScreen's list (number, frame, scale) every call,
/// so a change that lands before the notification is never missed. Main thread only (the saver's).
enum SaverScreens {
    struct Snapshot {
        /// Each connected display's key, by display number.
        let keys: [CGDirectDisplayID: String]
        /// Every connected display's key (DisplayIdentity.connectedKeys()).
        let connected: [String]
        /// The displays, as the span solver wants them (SpanDisplay.current()).
        let displays: [SpanDisplay]
    }

    private struct Signature: Equatable {
        let id: CGDirectDisplayID?
        let frame: CGRect
        let scale: CGFloat
    }

    private static var cached: (signature: [Signature], snapshot: Snapshot)?
    private static var observer: NSObjectProtocol?
    /// Snapshots built (tools: the cache holds across reloads).
    private(set) static var builds = 0

#if DOTSTUDIO_PERF
    /// tools/perf: a made-up desk (several displays on one real screen).
    static var perfOverride: Snapshot?
#endif

    static func current() -> Snapshot {
#if DOTSTUDIO_PERF
        if let o = perfOverride { return o }
#endif
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil) { _ in
                    SaverScreens.invalidate()
                }
        }
        let screens = NSScreen.screens
        let signature = screens.map { Signature(id: DisplayIdentity.displayID($0), frame: $0.frame, scale: $0.backingScaleFactor) }
        if let c = cached, c.signature == signature { return c.snapshot }
        let keys = DisplayIdentity.keys(screens)
        let snapshot = Snapshot(keys: keys, connected: Array(keys.values), displays: SpanDisplay.current(screens))
        cached = (signature, snapshot)
        builds += 1
        return snapshot
    }

    /// A connected display's key (DisplayIdentity.key).
    static func key(_ id: CGDirectDisplayID) -> String? {
        current().keys[id] ?? DisplayIdentity.uuid(id)
    }

    static func snapshot(keys: [CGDirectDisplayID: String], displays: [SpanDisplay]) -> Snapshot {
        Snapshot(keys: keys, connected: displays.map(\.key), displays: displays)
    }

    static func invalidate() { cached = nil }
}
