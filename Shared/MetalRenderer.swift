//  MetalRenderer.swift — renders a Preset as a chain of fullscreen shader passes.
//
//  Here: what it draws, its clocks, style changes and the frame itself. The rest is beside it:
//  MetalRendererPasses (a chain's passes), Pipelines, Music (Now Playing, Full Screen music's
//  backdrop), Span (one display's part of a picture), Dither (error diffusion), Sky (the clock,
//  the sun and the moon) and Thumbnails (one-off frames).

import Metal
import MetalKit
import simd
import QuartzCore

final class MetalRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    /// fx_fragment, the music veil and the dither kernels, shared per GPU and format (FXPipelines.swift).
    let pipelines: FXPipelines
    let pipelineMode: FXPipelines.Mode
    /// The format the live passes draw in (the view's / layer's).
    let pixelFormat: MTLPixelFormat
    let sampler: MTLSamplerState
    let glyphs: MTLTexture?
    let dummy: MTLTexture
    /// Universe's planet maps load on first use; every other effect binds placeholders.
    private lazy var planetTex = PlanetTextures(device: device, queue: queue)
    private lazy var planetPlaceholder = PlanetTextures(placeholderFor: device)
    func planetTextures(for effect: Int32) -> PlanetTextures {
        effect == EffectKind.universe.shaderID ? planetTex : planetPlaceholder
    }

    /// The live frames' offscreen targets (one renderer draws one size at a time).
    private var pingPong: PingPong?
    private var drawableSize: CGSize = .zero

    // Serial dither (error diffusion / Riemersma) compute resources (its kernels: `pipelines`).
    var gridTex: MTLTexture?
    var errBuf: MTLBuffer?
    var gridW = 0, gridH = 0, gridCell = 1
    /// What the dither history in `errBuf` was made with (packed params, colours, grid). Any
    /// change (another preset, an edited param, a resize) or apply() starts from no history:
    /// a different dither must never inherit the previous one's pattern.
    var ditherHistoryKey: [Float]?

    /// Media-clock origin of the animation time: t = now − startTime. With the instance
    /// time base it's when the source was applied; with the wall-clock base it is re-derived
    /// every frame from the wall clock (see `timeBase`).
    private var startTime: CFTimeInterval = CACurrentMediaTime()
    /// The instance time base's slideshow origin: when the source was applied. Unlike
    /// `startTime` it never wraps, so the hourly wrap never moves the slideshow.
    private var slideOrigin: CFTimeInterval = CACurrentMediaTime()
    /// Which chain the current time origin belongs to: bumped whenever a fade parks the
    /// current chain as `outgoing`, so per-chain state (weather cloud drift) stays with its chain.
    private var chainID = 0
    private var loggedFirstFrame = false
    private let createdAt = CACurrentMediaTime()

    /// What the animation time `t` counts from.
    enum TimeBase: Equatable {
        /// Seconds since this renderer applied its current source (the default): every
        /// preview, saver and wallpaper instance starts its own motion from zero. Like the
        /// wall clock it wraps every `wallClockPeriod` (behind the same 2 s crossfade), so a
        /// saver left running for days never feeds the shaders a coarse Float time.
        case instance
        /// Seconds into the current wall-clock hour (`wallClockPeriod`, aligned to the Unix
        /// epoch, so DST and time-zone changes never move it), read from the wall clock each
        /// frame. Every renderer using it (screensaver, live wallpaper) draws the same frame at
        /// the same moment — the screensaver picks up exactly where the desktop was.
        ///
        /// Shaders get t as a Float: under an hour it resolves 0.24 ms at worst, so frame steps
        /// stay even at 120 fps (seconds since midnight reached 7.8 ms and visibly juddered).
        /// At each boundary t wraps to 0; the renderer hides the jump with a 2 s crossfade from
        /// the old time to the new, which every synced renderer performs at the same wall time.
        /// A slideshow source runs on the full-precision wall clock instead, so it never wraps
        /// (see `slideClock`); a video keeps its own decoder clock.
        case wallClock
    }

    /// The wall-clock time base's period: t ∈ [0, 3600).
    static let wallClockPeriod: Double = 3600

    /// Switching bases mid-show crossfades (motion and slideshow jump); before the first
    /// frame it's free. Wall clock → instance keeps the current origin, so the motion carries
    /// on from where it was and only a slideshow changes.
    var timeBase: TimeBase = .instance {
        didSet {
            guard timeBase != oldValue else { return }
            let now = CACurrentMediaTime()
            if preset != nil, outgoing == nil, drewOnce {
                // The outgoing chain keeps the OLD clock: captured before the origin moves.
                beginFade(now: now, duration: 1.0, wallSlides: oldValue == .wallClock)
            }
            if timeBase == .wallClock { syncWallClockOrigin(now, allowWrapFade: false) }
            else { slideOrigin = startTime }       // the slideshow carries on from the same origin
        }
    }
    var drewOnce = false

    // Cap frames-in-flight so drawables/IOSurfaces are recycled rather than queued up.
    private let inFlight: DispatchSemaphore
    /// Every frame's completion block, made once (init): it releases the frame's in-flight slot.
    private let signalInFlight: MTLCommandBufferHandler
    /// A non-blocking draw(to:)'s drawables, taken from the layer off the drawing thread
    /// (DrawablePrefetcher): nextDrawable blocks until the layer has one free, and on the thread
    /// every display draws on that stalled all of them.
    private var prefetcher: DrawablePrefetcher?
    /// Frames a non-blocking draw(to:) skipped — no in-flight slot or drawable free, or a span
    /// copy still compiling after the first frame — for the hosts' diagnostics (never reset).
    private(set) var skippedFrames = 0
    /// The animation time t the last frame was drawn at (diagnostics, tools/perf).
    private(set) var lastFrameTime: Double = 0
#if DOTSTUDIO_PERF
    /// tools/perf: seconds the drawing thread spent getting drawables (total, longest).
    var perfDrawableWait = 0.0, perfDrawableWaitMax = 0.0
