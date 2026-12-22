//  MetalRendererPipelines.swift — which pipeline each pass draws with, and whether a frame's are built.

import Metal
import QuartzCore

extension MetalRenderer {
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

    /// The pipeline a pass of effect `id` draws with: its own (ScenePipelines: fx_scene_<id>,
    /// compiled for that scene alone) once built, else the über-shader, which draws the same
    /// frame. Never waits for a compile (apply() starts it) unless `waitsForScenePipelines`.
    func passPipeline(_ id: Int32) -> MTLRenderPipelineState? {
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

    /// The music veil's passes and the error-diffusion kernels: built on first use (a fastStart
    /// renderer has them before it draws a frame that uses them: framePipelinesReady).
    func veilPipeline(down: Bool) -> MTLRenderPipelineState? {
        if let p = veilPSO[down ? 0 : 1] { return p }
        let p = pipelines.veil(down: down, wait: true)
        veilPSO[down ? 0 : 1] = p
        return p
    }

    func ditherPipeline(_ name: String) -> MTLComputePipelineState? {
        if let p = ditherPSO[name] { return p }
        let p = pipelines.compute(name, wait: true)
        ditherPSO[name] = p
        return p
    }

    /// Whether the music veil can draw.
    var veilAvailable: Bool { veilPipeline(down: true) != nil && veilPipeline(down: false) != nil }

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
    static let spanWeatherGiveUp: CFTimeInterval = 5
}
