//  WallpaperRenderLoop.swift — the live wallpaper's frame work, off the main thread.
//
//  One dedicated thread owns everything a frame touches: each display's MetalRenderer,
//  its CAMetalLayer's drawables, the display links (attached to this thread's run
//  loop), the clock timer, the pacing plan and the media decoders. While any display is
//  animating it runs at .userInitiated; for the 1 Hz clock ticks and idle it drops to
//  .utility. (Measured 2026-11-09 on an M5 Pro — no efficiency cores — under load:
//  utility let frames slip even at 30 fps, up to ~9% late with 292 ms gaps, and the
//  owner had already flagged lag; user-initiated matched the old main-thread loop. The
//  wins that remain: the main thread is idle during playback, ~10–14% less CPU per
//  frame, the right GPU per display, and zero work while paused.)
//
//  The main thread keeps the windows and the policy. It decides *what* may run (hard
//  pauses, which displays are visible, fps, still, style) and posts immutable snapshots
//  here with `async`; it never reads render state back and never waits on this thread.
//  The only traffic the other way is a first-frame note (fade the window in) and a
//  failed-surface note, both dispatched to the main queue.
//
//  Threading contract: every member below `// MARK: Render thread only` is touched from
//  the render thread alone; the public methods are the main thread's only way in.

import AppKit
import Metal
import QuartzCore

/// What the main thread's policy allows right now: an immutable snapshot.
struct WallpaperFrameState: Equatable {
    /// How one display's style wants its frames (each display can play its own style).
    struct Pacing: Equatable {
        var profile: WallpaperPacing.Profile = .still
        /// Target frames per second (settings, preset cap and battery already applied).
        var fps: Double = 30
        /// The rate the style steps its own time at (WallpaperPacing.steppedFPS), if it does.
        var stepFPS: Double? = nil
    }

    /// No hard pause (user pause, lock, sleep, screensaver).
    var canDraw = false
    /// Displays whose wallpaper someone can see.
    var visible: Set<CGDirectDisplayID> = []
    /// Hot Mac / battery freeze: motion holds; a clock turns over once a minute.
    var still = false
    /// Each display's pacing; a display not listed uses `fallback`.
    var displays: [CGDirectDisplayID: Pacing] = [:]
    var fallback = Pacing()

    func pacing(_ id: CGDirectDisplayID) -> Pacing { displays[id] ?? fallback }
}

extension WallpaperFrameState {
    /// Every display paced alike (one style everywhere: tools/perf).
    init(canDraw: Bool, visible: Set<CGDirectDisplayID>, profile: WallpaperPacing.Profile, fps: Double,
         still: Bool, stepFPS: Double? = nil) {
        self.init(canDraw: canDraw, visible: visible, still: still,
                  fallback: Pacing(profile: profile, fps: fps, stepFPS: stepFPS))
    }
}

/// Per-display geometry, measured on the main thread.
struct WallpaperSurfaceConfig: Equatable {
    var drawableSize: CGSize
    var refreshRate: Double
}

/// The GPU a display's wallpaper draws on.
enum WallpaperGPU {
    /// The GPU currently driving `display`, so a finished frame never has to be copied
    /// across GPUs to reach the screen (Mac Pro / eGPU setups, external displays wired
    /// to the discrete GPU). On Apple Silicon that is the one GPU. Not a power choice: on
    /// a dual-GPU Intel Mac the app's previews already hold the system default (discrete)
    /// device, and that GPU then drives the built-in display too.
    static func device(for display: CGDirectDisplayID) -> MTLDevice? {
        CGDirectDisplayCopyCurrentMetalDevice(display) ?? MTLCreateSystemDefaultDevice()
    }
}

final class WallpaperRenderLoop {
    /// Main queue: a display drew its first frame (fade its window in). Carries the
    /// surface token handed to `addDisplay`, so a replaced host isn't faded early.
    var onFirstFrame: ((CGDirectDisplayID, UInt64) -> Void)?
    /// Main queue: a display's renderer couldn't be created.
    var onSurfaceFailed: ((CGDirectDisplayID, UInt64) -> Void)?

    private let thread = RenderThread()
    private let store: SharedStore
    /// Accessibility Reduce Motion, read on the main thread at creation.
    private let reduceMotion: Bool

    init(store: SharedStore) {
        self.store = store
        reduceMotion = MusicOverlayLayer.systemReduceMotion
        thread.name = "DotStudio Wallpaper Render"
        thread.qualityOfService = .utility
        thread.start()
    }

    // MARK: Main thread → render thread (all asynchronous)

    /// A new display: its layer (configured, not yet drawn), the display link made from
    /// its view (not yet scheduled; this thread adopts it) and the GPU to draw on.
    func addDisplay(_ id: CGDirectDisplayID, token: UInt64, layer: CAMetalLayer, link: CADisplayLink,
                    device: MTLDevice, config: WallpaperSurfaceConfig) {
        surfaceIDs.insert(id)
        thread.async { [self] in
            addSurface(id, token: token, layer: layer, link: link, device: device, config: config)
        }
    }