#endif
    /// Zen Garden's planned cart paths and data textures, per configuration on screen (SandGarden in Studio2.swift).
    let sandGardens = SandGarden.Cache()

    // Render description
    private(set) var preset: Preset?
    private var source = SourceSpec()
    private var media: MediaSource?
    private var collection: CollectionSource?           // .collection sources (slideshow)
    // Thumbnail/export slideshows (no eviction), keyed by decode size class.
    var thumbCollections: [Int: CollectionSource] = [:]
    /// The last image source a thumbnail decoded, by file and modification date: a run of
    /// thumbnails over one photo (every style's card) decodes it once, not once a card.
    var thumbImageCache: (name: String, modified: Date?, source: ImageSource)?
    let store: SharedStore
    lazy var weatherLink = WeatherLink(baseDir: store.baseDir)   // Shared/Weather
    /// Custom Scene inputs: the bound signals' values, eased (Shared/Signals/SceneInputs.swift).
    lazy var signalLink = SignalLink(baseDir: store.baseDir)
    /// Custom Scenes: their packages, uniforms and runtime-compiled pipelines (CustomSceneLink.swift).
    private(set) lazy var customLink = CustomSceneLink(store: store.baseDir)
    /// The custom pipelines this frame's passes drew with (their hashes), watched for a GPU fault.
    var frameCustomHashes: [String] = []
    /// While renderThumbnail draws: one-off frames (a film shows posters; compiles are waited for).
    var thumbnailing = false
    /// DSMusic.level: eases toward 1 while music plays (CustomSceneLink).
    var customMusicLevel: Double = 0
    var customMusicAt: CFTimeInterval = 0
    var location: (lat: Double, lon: Double)?      // resolved device location (Universe marker, live sky)
    /// Renders as if the wall clock read this instead of now (offscreen gallery only).
    var clockOverride: Date?
    /// Tools only (gallery --checks): the wall clock the time base reads runs this far ahead,
    /// so an hourly wrap can be put a moment away.
    var timeBaseSkew: TimeInterval = 0
    /// Tools only (span-selftest): the wall clock the time base reads, in epoch seconds — two
    /// renderers given the same value draw the same instant (the slices of a span, compared).
    var timeBaseEpochOverride: Double?
    private func timeBaseEpoch() -> Double { (timeBaseEpochOverride ?? Date().timeIntervalSince1970) + timeBaseSkew }

    /// Spanning (#5): draw only this display's part of a bigger picture (SpanGeometry →
    /// SpanLayout.slice(for:)). Every scene and effect then sees the PICTURE's resolution and
    /// each fragment's place in it, so the slices of a span are the same pixels as cutting one
    /// render of the whole picture — at this display's own density, for this display's pixels
    /// only (no full-picture render). nil = the drawable is the whole picture, as always. Set it
    /// on the thread that draws. Custom Scenes and films draw per display (they don't know about
    /// spans); see `spanSupport`.
    var span: SpanSlice? {
        didSet {
            guard span != oldValue else { return }
            pipelineConfig &+= 1                    // framePipelinesReady: the span copies it needs
            if span != nil, oldValue == nil, let preset { prewarmSpan(preset) }
        }
    }

    /// Music placement (Settings › Displays, MusicPlacement): music's backdrop drawn as this
    /// display's part of one picture spanning from the music display (MusicRole .backdrop /
    /// .artwork, or the music display's own `.foreground(_, span:)`) — the Album Art / artwork
    /// chain only: the display's own style keeps `span` (nil: its own picture). `slice.music` set
    /// = the living art fading out from the music display (fx_music_span); nil = the picture at
    /// full strength everywhere (the artwork). nil = the backdrop follows `span`, as before.
    /// Set it on the thread that draws; the host keeps the wall-clock time base while it's set,
    /// so every display's part is the same instant.
    var musicSpan: SpanSlice? {
        didSet {
            guard musicSpan != oldValue else { return }
            pipelineConfig &+= 1                    // framePipelinesReady: its span copy
            if let name = musicSpanFunction { _ = pipelines.spanCopy(of: name, wait: false) }
        }
    }

    /// Music's backdrop is this display's own picture even though the display is in a span
    /// (#9): the desk places music on this one display and the others keep playing — nothing of
    /// music continues across the span, so its backdrop isn't a slice of the span's picture.
    var musicUnspanned = false {
        didSet {
            guard musicUnspanned != oldValue else { return }
            pipelineConfig &+= 1
        }
    }

    /// The slice the Album Art / artwork chain draws (nil: the display's own picture): music
    /// placement's `musicSpan`, else a span group's part as music's backdrop sees it — always the
    /// whole desk, edge to edge, whatever the group's fill does to the style (SpanSlice
    /// .musicBackdrop: a .fit letterbox or a .stretch would box or smear the living art, #9),
    /// and whether or not the style itself can span.
    var artSlice: SpanSlice? {
        if musicUnspanned { return nil }
        return musicSpan ?? span?.musicBackdrop
    }

    /// The span copy the music backdrop's slice draws with (spanPipeline's choice for scene 66).
    var musicSpanFunction: String? {
        guard let ms = artSlice else { return nil }
        return ms.music != nil ? FXPipelines.spanMusicFunction : ScenePipelines.functionName(EffectKind.nowPlaying.shaderID)
    }

    /// This frame's span geometry (set by encodeFrame / renderThumbnail from `span`), nil = none.
    var frameSpan: SpanFrame?
    /// The apron textures a span's intermediate passes draw into (this display's part + apron).
    var apronA: MTLTexture?
    var apronB: MTLTexture?
    /// The frame being encoded draws into them (a frame that doesn't lets them go).
    var apronUsed = false
    /// The span copies' pipelines, once built (spanPipeline).
    var spanPSO: [String: MTLRenderPipelineState?] = [:]

    /// The saver: a picture source decodes off the drawing thread (ImageSource(loading:)), the
    /// frame waits for it (`mediaPending`) instead of showing the gradient fallback meanwhile.
    var loadsMediaAsync = false

    /// A picture source still decoding: draw(to:) draws nothing yet (not a skip).
    var mediaPending: Bool {
        source.kind == .image && (media as? ImageSource)?.isLoading == true
    }

    /// Spanning: start compiling, off this thread, the span copies (SpanEntries.metal) of
    /// `preset`'s scenes, so its first spanned frame finds them built (or nearly) instead of
    /// compiling one on the spot. The pipeline archive deliberately doesn't hold the span copies
    /// (they would double it for a feature most people never turn on, and the archive is built per
    /// saver install, not per library): this background warm-up at the moment a span starts — or
    /// a spanned display changes style — is what avoids the cold-compile hitch instead. The
    /// pipelines are shared per GPU and format (FXPipelines.shared): every member warms the same.
    func prewarmSpan(_ preset: Preset) {
        guard span != nil else { return }
        for id in ScenePipelines.ids(for: preset) {
            if let name = ScenePipelines.functionName(id) { _ = pipelines.spanCopy(of: name, wait: false) }
        }
    }
    /// Tools only: puts the instance time base's t at `t` now.
    func setInstanceTime(_ t: Double) { startTime = CACurrentMediaTime() - t }

    /// The Time Lapse clock (s) a scene's simulated sun runs on (fillLiveSky). Unlike t it never
    /// wraps, so a lapse carries on across the hourly wrap: on the wall clock, epoch seconds
    /// (every synced host — screensaver, wallpaper — reads the same value at the same moment);
    /// else seconds since this renderer's source was applied (`slideOrigin`, which the wrap
    /// never moves). A Double: fillLiveSky reduces it before anything becomes a Float.
    func lapseClock(at now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        timeBase == .wallClock ? timeBaseEpoch() : now - slideOrigin
    }

    /// A style that steps its own time (FramePacing.steppedFPS: Bloom's 24 fps): its rate, and
    /// the clock that places each draw mid-step (StepClock).
    private var stepRate: Double?
    private var stepClock = StepClock()

    /// Estimated GPU cost of the last frame's heavy passes, in ns per drawn pixel on an Apple GPU
    /// (WeatherLink.costNsPerPixel: Meadow's skies); 0 = nothing heavy. The screensaver caps its
    /// drawable by it (MetalRenderer.costCapScale).
    private(set) var lastFrameCostNsPerPixel: Double = 0
    var frameCostNsPerPixel: Double = 0

    /// The largest render scale (per axis, ≤ 1) at which `pixels` drawn pixels of a frame costing
    /// `nsPerPixel` stay within `budgetMs` of GPU time, in 0.05 steps (no resize for a sliver).
    static func costCapScale(nsPerPixel: Double, pixels: Double, budgetMs: Double) -> Double {
        guard nsPerPixel > 0, pixels > 0, budgetMs > 0 else { return 1 }
        let cost = nsPerPixel * pixels / 1e6
        guard cost > budgetMs else { return 1 }
        return max((((budgetMs / cost).squareRoot()) / 0.05).rounded(.down) * 0.05, 0.25)
    }

    // Per-effect uniforms packed once at apply(); per frame only the dynamic
    // fields (time/resolution/srcSize/astro) are overwritten on a copy.
    private var packedUniforms: [FXUniforms] = []
    /// The current preset's enabled effects (the chain packedUniforms belongs to), from apply().
    private var enabledEffects: [EffectInstance] = []

    static func pack(_ effects: [EffectInstance]) -> [FXUniforms] {
        effects.map { inst in
            var u = FXUniforms()
            inst.pack(into: &u)
            return u
        }
    }

    // astro() only changes at wall-clock resolution — recompute at most 1×/sec.
    private var astroCached: (at: CFTimeInterval, value: (sun: simd_float3, userLon: Float, userLat: Float, hasLoc: Bool))?

    // Crossfade: while `outgoing` is set, both chains render (old → fadeOld,
    // new → drawable via blend pass 41) until progress reaches 1.
    struct Outgoing {
        let preset: Preset
        let effects: [EffectInstance]
        let packed: [FXUniforms]
        /// The outgoing chain's own time origin (a wall-clock wrap keeps counting past it).
        let startTime: CFTimeInterval
        /// Its instance slideshow's origin (see `slideOrigin`).
        let slideOrigin: CFTimeInterval
        /// Its slideshow ran on the wall clock (see `slideClock`).
        let wallSlides: Bool
        /// Its `chainID`.
        let chain: Int
    }
    var outgoing: Outgoing?
    /// A preset switch asked for while a same-preset fade (the hourly wrap, a time-base
    /// switch) was in flight: started as soon as that fade ends (see `transition`).
    var pendingTransition: (preset: Preset, source: SourceSpec, duration: Double)?

    /// Parks the current chain — preset, uniforms, time origins — as `outgoing` and starts a
    /// crossfade from it; whatever is drawn next is a new chain.
    private func beginFade(now: CFTimeInterval, duration: Double, wallSlides: Bool) {
        guard let p = preset else { return }
        outgoing = Outgoing(preset: p, effects: enabledEffects, packed: packedUniforms, startTime: startTime,
                            slideOrigin: slideOrigin, wallSlides: wallSlides, chain: chainID)
        pipelineConfig &+= 1
        chainID &+= 1
        transitionBegan = now
        transitionDuration = duration
    }
    private var transitionBegan: CFTimeInterval = 0
    private var transitionDuration: Double = 0
    private var fadeOld: MTLTexture?
    private var fadeNew: MTLTexture?

    // Now Playing (scene 66): artwork in slot 7, the previous track's in slot 8 while the
    // background cross-fades. See setMusic(_:).
    var hostMusic: MusicSnapshot?
    var ownMusicFeed: MusicFeed?
    var lastMusicPoll: CFTimeInterval = -.infinity
    var musicArtImage: CGImage?
    var musicArtTex: MTLTexture?
    var musicArtPrevTex: MTLTexture?
    var musicArtChangedAt: CFTimeInterval = -.infinity
    var musicPrepared = false
    var musicPalette: [RGBA] = []
    var musicPaletteKey: (CGImage?, [RGBA]?) = (nil, nil)
    /// Paused-track linger (Library.musicSettings.linger) for deciding "nothing playing".
    var musicLingerMinutes: Double = MusicSpec().linger
    /// Accessibility Reduce Motion: the Now Playing background drifts at a third of the speed.
    var reduceMotion = false

    // Music backdrop (Full Screen music, MusicPresentation): eased between 0 (the plain style)
    // and 1 (fully behind the music). `musicBackdropKind` is what's drawn while the amount is
    // above 0 — kept through a fade-out after the target went back to `.none`.
    var musicBackdropTarget: MusicBackdrop = .none
    var musicBackdropKind: MusicBackdrop = .none
    var musicBackdropFrom: Double = 0
    var musicBackdropTo: Double = 0
    var musicBackdropBegan: CFTimeInterval = -.infinity
    /// Tools only (the gallery's transition frames): draw the backdrop at exactly this amount.
    var musicBackdropAmountOverride: Double?
    /// The veil's Kawase pyramid (level k = 1/2^k of the frame) and the Album Art backdrop
    /// while it cross-fades with the style. Freed once the backdrop is fully in or out.
    private var veilLevels: [MTLTexture] = []
    var veilArt: MTLTexture?
    /// While Album Art fades out after music stopped: hold the last cover and palette rather
    /// than fading to the idle glow at the same time.
    var musicArtHeld = false

    /// - device: the GPU to render on (the live wallpaper uses the one driving its
    ///   display); nil = the system default.
    /// - pipelines: `.blocking` (default) builds the über-shader here, as it always did;
    ///   `.fastStart` (the screensaver) never waits on a compile and uses the app's pipeline
    ///   archive when it has one — frames are skipped until theirs are built (FXPipelines.swift).
    init?(pixelFormat: MTLPixelFormat, store: SharedStore, device preferredDevice: MTLDevice? = nil,
          pipelines mode: FXPipelines.Mode = .blocking) {
        guard let device = preferredDevice ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.store = store
        // DOTSTUDIO_UI_CLOCK=2026-11-26T15:00:00-05:00: render as if the wall clock read that
        // (UI captures: daylight thumbnails whatever the hour they're taken)
        if let s = ProcessInfo.processInfo.environment["DOTSTUDIO_UI_CLOCK"],
           let d = ISO8601DateFormatter().date(from: s) {
            clockOverride = d
        }
        let t0 = CFAbsoluteTimeGetCurrent()

        // Load the metallib from THIS class's bundle. In the app that's the app
        // bundle; in the screensaver it's the .saver bundle. Using the default
        // library would read Bundle.main — the host process — and fail in the saver.
        let bundle = Bundle(for: MetalRenderer.self)
        let shared = FXPipelines.shared(device: device, format: pixelFormat, makeLibrary: {
            var library = try? device.makeDefaultLibrary(bundle: bundle)
            if library == nil {
                store.debug("metallib from bundle FAILED at \(bundle.bundlePath); trying default")
                library = device.makeDefaultLibrary()
            }
            return library
        }, loadArchive: { device in
            // Only the saver: the archive is built from the installed saver's metallib.
            guard mode == .fastStart else { return nil }
            return PipelineArchive.load(baseDir: store.baseDir,
                                        metallib: bundle.url(forResource: "default", withExtension: "metallib"),
                                        device: device, format: pixelFormat, log: store.debug)
        })
        guard let shared, shared.library.makeFunction(name: "fx_vertex") != nil else {
            store.debug("FATAL shader library/functions missing (library=\(shared == nil ? "nil" : "ok"))")
            return nil
        }
        pipelines = shared
        pipelineMode = mode
        self.pixelFormat = pixelFormat
        switch mode {
        case .blocking:
            guard shared.uber(wait: true) != nil else { return nil }
        case .fastStart:
            _ = shared.uber(wait: false)               // from the archive, or compiling in the background
        }
        WeatherLink.adopt(shared.library, device: device, archive: shared.archive)   // its pipelines use this metallib too
        store.debug(String(format: "renderer init %.1f ms (pipelines %@, über-shader %@)",
                           (CFAbsoluteTimeGetCurrent() - t0) * 1000, "\(mode)",
                           shared.uberState == .ready ? "ready" : "compiling"))

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear
        sd.mipFilter = .linear   // only slideshow photos carry mips; every other texture has one level
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        guard let samplerState = device.makeSamplerState(descriptor: sd) else { return nil }
        sampler = samplerState

        glyphs = GlyphAtlas.make(device: device)

        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: 1, height: 1, mipmapped: false)
        dd.usage = [.shaderRead, .renderTarget]
        guard let dummyTexture = device.makeTexture(descriptor: dd) else { return nil }
        dummy = dummyTexture

        let sem = DispatchSemaphore(value: 2)
        inFlight = sem
        signalInFlight = { _ in sem.signal() }

        super.init()
    }

    // MARK: Preset / media

    func apply(_ preset: Preset, source: SourceSpec) {
        let sourceChanged = (self.source != source)
        pendingTransition = nil                    // this supersedes a switch still waiting
        if preset != self.preset {
            WeatherLink.prewarm(for: preset, device: device, format: pixelFormat)
            pipelines.prewarmScenes(ScenePipelines.ids(for: preset))
            prewarmSpan(preset)                     // a spanned display: the span copies too
            _ = customLink.pipelinesReady(for: preset, device: device, format: pixelFormat)   // starts their compiles
            stepClock.reset()
            filmsChanged = true
        }
        stepRate = FramePacing.steppedFPS(preset)
        self.preset = preset
        self.source = source
        // Pack static uniforms (effect id, params, palette) once per preset change
        // instead of re-reading the params dictionary every pass every frame.
        enabledEffects = preset.effects.filter { $0.enabled }
        packedUniforms = MetalRenderer.pack(enabledEffects)
        pipelineConfig &+= 1
        if sourceChanged {
            if timeBase == .instance { startTime = CACurrentMediaTime(); slideOrigin = startTime }
            loadMedia(for: source)
        }
        ditherHistoryKey = nil
        _ = framePipelinesReady()                  // fastStart: start its compiles now, not at the first draw
    }

    // MARK: Pipelines (what draws with them: MetalRendererPipelines.swift)

    /// The über-shader and the scenes', the veil's and the dither kernels' own pipelines, once built:
    /// a frame asks for one every pass, and FXPipelines' shared table takes a lock and a lookup.
    var uberPSO: MTLRenderPipelineState?
    var scenePSO: [Int32: MTLRenderPipelineState] = [:]
    var veilPSO: [MTLRenderPipelineState?] = [nil, nil]
    var ditherPSO: [String: MTLComputePipelineState] = [:]
    /// Tools (gallery renders, parity checks): every pass draws with its own pipeline when it has
    /// one, built on the spot if need be — never the über-shader's stand-in.
    var waitsForScenePipelines = false
    /// A still (renderThumbnail) shows a clock's minute settled (FXUniforms.still): a card made on
    /// the minute, or a preview of 12:34, reads 12:34 — not the first frame of the changeover that
    /// starts at 12:34:00, which still shows 12:33. Tools turn it off to look at the changeover itself.
    var stillClocksSettle = true
    /// Live frames show a clock's minute settled too: the wallpaper sets it while it holds a still
    /// (battery Still, Low Power, a hot Mac: one frame a minute, drawn just after the minute), or
    /// the held frame would be the changeover's first — the minute before — for a whole minute.
    var settlesClocks = false
    var spanWaitSince: CFTimeInterval?
    /// What framePipelinesReady() checks: bumped whenever the set of styles or backdrops a frame
    /// may draw changes; `readyConfig` = the last one found complete.
    var pipelineConfig = 0
    var readyConfig = -1

    // MARK: Time

    /// Whether this renderer has drawn a frame (the saver fades its view in from black on it).
    var hasDrawnFrame: Bool { drewOnce }

    /// The animation time (seconds) a frame drawn at `now` would use, per the time base.
    /// With `.wallClock` every renderer on the Mac returns the same value at the same moment.
    /// Read-only: it never moves the origin a frame's wrap crossfade is detected against.
    func animationTime(at now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        timeBase == .wallClock ? Self.wallPhase(timeBaseEpoch()) : now - startTime
    }

    /// Seconds into the current wall-clock period (0 ..< wallClockPeriod).
    static func wallPhase(_ epoch: Double) -> Double {
        let p = wallClockPeriod
        return max(epoch - (epoch / p).rounded(.down) * p, 0)
    }

    /// Wall-clock time base: put `startTime` where t = seconds into the current period. When
    /// the origin moves (the hourly wrap, the clock being set, a wake from sleep) that frame
    /// starts a crossfade whose outgoing chain keeps the old origin, so motion never visibly
    /// jumps. Every synced renderer wraps at the same wall time.
    private func syncWallClockOrigin(_ now: CFTimeInterval, allowWrapFade: Bool) {
        let origin = now - Self.wallPhase(timeBaseEpoch())
        if allowWrapFade, abs(origin - startTime) > 0.25, preset != nil {
            // Another fade (a style change) in flight: the wrap waits for it to end, t running
            // on past the period meanwhile, rather than jumping under a chain on screen.
            if outgoing != nil { return }
            // The outgoing chain keeps counting past the period for the 2 s fade.
            beginFade(now: now, duration: 2.0, wallSlides: true)
        }
        startTime = origin
    }

    /// Instance time base: wrap t every `wallClockPeriod`, behind the same 2 s crossfade as the
    /// wall clock's (deferred while another fade is in flight), so it stays a precise Float.
    private func wrapInstanceOrigin(_ now: CFTimeInterval, allowFade: Bool) {
        let p = Self.wallClockPeriod
        guard now - startTime >= p else { return }
        if allowFade, preset != nil {
            if outgoing != nil { return }
            beginFade(now: now, duration: 2.0, wallSlides: false)
        }
        startTime += p * ((now - startTime) / p).rounded(.down)
    }

    /// The slideshow timeline a chain shows: on the wall clock, full-precision epoch seconds
    /// with a fixed photo order (seed 0), so every synced renderer shows the same photo with
    /// the same Ken Burns framing and the hourly wrap never touches it; otherwise the
    /// instance time with this source's own random first photo.
    private func slideClock(wall: Bool, origin: CFTimeInterval, now: CFTimeInterval, epoch: Double) -> SlideClock {
        wall ? SlideClock(t: epoch, seed: 0) : SlideClock(t: now - origin, seed: nil)
    }

    /// Opt-in GPU accounting (live wallpaper power stats): GPU execution time of drawn
    /// frames, accumulated from Metal's completion threads.
    var measuresGPUTime = false
    private let gpuLock = NSLock()
    private var gpuAccum: Double = 0
    private var gpuPrepassAccum: Double = 0
    /// Seconds of GPU time since the last call (thread-safe).
    func takeGPUSeconds() -> Double {
        let s = takeGPUSecondsSplit()
        return s.frames + s.prepasses
    }
    /// The same, split: the frames' own command buffers, and the passes a layered film commits
    /// ahead of them (CustomSceneLink.prepass: mix, mips, look, grain lattice).
    func takeGPUSecondsSplit() -> (frames: Double, prepasses: Double) {
        gpuLock.lock(); defer { gpuLock.unlock() }
        let s = (gpuAccum, gpuPrepassAccum)
        gpuAccum = 0; gpuPrepassAccum = 0
        return s
    }

    /// The GPU-time completion block (opt-in accounting), made once.
    private lazy var accumulateGPUTime: MTLCommandBufferHandler = { [weak self] cb in
        let dt = max(cb.gpuEndTime - cb.gpuStartTime, 0)
#if DOTSTUDIO_PERF
        MetalRenderer.perfNoteGPUSpan(cb.gpuStartTime, cb.gpuEndTime)
#endif
        guard let self else { return }
        self.gpuLock.lock(); self.gpuAccum += dt; self.gpuLock.unlock()
    }
