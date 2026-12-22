//  MetalRendererSpan.swift — drawing one display's part of a spanned picture (MetalRenderer.span, #5).

import Metal
import QuartzCore
import simd

extension MetalRenderer {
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
    func makeFrameSpan(_ size: CGSize, preset: Preset?) -> SpanFrame? {
        guard let sl = span, size.width > 0, size.height > 0,
              sl.rect.width > 1e-6, sl.rect.height > 1e-6,
              sl.rect.minX.isFinite, sl.rect.minY.isFinite else { return nil }
        if let p = preset, case .perDisplay = MetalRenderer.spanSupport(p) { return nil }
        return MetalRenderer.spanFrame(sl, size: size)
    }

    /// The music backdrop's geometry for a drawable of `size` (artSlice; nil: per display).
    /// Music placement's backdrop fills the desk; a span group's fades out from its music display.
    func makeMusicFrameSpan(_ size: CGSize) -> SpanFrame? {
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

    func ensureApron(_ r: SpanFrame.Rect, format: MTLPixelFormat) -> (MTLTexture, MTLTexture)? {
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
    func spanPipeline(_ id: Int32, inst: EffectInstance?, uniforms u: FXUniforms,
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
}