    func configure(_ id: CGDirectDisplayID, _ config: WallpaperSurfaceConfig) {
        thread.async { [self] in configureSurface(id, config) }
    }

    func removeDisplay(_ id: CGDirectDisplayID) {
        surfaceIDs.remove(id)
        thread.async { [self] in removeSurface(id) }
    }

    func removeAll() {
        surfaceIDs.removeAll()
        thread.async { [self] in
            for id in Array(surfaces.keys) { removeSurface(id) }
            state = WallpaperFrameState()
            setPlans()
            style = nil
            styles = [:]
            music = nil            // drop the cover; the controller re-sends it on restart
            musicBackdrop = .none
            musicBackdrops = [:]
            spans = [:]
            sources = [:]
            musicSpans = [:]
            musicUnspanned = []
#if DOTSTUDIO_PERF
            simulatedVsync?.invalidate()
            simulatedVsync = nil
#endif
        }
    }

    /// What's playing, for a Now Playing style (an immutable snapshot polled on the main
    /// thread; the CGImage is shared read-only, each renderer uploads its own texture).
    func setMusic(_ snapshot: MusicSnapshot, lingerMinutes: Double) {
        thread.async { [self] in
            music = (snapshot, lingerMinutes)
            for s in surfaces.values {
                s.renderer.musicLingerMinutes = lingerMinutes
                s.renderer.setMusic(snapshot)
            }
        }
    }

    /// Full Screen music's backdrop (MusicPresentation, decided on the main thread) — per
    /// display, as a legacy Now Playing style on one display draws none. Each renderer eases it
    /// in or out over the frames it draws; a held frame shows the end state.
    func setMusicBackdrops(_ backdrops: [CGDirectDisplayID: MusicBackdrop], fallback: MusicBackdrop, animated: Bool) {
        thread.async { [self] in
            musicBackdrop = fallback
            musicBackdrops = backdrops
            for s in surfaces.values {
                let b = backdrops[s.id] ?? fallback
                guard b != s.backdrop else { continue }
                s.backdrop = b
                s.renderer.setMusicBackdrop(b, animated: animated)
            }
            setPlans()          // (twins: the same backdrop or none)
        }
    }

    /// One backdrop on every display.
    func setMusicBackdrop(_ backdrop: MusicBackdrop, animated: Bool) {
        setMusicBackdrops([:], fallback: backdrop, animated: animated)
    }

    /// The animation time base (wall clock while the wallpaper matches the screensaver). A
    /// display drawing part of a span is always on the wall clock (`setSpans`).
    func setTimeBase(_ base: MetalRenderer.TimeBase) {
        thread.async { [self] in
            timeBase = base
            for s in surfaces.values { s.renderer.timeBase = s.span != nil || s.renderer.musicSpan != nil ? .wallClock : base }
            setPlans()
        }
    }

    /// Spanning (#5): the part of a bigger picture each listed display draws
    /// (`MetalRenderer.span`, set here on the thread that draws); every other display draws its
    /// own. A spanned display's renderer runs on the wall clock, so every member (with a
    /// different refresh rate, or resuming after a pause) draws the same instant.
    func setSpans(_ slices: [CGDirectDisplayID: SpanSlice]) {
        thread.async { [self] in
            spans = slices
            for s in surfaces.values { applySpan(s) }
            setPlans()          // (a spanned display has no twin)
        }
    }

    /// Music placement (Settings › Displays): the part of music's backdrop picture each listed
    /// display draws (MetalRenderer.musicSpan — the Album Art / artwork chain only; its own style
    /// keeps its own picture). A listed display runs on the wall clock, so every part of the
    /// picture is the same instant.
    /// `unspanned`: the desk's music display whose backdrop is its own picture although it is
    /// in a span group (MetalRenderer.musicUnspanned — music on that display alone, #9).
    func setMusicSpans(_ slices: [CGDirectDisplayID: SpanSlice], unspanned: Set<CGDirectDisplayID> = []) {
        thread.async { [self] in
            musicSpans = slices
            musicUnspanned = unspanned
            for s in surfaces.values { applySpan(s) }
            setPlans()
        }
    }