#if DOTSTUDIO_PERF
    /// tools/perf: every measured frame's GPU span, from every renderer — their union is the time
    /// the GPU was busy with this process's frames (summing per-buffer spans counts twice wherever
    /// queues overlap).
    private static let perfSpanLock = NSLock()
    private static var perfSpans: [(Double, Double)] = []
    static func perfNoteGPUSpan(_ a: Double, _ b: Double) {
        guard b > a else { return }
        perfSpanLock.lock(); perfSpans.append((a, b)); perfSpanLock.unlock()
    }
    /// The union of the spans noted since the last call, in seconds.
    static func perfTakeGPUBusy() -> Double {
        perfSpanLock.lock(); let spans = perfSpans.sorted { $0.0 < $1.0 }; perfSpans.removeAll(); perfSpanLock.unlock()
        var total = 0.0, end = -Double.infinity
        for (a, b) in spans {
            if a >= end { total += b - a; end = b } else if b > end { total += b - end; end = b }
        }
        return total
    }
#endif
    private lazy var accumulatePrepassGPUTime: MTLCommandBufferHandler = { [weak self] cb in
        let dt = max(cb.gpuEndTime - cb.gpuStartTime, 0)
        guard let self else { return }
        self.gpuLock.lock(); self.gpuPrepassAccum += dt; self.gpuLock.unlock()
    }
    /// A layered film's own command buffer, before it's committed: GPU time accounting.
    lazy var decoratePrepass: (MTLCommandBuffer) -> Void = { [weak self] cb in
        guard let self, self.measuresGPUTime else { return }
        cb.addCompletedHandler(self.accumulatePrepassGPUTime)
    }
    /// Debug pacing (live wallpaper): called on a Metal thread with each drawn frame's
    /// on-screen time (0 = never shown). Nil = no presented handler at all.
    var onPresented: ((CFTimeInterval) -> Void)?

    /// Pause/resume a video source's decoder while the host draws nothing (the live
    /// wallpaper's pause must stop the decoder too, not just the draws).
    func setMediaPaused(_ paused: Bool) {
        mediaPaused = paused
        restVideo()
        customLink.setFilmsPaused(paused)          // a film scene's clips (CustomFilm)
    }
    private var mediaPaused = false
    /// Only scenes are on screen: they never show the video source.
    private var videoUnused = false
    private var videoRests = false

    /// The video source plays only while the host draws and a style on screen shows it.
    private func restVideo() {
        guard let v = media as? VideoSource, videoRests != (mediaPaused || videoUnused) else { return }
        videoRests.toggle()
        v.setPaused(videoRests)
    }

    /// The style changed: the films of those before it go once none of them is on screen.
    private var filmsChanged = false
    private func releaseOldFilms() {
        guard filmsChanged, outgoing == nil, let preset else { return }
        filmsChanged = false
        customLink.keepFilms(Set(preset.customSceneIDs))
    }

    // MARK: Style changes and media

    /// Switch presets with a GPU crossfade. Falls back to a hard cut when there's
    /// nothing to fade from (first apply) or the duration is negligible.
    func transition(to preset: Preset, source: SourceSpec, duration: Double) {
        guard duration > 0.05, let current = self.preset else {
            apply(preset, source: source)
            return
        }
        let now = CACurrentMediaTime()
        // A same-preset fade in flight (the hourly wrap — a rotation lands on the hour — or a
        // time-base switch) shows one style at two times: replacing its outgoing chain would cut
        // away the one mostly on screen. Let it finish; this switch starts when it ends.
        if let out = outgoing, out.preset == current, now - transitionBegan < transitionDuration {
            pendingTransition = (preset, source, duration)
            pipelineConfig &+= 1
            pipelines.prewarmScenes(ScenePipelines.ids(for: preset))   // built by the time it starts
            prewarmSpan(preset)
            return
        }
        beginFade(now: now, duration: duration, wallSlides: timeBase == .wallClock)
        apply(preset, source: source)   // shared global source ⇒ no media reload mid-fade
    }

    /// Starts a switch `transition` held back, once the fade it waited for is over (or at
    /// once, without a fade, for a held frame).
    private func startPendingTransition(_ now: CFTimeInterval, settled: Bool) {
        guard let p = pendingTransition,
              settled || outgoing == nil || now - transitionBegan >= transitionDuration else { return }
        pendingTransition = nil
        outgoing = nil
        if settled { apply(p.preset, source: p.source) }
        else { transition(to: p.preset, source: p.source, duration: p.duration) }
    }

    private func ensureFadeTextures(width: Int, height: Int, format: MTLPixelFormat) {
        if fadeOld?.width == width, fadeOld?.height == height, fadeNew != nil { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format,
                                                         width: max(width, 1), height: max(height, 1),
                                                         mipmapped: false)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        fadeOld = device.makeTexture(descriptor: d)
        fadeNew = device.makeTexture(descriptor: d)
    }

    /// Sun/location for the Universe effect, cached for a second.
    func cachedAstro() -> (sun: simd_float3, userLon: Float, userLat: Float, hasLoc: Bool) {
        let now = CACurrentMediaTime()
        if let c = astroCached, now - c.at < 1 { return c.value }
        let v = MetalRenderer.astro(location: location)
        astroCached = (now, v)
        return v
    }

    private func loadMedia(for source: SourceSpec) {
        media = nil
        if source.kind == .collection {
            // Interval/motion edits keep the decoded photos; a new photo list reloads.
            if let c = collection, c.filenames == (source.mediaFilenames ?? []) {
                c.update(source)
            } else {
                collection = CollectionSource(spec: source, store: store, device: device, live: true)
                if collection == nil { store.debug("slideshow has no photos (builtIn=\(source.usesBuiltInPhotos))") }
            }
            return
        }
        collection = nil
        guard source.kind != .gradient, let name = source.mediaFilename else { return }
        let url = DisplayStill.mediaURL(name, store: store)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        switch source.kind {
        case .image: media = loadsMediaAsync ? ImageSource(loading: url, device: device) : ImageSource(url: url, device: device)
        case .video:
            media = VideoSource(url: url, device: device)
            videoUnused = false
            videoRests = false
            restVideo()                            // (loaded while held: it never starts)
        case .gradient, .collection: break
        }
    }

    /// FXUniforms.clock / .date for `wall`: computed once per reading (every pass of both chains
    /// of a frame shares one), the day of the year once per day.
    func wallClockUniforms(_ wall: Date) -> (simd_float4, simd_float4) {
        if let c = clockCache, c.wall == wall { return (c.clock, c.date) }
        let v = MetalRenderer.wallClock(wall, day: &dayCache)
        clockCache = (wall, v.0, v.1)
        return v
    }
    private var clockCache: (wall: Date, clock: simd_float4, date: simd_float4)?
    private var dayCache: DayOfYear?

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        sizeOffscreen(size, format: view.colorPixelFormat)
    }

    /// The live frames draw at `size` from now on.
    private func sizeOffscreen(_ size: CGSize, format: MTLPixelFormat) {
        if let p = pingPong, p.format == format, drawableSize == size { return }
        drawableSize = size
        pingPong = PingPong(device: device, size: size, format: format)
    }

    func draw(in view: MTKView) {
        // The screensaver host drives each frame manually (see DotSaverView) rather than
        // through MTKView's display link, so nothing drains an autorelease pool per frame.
        // Without this pool the per-frame CAMetalDrawable / IOSurface / command buffer
        // objects accumulate and leak GPU memory (grew to ~14 GB over days of idle).
        autoreleasepool {
            // Match the offscreen textures to the drawable. In a screensaver the view is
            // created at full size before the delegate is set, so the initial
            // drawableSizeWillChange callback can be missed — catch up here if needed.
            let ds = view.drawableSize
            if pingPong == nil || drawableSize != ds { mtkView(view, drawableSizeWillChange: ds) }
            // fastStart: nothing until this frame's pipelines exist (the saver shows black).
            guard preset != nil, framePipelinesReady(),
                  let final = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable else { return }
            encodeFrame(final: .descriptor(final), drawable: drawable, size: ds, format: view.colorPixelFormat)
        }
    }

    /// One frame straight into a CAMetalLayer, from whichever thread owns this renderer
    /// (the live wallpaper's render thread). The layer's drawableSize is the render size.
    /// - settled: the host will hold this frame (a still wallpaper) rather than draw the next
    ///   one shortly: finish any crossfade in progress (style, time-base wrap, track change)
    ///   and show the end state, instead of a first fade frame that would stay on screen.
    /// - Returns: whether a frame was encoded and committed.
    /// - presentAt: when the frame will be on screen (a display link's targetTimestamp, the
    ///   saver's frame grid — FrameGrid), if the host knows it: every style's time is then taken
    ///   from it rather than from when the frame happens to be encoded, so motion advances by
    ///   exactly the frame interval (and a stepped style's steps land on the draws: StepClock).
    /// - waits: false never blocks the calling thread — the screensaver host draws every
    ///   display on its one main thread, where a wait for one display's in-flight slot or drawable
    ///   stalled all of them. With no slot or drawable free the frame is skipped (counted in
    ///   `skippedFrames`): the previous one stays on screen, and the next tick draws.
    @discardableResult
    func draw(to layer: CAMetalLayer, settled: Bool = false, presentAt: CFTimeInterval? = nil,
              waits: Bool = true) -> Bool {
        autoreleasepool {
            let ds = layer.drawableSize
            // fastStart (the saver): nothing, not even a drawable, until this frame's pipelines exist.
            guard preset != nil, ds.width > 0, ds.height > 0, !mediaPending else { return false }
            guard framePipelinesReady() else {
                if drewOnce { skippedFrames += 1 }     // (a span copy compiling: the last frame holds)
                return false
            }
            sizeOffscreen(ds, format: layer.pixelFormat)
            shareTex = nil                        // (a shared draw's frame: not needed for this one)
#if DOTSTUDIO_PERF
            let w0 = CACurrentMediaTime()
#endif
            var slotHeld = false
            let drawable: CAMetalDrawable
            if waits {
                // (a drawable already fetched for this layer first: it would otherwise sit unused)
                guard let d = prefetcher(for: layer)?.take(size: ds, refill: false) ?? layer.nextDrawable() else { return false }
                drawable = d
            } else {
                guard inFlight.wait(timeout: .now()) == .success else { skippedFrames += 1; return false }
                slotHeld = true
                // The drawable fetched in the background since the last frame (and the next one
                // asked for); none yet: skip. The very first frame takes one here — a fresh
                // layer has them all free, so that never waits.
                let fetcher = prefetcher(for: layer, make: true)
                guard let d = fetcher?.take(size: ds, refill: true) ?? (drewOnce ? nil : layer.nextDrawable()) else {
                    inFlight.signal()
                    skippedFrames += 1
                    return false
                }
                drawable = d
            }
#if DOTSTUDIO_PERF
            let w = CACurrentMediaTime() - w0
            perfDrawableWait += w
            perfDrawableWaitMax = max(perfDrawableWaitMax, w)
#endif
            // Every pass writes every pixel (fullscreen triangle, no blending), so the old
            // contents never need loading or clearing (a `.texture` target's actions).
            return encodeFrame(final: .texture(drawable.texture), drawable: drawable, size: ds,
                               format: layer.pixelFormat, settled: settled, presentAt: presentAt,
                               slotHeld: slotHeld) != nil
        }
    }

    /// The prefetcher for `layer` (nil unless one was made: `make`). A renderer draws to one
    /// layer; a new one replaces it.
    private func prefetcher(for layer: CAMetalLayer, make: Bool = false) -> DrawablePrefetcher? {
        if let p = prefetcher, p.layer === layer { return p }
        guard make else { return nil }
        prefetcher = DrawablePrefetcher(layer: layer)
        return prefetcher
    }

    // MARK: Draw once, show on twins (the live wallpaper)

    /// The frame a shared draw renders once (draw(to:mirrors:)), then copies to every drawable.
    /// Dropped by the next ordinary draw.
    private var shareTex: MTLTexture?

    /// A twin display's drawable for a frame another renderer draws (draw(to:mirrors:)): the one
    /// its own prefetcher fetched since its last frame, never waiting (nil: it skips this frame,
    /// counted in its skippedFrames). The renderer that owns `layer` hands it out, so the layer
    /// keeps one prefetcher whichever renderer draws its frames.
    func mirrorDrawable(for layer: CAMetalLayer) -> CAMetalDrawable? {
        // (this renderer draws nothing meanwhile: a fade it began ends here, on the other's frames)
        if outgoing != nil, CACurrentMediaTime() - transitionBegan >= transitionDuration {
            outgoing = nil
            fadeOld = nil; fadeNew = nil
        }
        releaseOldFilms()
        let ds = layer.drawableSize
        guard ds.width > 0, ds.height > 0, let fetcher = prefetcher(for: layer, make: true) else { return nil }
        guard let d = fetcher.take(size: ds, refill: true) else { skippedFrames += 1; return nil }
        return d
    }

    /// A twin display a shared draw copies its frame to: its own renderer (which hands out the
    /// layer's drawables: mirrorDrawable) and layer.
    struct Mirror {
        let renderer: MetalRenderer
        let layer: CAMetalLayer
    }

    /// One frame for several displays showing the very same picture (WallpaperRenderLoop's twins):
    /// rendered once, offscreen, at `layer`'s drawable size, then copied into this layer's drawable
    /// and each mirror's — the twins' own renderers stay idle. Never blocks (draw(to:waits: false)'s
    /// rules: no slot or drawable for `layer`, nothing is drawn; a mirror without a drawable free
    /// just misses this frame). Each mirror's drawable must be `layer`'s size and pixel format.
    /// A mirror is presented at `presentAt` (the leader's display-link target): its own display
    /// shows the frame at its first refresh from then — the same instant on twins at one rate, and
    /// a steady phase whatever the GPU's finishing time.
    /// - Returns: nil if nothing was drawn, else for each mirror whether it got the frame.
    func draw(to layer: CAMetalLayer, mirrors: [Mirror], presentAt: CFTimeInterval?) -> [Bool]? {
        autoreleasepool {
            let ds = layer.drawableSize
            guard preset != nil, ds.width > 0, ds.height > 0, !mediaPending, drewOnce else { return nil }
            guard framePipelinesReady() else { skippedFrames += 1; return nil }
            sizeOffscreen(ds, format: layer.pixelFormat)
            guard inFlight.wait(timeout: .now()) == .success else { skippedFrames += 1; return nil }
            guard let own = prefetcher(for: layer, make: true)?.take(size: ds, refill: true) else {
                inFlight.signal()
                skippedFrames += 1
                return nil
            }
            let copies = mirrors.map { $0.renderer.mirrorDrawable(for: $0.layer) }
            guard copies.contains(where: { $0 != nil }) else {
                // No twin has a drawable free: an ordinary frame for this display alone.
                shareTex = nil
                return encodeFrame(final: .texture(own.texture), drawable: own, size: ds, format: layer.pixelFormat,
                                   presentAt: presentAt, slotHeld: true) != nil ? copies.map { _ in false } : nil
            }
            if shareTex?.width != Int(ds.width) || shareTex?.height != Int(ds.height) || shareTex?.pixelFormat != layer.pixelFormat {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: layer.pixelFormat, width: Int(ds.width),
                                                                 height: Int(ds.height), mipmapped: false)
                d.usage = [.shaderRead, .renderTarget]
                d.storageMode = .private
                shareTex = device.makeTexture(descriptor: d)
            }
            guard let tex = shareTex else { inFlight.signal(); return nil }
            let presented = onPresented
            let drawn = encodeFrame(final: .texture(tex), drawable: nil, size: ds, format: layer.pixelFormat,
                                    presentAt: presentAt, slotHeld: true) { [self] cmd in
                // The copies: the shared frame into each drawable (a full-screen pass — drawables
                // are framebuffer-only, no blits), this display's presented as usual.
                encodeBlend(cmd, final: .texture(own.texture), newTex: tex, oldTex: tex, progress: 1, size: ds)
                if let presented { own.addPresentedHandler { presented($0.presentedTime) } }
                cmd.present(own)
                for case let d? in copies {
                    encodeBlend(cmd, final: .texture(d.texture), newTex: tex, oldTex: tex, progress: 1, size: ds)
                    if let presentAt { cmd.present(d, atTime: presentAt) } else { cmd.present(d) }
                }
            } != nil
            return drawn ? copies.map { $0 != nil } : nil
        }
    }

    /// One live frame — the same path as `draw(to:)`: time base, crossfades, slideshow
    /// clock, track-change fade — rendered offscreen and read back. For checks in the gallery
    /// tool; it resizes the renderer's working textures, so never call it between live draws.
    func renderFrame(width: Int, height: Int, settled: Bool = false) -> CGImage? {
        let fmt: MTLPixelFormat = .bgra8Unorm
        let ds = CGSize(width: width, height: height)
        guard preset != nil, width > 0, height > 0 else { return nil }
        sizeOffscreen(ds, format: fmt)
        let fd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
        fd.usage = [.shaderRead, .renderTarget]
        fd.storageMode = .shared
        guard let out = device.makeTexture(descriptor: fd) else { return nil }
        guard let cmd = encodeFrame(final: .texture(out), drawable: nil, size: ds, format: fmt, settled: settled) else { return nil }
        cmd.waitUntilCompleted()
        return readBack(out)
    }

    /// Encode and commit one frame of the current preset into `final` (presenting
    /// `drawable` when there is one). Returns the committed command buffer.
    /// - slotHeld: the caller already took this frame's in-flight slot (a non-blocking draw).
    /// - finish: encodes the frame's last passes before it is committed (a shared draw's copies).
    @discardableResult
    private func encodeFrame(final: PassTarget, drawable: MTLDrawable?, size ds: CGSize, format: MTLPixelFormat,
                             settled: Bool = false, presentAt: CFTimeInterval? = nil,
                             slotHeld: Bool = false, finish: ((MTLCommandBuffer) -> Void)? = nil) -> MTLCommandBuffer? {
        guard framePipelinesReady() else { if slotHeld { inFlight.signal() }; return nil }
        startPendingTransition(CACurrentMediaTime(), settled: settled)
        guard let preset = preset, let pong = pingPong else { if slotHeld { inFlight.signal() }; return nil }
        // (asked before drawing: one built meanwhile is worth a frame more, one missed is held for good)
        awaitsCustomPipelines = settled && !preset.customSceneIDs.isEmpty
            && !customLink.pipelinesReady(for: preset, device: device, format: format)

        // Throttle frames-in-flight; released in the command buffer's completion handler.
        if !slotHeld { inFlight.wait() }
        guard let cmd = queue.makeCommandBuffer() else { inFlight.signal(); return nil }
        // (blocks made once: a Swift closure handed to addCompletedHandler is a new block per frame)
        cmd.addCompletedHandler(signalInFlight)
        if measuresGPUTime { cmd.addCompletedHandler(accumulateGPUTime) }
        frameCustomHashes.removeAll(keepingCapacity: true)
        apronUsed = false
        defer {
            pong.endFrame()
            if !apronUsed { apronA = nil; apronB = nil }
        }

        let now = CACurrentMediaTime()
        let wall = clockOverride ?? Date()          // one wall-clock reading for every pass of the frame
        if settled, outgoing != nil {
            outgoing = nil                       // a held frame shows where the fade ends
            fadeOld = nil; fadeNew = nil
        }
        releaseOldFilms()
        if timeBase == .wallClock { syncWallClockOrigin(now, allowWrapFade: drewOnce && !settled) }
        else { wrapInstanceOrigin(now, allowFade: drewOnce && !settled) }
        drewOnce = true
        // Every style's time is the frame's presentation time when the host knows it (a display
        // link's target; the saver's frame grid), not `now`: `now` moves with how long the frames
        // encoded before this one took — on the saver's shared thread, the other displays' — so
        // a constant-speed scene (Bounce) advanced unevenly and judders. Two displays at the same
        // rate are handed the same grid times, so they draw the same t; a span's slices on displays
        // with different refresh rates each show the moment they reach the screen. Kept within
        // ¼ s of now (a late or stale timestamp never moves the time base far).
        let at = presentAt.map { min(max($0, now - 0.25), now + 0.25) } ?? now
        let tFree = Float(at - startTime)        // (the Album Art backdrop's own motion: never stepped)
        var t = tFree
        if let rate = stepRate {
            t = Float(stepClock.time(at - startTime, rate: rate, at: at))
        }
        lastFrameTime = Double(t)
        frameSpan = makeFrameSpan(ds, preset: preset)
        defer { frameSpan = nil }
        let lapse = lapseClock(at: now)
        frameCostNsPerPixel = 0
        defer { lastFrameCostNsPerPixel = frameCostNsPerPixel }
        // Full Screen music's backdrop: a held frame shows where its ease ends.
        if settled, musicBackdropAmountOverride == nil {
            musicBackdropFrom = musicBackdropTo
            musicBackdropBegan = -.infinity
        }
        let backdrop = musicBackdropAmount(at: now)
        if backdrop <= 0, musicBackdropTo <= 0, musicBackdropAmountOverride == nil {
            musicBackdropKind = .none                  // fully out: free the veil's textures
            veilLevels = []
            veilArt = nil
        }
        let artPreset: Preset? = backdrop > 0 ? musicBackdropKind.artPreset : nil
        // The art chain draws its part of music's picture (artSlice: music placement's, or the
        // span group's whole desk; nil = its own); the style keeps its own (frameSpan).
        let styleSpan = frameSpan
        let artSpan = makeMusicFrameSpan(ds)
        // Album Art fading out after the music stopped keeps the cover it had.
        musicArtHeld = artPreset != nil && musicBackdropTo <= 0
        // Now Playing (a style, or the Album Art backdrop): poll / upload artwork before any
        // pass samples it.
        if preset.isMusicScene || (outgoing?.preset.isMusicScene ?? false) || artPreset != nil
            || preset.customUses("music") {
            prepareMusic(cmd, now: now, wall: wall, fade: !settled)
        } else {
            releaseMusic()
        }
        // Album Art (or the artwork, or black) fully up: the style is hidden behind it, so only
        // that is drawn.
        let black = musicBackdropKind == .black
        if backdrop >= 1, artPreset != nil || black {
            veilArt = nil
            veilLevels = []
            if outgoing != nil, now - transitionBegan >= transitionDuration {
                outgoing = nil                   // a style change behind the art finished unseen
                fadeOld = nil; fadeNew = nil
            }
            if let art = artPreset {
                let chain = MetalRenderer.artChain(art)
                frameSpan = artSpan
                encodePasses(cmd, final: final, pong: pong, size: drawableSize, time: tFree,
                             preset: art, source: MetalRenderer.noSource, sourceTex: nil, effects: chain.effects,
                             packedUniforms: chain.packed, wall: wall, lapse: lapse)
                frameSpan = styleSpan
            } else if let enc = makeClearingEncoder(cmd, final) {
                enc.endEncoding()                // black: one clear, nothing drawn
            }
            finish?(cmd)
            if let drawable {
                if let onPresented { drawable.addPresentedHandler { onPresented($0.presentedTime) } }
                cmd.present(drawable)
            }
            watchCustomFaults(cmd)
            cmd.commit()
            return cmd
        }
        // Easing in or out of the Album Art: draw it first (it uses the ping-pong textures the
        // style then reuses), into its own texture for the veil's composite.
        var artTex: MTLTexture?
        if let art = artPreset,
           let tex = ensureVeilArt(width: Int(ds.width), height: Int(ds.height), format: format) {
            let chain = MetalRenderer.artChain(art)
            frameSpan = artSpan
            encodePasses(cmd, final: .texture(tex), pong: pong,
                         size: drawableSize, time: tFree, preset: art, source: MetalRenderer.noSource, sourceTex: nil,
                         effects: chain.effects, packedUniforms: chain.packed, wall: wall, lapse: lapse)
            frameSpan = styleSpan
            artTex = tex
        } else {
            veilArt = nil
        }
        // Slideshow state comes from the source clock (see slideClock): both chains of a
        // preset crossfade show the same photo; a time-base switch fades between the two
        // clocks' photos. Scenes ignore the source, so an idle slideshow doesn't decode photos.
        let wantsSource = !preset.isScene || (outgoing.map { !$0.preset.isScene } ?? false)
        var slides: SlideFrame?
        var outSlides: SlideFrame?
        if wantsSource, let c = collection {
            let epoch = timeBaseEpoch()
            let inClock = slideClock(wall: timeBase == .wallClock, origin: slideOrigin, now: now, epoch: epoch)
            let outClock = outgoing.map { slideClock(wall: $0.wallSlides, origin: $0.slideOrigin, now: now, epoch: epoch) }
            if let outClock, outClock != inClock {
                let f = c.frames(at: [inClock, outClock], sync: false)
                slides = f[0]; outSlides = f[1]
            } else {
                slides = c.frame(clock: inClock, sync: false)    // the usual single clock: no arrays
                outSlides = slides
            }
        }
        let sTex = media?.currentTexture() ?? slides?.texA
        // (once it has a frame to start from, so a style that shows it never waits for one)
        videoUnused = !wantsSource && (media as? VideoSource)?.hasFrame == true
        restVideo()
        if !loggedFirstFrame {
            loggedFirstFrame = true
            store.debug(String(format: "first draw %.0f ms after init ", (CACurrentMediaTime() - createdAt) * 1000) + "size=\(drawableSize) effects=\(preset.effects.count) srcTexNil=\(sTex == nil) sourceKind=\(source.kind.rawValue)")
        }

        // Behind Full Screen music the style renders offscreen — into a ping-pong texture its
        // own last pass doesn't read — and the veil composites it into `final`.
        let veiled = backdrop > 0 && !black && veilAvailable
        // Easing into or out of black: the style offscreen, then faded toward black.
        let dimmed = backdrop > 0 && black
        let offscreen = veiled || dimmed
        // encodePasses: pass i < last writes pong[i % 2], the last (i = effects) reads pong[(i − 1) % 2].
        let chainOut = offscreen ? pong.target(enabledEffects.count) : nil
        let styleTex = chainOut
        var blended = false
        if let out = outgoing {
            let progress = (now - transitionBegan) / max(transitionDuration, 0.001)
            if progress >= 1 {
                outgoing = nil
                fadeOld = nil; fadeNew = nil     // ~2 drawables of VRAM back until the next fade
            } else {
                ensureFadeTextures(width: Int(ds.width), height: Int(ds.height),
                                   format: format)
                if let fo = fadeOld, let fn = fadeNew {
                    // Outgoing chain → fadeOld (its own time base keeps its motion coherent).
                    encodePasses(cmd, final: .texture(fo), pong: pong,
                                 size: drawableSize, time: Float(at - out.startTime),
                                 preset: out.preset, source: source,
                                 sourceTex: media?.currentTexture() ?? outSlides?.texA,
                                 slides: outSlides, effects: out.effects, packedUniforms: out.packed,
                                 chain: out.chain, wall: wall, lapse: lapse)
                    // Incoming chain → fadeNew. The shared ping-pong is safe: the chains
                    // encode sequentially and each result is parked before the next starts.
                    encodePasses(cmd, final: .texture(fn), pong: pong,
                                 size: drawableSize, time: t, preset: preset, source: source,
                                 sourceTex: sTex, slides: slides, effects: enabledEffects,
                                 packedUniforms: packedUniforms, chain: chainID, wall: wall, lapse: lapse)
                    // Both chains are parked: the ping-pong is free for the blend when veiled.
                    encodeBlend(cmd, final: chainOut.map { .texture($0) } ?? final, newTex: fn, oldTex: fo,
                                progress: Float(progress), size: drawableSize)
                    blended = true
                }
            }
        }
        if !blended {
            encodePasses(cmd, final: chainOut.map { .texture($0) } ?? final, pong: pong,
                         size: drawableSize, time: t, preset: preset, source: source,
                         sourceTex: sTex, slides: slides, effects: enabledEffects,
                         packedUniforms: packedUniforms, chain: chainID, wall: wall, lapse: lapse)
        }
        if veiled, let styleTex {
            encodeVeil(cmd, style: styleTex, final: final, size: drawableSize, amount: backdrop,
                       art: artTex, span: artSpan, pyramid: &veilLevels)
        } else if dimmed, let styleTex {
            encodeBlend(cmd, final: final, newTex: blackTexture, oldTex: styleTex, progress: Float(backdrop),
                        size: drawableSize)
        }
        finish?(cmd)
        if let drawable {
            if let onPresented { drawable.addPresentedHandler { onPresented($0.presentedTime) } }
            cmd.present(drawable)
        }
        watchCustomFaults(cmd)
        cmd.commit()
        return cmd
    }

    /// The last held frame drew a Custom Scene's stand-in, its own pipeline still being built: the
    /// host draws again when it's ready (a held frame has no next one).
    private(set) var awaitsCustomPipelines = false

    /// A frame that drew Custom Scene pipelines: if its command buffer fails on the GPU (a
    /// timeout, a page fault), those scenes are switched to their stand-in until edited.
    func watchCustomFaults(_ cmd: MTLCommandBuffer) {
        guard !frameCustomHashes.isEmpty else { return }
        let hashes = frameCustomHashes
        let link = customLink
        let log = store.debugEnabled ? store : nil
        cmd.addCompletedHandler { cb in
            guard cb.status == .error else { return }
            let reason = cb.error?.localizedDescription ?? "GPU error"
            for h in hashes {
                CustomScenePipelines.reportGPUFault(hash: h, packageDir: link.packageDir(forHash: h), reason: reason)
            }
            log?.debug("custom scene GPU fault (\(reason)): disabled \(hashes.count) pipeline(s)")
        }
        frameCustomHashes.removeAll(keepingCapacity: true)
    }

    /// The one descriptor every `.texture` pass is encoded from. The encoder copies it, so it is
    /// pointed at the pass's texture only for the call (it holds none between passes) — instead
    /// of a new descriptor (four allocations) per pass per frame. Used on the drawing thread only.
    let passDescriptor: MTLRenderPassDescriptor = {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        return d
    }()
    lazy var passAttachment: MTLRenderPassColorAttachmentDescriptor = passDescriptor.colorAttachments[0]

    /// One opaque black texel: what a fade into black (MusicBackdrop.black) blends toward.
    private lazy var blackTexture: MTLTexture = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return dummy }
        var px: [UInt8] = [0, 0, 0, 255]
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return t
    }()
    private static let noSource = SourceSpec()
}
