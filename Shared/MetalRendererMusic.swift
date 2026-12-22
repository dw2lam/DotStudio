//  MetalRendererMusic.swift — what's playing, as a frame draws it: the Now Playing scene's artwork and
//  uniforms, and Full Screen music's backdrop (the veil, the Album Art).

import CoreGraphics
import Metal
import QuartzCore
import simd

extension MetalRenderer {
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
    func prepareMusic(_ cmd: MTLCommandBuffer, now: CFTimeInterval, wall: Date, fade: Bool) {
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
    func releaseMusic() {
        guard musicPrepared || ownMusicFeed != nil else { return }
        musicArtTex = nil; musicArtPrevTex = nil; musicArtImage = nil
        musicPrepared = false
        ownMusicFeed = nil
        lastMusicPoll = -.infinity
    }

    /// Per-frame Now Playing uniforms (palette, progress, artwork flags, its place on screen).
    func fillMusic(_ u: inout FXUniforms, options: MusicSceneOptions, size: CGSize,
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

    /// The music a Custom Scene reads (DSMusic): playing, its eased level, the artwork's palette.
    func fillCustomMusic(_ u: inout FXUniforms, now: CFTimeInterval, wall: Date) -> (Bool, Double) {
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

    /// Artwork → mipmapped RGBA8 (raw sRGB values, like ImageSource) on this renderer's
    /// device; the mip chain is built on the GPU in `cmd`, before any pass samples it.
    private func uploadArt(_ cg: CGImage, _ cmd: MTLCommandBuffer) -> MTLTexture? {
        guard let tex = ImageSource.texture(cg, device: device, mipmapped: true) else { return nil }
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
    func musicBackdropAmount(at now: CFTimeInterval) -> Double {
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
    func encodeVeil(_ cmd: MTLCommandBuffer, style: MTLTexture, final: PassTarget,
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

    func ensureVeilArt(width: Int, height: Int, format: MTLPixelFormat) -> MTLTexture? {
        if let t = veilArt, t.width == width, t.height == height, t.pixelFormat == format { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(width, 1),
                                                         height: max(height, 1), mipmapped: false)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        veilArt = device.makeTexture(descriptor: d)
        return veilArt
    }

    /// The Album Art / artwork backdrop's chain (its preset is fixed), filtered and packed once.
    static func artChain(_ art: Preset) -> (effects: [EffectInstance], packed: [FXUniforms]) {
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
}