    /// The style each display draws (value types: copied across, nothing shared): `styles`
    /// for the displays listed, `fallback` for the rest (and for displays added later until
    /// the next call). Only displays whose style, source or location changed are touched.
    /// - sources: a display's own source (Settings › Displays' colour or picture, DisplayStill);
    ///   every other display draws `source` (the library's).
    /// - fades: crossfade seconds per display (only meaningful while its frames run
    ///   continuously); missing or 0 = cut.
    func setStyles(_ styles: [CGDirectDisplayID: Preset], fallback: Preset, source: SourceSpec,
                   sources: [CGDirectDisplayID: SourceSpec] = [:],
                   location: (lat: Double, lon: Double)?, fades: [CGDirectDisplayID: Double] = [:]) {
        thread.async { [self] in
            style = (fallback, source)
            self.styles = styles
            self.sources = sources
            self.location = location
            boosted {
                for s in surfaces.values {
                    let preset = styles[s.id] ?? fallback
                    let source = sources[s.id] ?? source
                    let moved = s.location?.lat != location?.lat || s.location?.lon != location?.lon
                    guard s.preset != preset || s.source != source || moved else { continue }
                    s.renderer.location = location
                    s.location = location
                    let fade = fades[s.id] ?? 0
                    if fade > 0.05, s.preset != nil {
                        s.renderer.transition(to: preset, source: source, duration: fade)
                    } else {
                        s.renderer.apply(preset, source: source)   // may load an image/video
                    }
                    s.preset = preset
                    s.source = source
                    // A freshly loaded video starts playing; hold it if frames are held.
                    s.renderer.setMediaPaused(s.mediaPaused)
                    s.warming = true
                }
            }
            setPlans()          // twins: each draws its own until its new style's first frame is up
        }
    }

    /// One style on every display.
    func setStyle(_ preset: Preset, source: SourceSpec, location: (lat: Double, lon: Double)?,
                  fade: Double = 0) {
        setStyles([:], fallback: preset, source: source, location: location,
                  fades: fade > 0 ? Dictionary(uniqueKeysWithValues: surfaceIDs.map { ($0, fade) }) : [:])
    }

    /// The displays added (main thread only: setStyle's fades).
    private var surfaceIDs: Set<CGDirectDisplayID> = []

    /// Re-decide what runs. `forceDraw` draws a fresh frame now even if the plan is
    /// already running (an edit, a new drawable size).
    func update(_ state: WallpaperFrameState, forceDraw: Bool) {
        thread.async { [self] in apply(state, forceDraw: forceDraw) }
    }

    // MARK: Render thread only

    private final class Surface {
        let id: CGDirectDisplayID
        let token: UInt64
        let layer: CAMetalLayer
        let link: CADisplayLink
        let renderer: MetalRenderer
        var config: WallpaperSurfaceConfig
        var linkRate: Double = 0
        var hasDrawn = false
        /// The next frame is the first of a style: it may build lazy assets.
        var warming = true
        let pacing = WallpaperPacingStats()
        /// What this display was last handed (setStyles skips displays whose style didn't change).
        var preset: Preset?
        var source: SourceSpec?
        var location: (lat: Double, lon: Double)?
        var backdrop: MusicBackdrop = .none
        /// What its frames do now (setPlans), and when its next clock frame is due (`.after`).
        var plan: WallpaperPacing.Plan = .none
        var due: Date = .distantFuture
        /// Whether its media decoders are held (a video source keeps decoding on its own clock).
        var mediaPaused = false
        /// Its part of a span (nil: its own picture).
        var span: SpanSlice?
        /// The renderer's skippedFrames at the last stats line.
        var skippedLogged = 0
        /// Draw once for twins: the display whose renderer draws this one's frames (its own link
        /// is paused), or — on that display — the twins it copies each frame to (regroupTwins).
        var leader: CGDirectDisplayID?
        var twins: [CGDirectDisplayID] = []
        var mirrors: [MetalRenderer.Mirror] = []

        init(id: CGDirectDisplayID, token: UInt64, layer: CAMetalLayer, link: CADisplayLink,
             renderer: MetalRenderer, config: WallpaperSurfaceConfig) {
            self.id = id; self.token = token; self.layer = layer; self.link = link
            self.renderer = renderer; self.config = config
        }
    }

    private var surfaces: [CGDirectDisplayID: Surface] = [:]
    private var state = WallpaperFrameState()
    /// The fallback style (displays without one of their own) and the per-display ones.
    private var style: (Preset, SourceSpec)?
    private var styles: [CGDirectDisplayID: Preset] = [:]
    /// Displays with a source of their own (a colour, a picture).
    private var sources: [CGDirectDisplayID: SourceSpec] = [:]
    /// Each display's part of music's backdrop picture (setMusicSpans).
    private var musicSpans: [CGDirectDisplayID: SpanSlice] = [:]
    private var musicUnspanned: Set<CGDirectDisplayID> = []
    private var location: (lat: Double, lon: Double)?
    private var music: (snapshot: MusicSnapshot, linger: Double)?
    private var musicBackdrop: MusicBackdrop = .none
    private var musicBackdrops: [CGDirectDisplayID: MusicBackdrop] = [:]
    private var timeBase: MetalRenderer.TimeBase = .instance
    /// Each spanned display's part (setSpans).
    private var spans: [CGDirectDisplayID: SpanSlice] = [:]
    private var clockTimer: Timer?
    private var activity: NSObjectProtocol?
    private var framesDrawn = 0
    /// Frames drawn since creation (tools/perf reads it; never reset).
    private(set) var framesDrawnTotal = 0
    /// …per display, only under tools/perf (its two-display check; written on the render thread,
    /// read after the loop has gone quiet).
    private(set) var framesDrawnPerDisplay: [CGDirectDisplayID: Int] = [:]
#if DOTSTUDIO_PERF
    private let debugCounts = true
#else
    private let debugCounts = false
#endif
    private var statsSince = CACurrentMediaTime()
    private var loggedThread = false
    private var clockTicks = 0
    private var clockTickLatest: Double = 0   // seconds past the second boundary, worst case
    private var debug: Bool { store.debugEnabled }
    /// DEV: DOTSTUDIO_WALLPAPER_NO_ACTIVITY=1 skips the App Nap activity, to measure
    /// whether the drawing window alone keeps frames and clock ticks on time.
    private static let noActivity = ProcessInfo.processInfo.environment["DOTSTUDIO_WALLPAPER_NO_ACTIVITY"] == "1"

