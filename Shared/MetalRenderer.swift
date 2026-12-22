//  MetalRenderer.swift — renders a Preset as a chain of fullscreen shader passes.

import Metal
import MetalKit
import simd
import QuartzCore

final class MetalRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    /// fx_fragment, the music veil and the dither kernels, shared per GPU and format (FXPipelines.swift).
    private let pipelines: FXPipelines
    let pipelineMode: FXPipelines.Mode
    /// The format the live passes draw in (the view's / layer's).
    private let pixelFormat: MTLPixelFormat
    private let sampler: MTLSamplerState
    private let glyphs: MTLTexture?
    private let dummy: MTLTexture
    /// Universe's planet maps load on first use; every other effect binds placeholders.
    private lazy var planetTex = PlanetTextures(device: device, queue: queue)
    private lazy var planetPlaceholder = PlanetTextures(placeholderFor: device)
    private func planetTextures(for effect: Int32) -> PlanetTextures {
        effect == EffectKind.universe.shaderID ? planetTex : planetPlaceholder
    }

    /// The live frames' offscreen targets (one renderer draws one size at a time).
    private var pingPong: PingPong?
    private var drawableSize: CGSize = .zero

    // Serial dither (error diffusion / Riemersma) compute resources (its kernels: `pipelines`).
    private var gridTex: MTLTexture?
    private var errBuf: MTLBuffer?
    private var gridW = 0, gridH = 0, gridCell = 1
    /// What the dither history in `errBuf` was made with (packed params, colours, grid). Any
    /// change (another preset, an edited param, a resize) or apply() starts from no history:
    /// a different dither must never inherit the previous one's pattern.
    private var ditherHistoryKey: [Float]?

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
    private var drewOnce = false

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
    private var thumbCollections: [Int: CollectionSource] = [:]
    private let store: SharedStore
    private lazy var weatherLink = WeatherLink(baseDir: store.baseDir)   // Shared/Weather
    /// Custom Scene inputs: the bound signals' values, eased (Shared/Signals/SceneInputs.swift).
    private lazy var signalLink = SignalLink(baseDir: store.baseDir)
    /// Custom Scenes: their packages, uniforms and runtime-compiled pipelines (CustomSceneLink.swift).
    private(set) lazy var customLink = CustomSceneLink(store: store.baseDir)
    /// The custom pipelines this frame's passes drew with (their hashes), watched for a GPU fault.
    private var frameCustomHashes: [String] = []
    /// While renderThumbnail draws: one-off frames (a film shows posters; compiles are waited for).
    private var thumbnailing = false
    /// DSMusic.level: eases toward 1 while music plays (CustomSceneLink).
    private var customMusicLevel: Double = 0
    private var customMusicAt: CFTimeInterval = 0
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
    private var artSlice: SpanSlice? {
        if musicUnspanned { return nil }
        return musicSpan ?? span?.musicBackdrop
    }

    /// The span copy the music backdrop's slice draws with (spanPipeline's choice for scene 66).
    private var musicSpanFunction: String? {
        guard let ms = artSlice else { return nil }
        return ms.music != nil ? FXPipelines.spanMusicFunction : ScenePipelines.functionName(EffectKind.nowPlaying.shaderID)
    }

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
    private var frameCostNsPerPixel: Double = 0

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
    private struct Outgoing {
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
    private var outgoing: Outgoing?
    /// A preset switch asked for while a same-preset fade (the hourly wrap, a time-base
    /// switch) was in flight: started as soon as that fade ends (see `transition`).
    private var pendingTransition: (preset: Preset, source: SourceSpec, duration: Double)?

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
    private var hostMusic: MusicSnapshot?
    private var ownMusicFeed: MusicFeed?
    private var lastMusicPoll: CFTimeInterval = -.infinity
    private var musicArtImage: CGImage?
    private var musicArtTex: MTLTexture?
    private var musicArtPrevTex: MTLTexture?
    private var musicArtChangedAt: CFTimeInterval = -.infinity
    private var musicPrepared = false
    private var musicPalette: [RGBA] = []
    private var musicPaletteKey: (CGImage?, [RGBA]?) = (nil, nil)
    /// Paused-track linger (Library.musicSettings.linger) for deciding "nothing playing".
    var musicLingerMinutes: Double = MusicSpec().linger
    /// Accessibility Reduce Motion: the Now Playing background drifts at a third of the speed.
    var reduceMotion = false

    // Music backdrop (Full Screen music, MusicPresentation): eased between 0 (the plain style)
    // and 1 (fully behind the music). `musicBackdropKind` is what's drawn while the amount is
    // above 0 — kept through a fade-out after the target went back to `.none`.
    private var musicBackdropTarget: MusicBackdrop = .none
    private var musicBackdropKind: MusicBackdrop = .none
    private var musicBackdropFrom: Double = 0
    private var musicBackdropTo: Double = 0
    private var musicBackdropBegan: CFTimeInterval = -.infinity
    /// Tools only (the gallery's transition frames): draw the backdrop at exactly this amount.
    var musicBackdropAmountOverride: Double?
    /// The veil's Kawase pyramid (level k = 1/2^k of the frame) and the Album Art backdrop
    /// while it cross-fades with the style. Freed once the backdrop is fully in or out.
    private var veilLevels: [MTLTexture] = []
    private var veilArt: MTLTexture?
    /// While Album Art fades out after music stopped: hold the last cover and palette rather
    /// than fading to the idle glow at the same time.
    private var musicArtHeld = false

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

    // MARK: Pipelines

    /// The über-shader every fx pass draws with. Blocking hosts built it at init; a fastStart
    /// renderer draws only once framePipelinesReady() says it's there (renderThumbnail, which
    /// the saver never calls, would wait for it).
    /// Kept here once built: a frame asks for it every pass, and FXPipelines' shared table takes
    /// a lock and a lookup (the renderer outlives no purge: the saver frees both together).
    private var fxPipeline: MTLRenderPipelineState? {
        if let p = uberPSO { return p }
        uberPSO = pipelines.uber(wait: true)
        return uberPSO
    }
    private var uberPSO: MTLRenderPipelineState?

    /// The pipeline a pass of effect `id` draws with: its own (ScenePipelines: fx_scene_<id>,
    /// compiled for that scene alone) once built, else the über-shader, which draws the same
    /// frame. Never waits for a compile (apply() starts it) unless `waitsForScenePipelines`.
    private func passPipeline(_ id: Int32) -> MTLRenderPipelineState? {
        if ScenePipelines.functionName(id) != nil {
            if let p = scenePSO[id] { return p }
            if let p = pipelines.scene(id, wait: waitsForScenePipelines) {
                scenePSO[id] = p
                return p
            }
            if pipelines.sceneState(id) == .failed, let fx = fxPipeline {
                scenePSO[id] = fx                  // (it won't come: stop asking every frame)
                return fx
            }
        }
        return fxPipeline
    }
    private var scenePSO: [Int32: MTLRenderPipelineState] = [:]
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

    /// The music veil's passes and the error-diffusion kernels: built on first use (a fastStart
    /// renderer has them before it draws a frame that uses them: framePipelinesReady).
    private func veilPipeline(down: Bool) -> MTLRenderPipelineState? {
        if let p = veilPSO[down ? 0 : 1] { return p }
        let p = pipelines.veil(down: down, wait: true)
        veilPSO[down ? 0 : 1] = p
        return p
    }
    private var veilPSO: [MTLRenderPipelineState?] = [nil, nil]

    private func ditherPipeline(_ name: String) -> MTLComputePipelineState? {
        if let p = ditherPSO[name] { return p }
        let p = pipelines.compute(name, wait: true)
        ditherPSO[name] = p
        return p
    }
    private var ditherPSO: [String: MTLComputePipelineState] = [:]

    /// Whether the music veil can draw.
    private var veilAvailable: Bool { veilPipeline(down: true) != nil && veilPipeline(down: false) != nil }

    /// fastStart: whether every pipeline the next frame may draw with is built — the über-shader,
    /// and as the frame needs them the dither kernels, the veil and the weather skies. What
    /// isn't is requested (built in the background, unless the archive has it) and the frame is
    /// skipped: the saver shows black rather than wait, or draw a frame missing a pass.
    /// A blocking renderer builds on demand: always true.
    func framePipelinesReady() -> Bool {
        guard pipelineMode == .fastStart, let preset else { return true }
        // Everything this configuration needs was there: nothing has changed since (a new style,
        // fade or backdrop bumps `pipelineConfig`), and a built pipeline never goes away under a
        // live renderer. Saves the per-frame walk (and its arrays) on every saver frame.
        if readyConfig == pipelineConfig { return true }
        var ready = true
        // No über-shader, no frame (if it failed to compile: black, as when init used to fail).
        // The rest: a failure is as ready as it gets — those passes are left out, as before.
        if pipelines.uber(wait: false) == nil { ready = false }
        var presets = [preset]
        if let o = outgoing { presets.append(o.preset) }
        if let p = pendingTransition?.preset { presets.append(p) }
        for b in [musicBackdropTarget, musicBackdropKind] {
            if let a = b.artPreset { presets.append(a) }
        }
        if presets.contains(where: { $0.effects.contains { $0.enabled && isSerialDither($0) } }) {
            for k in FXPipelines.ditherKernels where pipelines.compute(k, wait: false) == nil {
                if pipelines.computeState(k) != .failed { ready = false }
            }
        }
        if musicBackdropTarget.usesVeil || musicBackdropKind.usesVeil {
            for down in [true, false] where pipelines.veil(down: down, wait: false) == nil {
                if pipelines.veilState(down: down) != .failed { ready = false }
            }
        }
        for p in presets where !WeatherLink.pipelinesReady(for: p, device: device, format: pixelFormat) {
            ready = false
        }
        // The style's own scene pipelines (ScenePipelines): the first frame waits for them, so the
        // saver starts on them. Later, a pass draws with fx_fragment until its own is built (the
        // same frame, ±1 level): a style change mid-animation never waits on one.
        if !drewOnce {
            for id in ScenePipelines.ids(for: preset) where pipelines.scene(id, wait: false) == nil {
                if pipelines.sceneState(id) != .failed { ready = false }
            }
            // A Custom Scene's runtime-compiled pipeline likewise (later ones draw their stand-in
            // until compiled — a style change never freezes the screen on a compile).
            if !customLink.pipelinesReady(for: preset, device: device, format: pixelFormat) { ready = false }
        }
        if !spanPipelinesReady(presets) { ready = false }
        // Music placement's backdrop slice: its span copy (no stand-in, like a span's).
        if musicBackdropTarget.artPreset != nil || musicBackdropKind.artPreset != nil, let name = musicSpanFunction,
           pipelines.spanCopy(of: name, wait: false) == nil, pipelines.spanState(of: name) != .failed {
            ready = false
        }
        // …and the veil over it spans with it (even when the style plays per display).
        if musicBackdropTarget.usesVeil || musicBackdropKind.usesVeil, artSlice != nil,
           pipelines.spanCopy(of: FXPipelines.spanVeilFunction, wait: false) == nil,
           pipelines.spanState(of: FXPipelines.spanVeilFunction) != .failed {
            ready = false
        }
        if ready { readyConfig = pipelineConfig }
        return ready
    }

    /// Spanning: a pass draws with its span copy (spanPipeline), which has no stand-in — the
    /// single-display function would draw the wrong part of the picture. So every frame (not only
    /// the first) waits for the copies its styles need: the saver holds its last frame (or black)
    /// meanwhile instead of compiling one on the thread every display draws on. The pipeline
    /// archive doesn't hold span copies (see prewarmSpan), so after each FXPipelines.purge() the
    /// first spanned frame used to block on a compile here. A weather copy that is still pending
    /// after `spanWeatherGiveUp` is drawn without (its state can't tell a failure from a build).
    private func spanPipelinesReady(_ presets: [Preset]) -> Bool {
        guard let sl = span, let current = preset else { spanWaitSince = nil; return true }
        if case .perDisplay = MetalRenderer.spanSupport(current) { spanWaitSince = nil; return true }
        var ready = true, weatherPending = false
        for p in presets {
            var names = ScenePipelines.ids(for: p).compactMap(ScenePipelines.functionName)
            if sl.music != nil, p.effects.contains(where: { $0.enabled && $0.kind == .nowPlaying }) {
                names.append(FXPipelines.spanMusicFunction)
            }
            for name in names where pipelines.spanCopy(of: name, wait: false) == nil {
                if pipelines.spanState(of: name) != .failed { ready = false }
            }
            for name in WeatherLink.functionNames(for: p)
            where WeatherLink.pipeline(named: name + FXPipelines.spanSuffix, device: device, format: pixelFormat,
                                       wait: false) == nil {
                weatherPending = true
            }
        }
        if musicBackdropTarget.usesVeil || musicBackdropKind.usesVeil,
           pipelines.spanCopy(of: FXPipelines.spanVeilFunction, wait: false) == nil,
           pipelines.spanState(of: FXPipelines.spanVeilFunction) != .failed {
            ready = false
        }
        if weatherPending {
            let now = CACurrentMediaTime()
            let since = spanWaitSince ?? now
            spanWaitSince = since
            if now - since < Self.spanWeatherGiveUp { ready = false }
        }
        if ready { spanWaitSince = nil }
        return ready
    }
    private var spanWaitSince: CFTimeInterval?
    static let spanWeatherGiveUp: CFTimeInterval = 5
    /// What framePipelinesReady() checks: bumped whenever the set of styles or backdrops a frame
    /// may draw changes; `readyConfig` = the last one found complete.
    private var pipelineConfig = 0
    private var readyConfig = -1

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

    // MARK: Music (Now Playing)

    /// What's playing, for the Now Playing scene. A host that polls its own MusicFeed (the
    /// saver, the wallpaper's render thread, previews) hands each new snapshot here, on the
    /// thread that draws. Until a host does, a renderer drawing a Now Playing style reads the
    /// shared music.json itself, about once a second. The artwork texture is rebuilt only
    /// when the artwork changes.
    func setMusic(_ snapshot: MusicSnapshot) {
        hostMusic = snapshot
    }

    private var currentMusic: MusicSnapshot { hostMusic ?? ownMusicFeed?.snapshot ?? .empty }

    /// Tools: the artwork the last drawn frame's Now Playing pass sampled (slot 7), nil = none.
    var musicArtOnScreen: CGImage? { musicArtImage }

    /// The background's track-change cross-fade (Music_cases.h: smoothstep(0, 1.6, music.w)).
    static let musicFadeSeconds: Double = 1.6

    /// Poll (own feed only), and upload new artwork into this frame's command buffer ahead
    /// of the passes that sample it.
    /// - fade: cross-fade the background from the old art (a host drawing continuously).
    ///   false = settled: the frame shows the current art fully, finishing any fade — for a
    ///   host that holds this frame (a still wallpaper) or a one-off render.
    private func prepareMusic(_ cmd: MTLCommandBuffer, now: CFTimeInterval, wall: Date, fade: Bool) {
        if hostMusic == nil {
            if ownMusicFeed == nil { ownMusicFeed = MusicFeed(baseDir: store.baseDir) }
            if now - lastMusicPoll >= 1 {
                lastMusicPoll = now
                ownMusicFeed?.poll()
            }
        }
        let snap = currentMusic
        // Nothing playing (or paused past the linger) shows the idle background — except while
        // an Album Art backdrop fades out, which keeps the cover it had.
        if musicArtHeld && musicPrepared { return }
        let art = snap.state?.isVisible(at: wall, lingerMinutes: musicLingerMinutes) == true ? snap.artwork : nil
        if !fade {
            musicArtPrevTex = nil
            musicArtChangedAt = -.infinity
        }
        // Skipping tracks faster than the fade: let the running fade finish first, then fade
        // to whatever is current by then (never cut from a half-faded mix).
        let midFade = now - musicArtChangedAt < Self.musicFadeSeconds
        if !musicPrepared || (art !== musicArtImage && !midFade) {
            let crossfade = fade && musicPrepared       // the very first artwork just appears
            musicArtPrevTex = crossfade ? musicArtTex : nil
            musicArtTex = art.flatMap { uploadArt($0, cmd) }
            musicArtImage = art
            musicArtChangedAt = crossfade ? now : -.infinity
            musicPrepared = true
        } else if musicArtPrevTex != nil, now - musicArtChangedAt > Self.musicFadeSeconds + 0.4 {
            musicArtPrevTex = nil                          // fade done: free the old artwork
        }
        // The palette follows the artwork on screen (not one still waiting for its fade).
        if art === musicArtImage, musicPaletteKey.0 !== snap.artwork || musicPaletteKey.1 != snap.state?.palette {
            musicPaletteKey = (snap.artwork, snap.state?.palette)
            musicPalette = snap.palette
        }
    }

    /// Drop the artwork textures (and stop reading music.json) once no chain shows Now Playing.
    private func releaseMusic() {
        guard musicPrepared || ownMusicFeed != nil else { return }
        musicArtTex = nil; musicArtPrevTex = nil; musicArtImage = nil
        musicPrepared = false
        ownMusicFeed = nil
        lastMusicPoll = -.infinity
    }

    /// Per-frame Now Playing uniforms (palette, progress, artwork flags, its place on screen).
    private func fillMusic(_ u: inout FXUniforms, options: MusicSceneOptions, size: CGSize,
                           now: CFTimeInterval, wall: Date) {
        let snap = currentMusic
        let flags = (musicArtTex != nil ? 1 : 0) + (musicArtPrevTex != nil ? 2 : 0)
        let visible = musicArtHeld || snap.state?.isVisible(at: wall, lingerMinutes: musicLingerMinutes) == true
        let progress = visible ? (snap.state?.progress(at: wall) ?? -1) : -1
        u.music = simd_float4(Float(flags), Float(progress), snap.state?.isPlaying == true ? 1 : 0,
                              Float(min(max(now - musicArtChangedAt, 0), 10_000)))
        let pal = visible ? musicPalette : []
        func slot(_ i: Int) -> simd_float4 {
            guard i < pal.count else { return .zero }
            return simd_float4(Float(pal[i].r), Float(pal[i].g), Float(pal[i].b), 1)
        }
        u.musicPal0 = slot(0); u.musicPal1 = slot(1); u.musicPal2 = slot(2)
        let layout = MusicLayoutKind(rawValue: Int(saturating: u.p0.x, .toNearestOrAwayFromZero)) ?? .album
        if let f = frameSpan, let m = f.music {
            // Spanning: the artwork sits on the span's music display — its rect for that display
            // alone, placed on the display's part of the picture.
            let ms = CGSize(width: m.width * f.extent.x, height: m.height * f.extent.y)
            let l = MusicGeometry.artUV(layout, size: ms, options: options)
            let r = SpanGeometry.pictureRect(local: CGRect(x: CGFloat(l.x), y: CGFloat(l.y), width: CGFloat(l.w),
                                                           height: CGFloat(l.h)), in: m)
            u.musicRect = simd_float4(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height))
        } else {
            let r = MusicGeometry.artUV(layout, size: size, options: options)
            u.musicRect = simd_float4(r.x, r.y, r.w, r.h)
        }
        if reduceMotion { u.p0.z *= 0.33 }
    }

    /// Artwork → mipmapped RGBA8 (raw sRGB values, like ImageSource) on this renderer's
    /// device; the mip chain is built on the GPU in `cmd`, before any pass samples it.
    private func uploadArt(_ cg: CGImage, _ cmd: MTLCommandBuffer) -> MTLTexture? {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        if let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
        }
        return tex
    }

    // MARK: Music backdrop (Full Screen music)

    /// How long the backdrop eases in and out — the overlay's full-screen fade matches it
    /// (MusicOverlayLayer.fullFadeSeconds).
    static let musicBackdropSeconds: Double = 1.4

    /// What to draw behind Full Screen music (MusicPresentation.backdrop). The change eases
    /// over `musicBackdropSeconds` from wherever the current one is (a reversal mid-fade
    /// turns around smoothly); `animated: false` jumps. Switching between two backdrops while
    /// one is up (a settings change) swaps them in place.
    func setMusicBackdrop(_ b: MusicBackdrop, animated: Bool = true) {
        guard b != musicBackdropTarget else { return }
        let now = CACurrentMediaTime()
        let current = musicBackdropAmount(at: now)
        musicBackdropTarget = b
        if b != .none { musicBackdropKind = b }
        pipelineConfig &+= 1
        musicBackdropTo = b == .none ? 0 : 1
        musicBackdropFrom = animated ? current : musicBackdropTo
        musicBackdropBegan = animated ? now : -.infinity
    }

    /// 0 = the plain style … 1 = fully behind the music, eased (smoothstep — the overlay's
    /// ease-in-ease-out to within a frame).
    private func musicBackdropAmount(at now: CFTimeInterval) -> Double {
        if let o = musicBackdropAmountOverride { return min(max(o, 0), 1) }
        let k = min(max((now - musicBackdropBegan) / Self.musicBackdropSeconds, 0), 1)
        let e = k * k * (3 - 2 * k)
        return musicBackdropFrom + (musicBackdropTo - musicBackdropFrom) * e
    }

    /// What the backdrop is easing to (setMusicBackdrop's last), and whether the ease is still
    /// running at `now` — a host holding still frames (the saver's colour / picture / black
    /// displays) keeps drawing until it ends.
    var musicBackdrop: MusicBackdrop { musicBackdropTarget }
    func musicBackdropEasing(at now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        musicBackdropAmountOverride == nil && now - musicBackdropBegan < Self.musicBackdropSeconds
    }

    /// The veil's blur, in Kawase levels: enough that the coarsest is ~`veilTexels` tall at
    /// any resolution (fractional — the composite blends the two nearest levels), so the
    /// blur looks the same from a gallery tile to 6K.
    static let veilTexels: Double = 42
    static func veilBlurLevels(height: Int) -> Double { max(log2(Double(max(height, 1)) / veilTexels), 1) }

    /// The pyramid for a `w`×`h` frame, levels 1…n (reused while the size holds).
    private func veilPyramid(_ w: Int, _ h: Int, levels n: Int, format: MTLPixelFormat,
                             reuse: [MTLTexture]) -> [MTLTexture] {
        // The steady state (fully in, or the same depth as last frame): the same array, not a new one a frame.
        if reuse.count == max(n, 1), reuse.indices.allSatisfy({ i in
            let k = i + 1
            return reuse[i].width == max((w + (1 << k) - 1) >> k, 1) && reuse[i].height == max((h + (1 << k) - 1) >> k, 1)
                && reuse[i].pixelFormat == format
        }) { return reuse }
        var out: [MTLTexture] = []
        for k in 1...max(n, 1) {
            let lw = max((w + (1 << k) - 1) >> k, 1), lh = max((h + (1 << k) - 1) >> k, 1)
            if k - 1 < reuse.count, reuse[k - 1].width == lw, reuse[k - 1].height == lh,
               reuse[k - 1].pixelFormat == format {
                out.append(reuse[k - 1]); continue
            }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: lw, height: lh, mipmapped: false)
            d.usage = [.shaderRead, .renderTarget]
            d.storageMode = .private
            guard let t = device.makeTexture(descriptor: d) else { break }
            out.append(t)
        }
        return out
    }

    /// One internal pass (73, the music veil: its own fragment functions) into `target`.
    private func encodeVeilPass(_ cmd: MTLCommandBuffer, target: PassTarget, size: CGSize,
                                u inU: FXUniforms, src: MTLTexture, next: MTLTexture?, art: MTLTexture?,
                                span inSpan: FXSpan = MetalRenderer.spanOff) {
        let down = inU.p0.w > 0.5
        // (spanning: the composite's span copy — the picture's vignette and the music falloff)
        let spanned = !down && inSpan.frame.z > 0
        // (fastStart: framePipelinesReady held the frame until it was built — never compile here)
        let veilSpan = spanned ? pipelines.spanCopy(of: FXPipelines.spanVeilFunction, wait: pipelineMode == .blocking) : nil
        guard let pso = veilSpan ?? veilPipeline(down: down),
              let enc = makeEncoder(cmd, target) else { return }
        var u = inU
        u.effect = 73
        u.resolution = simd_float2(Float(size.width), Float(size.height))
        u.srcSize = simd_float2(Float(src.width), Float(src.height))
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<FXUniforms>.stride, index: 0)
        var sp = inSpan
        enc.setFragmentBytes(&sp, length: MemoryLayout<FXSpan>.stride, index: 1)
        enc.setFragmentTexture(src, index: 0)
        enc.setFragmentTexture(next ?? dummy, index: 5)
        enc.setFragmentTexture(art ?? dummy, index: 8)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// The veil over `style` into `final`: a Kawase pyramid of the frame (only as deep as
    /// this amount's blur needs), then one full-size composite that blends the two nearest
    /// levels (progressive blur while it eases in), dims in linear light with a soft
    /// highlight compression (a bright Look lands as low as a dark scene), vignettes, and —
    /// for Album Art — cross-fades into `art`. `span`: music's picture (makeMusicFrameSpan —
    /// the slice the art chain drew), nil per display.
    private func encodeVeil(_ cmd: MTLCommandBuffer, style: MTLTexture, final: PassTarget,
                            size: CGSize, amount: Double, art: MTLTexture?, span: SpanFrame?,
                            pyramid: inout [MTLTexture]) {
        let w = Int(size.width), h = Int(size.height)
        let blur = amount * Self.veilBlurLevels(height: h)
        let need = Int(saturating: blur - 1e-6, .up)
        if need > 0 {
            pyramid = veilPyramid(w, h, levels: need, format: style.pixelFormat, reuse: pyramid)
        }
        let levels = min(need, pyramid.count)
        // Downsample: level k from level k − 1 (level 0 = the frame).
        var down = FXUniforms()
        down.p0 = simd_float4(0, 0, 0, 1)
        for k in 0..<levels {
            let src = k == 0 ? style : pyramid[k - 1]
            let dst = pyramid[k]
            encodeVeilPass(cmd, target: .texture(dst),
                           size: CGSize(width: dst.width, height: dst.height), u: down, src: src, next: nil, art: nil)
        }
        // Composite: blend level ⌊blur⌋ (0 = the sharp frame) with the next.
        let b = min(blur, Double(levels))
        let lo = Int(saturating: b, .down), frac = b - Double(lo)
        let loTex = lo == 0 ? style : pyramid[lo - 1]
        let hiTex: MTLTexture? = lo < levels ? pyramid[lo] : nil
        var u = FXUniforms()
        u.p0 = simd_float4(Float(amount), Float(hiTex == nil ? 0 : frac), art == nil ? 0 : 1, 0)
        u.p1 = simd_float4(lo == 0 ? 1 : 0, 0, 0, 0)
        // (spanning: the vignette and the falloff from the music display are MUSIC's picture —
        // the same slice the art chain drew (artSlice: the whole desk edge to edge), not the
        // style's own, which a .fit/.stretch group letterboxes or stretches and a per-display
        // style doesn't have; music on this display alone — musicUnspanned — has none)
        var sp = MetalRenderer.spanOff
        if let f = span { sp = f.uniform(targetOrigin: f.origin, source: nil) }
        encodeVeilPass(cmd, target: final, size: size, u: u, src: loTex, next: hiTex, art: art, span: sp)
    }

    /// Tools only (gallery --veilbench): GPU milliseconds of the veil's own passes at a size —
    /// the pyramid plus the composite, fully in, over a static frame — the median of `runs`
    /// command buffers of `reps` veils each, from the buffers' GPU timestamps.
    /// `reference: true` times one plain full-size pass instead (the internal crossfade, two
    /// taps) — the floor any full-screen pass pays at this size, to read the veil against.
    func benchmarkVeil(width: Int, height: Int, amount: Double = 1, reference: Bool = false,
                       reps: Int = 24, runs: Int = 12) -> Double {
        let fmt: MTLPixelFormat = .bgra8Unorm
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        guard let src = device.makeTexture(descriptor: d), let dst = device.makeTexture(descriptor: d) else { return -1 }
        let size = CGSize(width: width, height: height)
        var pyramid: [MTLTexture] = []
        var ms: [Double] = []
        for run in 0..<(runs + 3) {
            guard let cmd = queue.makeCommandBuffer() else { return -1 }
            for _ in 0..<reps {
                if reference {
                    encodeBlend(cmd, final: .texture(dst), newTex: src, oldTex: src, progress: 0.5, size: size)
                } else {
                    encodeVeil(cmd, style: src, final: .texture(dst), size: size, amount: amount, art: nil,
                               span: nil, pyramid: &pyramid)
                }
            }
            cmd.commit()
            cmd.waitUntilCompleted()
            if run >= 3 { ms.append((cmd.gpuEndTime - cmd.gpuStartTime) * 1000 / Double(reps)) }
        }
        ms.sort()
        return ms[ms.count / 2]
    }

    private func ensureVeilArt(width: Int, height: Int, format: MTLPixelFormat) -> MTLTexture? {
        if let t = veilArt, t.width == width, t.height == height, t.pixelFormat == format { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(width, 1),
                                                         height: max(height, 1), mipmapped: false)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        veilArt = device.makeTexture(descriptor: d)
        return veilArt
    }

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

    /// Sun/location for the Universe effect, cached for a second.
    private func cachedAstro() -> (sun: simd_float3, userLon: Float, userLat: Float, hasLoc: Bool) {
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

    /// A non-evicting slideshow for one-off renders, decoded at a size suited to `width`.
    private func thumbCollection(for source: SourceSpec, width: Int, height: Int) -> CollectionSource? {
        let long = max(width, height)
        let maxPixel = long <= 640 ? 1024 : long <= 1280 ? 1600 : 3200
        if let c = thumbCollections[maxPixel], c.filenames == (source.mediaFilenames ?? []) {
            c.update(source)
            return c
        }
        let c = CollectionSource(spec: source, store: store, device: device, live: false, maxPixel: maxPixel)
        thumbCollections[maxPixel] = c
        return c
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        sizeOffscreen(size, format: view.colorPixelFormat)
    }

    /// The full-size textures a chain's passes before the last draw into, in turn (pass i into
    /// texture i % 2) and the next pass reads; the music veil and a fade to black borrow one for the
    /// style's own frame. Each is made the first time a frame draws into it and dropped by the first
    /// frame that doesn't: most styles are one scene drawn straight into the drawable, which never
    /// needs either (33 MB each at 3574×2321).
    private final class PingPong {
        let width: Int, height: Int, format: MTLPixelFormat
        private let device: MTLDevice
        private var a: MTLTexture?, b: MTLTexture?
        private var usedA = false, usedB = false

        init(device: MTLDevice, size: CGSize, format: MTLPixelFormat) {
            self.device = device
            width = max(Int(size.width), 1); height = max(Int(size.height), 1)
            self.format = format
        }

        /// Texture `i % 2`, for this frame to draw into (nil only if the GPU has no memory for it).
        func target(_ i: Int) -> MTLTexture? {
            if i % 2 == 0 {
                usedA = true
                if a == nil { a = make() }
                return a
            }
            usedB = true
            if b == nil { b = make() }
            return b
        }

        /// The frame is encoded (its command buffer holds what it uses): drop what it didn't.
        func endFrame() {
            if !usedA { a = nil }
            if !usedB { b = nil }
            usedA = false; usedB = false
        }

        private func make() -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = [.shaderRead, .renderTarget]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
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
    private func watchCustomFaults(_ cmd: MTLCommandBuffer) {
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

    /// The music a Custom Scene reads (DSMusic): playing, its eased level, the artwork's palette.
    private func fillCustomMusic(_ u: inout FXUniforms, now: CFTimeInterval, wall: Date) -> (Bool, Double) {
        let snap = currentMusic
        let playing = snap.state?.isPlaying == true && snap.state?.isVisible(at: wall, lingerMinutes: musicLingerMinutes) == true
        let dt = min(max(now - customMusicAt, 0), 0.5)
        customMusicAt = now
        let target = playing ? 1.0 : 0.0
        customMusicLevel += (target - customMusicLevel) * min(dt / 0.5, 1)    // ~1.5 s to settle
        let pal = musicPalette
        func slot(_ i: Int) -> simd_float4 {
            guard i < pal.count else { return .zero }
            return simd_float4(Float(pal[i].r), Float(pal[i].g), Float(pal[i].b), 1)
        }
        u.musicPal0 = slot(0); u.musicPal1 = slot(1); u.musicPal2 = slot(2)
        return (playing, customMusicLevel)
    }

    // MARK: Crossfade helpers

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

    /// Where a pass draws: a caller's descriptor (MTKView's, a thumbnail's clearing one), or a
    /// texture the pass writes every pixel of (no load, store): the ping-pong targets, the fade
    /// and veil textures, a drawable.
    private enum PassTarget {
        case descriptor(MTLRenderPassDescriptor)
        case texture(MTLTexture)

        var pixelFormat: MTLPixelFormat? {
            switch self {
            case .descriptor(let d): return d.colorAttachments[0].texture?.pixelFormat
            case .texture(let t): return t.pixelFormat
            }
        }
    }

    /// The one descriptor every `.texture` pass is encoded from. The encoder copies it, so it is
    /// pointed at the pass's texture only for the call (it holds none between passes) — instead
    /// of a new descriptor (four allocations) per pass per frame. Used on the drawing thread only.
    private let passDescriptor: MTLRenderPassDescriptor = {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        return d
    }()
    private lazy var passAttachment: MTLRenderPassColorAttachmentDescriptor = passDescriptor.colorAttachments[0]

    private func makeEncoder(_ cmd: MTLCommandBuffer, _ target: PassTarget) -> MTLRenderCommandEncoder? {
        switch target {
        case .descriptor(let d):
            return cmd.makeRenderCommandEncoder(descriptor: d)
        case .texture(let t):
            passAttachment.texture = t
            defer { passAttachment.texture = nil }
            return cmd.makeRenderCommandEncoder(descriptor: passDescriptor)
        }
    }

    /// makeEncoder, clearing the target to black first (a letterboxed span's last pass).
    private func makeClearingEncoder(_ cmd: MTLCommandBuffer, _ target: PassTarget) -> MTLRenderCommandEncoder? {
        let d: MTLRenderPassDescriptor
        switch target {
        case .descriptor(let given): d = given.copy() as! MTLRenderPassDescriptor
        case .texture(let t):
            d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = t
            d.colorAttachments[0].storeAction = .store
        }
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        return cmd.makeRenderCommandEncoder(descriptor: d)
    }

    /// The Album Art / artwork backdrop's chain (its preset is fixed), filtered and packed once.
    private static func artChain(_ art: Preset) -> (effects: [EffectInstance], packed: [FXUniforms]) {
        if let c = artChains[art.id] { return c }
        let e = art.effects.filter { $0.enabled }
        return (e, pack(e))
    }
    private static let artChains: [UUID: (effects: [EffectInstance], packed: [FXUniforms])] = {
        var d: [UUID: (effects: [EffectInstance], packed: [FXUniforms])] = [:]
        for p in [MusicLayoutKind.album, .stage, .cover].map(MusicPresentation.albumArtPreset) + [MusicPresentation.artworkPreset] {
            let e = p.effects.filter { $0.enabled }
            d[p.id] = (e, pack(e))
        }
        return d
    }()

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
    private lazy var decoratePrepass: (MTLCommandBuffer) -> Void = { [weak self] cb in
        guard let self, self.measuresGPUTime else { return }
        cb.addCompletedHandler(self.accumulatePrepassGPUTime)
    }

    /// FXUniforms.clock / .date for `wall`: computed once per reading (every pass of both chains
    /// of a frame shares one), the day of the year once per day.
    private func wallClockUniforms(_ wall: Date) -> (simd_float4, simd_float4) {
        if let c = clockCache, c.wall == wall { return (c.clock, c.date) }
        let v = MetalRenderer.wallClock(wall, day: &dayCache)
        clockCache = (wall, v.0, v.1)
        return v
    }
    private var clockCache: (wall: Date, clock: simd_float4, date: simd_float4)?
    private var dayCache: DayOfYear?

    /// Final pass of a transition frame: mix(fadeOld, fadeNew, smoothstep(progress))
    /// straight into the drawable, via internal shader effect 41.
    private func encodeBlend(_ cmd: MTLCommandBuffer, final: PassTarget,
                             newTex: MTLTexture, oldTex: MTLTexture,
                             progress: Float, size: CGSize) {
        guard let pso = passPipeline(41), let enc = makeEncoder(cmd, final) else { return }
        enc.setRenderPipelineState(pso)
        var u = FXUniforms()
        u.resolution = simd_float2(Float(size.width), Float(size.height))
        u.effect = 41
        u.p0 = simd_float4(progress, 0, 0, 0)
        u.srcSize = simd_float2(Float(newTex.width), Float(newTex.height))
        enc.setFragmentBytes(&u, length: MemoryLayout<FXUniforms>.stride, index: 0)
        var sp = MetalRenderer.spanOff                 // (the fade textures are this display's own)
        enc.setFragmentBytes(&sp, length: MemoryLayout<FXSpan>.stride, index: 1)
        enc.setFragmentTexture(newTex, index: 0)
        enc.setFragmentTexture(glyphs ?? dummy, index: 1)
        let planets = planetTextures(for: u.effect)
        enc.setFragmentTexture(planets.earthDay, index: 2)
        enc.setFragmentTexture(planets.earthNight, index: 3)
        enc.setFragmentTexture(planets.planets, index: 4)
        enc.setFragmentTexture(oldTex, index: 5)
        enc.setFragmentTexture(dummy, index: 6)
        enc.setFragmentTexture(dummy, index: 7)
        enc.setFragmentTexture(dummy, index: 8)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Encode the full source→effects pass chain. Last pass writes into `final`. A scene (the
    /// first effect isScene) never samples its input, so its chain starts at the scene: no
    /// source pass (gallery --checks verifies, from the pipelines' reflection, that no scene's
    /// fragment function reads texture 0).
    /// - effects: the preset's enabled effects, when the caller keeps them (the live chains), with
    ///   packedUniforms their packed uniforms; wall: the frame's wall-clock reading.
    private func encodePasses(_ cmd: MTLCommandBuffer, final: PassTarget,
                              pong: PingPong, size: CGSize, time: Float,
                              preset: Preset, source: SourceSpec, sourceTex: MTLTexture?,
                              slides: SlideFrame? = nil, effects inEffects: [EffectInstance]? = nil,
                              packedUniforms packed: [FXUniforms]? = nil, chain: Int = -1, wall inWall: Date? = nil,
                              lapse inLapse: Double? = nil) {
        let useGradient = (source.kind == .gradient) || (sourceTex == nil)
        let effects = inEffects ?? preset.effects.filter { $0.enabled }
        let passCount = 1 + effects.count
        let firstPass = effects.first?.kind.isScene == true ? 1 : 0
        // Spanning: the picture's resolution; the passes before the last draw this display's part
        // plus an apron (what their neighbours' taps reach) into textures of that size.
        let fs = frameSpan
        let res = fs?.res ?? simd_float2(Float(size.width), Float(size.height))
        var aprons: (MTLTexture, MTLTexture)?
        var apron = SpanFrame.Rect(x: 0, y: 0, w: Int(size.width), h: Int(size.height))
        if let fs {
            apron = fs.apron(margin: passCount - firstPass > 1
                ? MetalRenderer.spanApron(fs, size: size, effects: effects, firstPass: firstPass) : 0)
            if passCount - firstPass > 1, let t = ensureApron(apron, format: pong.format) { aprons = t }
            else { apron = fs.apron(margin: 0) }
        }
        // What the pass before drew (nil before the first).
        var previous: MTLTexture?
        let wall = inWall ?? clockOverride ?? Date()
        let (clock, date) = wallClockUniforms(wall)
        let lapse = inLapse ?? Double(time)            // (a thumbnail: its own time)

        for i in firstPass..<passCount {
            let isLast = (i == passCount - 1)
            let input: MTLTexture = (i == 0 ? sourceTex : previous) ?? dummy
            let inst: EffectInstance? = (i == 0) ? nil : effects[i - 1]

            // Serial dither (error diffusion / Riemersma) runs a compute pass first,
            // producing a coarse grid that the blit pass (effect 38) upscales.
            var fragInput = input
            var serialBlit = false
            if let inst = inst, isSerialDither(inst), ditherPipeline("dither_wave") != nil {
                encodeSerialDither(cmd, inst: inst, input: input,
                                   size: fs == nil ? size : CGSize(width: apron.w, height: apron.h))
                if let g = gridTex { fragInput = g; serialBlit = true }
            }

            let target: PassTarget
            if isLast { target = final } else {
                guard let t = aprons.map({ i % 2 == 0 ? $0.0 : $0.1 }) ?? pong.target(i) else { continue }
                previous = t
                target = .texture(t)
            }

            // A layered film mixes its light layers first (its own passes, at the tiles' size).
            if let inst, inst.kind == .custom {
                customLink.prepass(cmd, inst: inst, wall: wall, location: location,
                                   weather: weatherLink.live(now: CACurrentMediaTime(), wall: wall), time: Double(time),
                                   size: size, live: !thumbnailing, wait: waitsForScenePipelines || thumbnailing,
                                   committing: decoratePrepass)
            }

            // The pass's effect id (as packed below): its own pipeline if it has one, else the
            // über-shader. (Ocean Horizon, Shallows, Meadow: WeatherLink.fill binds theirs.)
            let effectID: Int32 = i == 0 ? (useGradient ? 1 : 0) : serialBlit ? 38
                : packed?.count == effects.count ? packed![i - 1].effect : inst!.kind.shaderID
            // Spanning in .fit: the last pass clears to black and draws only inside the picture.
            var scissor: MTLScissorRect?
            var letterboxed = false
            if let fs, fs.letterbox, isLast {
                letterboxed = true
                scissor = fs.pictureScissor()
            }
            guard let pso = passPipeline(effectID),
                  let enc = letterboxed ? makeClearingEncoder(cmd, target) : makeEncoder(cmd, target) else { continue }
            if letterboxed && scissor == nil { enc.endEncoding(); continue }   // all letterbox
            if let scissor { enc.setScissorRect(scissor) }
            enc.setRenderPipelineState(pso)

            // Start from the pre-packed uniforms (effect id, params, palette) when the
            // caller supplied them; thumbnails of arbitrary presets pack per pass below.
            let havePacked = (packed?.count == effects.count)
            var u = (havePacked && i > 0 && !serialBlit) ? packed![i - 1] : FXUniforms()
            u.resolution = res
            u.time = time
            u.glyphCount = Int32(GlyphAtlas.count)
            u.clock = clock; u.date = date
            u.still = simd_float4((thumbnailing ? stillClocksSettle : settlesClocks) ? 1 : 0, 0, 0, 0)
            // (a scene first in its chain reads no input: its "source" is as big as what it draws)
            u.srcSize = i > 0 && i == firstPass
                ? simd_float2(Float(aprons?.0.width ?? pong.width), Float(aprons?.0.height ?? pong.height))
                : simd_float2(Float(fragInput.width), Float(fragInput.height))
            u.fillMode = (0...2).contains(source.fillMode) ? Int32(source.fillMode) : 1   // (a file can say anything)
            var sceneData: MTLTexture?           // a scene's own data in slot 6 (Zen Garden's track and stones, Bounce's logo)

            if i == 0 {
                if useGradient {
                    u.effect = 1
                    u.p0 = simd_float4(Float(source.gradientAngle), Float(source.gradientDrift), 0, 0)
                    u.colorA = source.colorA.simd
                    u.colorB = source.colorB.simd
                } else if let s = slides {
                    // Slideshow: fillMode 3 = two Ken Burns-framed photos, A (slot 0)
                    // cross-fading into B (slot 5). p0 = (zoomA, panA, mix), p1 = (zoomB, panB).
                    u.effect = 0
                    u.fillMode = 3
                    u.srcSize = simd_float2(Float(s.texA.width), Float(s.texA.height))
                    u.p0 = simd_float4(s.kbA.x, s.kbA.y, s.kbA.z, s.texB == nil ? 0 : s.mix)
                    u.p1 = s.kbB
                    u.p2 = simd_float4(Float(s.texB?.width ?? 1), Float(s.texB?.height ?? 1), 0, 0)
                } else {
                    u.effect = 0   // passthrough source-fit
                    u.srcSize = simd_float2(Float(sourceTex?.width ?? input.width),
                                            Float(sourceTex?.height ?? input.height))
                }
            } else if serialBlit {
                u.effect = 38                      // upscale the precomputed dither grid
                u.p0 = simd_float4(Float(gridW), Float(gridH), Float(gridCell), 0)
            } else {
                if !havePacked { inst!.pack(into: &u) }
                if inst!.kind == .universe {
                    let a = cachedAstro()
                    u.p1 = simd_float4(a.sun.x, a.sun.y, a.sun.z, 0)
                    let orbits: Float = (inst!.params["orbits"] ?? 1) > 0.5 ? 1 : 0
                    u.p2 = simd_float4(a.userLon, a.userLat, a.hasLoc ? 1 : 0, orbits)
                }
                MetalRenderer.fillLiveSky(&u, inst: inst!, now: wall, lapseClock: lapse, location: location)
                weatherLink.fill(&u, inst: inst!, time: time, wall: wall, chain: chain,
                                 encoder: enc, format: target.pixelFormat)
                if inst!.kind == .meadow,                // (the scene the saver's cost cap knows)
                   let ns = WeatherLink.functionName(for: inst!.kind, uniforms: u).flatMap(WeatherLink.costNsPerPixel) {
                    frameCostNsPerPixel += ns
                }
                if inst!.kind == .sandGarden { sceneData = sandGardens.prepare(&u, wall: wall, device: device) }
                if inst!.kind == .bounce {          // the logo (cached per logo) + this frame's pose
                    sceneData = BounceLogo.prepare(&u, inst: inst!, mediaDir: store.mediaDir, device: device)
                }
                if inst!.kind == .waddle {          // the penguin's pose (a custom character: its texture)
                    sceneData = WaddleRig.prepare(&u, inst: inst!, mediaDir: store.mediaDir, device: device)
                }
                if inst!.kind == .nowPlaying {
                    fillMusic(&u, options: MusicSceneOptions(inst!), size: size, now: CACurrentMediaTime(), wall: wall)
                }
                if inst!.kind == .custom {
                    // The package's own pipeline (bound over fx_scene_90, its stand-in, once built).
                    let now = CACurrentMediaTime()
                    let music = fillCustomMusic(&u, now: now, wall: wall)
                    if let hash = customLink.fill(&u, inst: inst!, wall: wall, location: location,
                                                  weather: weatherLink.live(now: now, wall: wall),
                                                  musicPlaying: music.0, musicLevel: music.1, signals: signalLink, encoder: enc,
                                                  format: target.pixelFormat ?? pixelFormat,
                                                  wait: waitsForScenePipelines || thumbnailing, live: !thumbnailing, now: now) {
                        frameCustomHashes.append(hash)
                    }
                }
            }

            // Spanning: the pass's span copy (SpanEntries.metal) in place of what was bound above.
            if fs != nil, let p = spanPipeline(effectID, inst: inst, uniforms: u, format: target.pixelFormat ?? pixelFormat) {
                enc.setRenderPipelineState(p)
            }
            enc.setFragmentBytes(&u, length: MemoryLayout<FXUniforms>.stride, index: 0)
            var sp = MetalRenderer.spanOff
            if let fs {
                sp = fs.uniform(targetOrigin: isLast ? fs.origin : SIMD2(Double(apron.x), Double(apron.y)),
                                source: i == 0 ? nil : apron)
            }
            enc.setFragmentBytes(&sp, length: MemoryLayout<FXSpan>.stride, index: 1)
            enc.setFragmentTexture(fragInput, index: 0)
            enc.setFragmentTexture(glyphs ?? dummy, index: 1)
            let planets = planetTextures(for: u.effect)
            enc.setFragmentTexture(planets.earthDay, index: 2)
            enc.setFragmentTexture(planets.earthNight, index: 3)
            enc.setFragmentTexture(planets.planets, index: 4)
            // fadePrev: real only during a preset crossfade, or the slideshow's incoming photo.
            enc.setFragmentTexture((i == 0 ? slides?.texB : nil) ?? dummy, index: 5)
            enc.setFragmentTexture(sceneData ?? TextAtlas.texture(device, uniforms: u) ?? dummy, index: 6)
            // musicArt / musicArtPrev: real only for the Now Playing pass.
            let music = u.effect == EffectKind.nowPlaying.shaderID
            enc.setFragmentTexture((music ? musicArtTex : nil) ?? dummy, index: 7)
            enc.setFragmentTexture((music ? musicArtPrevTex : nil) ?? dummy, index: 8)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
    }

    // MARK: Astronomy (Universe effect)

    /// Local wall-clock time + date for clock/time-aware scenes (see FXUniforms.clock/.date).
    static func wallClock(_ now: Date = Date()) -> (simd_float4, simd_float4) {
        var day: DayOfYear?
        return wallClock(now, day: &day)
    }

    /// A calendar day and its day of the year (what `ordinality` gave for it).
    struct DayOfYear { var year: Int, month: Int, day: Int, doy: Float }
    private static let wallComponents: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday]

    /// wallClock, reusing `day`'s day of the year while `now` falls on that calendar day.
    ///
    /// Each field keeps its whole part exact: floor(hour) is the hour, floor(minute) the minute,
    /// floor(second) the second, at every instant. Worked out in Double and rounded once — but a
    /// Float of h + 59.99999/60 rounds UP to h + 1 (the last few ms of every hour read as the next
    /// hour: "1:59" at 12:59:59.999), so each is held below its next whole number.
    static func wallClock(_ now: Date, day: inout DayOfYear?) -> (simd_float4, simd_float4) {
        let cal = Calendar.current
        let c = cal.dateComponents(wallComponents, from: now)
        let s = c.second ?? 0, m = c.minute ?? 0, h = c.hour ?? 0
        let secD = Double(s) + Double(c.nanosecond ?? 0) / 1e9
        let minD = Double(m) + secD / 60
        func below(_ v: Double, _ whole: Int) -> Float {
            Swift.min(Swift.max(Float(v), Float(whole)), Float(whole + 1).nextDown)
        }
        let sec = below(secD, s)
        let min = below(minD, m)
        let hour = below(Double(h) + minD / 60, h)
        let y = c.year ?? 2026, mo = c.month ?? 1, d = c.day ?? 1
        let doy: Float
        if let k = day, k.year == y, k.month == mo, k.day == d { doy = k.doy } else {
            doy = Float(cal.ordinality(of: .day, in: .year, for: now) ?? 1)
            day = DayOfYear(year: y, month: mo, day: d, doy: doy)
        }
        return (simd_float4(hour, min, sec, Float(c.weekday ?? 1)),
                simd_float4(Float(y), Float(mo), Float(d), doy))
    }

    /// Live sun direction (view space) + the user's longitude, from the wall clock and
    /// the Mac's time zone — no Location permission needed.
    static func astro(location: (lat: Double, lon: Double)?) -> (sun: simd_float3, userLon: Float, userLat: Float, hasLoc: Bool) {
        let now = Date()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute, .second], from: now)
        let utcH = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60.0 + Double(c.second ?? 0) / 3600.0
        let doy = Double(cal.ordinality(of: .day, in: .year, for: now) ?? 1)
        let decl = 23.44 * .pi / 180.0 * sin(2.0 * .pi * (284.0 + doy) / 365.0)   // solar declination
        let subLon = (12.0 - utcH) * 15.0 * .pi / 180.0                            // subsolar longitude
        // Longitude from the resolved location, else from the Mac's time zone.
        let userLonDeg = location?.lon ?? (Double(TimeZone.current.secondsFromGMT()) / 3600.0 * 15.0)
        let userLon = userLonDeg * .pi / 180.0
        let userLat = (location?.lat ?? 0.0) * .pi / 180.0
        let rel = subLon - userLon
        let sun = simd_float3(Float(cos(decl) * sin(rel)), Float(sin(decl)), Float(cos(decl) * cos(rel)))
        return (sun, Float(userLon), Float(userLat), location != nil)
    }

    /// Solar elevation (radians) at the user's location right now, derived from
    /// astro()'s sun vector: sin(alt) = sinφ·sun.y + cosφ·sun.z. Negative below the
    /// horizon; −0.833° is conventional sunset (refraction + solar radius).
    static func solarElevation(location: (lat: Double, lon: Double)?) -> Double {
        let a = astro(location: location)
        let s = Double(sin(a.userLat)) * Double(a.sun.y) + Double(cos(a.userLat)) * Double(a.sun.z)
        return asin(max(-1, min(1, s)))
    }

    // MARK: Live sky ("Follow the Sun": Ocean Horizon, Shallows, Pleats, Dichroic, Zen Garden; Window Light;
    // StandBy's Auto night mode, Chronometer's Auto lume; Meadow, which always has a sky: fixedSky)

    /// Fills u.sun / u.moon / u.sky for a scene following the real sun (Ocean Horizon, Shallows,
    /// Pleats, Dichroic, Zen Garden in "Follow the Sun", Window Light following the sun); leaves
    /// them zero for anything else. Time Lapse (minutes per simulated day, 0 = real time) runs the
    /// clock forward by `lapseClock` (MetalRenderer.lapseClock: seconds that never wrap, so the
    /// simulated hour runs on smoothly across the hourly wrap of t — see lapseHour / lapseDate).
    static func fillLiveSky(_ u: inout FXUniforms, inst: EffectInstance, now: Date, lapseClock: Double,
                            location: (lat: Double, lon: Double)?) {
        let live: Bool
        switch inst.kind {                       // (a switch: no array built every pass)
        case .oceanHorizon, .shallows, .pleats, .dichroic, .sandGarden: live = (inst.params["live"] ?? 0) > 0.5
        case .windowLight: live = (inst.params["follow"] ?? 1) > 0.5
        case .standbyClock: live = Int(saturating: inst.params["night"] ?? 0, .toNearestOrAwayFromZero) == 0   // Night Mode: Auto
        case .watchClock: live = (inst.params["lume"] ?? 0) < 0.5                     // Lume: Auto
        case .meadow:                            // always a sky: the real one, or a fixed hour's
            live = (inst.params["live"] ?? 1) > 0.5
            if !live {
                let s = fixedSky(hour: lapseHour(hour: inst.params["hour"] ?? 15.5, lapse: inst.params["lapse"] ?? 0,
                                                 lapseClock: lapseClock))
                u.sun = s.sun; u.moon = s.moon; u.sky = s.sky
                return
            }
        default: live = false
        }
        guard live else { return }
        let s = liveSky(at: lapseDate(now: now, lapse: inst.params["lapse"] ?? 0, lapseClock: lapseClock), location: location)
        u.sun = s.sun; u.moon = s.moon; u.sky = s.sky
    }

    /// Meadow's fixed Time of Day under Time Lapse (`lapse` minutes a simulated day; 0 = none):
    /// the simulated hour, 0 ..< 24, at `lapseClock` seconds. Reduced in Double, so it is
    /// continuous for any lapse rate however large the clock (epoch seconds on the wall clock).
    static func lapseHour(hour: Double, lapse: Double, lapseClock: Double) -> Double {
        let rate = lapse > 0.05 ? 24.0 / (lapse * 60.0) : 0.0          // simulated h per s
        let h = (hour + (lapseClock * rate).truncatingRemainder(dividingBy: 24)).truncatingRemainder(dividingBy: 24)
        return h < 0 ? h + 24 : h
    }

    /// Whole days the Follow the Sun lapse's offset from now wraps at: the Metonic cycle (235
    /// lunations ≈ 19 years), so the jump back — once every 19 simulated years — keeps the time of
    /// day exactly and the season and the moon's phase to within half a day.
    static let lapseCycle: Double = 6940 * 86400

    /// Follow the Sun under Time Lapse: the simulated instant, running `1440 / lapse` times as
    /// fast as real time from `now` by `lapseClock` seconds. Its offset from now is reduced by
    /// whole Metonic cycles (lapseCycle), never by the hour: no jump when t wraps.
    static func lapseDate(now: Date, lapse: Double, lapseClock: Double) -> Date {
        guard lapse > 0.05 else { return now }
        let rate = 1440.0 / lapse                                      // simulated s per real s
        var offset = (lapseClock * (rate - 1)).truncatingRemainder(dividingBy: lapseCycle)
        if offset < 0 { offset += lapseCycle }
        return now.addingTimeInterval(offset.isFinite ? offset : 0)
    }

    /// Meadow's Time of Day (Follow the Sun off): the sun and moon at local solar hour `hour` of a
    /// midsummer day at 40° N — sunrise ≈ 4:35, sunset ≈ 19:25 — with a waxing gibbous moon (up
    /// through the evening and into the night). Same packing as liveSky.
    static func fixedSky(hour: Double) -> (sun: simd_float4, moon: simd_float4, sky: simd_float4) {
        let d2r = Double.pi / 180
        let lat = 40 * d2r, decS = 23.0 * d2r, decM = -8.0 * d2r
        func wrapPi(_ x: Double) -> Double { let a = fmod(fmod(x + .pi, 2 * .pi) + 2 * .pi, 2 * .pi); return a - .pi }
        func halfArc(_ dec: Double, _ h0: Double) -> Double {
            acos(max(-1, min(1, (sin(h0) - sin(lat) * sin(dec)) / max(cos(lat) * cos(dec), 1e-9))))
        }
        func alt(_ H: Double, _ dec: Double) -> Double { asin(sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(H)) }
        let h = fmod(fmod(hour, 24) + 24, 24)
        let Hs = wrapPi((h - 12) * 15 * d2r)
        let elong = 2.3                                   // waxing gibbous: 132° east of the sun
        let Hm = wrapPi(Hs - elong)
        let raS = 90 * d2r                                // the June solstice sun
        return (simd_float4(Float(alt(Hs, decS)), Float(Hs), Float(halfArc(decS, -0.833 * d2r)), Float(lat)),
                simd_float4(Float(alt(Hm, decM)), Float(Hm), Float(halfArc(decM, 0.125 * d2r)), Float(elong)),
                simd_float4(Float(wrapPi(Hs + raS)), 1, 0, 0))
    }

    /// Low-precision sun and moon for `date` (NOAA / Meeus-style mean elements, ~0.01° sun,
    /// ~0.3° moon — sunrise/sunset good to a minute or two). Without a resolved location it
    /// assumes 40° N on the time zone's meridian, like astro().
    static func liveSky(at date: Date, location: (lat: Double, lon: Double)?)
        -> (sun: simd_float4, moon: simd_float4, sky: simd_float4) {
        let d2r = Double.pi / 180
        func wrapPi(_ x: Double) -> Double { let a = fmod(fmod(x + .pi, 2 * .pi) + 2 * .pi, 2 * .pi); return a - .pi }
        // Hour angle at which a body of declination `dec` crosses altitude h0 (0…π; π = never sets, 0 = never rises).
        func halfArc(_ lat: Double, _ dec: Double, _ h0: Double) -> Double {
            acos(max(-1, min(1, (sin(h0) - sin(lat) * sin(dec)) / max(cos(lat) * cos(dec), 1e-9))))
        }
        // Atmospheric refraction (Bennett), faded out below −1° so it stays continuous.
        func refracted(_ h: Double) -> Double {
            let hd = max(h / d2r, -1)
            let r = 1.02 / tan((hd + 10.3 / (hd + 5.11)) * d2r) / 60 * d2r
            return h + r * max(0, min(1, 1 + (h / d2r + 1) / 2))
        }
        let latDeg = location?.lat ?? 40
        let lonDeg = location?.lon ?? (Double(TimeZone.current.secondsFromGMT(for: date)) / 3600 * 15)
        let lat = latDeg * d2r
        let n = date.timeIntervalSince1970 / 86400 - 10957.5           // days since J2000.0
        let eps = (23.439 - 4e-7 * n) * d2r
        let lst = (280.46061837 + 360.98564736629 * n + lonDeg) * d2r

        // Sun: mean longitude + equation of centre → ecliptic longitude → RA/Dec.
        let L = (280.460 + 0.9856474 * n) * d2r, g = (357.528 + 0.9856003 * n) * d2r
        let lamS = L + (1.915 * sin(g) + 0.020 * sin(2 * g)) * d2r
        let raS = atan2(cos(eps) * sin(lamS), cos(lamS)), decS = asin(sin(eps) * sin(lamS))
        let Hs = wrapPi(lst - raS)
        let hs = asin(sin(lat) * sin(decS) + cos(lat) * cos(decS) * cos(Hs))

        // Moon: mean elements + the six largest periodic terms, topocentric parallax.
        let Lm = (218.316 + 13.176396 * n) * d2r, Mm = (134.963 + 13.064993 * n) * d2r
        let F = (93.272 + 13.229350 * n) * d2r, D = (297.850 + 12.190749 * n) * d2r
        let lamM = Lm + (6.289 * sin(Mm) + 1.274 * sin(2 * D - Mm) + 0.658 * sin(2 * D) + 0.214 * sin(2 * Mm)
                         - 0.186 * sin(g) - 0.114 * sin(2 * F)) * d2r
        let betM = (5.128 * sin(F) + 0.281 * sin(Mm + F) + 0.278 * sin(Mm - F) + 0.173 * sin(2 * D - F)) * d2r
        let dist = 385001 - 20905 * cos(Mm)                              // km
        let xm = cos(betM) * cos(lamM), ym = cos(betM) * sin(lamM), zm = sin(betM)
        let raM = atan2(ym * cos(eps) - zm * sin(eps), xm), decM = asin(ym * sin(eps) + zm * cos(eps))
        let Hm = wrapPi(lst - raM)
        var hm = asin(sin(lat) * sin(decM) + cos(lat) * cos(decM) * cos(Hm))
        hm -= asin(6378.0 / dist) * cos(hm)
        // Elongation from the sun, 0…2π (past π = waning).
        var elong = acos(max(-1, min(1, cos(betM) * cos(lamM - lamS))))
        if wrapPi(lamM - lamS) < 0 { elong = 2 * .pi - elong }

        return (simd_float4(Float(refracted(hs)), Float(Hs), Float(halfArc(lat, decS, -0.833 * d2r)), Float(lat)),
                simd_float4(Float(refracted(hm)), Float(Hm), Float(halfArc(lat, decM, 0.125 * d2r)), Float(elong)),
                simd_float4(Float(wrapPi(lst)), 1, 0, 0))
    }

    // MARK: Spanning (#5)

    /// This frame's span geometry (set by encodeFrame / renderThumbnail from `span`), nil = none.
    private var frameSpan: SpanFrame?
    /// The apron textures a span's intermediate passes draw into (this display's part + apron).
    private var apronA: MTLTexture?
    private var apronB: MTLTexture?
    /// The frame being encoded draws into them (a frame that doesn't lets them go).
    private var apronUsed = false

    /// FXSpan for a pass that isn't spanning: everything as before (srcMap = identity).
    static let spanOff: FXSpan = {
        var s = FXSpan()
        s.srcMap = simd_float4(1, 1, 0, 0)
        return s
    }()

    /// One frame's slice, in the drawable's pixels.
    struct SpanFrame {
        /// The display's top-left in the picture, whole pixels (picture pixels at this density).
        var origin: SIMD2<Double>
        /// The picture's size in this display's pixels: drawable / slice size.
        var extent: SIMD2<Double>
        /// This display's drawable size.
        var size: SIMD2<Double>
        /// u.resolution: the extent, or (for .stretch) the extent's height at the design aspect.
        var res: simd_float2
        /// The music display in picture uv (the falloff's centre), if any.
        var music: CGRect?
        var letterbox: Bool
        /// Music placement's backdrop (musicSpan): the living art fills the whole desk — no
        /// falloff from the music display (FXSpan.flags.y).
        var musicFill = false

        /// The picture's part of this drawable, as a scissor (nil: none of it — all letterbox).
        func pictureScissor() -> MTLScissorRect? {
            let x0 = max(0, -origin.x), y0 = max(0, -origin.y)
            let x1 = min(size.x, extent.x - origin.x), y1 = min(size.y, extent.y - origin.y)
            let ix0 = Int(x0.rounded()), iy0 = Int(y0.rounded()), ix1 = Int(x1.rounded()), iy1 = Int(y1.rounded())
            guard ix1 > ix0, iy1 > iy0 else { return nil }
            return MTLScissorRect(x: ix0, y: iy0, width: ix1 - ix0, height: iy1 - iy0)
        }

        /// A pixel rect in the picture.
        struct Rect: Equatable { var x: Int, y: Int, w: Int, h: Int }

        /// This display's part grown by `margin` pixels each side, kept inside the picture (so a
        /// tap at the picture's edge clamps exactly as it does in a render of the whole picture).
        func apron(margin: Int) -> Rect {
            let ox = Int(origin.x), oy = Int(origin.y)
            let w = Int(size.x), h = Int(size.y)
            let ex = Int(extent.x.rounded(.up)), ey = Int(extent.y.rounded(.up))
            var x0 = ox - margin, y0 = oy - margin, x1 = ox + w + margin, y1 = oy + h + margin
            // (only the edges that are inside the picture move out; a letterboxed part keeps its own)
            if margin > 0 {
                x0 = max(x0, min(0, ox)); y0 = max(y0, min(0, oy))
                x1 = min(x1, max(ex, ox + w)); y1 = min(y1, max(ey, oy + h))
            }
            return Rect(x: x0, y: y0, w: max(x1 - x0, 1), h: max(y1 - y0, 1))
        }

        /// A pass's FXSpan: its target's top-left in the picture; `source` = the rect slot 0 holds
        /// (nil: slot 0 isn't part of the picture — a photo, the source pass — sampled as is).
        func uniform(targetOrigin: SIMD2<Double>, source: Rect?) -> FXSpan {
            var s = FXSpan()
            s.frame = simd_float4(Float(targetOrigin.x), Float(targetOrigin.y), Float(extent.x), Float(extent.y))
            s.srcMap = simd_float4(1, 1, 0, 0)
            var srcW: Float = 0, srcH: Float = 0
            if let r = source {
                let w = Double(r.w), h = Double(r.h)
                s.srcMap = simd_float4(Float(extent.x / w), Float(extent.y / h), Float(-Double(r.x) / w), Float(-Double(r.y) / h))
                srcW = Float(w); srcH = Float(h)
            }
            let m = music.map { simd_float4(Float($0.minX), Float($0.minY), Float($0.width), Float($0.height)) } ?? .zero
            s.info = simd_float4(1, music == nil ? 0 : 1, srcW, srcH)
            s.music = m
            s.flags = simd_float4(letterbox ? 1 : 0, musicFill ? 1 : 0, 0, 0)
            return s
        }
    }

    /// The frame's span geometry for a drawable of `size` (nil: not spanning, or a style that
    /// can't span — it then draws per display).
    private func makeFrameSpan(_ size: CGSize, preset: Preset?) -> SpanFrame? {
        guard let sl = span, size.width > 0, size.height > 0,
              sl.rect.width > 1e-6, sl.rect.height > 1e-6,
              sl.rect.minX.isFinite, sl.rect.minY.isFinite else { return nil }
        if let p = preset, case .perDisplay = MetalRenderer.spanSupport(p) { return nil }
        return MetalRenderer.spanFrame(sl, size: size)
    }

    /// The music backdrop's geometry for a drawable of `size` (artSlice; nil: per display).
    /// Music placement's backdrop fills the desk; a span group's fades out from its music display.
    private func makeMusicFrameSpan(_ size: CGSize) -> SpanFrame? {
        guard let sl = artSlice, size.width > 0, size.height > 0,
              sl.rect.width > 1e-6, sl.rect.height > 1e-6,
              sl.rect.minX.isFinite, sl.rect.minY.isFinite else { return nil }
        var f = MetalRenderer.spanFrame(sl, size: size)
        f.musicFill = musicSpan != nil
        return f
    }

    /// The slice `sl` on a drawable of `size`: the picture's extent and this display's place in
    /// it, in its pixels. The origin is rounded to whole pixels, so every pixel of the slice is a
    /// pixel of the whole picture (pure; the self-test checks it).
    static func spanFrame(_ sl: SpanSlice, size: CGSize) -> SpanFrame {
        let ex = Double(size.width / sl.rect.width), ey = Double(size.height / sl.rect.height)
        let o = SIMD2((Double(sl.rect.minX) * ex).rounded(), (Double(sl.rect.minY) * ey).rounded())
        var res = simd_float2(Float(ex), Float(ey))
        if let a = sl.stretchAspect, a.isFinite, a > 0 { res = simd_float2(Float(ey * a), Float(ey)) }
        return SpanFrame(origin: o, extent: SIMD2(ex, ey), size: SIMD2(Double(size.width), Double(size.height)),
                         res: res, music: sl.music, letterbox: sl.letterbox)
    }

    /// How far a span's intermediate passes draw past the display's edges (pixels each side):
    /// what the post effects' neighbourhood taps reach, so the pixels at the seam see the same
    /// neighbours as in the whole picture. Each pass that reads the one before it adds its reach
    /// (`spanReach`); the floor is 6 % of the display's height (≥ 48 px) — blurs, pixel cells,
    /// halftone screens, edge detection all sit well inside it — and the apron is capped at a
    /// quarter of the display (beyond that the style spans approximately: spanSupport). The
    /// overdraw is on the passes before the last only (a scene alone draws straight into the
    /// drawable): ~7 % more pixels for the right half of a two-display span at the floor.
    static func spanApron(_ f: SpanFrame, size: CGSize, effects: [EffectInstance], firstPass: Int) -> Int {
        let floorPx = max((Double(size.height) * 0.06).rounded(.up), 48)
        var sum = 0.0
        // Pass i (1-based over effects) reads pass i − 1's texture; the first reading pass is the
        // one after the scene or the source.
        for (k, inst) in effects.enumerated() where k + 1 > max(firstPass, 1) || (firstPass == 0 && k >= 0) {
            if k == 0 && firstPass == 1 { continue }              // (the scene itself reads nothing)
            sum += spanReach(inst, res: f.res) ?? 0
        }
        let cap = Double(max(size.width, size.height)) * 0.25
        return Int(min(max(floorPx, sum.rounded(.up)), max(cap, floorPx)))
    }

    /// How far (picture pixels) a post effect's taps reach from the pixel they draw, beyond the
    /// floor `spanApron` always covers; nil = anywhere in the picture (mirror, kaleidoscope, fisheye,
    /// swirl: they remap the whole frame, so a display's part needs the others' — approximate).
    static func spanReach(_ inst: EffectInstance, res: simd_float2) -> Double? {
        let w = Double(res.x), long = Double(max(res.x, res.y))
        switch inst.kind {
        case .kaleidoscope, .mirror, .fisheye, .swirl: return nil
        case .glitchBlocks: return Double(inst.g("amount")) * 0.17 * w + 2      // rows shift ≤ 15 %, splits 2 %
        case .chromaticShift: return Double(inst.g("amount")) / 100 * long + 2
        case .bloom: return Double(inst.g("rad")) * 2 + 2
        case .pixelSort: return min(Double(inst.g("len")), 64) + 2
        case .ripple: return Double(inst.g("amp")) * 0.01 * long + 2
        default: return 0
        }
    }

    private func ensureApron(_ r: SpanFrame.Rect, format: MTLPixelFormat) -> (MTLTexture, MTLTexture)? {
        apronUsed = true
        if let a = apronA, let b = apronB, a.width == r.w, a.height == r.h, a.pixelFormat == format { return (a, b) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: r.w, height: r.h, mipmapped: false)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        guard let a = device.makeTexture(descriptor: d), let b = device.makeTexture(descriptor: d) else { return nil }
        apronA = a; apronB = b
        return (a, b)
    }

    /// A span pass's pipeline: the span copy of the function the pass would draw with — a weather
    /// scene's (WeatherLink), Now Playing's with the music falloff, else its fx_scene_<id>. Built
    /// on first use (one scene function: tens of ms) and kept. nil: there is none (it draws with
    /// the single-display function; spanSupport says which styles that is).
    private func spanPipeline(_ id: Int32, inst: EffectInstance?, uniforms u: FXUniforms,
                              format: MTLPixelFormat) -> MTLRenderPipelineState? {
        var name: String?
        var weather = false
        if let inst, let w = WeatherLink.functionName(for: inst.kind, uniforms: u) {
            name = w; weather = true
        } else if inst?.kind == .nowPlaying, frameSpan?.music != nil {
            name = FXPipelines.spanMusicFunction
        } else {
            name = ScenePipelines.functionName(id)
        }
        guard let base = name else { return nil }
        let key = base + "/\(format.rawValue)"
        if let p = spanPSO[key] { return p }
        // fastStart (the saver) never compiles here, on the thread every display draws on:
        // framePipelinesReady held the frame until the copy was built. One still pending (a weather
        // copy past spanWeatherGiveUp) draws without it this frame and is asked for again next.
        let waits = pipelineMode == .blocking
        let p = weather
            ? WeatherLink.pipeline(named: base + FXPipelines.spanSuffix, device: device, format: format, wait: waits)
            : pipelines.spanCopy(of: base, wait: waits)
        if p == nil, !waits, weather || pipelines.spanState(of: base) != .failed { return nil }
        spanPSO[key] = p
        return p
    }
    private var spanPSO: [String: MTLRenderPipelineState?] = [:]

    /// How a style spans.
    enum SpanSupport: Equatable {
        /// Each slice is the same pixels as cutting one render of the whole picture.
        case exact
        /// It spans, but not to the pixel at the seams (why).
        case approximate(String)
        /// It draws per display instead (why): the renderer ignores `span` for it.
        case perDisplay(String)
    }

    static func spanSupport(_ p: Preset) -> SpanSupport {
        let on = p.effects.filter(\.enabled)
        if on.contains(where: { $0.kind == .custom }) {
            return .perDisplay("Custom Scenes and films draw with their own shaders, which don't know about spans")
        }
        if on.contains(where: { $0.kind == .dither && Int(saturating: $0.params["algo"] ?? 1, .toNearestOrAwayFromZero) >= 4 }) {
            return .approximate("error-diffusion dither spreads its error across the whole frame: each display diffuses its own part")
        }
        if on.contains(where: { $0.kind != on.first?.kind || !(p.isScene) }),
           on.contains(where: { spanReach($0, res: simd_float2(1, 1)) == nil }) {
            return .approximate("a mirror / kaleidoscope / fisheye / swirl remaps the whole picture: each display warps its own part (and an apron)")
        }
        return .exact
    }

    // MARK: Error-diffusion dither (compute)

    private func isSerialDither(_ inst: EffectInstance) -> Bool {
        inst.kind == .dither && Int(saturating: inst.params["algo"] ?? 1, .toNearestOrAwayFromZero) >= 4
    }

    /// Whole-pixel cell size for an error-diffusion dither: "Pixel Size" is in pixels of a
    /// 1000-px-tall frame, so the pattern keeps its scale from a thumbnail to 5K (it used to
    /// collapse to whatever a 130k-cell cap allowed, at a fractional size that beat).
    static func ditherCellPixels(cell: Double, size: CGSize) -> Int {
        let k = max(size.height, 1) / 1000
        // (at most the frame's longer side: a cell of 1e300 from a shared file is one cell)
        let side = max(Int(saturating: max(size.width, size.height), .up), 1)
        var cp = min(max(1, Int(saturating: max(cell, 1) * k, .toNearestOrAwayFromZero)), side)
        // Keep the grid small enough for one threadgroup's wavefront to stay ~1 ms.
        while Double(cp * cp) * 600_000 < Double(size.width * size.height) { cp += 1 }
        return cp
    }

    private func ensureGrid(_ w: Int, _ h: Int) {
        if gridTex?.width == w, gridTex?.height == h, errBuf != nil { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                         width: max(w, 1), height: max(h, 1), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        gridTex = device.makeTexture(descriptor: d)
        // Five half4 per cell (see dither_prep): error, persistent level + input, input, level,
        // held-back error.
        errBuf = device.makeBuffer(length: max(w * h, 1) * 5 * 8, options: .storageModePrivate)
        ditherHistoryKey = nil
    }

    private func encodeSerialDither(_ cmd: MTLCommandBuffer, inst: EffectInstance, input: MTLTexture, size: CGSize) {
        guard let prep = ditherPipeline("dither_prep"), let wave = ditherPipeline("dither_wave"),
              let riem = ditherPipeline("dither_riem"), let relax = ditherPipeline("dither_relax"),
              let final = ditherPipeline("dither_final") else { return }
        let cp = MetalRenderer.ditherCellPixels(cell: Double(inst.g("cell")), size: size)
        let gw = max(1, Int((size.width / CGFloat(cp)).rounded(.up)))
        let gh = max(1, Int((size.height / CGFloat(cp)).rounded(.up)))
        ensureGrid(gw, gh)
        guard let gridTex = gridTex, let errBuf = errBuf else { return }
        var u = FXUniforms()
        u.resolution = simd_float2(Float(size.width), Float(size.height))
        inst.pack(into: &u)                        // p0 = (cell, levels, mono, algo), colorA/B
        let key: [Float] = [u.p0.x, u.p0.y, u.p0.z, u.p0.w, u.colorA.x, u.colorA.y, u.colorA.z,
                            u.colorB.x, u.colorB.y, u.colorB.z, Float(cp), Float(gw), Float(gh)]
        if key != ditherHistoryKey, let bl = cmd.makeBlitCommandEncoder() {
            bl.fill(buffer: errBuf, range: 0..<errBuf.length, value: 0)   // no history
            bl.endEncoding()
            ditherHistoryKey = key
        }
        guard let enc = cmd.makeComputeCommandEncoder() else { return }
        let algo = Int(saturating: inst.params["algo"] ?? 4, .toNearestOrAwayFromZero)
        let riemersma = algo == 16
        u.p1 = simd_float4(Float(riemersma ? 100 : algo - 4), Float(gw), Float(gh), Float(cp))
        u.p2 = MetalRenderer.ditherTuning
        enc.setBytes(&u, length: MemoryLayout<FXUniforms>.stride, index: 0)
        enc.setTexture(input, index: 0)
        enc.setTexture(gridTex, index: 1)
        enc.setBuffer(errBuf, offset: 0, index: 1)
        enc.setSamplerState(sampler, index: 0)
        let cells = MTLSize(width: (gw + 15) / 16, height: (gh + 15) / 16, depth: 1)
        let tile = MTLSize(width: 16, height: 16, depth: 1)
        enc.setComputePipelineState(prep)
        enc.dispatchThreadgroups(cells, threadsPerThreadgroup: tile)
        if riemersma {
            var side = 1
            while side < gw || side < gh { side <<= 1 }
            let chunks = (side * side + 255) / 256
            enc.setComputePipelineState(riem)
            enc.dispatchThreadgroups(MTLSize(width: (chunks + 63) / 64, height: 1, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        } else {
            // One threadgroup: rows run as a wavefront, a band of `t` rows at a time.
            let t = min(gh, wave.maxTotalThreadsPerThreadgroup, 1024)
            enc.setComputePipelineState(wave)
            enc.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: t, height: 1, depth: 1))
        }
        // Relax chained dots, 9 interleaved phases (see dither_relax), then write the grid.
        enc.setComputePipelineState(relax)
        let thirds = MTLSize(width: (gw + 47) / 48, height: (gh + 47) / 48, depth: 1)
        for phase in 0..<9 {
            var ph = UInt32(phase)
            enc.setBytes(&ph, length: 4, index: 2)
            enc.dispatchThreadgroups(thirds, threadsPerThreadgroup: tile)
        }
        enc.setComputePipelineState(final)
        enc.dispatchThreadgroups(cells, threadsPerThreadgroup: tile)
        enc.endEncoding()
        gridW = gw; gridH = gh; gridCell = cp
    }
    /// (hysteresis in levels, sharpen, threshold jitter, relax margin) — see dither_prep.
    static let ditherTuning = simd_float4(0.5, 0.35, 0.18, 0.5)

    // MARK: Thumbnails (offscreen, one frame, synchronous)

    /// - musicBackdrop: Full Screen music's backdrop (a still of the screensaver while music
    ///   shows): Album Art draws the living art instead of the style; the veil draws the style
    ///   blurred and dimmed.
    /// - backdropAmount: how far it has eased in (tools render frames of the transition).
    func renderThumbnail(preset inPreset: Preset, source: SourceSpec, width: Int, height: Int, time: Float = 1.2,
                         sourceTexOverride: MTLTexture? = nil, musicBackdrop: MusicBackdrop = .none,
                         backdropAmount: Double = 1) -> CGImage? {
        let fmt: MTLPixelFormat = .bgra8Unorm
        var preset = inPreset
        let amount = musicBackdrop == .none ? 0 : min(max(backdropAmount, 0), 1)
        var artPreset: Preset?
        var artUp = false
        if let a = musicBackdrop.artPreset, amount > 0 {
            if amount >= 1 { preset = a; artUp = true }
            else { artPreset = a }
        }
        guard let cmd = queue.makeCommandBuffer() else { return nil }
        thumbnailing = true
        let thumbSize = CGSize(width: width, height: height)
        let styleSpan = makeFrameSpan(thumbSize, preset: preset)
        let artSpan = makeMusicFrameSpan(thumbSize)
        frameSpan = artUp ? artSpan : styleSpan
        defer { thumbnailing = false; frameSpan = nil }
        frameCustomHashes.removeAll(keepingCapacity: true)
        let pong = PingPong(device: device, size: thumbSize, format: fmt)

        // Final target must be CPU-readable.
        let fd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
        fd.usage = [.shaderRead, .renderTarget]
        fd.storageMode = .shared
        guard let outTex = device.makeTexture(descriptor: fd) else { return nil }

        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = outTex
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        desc.colorAttachments[0].storeAction = .store

        // Load an image source synchronously; video passes a poster frame via
        // sourceTexOverride (see Thumbnailer); gradient renders the fallback.
        var thumbTex: MTLTexture? = sourceTexOverride
        if thumbTex == nil, source.kind == .image, let name = source.mediaFilename {
            thumbTex = thumbImage(name)?.currentTexture()
        }
        // Slideshow: the frame at `time`, photos decoded on the spot.
        var slides: SlideFrame?
        if thumbTex == nil, source.kind == .collection, !preset.isScene {
            slides = thumbCollection(for: source, width: width, height: height)?.frame(at: Double(time), sync: true)
            thumbTex = slides?.texA
        }

        // Now Playing: the current artwork, settled (no cross-fade in a still).
        if preset.isMusicScene || artPreset != nil || preset.customUses("music") {
            prepareMusic(cmd, now: CACurrentMediaTime(), wall: clockOverride ?? Date(), fade: false)
        }

        let size = CGSize(width: width, height: height)
        if musicBackdrop == .black, amount >= 1 {
            // Black: nothing but the clear.
            if let enc = cmd.makeRenderCommandEncoder(descriptor: desc) { enc.endEncoding() }
        } else if amount > 0, artPreset != nil || musicBackdrop == .veil, veilAvailable {
            // The art first (it borrows the ping-pong textures), then the style, then the veil.
            var artTex: MTLTexture?
            if let art = artPreset {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
                d.usage = [.shaderRead, .renderTarget]
                d.storageMode = .private
                if let t = device.makeTexture(descriptor: d) {
                    frameSpan = artSpan
                    encodePasses(cmd, final: .texture(t), pong: pong, size: size,
                                 time: time, preset: art, source: SourceSpec(), sourceTex: nil)
                    frameSpan = styleSpan
                    artTex = t
                }
            }
            guard let out = pong.target(preset.effects.filter(\.enabled).count) else { return nil }
            encodePasses(cmd, final: .texture(out), pong: pong,
                         size: size, time: time, preset: preset, source: source, sourceTex: thumbTex, slides: slides)
            var pyramid: [MTLTexture] = []
            encodeVeil(cmd, style: out, final: .descriptor(desc), size: size, amount: amount, art: artTex,
                       span: artSpan, pyramid: &pyramid)
        } else {
            encodePasses(cmd, final: .descriptor(desc), pong: pong, size: size, time: time,
                         preset: preset, source: source, sourceTex: thumbTex, slides: slides)
        }
        watchCustomFaults(cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        // Only the film just drawn stays (and those on screen, where this renderer has a host).
        let shown = [preset, self.preset, outgoing?.preset].compactMap { $0?.customSceneIDs }
        customLink.keepFilms(Set(shown.joined()))
        return readBack(outTex)
    }

    /// The last image source a thumbnail decoded, by file and modification date: a run of
    /// thumbnails over one photo (every style's card) decodes it once, not once a card.
    private var thumbImageCache: (name: String, modified: Date?, source: ImageSource)?

    private func thumbImage(_ name: String) -> ImageSource? {
        let url = DisplayStill.mediaURL(name, store: store)
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if let c = thumbImageCache, c.name == name, c.modified == modified { return c.source }
        thumbImageCache = nil                    // drop the old photo before decoding the next
        guard let s = ImageSource(url: url, device: device) else { return nil }
        thumbImageCache = (name, modified, s)
        return s
    }

    /// A finished, CPU-readable BGRA8 render target as a CGImage.
    private func readBack(_ outTex: MTLTexture) -> CGImage? {
        let width = outTex.width, height = outTex.height
        let bytesPerRow = width * 4
        // The pixels in memory mapped for the image alone and unmapped with it. A full-screen
        // still is 33 MB or more: from malloc, the app kept that much after every one it freed.
        let length = bytesPerRow * height
        guard length > 0, let bytes = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
              bytes != MAP_FAILED else { return nil }
        outTex.getBytes(bytes, bytesPerRow: bytesPerRow,
                        from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: length, releaseData: { _, p, n in
            munmap(UnsafeMutableRawPointer(mutating: p), n)
        }) else {
            munmap(bytes, length)
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: cs, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Takes a layer's next drawable on a background queue, so the thread that draws never waits
/// in nextDrawable (which blocks until the layer has a drawable free — up to a second with
/// allowsNextDrawableTimeout). The drawing thread `take`s what was fetched since its last frame,
/// or nothing yet (it skips the frame), and asks for the next. One drawable at most is parked
/// here; with the layer's pool of 3 that leaves one on screen and one in flight. A parked
/// drawable of an old size (the drawable was resized since) is dropped, back to the pool.
final class DrawablePrefetcher {
    let layer: CAMetalLayer
    private let queue = DispatchQueue(label: "DotStudio drawables", qos: .userInteractive)
    private let lock = NSLock()
    private var parked: CAMetalDrawable?
    private var fetching = false

    init(layer: CAMetalLayer) { self.layer = layer }

    /// The drawable fetched for the next frame if there is one of `size`; `refill` asks for the
    /// next one at once (unless a fetch is already under way).
    func take(size: CGSize, refill: Bool) -> CAMetalDrawable? {
        lock.lock()
        var d = parked
        parked = nil
        let start = refill && !fetching
        if start { fetching = true }
        lock.unlock()
        if let t = d?.texture, t.width != Int(size.width) || t.height != Int(size.height) { d = nil }
        if start {
            queue.async { [weak self] in
                // (its own pool: a drawable, its IOSurface and texture never outlive the fetch)
                autoreleasepool {
                    guard let self else { return }
                    let next = self.layer.nextDrawable()
                    self.lock.lock()
                    self.parked = next
                    self.fetching = false
                    self.lock.unlock()
                }
            }
        }
        return d
    }
}