    private func addSurface(_ id: CGDirectDisplayID, token: UInt64, layer: CAMetalLayer, link: CADisplayLink,
                            device: MTLDevice, config: WallpaperSurfaceConfig) {
        if surfaces[id] != nil { removeSurface(id) }
        let made: MetalRenderer? = boosted {   // shader pipeline, atlases, the style's media
            guard let r = MetalRenderer(pixelFormat: layer.pixelFormat, store: store, device: device) else { return nil }
            r.measuresGPUTime = debug || debugCounts
            r.location = location
            r.timeBase = timeBase
            r.reduceMotion = reduceMotion
            if let music {
                r.musicLingerMinutes = music.linger
                r.setMusic(music.snapshot)
            }
            r.setMusicBackdrop(musicBackdrops[id] ?? musicBackdrop, animated: false)   // a new display starts where the rest are
            if let (fallback, source) = style { r.apply(styles[id] ?? fallback, source: sources[id] ?? source) }
            return r
        }
        guard let r = made else {
            link.invalidate()
            DispatchQueue.main.async { [weak self] in self?.onSurfaceFailed?(id, token) }
            return
        }
        if !loggedThread {
            loggedThread = true
            log("render thread qos=\(qos_class_self().rawValue) (utility=\(QOS_CLASS_UTILITY.rawValue)) gpu=\(device.name)")
        }
        link.isPaused = true
        link.add(to: .current, forMode: .common)
        r.setMediaPaused(true)            // held until setPlans runs its frames
        let s = Surface(id: id, token: token, layer: layer, link: link, renderer: r, config: config)
        s.mediaPaused = true
        s.backdrop = musicBackdrops[id] ?? musicBackdrop
        if let (fallback, source) = style {
            s.preset = styles[id] ?? fallback
            s.source = sources[id] ?? source
            s.location = location
        }
        surfaces[id] = s
        applySpan(s)
        setDrawableSize(s, config.drawableSize)
    }

    /// A surface's span part (and its part of music's backdrop picture) and the time base that
    /// goes with them.
    private func applySpan(_ s: Surface) {
        let next = spans[s.id]
        if s.span != next {
            s.span = next
            s.renderer.span = next
            if debug { log("display \(s.id) span " + (next.map { "\($0.rect)" } ?? "off")) }
        }
        let music = musicSpans[s.id]
        if s.renderer.musicSpan != music {
            s.renderer.musicSpan = music
            if debug { log("display \(s.id) music span " + (music.map { "\($0.rect)" } ?? "off")) }
        }
        let own = musicUnspanned.contains(s.id)
        if s.renderer.musicUnspanned != own { s.renderer.musicUnspanned = own }
        let base: MetalRenderer.TimeBase = next != nil || music != nil ? .wallClock : timeBase
        if s.renderer.timeBase != base { s.renderer.timeBase = base }
    }

    /// One-time setup — making a renderer, loading a style's media, and the first frame
    /// of a style, which builds lazy assets (the Clocks text atlas fans out over every
    /// core with concurrentPerform; Universe decodes its planet maps) — runs at
    /// user-initiated QoS: it is the direct result of the user picking a style, and at
    /// utility the atlas alone took ~16 s instead of ~5 s (Debug build). Steady-state
    /// frames go back to `frameQoS`.
    private func boosted<T>(_ work: () -> T) -> T {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0)
        defer { pthread_set_qos_class_self_np(frameQoS, 0) }
        return work()
    }

    /// This thread's QoS between one-time setups: user-initiated while any display is
    /// animating, utility for clock ticks and idle (see the header).
    private var frameQoS = QOS_CLASS_UTILITY

    private func updateFrameQoS() {
        // Any continuously animating display runs user-initiated: under CPU load utility QoS
        // dropped frames even at 30 fps (up to ~9% late, 292 ms gaps — measured 2026-11-09 on
        // an M5 Pro, which has no efficiency cores), and the owner flagged lag. Utility stays
        // for the 1 Hz clock ticks and idle, where a late wake-up is invisible.
        let animating = surfaces.values.contains { !$0.link.isPaused }
        let q = animating ? QOS_CLASS_USER_INITIATED : QOS_CLASS_UTILITY
        guard q.rawValue != frameQoS.rawValue else { return }
        frameQoS = q
        pthread_set_qos_class_self_np(q, 0)
        if debug { log("frame qos \(q.rawValue) (\(animating ? "animating" : "ticks/idle"))") }
    }

    private func configureSurface(_ id: CGDirectDisplayID, _ config: WallpaperSurfaceConfig) {
        guard let s = surfaces[id], s.config != config else { return }
        let rateChanged = s.config.refreshRate != config.refreshRate
        s.config = config
        setDrawableSize(s, config.drawableSize)
        if rateChanged || !s.twins.isEmpty || s.leader != nil || s.plan.isContinuous {
            setPlans()        // re-derive the divisor; twins need the same size and rate
        }
    }

    private func setDrawableSize(_ s: Surface, _ size: CGSize) {
        guard s.layer.drawableSize != size else { return }
        // This thread has no implicit Core Animation transaction flush of its own.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.layer.drawableSize = size
        CATransaction.commit()
    }

    private func removeSurface(_ id: CGDirectDisplayID) {
        guard let s = surfaces.removeValue(forKey: id) else { return }
        s.link.invalidate()
        s.renderer.setMediaPaused(true)
        s.renderer.onPresented = nil
        // The layer belongs to a view; let its last reference go on the main thread.
        let layer = s.layer
        DispatchQueue.main.async { withExtendedLifetime(layer) {} }
        setPlans()
    }

    private func apply(_ st: WallpaperFrameState, forceDraw: Bool) {
        state = st
        // A fresh frame on each display that can show one when something changed or it's
        // resuming from a hold; a running display link just keeps going. A frame its next plan
        // will hold shows the end of any fade it would start (a track change, a time-base
        // switch). A new display draws its first frame even before its occlusion state
        // settles, so it can fade in over the system wallpaper with real content.
        if st.canDraw, !st.visible.isEmpty {
            for s in surfaces.values where st.visible.contains(s.id) || !s.hasDrawn {
                guard forceDraw || s.plan == .none else { continue }
                draw(s, fromLink: false, settled: !plan(for: s).isContinuous)
            }
            noteStats()
        }
        setPlans()
    }

    private static let pipelineRetry: TimeInterval = 0.25

    /// What one display's frames should do now.
    private func plan(for s: Surface) -> WallpaperPacing.Plan {
        guard state.canDraw, state.visible.contains(s.id) else { return .none }
        let p = state.pacing(s.id)
        return WallpaperPacing.plan(p.profile, fps: p.fps, still: state.still)
    }

    /// Start/stop each display's link and decoders, the shared clock timer (armed for the
    /// soonest clock frame due on any display) and the App Nap activity, to match each
    /// display's plan.
    private func setPlans() {
        let now = Date()
        var soonest: TimeInterval?
        for s in surfaces.values { s.plan = plan(for: s) }
        regroupTwins()
        for s in surfaces.values {
            let p = s.plan
            switch p {
            case .continuous(let fps):
                let step = state.pacing(s.id).stepFPS
                // A twin's frames come from its leader's link (regroupTwins): its own rests.
                if s.leader != nil { pauseLink(s) }
                else { runLink(s, at: WallpaperPacing.rate(target: fps, step: step, refresh: s.config.refreshRate)) }
                s.due = .distantFuture
            case .after(let next):
                pauseLink(s)
                let delay = s.renderer.awaitsCustomPipelines ? min(next, Self.pipelineRetry) : next
                s.due = now.addingTimeInterval(delay)
                soonest = min(soonest ?? delay, delay)
            case .none:
                pauseLink(s)
                s.due = .distantFuture
                // Held on a Custom Scene's stand-in: drawn again until its own pipeline is built
                // (or has failed), then left alone.
                if s.renderer.awaitsCustomPipelines, state.canDraw, state.visible.contains(s.id) {
                    s.due = now.addingTimeInterval(Self.pipelineRetry)
                    soonest = min(soonest ?? Self.pipelineRetry, Self.pipelineRetry)
                }
            }
            setMediaPaused(s, !p.isContinuous)
        }
        updateFrameQoS()
        if let soonest {
            armClock(after: soonest)
        } else {
            clockTimer?.fireDate = .distantFuture
        }
        setActive(state.canDraw && surfaces.values.contains { $0.plan != .none })
    }

    // MARK: Draw once for twins

    /// DEV / A-B: DOTSTUDIO_WALLPAPER_NO_TWINS=1 draws every display itself (tools/perf compares;
    /// read when the loop is made).
    private let noTwins = ProcessInfo.processInfo.environment["DOTSTUDIO_WALLPAPER_NO_TWINS"] == "1"
    /// A twin became able to join a group (its first frame, or its new style's, is up).
    private var needsRegroup = false

    /// Two displays show the very same picture at the same moments, so one render serves both:
    /// the same style, source and music backdrop, no span or music slice of their own, the same
    /// drawable size and pixel format on the same GPU, the same refresh and frame pacing (the
    /// links fire on one grid: Settings › Displays' own quality or frame rate breaks it), the same
    /// time base — and both have drawn their own first frame of it. The location, the weather,
    /// the music and Reduce Motion are the same for every display. (Overlays — music's Compact
    /// card, Settings' alignment lines — are layers of their own windows: always per display.)
    private func twins(_ a: Surface, _ b: Surface) -> Bool {
        guard case .continuous(let fa) = a.plan, case .continuous(let fb) = b.plan, fa == fb,
              a.hasDrawn, b.hasDrawn, !a.warming, !b.warming,
              let pa = a.preset, pa == b.preset, a.source == b.source else { return false }
        return a.config == b.config
            && state.pacing(a.id) == state.pacing(b.id)
            && a.layer.pixelFormat == b.layer.pixelFormat
            && a.layer.colorspace?.name == b.layer.colorspace?.name
            && a.renderer.device === b.renderer.device
            && a.span == nil && b.span == nil
            && a.renderer.musicSpan == nil && b.renderer.musicSpan == nil
            && !musicUnspanned.contains(a.id) && !musicUnspanned.contains(b.id)
            && a.backdrop == b.backdrop
            && a.renderer.timeBase == b.renderer.timeBase
    }

    /// Groups the displays that are twins (each led by its lowest display ID); every other display
    /// draws itself. Run with every plan (setPlans), so a change on any side splits a group at once.
    private func regroupTwins() {
        needsRegroup = false
        var before: [CGDirectDisplayID: CGDirectDisplayID] = [:]
        for s in surfaces.values {
            if debug, let l = s.leader { before[s.id] = l }
            s.leader = nil
            if !s.twins.isEmpty { s.twins = []; s.mirrors = [] }
        }
        // (a clock ticking once a second regroups nothing: no allocation unless two displays move)
        if !noTwins, surfaces.values.lazy.filter({ $0.plan.isContinuous }).count >= 2 {
            let order = surfaces.values.sorted { $0.id < $1.id }
            for (i, a) in order.enumerated() where a.leader == nil {
                for b in order[(i + 1)...] where b.leader == nil && twins(a, b) {
                    b.leader = a.id
                    a.twins.append(b.id)
                    a.mirrors.append(MetalRenderer.Mirror(renderer: b.renderer, layer: b.layer))
                }
            }
        }
        guard debug else { return }
        let after = surfaces.values.reduce(into: [CGDirectDisplayID: CGDirectDisplayID]()) { $0[$1.id] = $1.leader }
        if after != before {
            log("twins " + (after.isEmpty ? "none" : after.map { "\($0.key)→\($0.value)" }.sorted().joined(separator: " ")))
        }
    }

    /// A leader's link frame: one render, copied to its twins (MetalRenderer.draw(to:mirrors:)).
    /// Never blocks; a twin without a drawable free misses this frame (the leader's still draws).
    private func drawTwins(_ s: Surface, presentAt: CFTimeInterval) -> Bool {
        let pacing = s.pacing
        s.renderer.onPresented = debug ? { pacing.presented($0) } : nil
        s.renderer.settlesClocks = state.still
        guard let got = s.renderer.draw(to: s.layer, mirrors: s.mirrors, presentAt: presentAt) else { return false }
        framesDrawn += 1
        framesDrawnTotal += 1
        if debugCounts { framesDrawnPerDisplay[s.id, default: 0] += 1 }
        for (id, ok) in zip(s.twins, got) where ok {
            framesDrawn += 1
            framesDrawnTotal += 1
            if debugCounts { framesDrawnPerDisplay[id, default: 0] += 1 }
        }
        return true
    }

    private func runLink(_ s: Surface, at fps: Double) {
        if fps != s.linkRate {
            let r = Float(fps)
            s.link.preferredFrameRateRange = CAFrameRateRange(minimum: r, maximum: r, preferred: r)
            s.linkRate = fps
        }
        if s.link.isPaused {
            s.pacing.reset()
            s.link.isPaused = false
        }
    }

    private func pauseLink(_ s: Surface) {
        guard !s.link.isPaused else { return }
        s.link.isPaused = true
        s.pacing.reset()
    }

    /// One display-link frame; `presentAt` = the link's targetTimestamp (when it will be shown).
    fileprivate func linkFired(_ id: CGDirectDisplayID, presentAt: CFTimeInterval) {
        guard let s = surfaces[id] else { return }
        guard state.canDraw, state.visible.contains(id) else { pauseLink(s); return }
        guard s.leader == nil else { pauseLink(s); return }      // its leader draws its frames
        if debug { s.pacing.tick() }
        let drawn = !s.twins.isEmpty && s.hasDrawn && !s.warming
            ? drawTwins(s, presentAt: presentAt)
            : draw(s, fromLink: true, presentAt: presentAt)
        noteStats()
        if needsRegroup { setPlans() }
        // A clock only animates around a change; hand back to the 1 Hz timer after — with the
        // frame it holds actually drawn (a link frame may have been skipped, see `draw`).
        if case .clock = state.pacing(id).profile, plan(for: s) != s.plan {
            if !drawn { draw(s, fromLink: false, settled: !plan(for: s).isContinuous) }
            setPlans()
        }
    }

    /// - settled: the frame will be held (no display link runs after it), so it must show
    ///   the end state of any crossfade rather than its first frame.
    /// - presentAt: the display link's targetTimestamp: every style's time is when the frame is
    ///   shown rather than when it is encoded (MetalRenderer.encodeFrame; a stepped style's
    ///   StepClock), so motion stays even whatever the other displays' frames cost this thread.
    /// A link frame never blocks this thread, which draws every display: with no in-flight slot
    /// or drawable free for this display it is skipped (counted, see noteStats) and the next link
    /// frame draws — one display falling behind can't hold up the others. A frame that will be
    /// held (settled, a clock tick, a first frame) still waits: it must reach the screen.
    @discardableResult
    private func draw(_ s: Surface, fromLink: Bool, settled: Bool = false, presentAt: CFTimeInterval? = nil) -> Bool {
        let pacing = s.pacing
        s.renderer.onPresented = (debug && fromLink) ? { pacing.presented($0) } : nil
        // Held once a minute (Still / Low Power / hot): a clock shows the new minute settled.
        s.renderer.settlesClocks = state.still
        let waits = !fromLink || settled || !s.hasDrawn
        let drawn = s.warming ? boosted { s.renderer.draw(to: s.layer, settled: settled, presentAt: presentAt, waits: waits) }
                              : s.renderer.draw(to: s.layer, settled: settled, presentAt: presentAt, waits: waits)
        guard drawn else { return false }
        if s.warming || !s.hasDrawn { needsRegroup = true }    // it may join twins now
        s.warming = false
        framesDrawn += 1
        framesDrawnTotal += 1
        if debugCounts { framesDrawnPerDisplay[s.id, default: 0] += 1 }
        guard !s.hasDrawn else { return true }
        s.hasDrawn = true
        let id = s.id, token = s.token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in   // let the GPU land it
            self?.onFirstFrame?(id, token)
        }
        return true
    }

    // Clock ticks: one run-loop timer on this thread, re-armed for each second. The
    // tolerance lets macOS coalesce the wake-up with others; 30 ms is under one frame
    // at 30 fps, so a clock still turns over on the second to the eye.
    private func armClock(after delay: TimeInterval) {
        let t = clockTimer ?? makeClockTimer()
        t.fireDate = Date(timeIntervalSinceNow: delay)
    }

    private func makeClockTimer() -> Timer {
        let t = Timer(fire: .distantFuture, interval: 86_400, repeats: true) { [weak self] _ in
            autoreleasepool { self?.clockFired() }
        }
        t.tolerance = 0.03
        RunLoop.current.add(t, forMode: .common)
        clockTimer = t
        return t
    }

    private func clockFired() {
        if debug {
            clockTicks += 1
            clockTickLatest = max(clockTickLatest, Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1))
        }
        guard state.canDraw else { setPlans(); return }
        // The displays whose clock frame is due (within the timer's 30 ms tolerance); one whose
        // next tick is later (a once-a-minute still clock beside a seconds clock) waits for it.
        let now = Date().addingTimeInterval(0.03)
        for s in surfaces.values where s.due <= now && state.visible.contains(s.id) {
            draw(s, fromLink: false, settled: !plan(for: s).isContinuous)
        }
        noteStats()
        setPlans()
    }

    /// A video source keeps decoding on its own clock; stop it with that display's frames.
    /// Invariant: each renderer has been told its surface's value since its media last changed
    /// (addSurface and setStyles push it after `apply`), so calls that wouldn't change it skip.
    private func setMediaPaused(_ s: Surface, _ paused: Bool) {
        guard paused != s.mediaPaused else { return }
        s.mediaPaused = paused
        s.renderer.setMediaPaused(paused)
    }

    /// While frames are actually being drawn, tell the system this is ongoing work so
    /// App Nap never throttles the display link or the clock timer with the main window
    /// closed. `.background` is the least aggressive activity: no sleep or display-sleep
    /// assertion, no priority boost. Ended whenever paused. (A visible, drawing desktop
    /// window already keeps the app out of App Nap; this only covers the edge cases.)
    private func setActive(_ on: Bool) {
        if Self.noActivity { return }
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .background, reason: "Live wallpaper")
        } else if !on, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    private func noteStats() {
        let now = CACurrentMediaTime()
        guard debug, now - statsSince >= 10 else { return }
        let gpu = surfaces.values.reduce(0) { $0 + $1.renderer.takeGPUSeconds() }
        let pacing = surfaces.values.map {
            let px = $0.layer.drawableSize
            let skipped = $0.renderer.skippedFrames - $0.skippedLogged
            $0.skippedLogged = $0.renderer.skippedFrames
            return "[\(Int(px.width))x\(Int(px.height)) skipped \(skipped)] "
                + $0.pacing.take(slot: $0.linkRate > 0 ? 1 / $0.linkRate : 0, refresh: $0.config.refreshRate)
        }.joined(separator: " ")
        let span = now - statsSince
        let clock = clockTicks > 0
            ? String(format: ", clock ticks %d (latest +%.0fms past the second)", clockTicks, clockTickLatest * 1000) : ""
        log(String(format: "stats %.1f fps, GPU busy %.2f%% (%.2f ms/frame) over %.0fs, intervals %@ (profile=%@)%@",
                   Double(framesDrawn) / span, gpu / span * 100,
                   framesDrawn > 0 ? gpu / Double(framesDrawn) * 1000 : 0, span, pacing,
                   surfaces.keys.map { "\($0)=\(state.pacing($0).profile)" }.joined(separator: " "), clock))
        framesDrawn = 0
        statsSince = now
        clockTicks = 0
        clockTickLatest = 0
    }

    private func log(_ message: @autoclosure () -> String) {
        store.debug("wallpaper", message())
    }

#if DOTSTUDIO_PERF
    /// tools/perf: each display's GPU seconds since the last call (its renderer's command buffers,
    /// gpuStartTime…gpuEndTime — a twin group's copies count on the leader), read on the render
    /// thread (the caller waits).
    func takeGPUSeconds() -> [CGDirectDisplayID: Double] {
        thread.sync { [self] in surfaces.mapValues { $0.renderer.takeGPUSeconds() } }
    }

    /// tools/perf with the displays asleep (no display link fires): a `hz` timer on the render
    /// thread stands in for the vsync, firing each display whose link runs at its rate's divisor,
    /// with the grid's next tick as the target timestamp — as one shared refresh would.
    func simulateVsync(hz: Double) {
        thread.async { [self] in
            var tick = 0
            let t0 = CACurrentMediaTime()
            let t = Timer(timeInterval: 1 / hz, repeats: true) { [weak self] _ in
                guard let self else { return }
                tick += 1
                let target = t0 + Double(tick + 1) / hz
                for s in surfaces.values where !s.link.isPaused && s.linkRate > 0 {
                    let every = max(1, Int((hz / s.linkRate).rounded()))
                    if tick % every == 0 { autoreleasepool { self.linkFired(s.id, presentAt: target) } }
                }
            }
            RunLoop.current.add(t, forMode: .common)
            simulatedVsync = t
        }
    }
    private var simulatedVsync: Timer?

    /// tools/perf: which displays draw their twins' frames (display → its leader).
    func twinLeaders() -> [CGDirectDisplayID: CGDirectDisplayID] {
        thread.sync { [self] in surfaces.compactMapValues { $0.leader } }
    }
#endif

    // MARK: Display link target

    /// Created on the main thread (NSView.displayLink is AppKit API), fired on the
    /// render thread's run loop. CADisplayLink retains its target; this weak
    /// trampoline keeps the loop free to go.
    static func linkTarget(_ loop: WallpaperRenderLoop, display id: CGDirectDisplayID) -> NSObject {
        LinkTarget(loop, id)
    }

    static let linkSelector = #selector(LinkTarget.fire(_:))

    private final class LinkTarget: NSObject {
        weak var loop: WallpaperRenderLoop?
        let id: CGDirectDisplayID
        init(_ loop: WallpaperRenderLoop, _ id: CGDirectDisplayID) { self.loop = loop; self.id = id }
        @objc func fire(_ link: CADisplayLink) {
            autoreleasepool { loop?.linkFired(id, presentAt: link.targetTimestamp) }
        }
    }
}

// MARK: - The thread

/// A thread with its own run loop that runs posted blocks in order. Posting never
/// blocks beyond a short lock; blocks posted before the run loop exists wait in the queue.
private final class RenderThread: Thread {
    private let lock = NSLock()
    private var queue: [() -> Void] = []
    private var runLoop: CFRunLoop?
    private var source: CFRunLoopSource?

    /// Runs `work` on this thread and waits for it (tools/perf only: the app never waits on it).
    func sync<T>(_ work: @escaping () -> T) -> T {
        var out: T?
        let done = DispatchSemaphore(value: 0)
        async { out = work(); done.signal() }
        done.wait()
        return out!
    }

    func async(_ work: @escaping () -> Void) {
        lock.lock()
        queue.append(work)
        let rl = runLoop, src = source
        lock.unlock()
        if let rl, let src {
            CFRunLoopSourceSignal(src)
            CFRunLoopWakeUp(rl)
        }
    }

    override func main() {
        var ctx = CFRunLoopSourceContext()
        ctx.info = Unmanaged.passUnretained(self).toOpaque()
        ctx.perform = { info in
            guard let info else { return }
            Unmanaged<RenderThread>.fromOpaque(info).takeUnretainedValue().drain()
        }
        let rl = CFRunLoopGetCurrent()!
        let src = CFRunLoopSourceCreate(nil, 0, &ctx)!
        CFRunLoopAddSource(rl, src, .commonModes)
        lock.lock()
        runLoop = rl
        source = src
        let pending = !queue.isEmpty
        lock.unlock()
        if pending { CFRunLoopSourceSignal(src) }
        while true {
            autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 1e9, true) }
        }
    }

    private func drain() {
        lock.lock()
        let work = queue
        queue.removeAll()
        lock.unlock()
        for w in work { autoreleasepool { w() } }
    }
}
