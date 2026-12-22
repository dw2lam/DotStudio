//  MetalRendererPasses.swift — encoding a frame's passes: the source, each effect of a chain, the blend
//  of a crossfade.

import Metal
import QuartzCore
import simd

extension MetalRenderer {
    /// The full-size textures a chain's passes before the last draw into, in turn (pass i into
    /// texture i % 2) and the next pass reads; the music veil and a fade to black borrow one for the
    /// style's own frame. Each is made the first time a frame draws into it and dropped by the first
    /// frame that doesn't: most styles are one scene drawn straight into the drawable, which never
    /// needs either (33 MB each at 3574×2321).
    final class PingPong {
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

    /// Where a pass draws: a caller's descriptor (MTKView's, a thumbnail's clearing one), or a
    /// texture the pass writes every pixel of (no load, store): the ping-pong targets, the fade
    /// and veil textures, a drawable.
    enum PassTarget {
        case descriptor(MTLRenderPassDescriptor)
        case texture(MTLTexture)

        var pixelFormat: MTLPixelFormat? {
            switch self {
            case .descriptor(let d): return d.colorAttachments[0].texture?.pixelFormat
            case .texture(let t): return t.pixelFormat
            }
        }
    }

    func makeEncoder(_ cmd: MTLCommandBuffer, _ target: PassTarget) -> MTLRenderCommandEncoder? {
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
    func makeClearingEncoder(_ cmd: MTLCommandBuffer, _ target: PassTarget) -> MTLRenderCommandEncoder? {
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

    /// Final pass of a transition frame: mix(fadeOld, fadeNew, smoothstep(progress))
    /// straight into the drawable, via internal shader effect 41.
    func encodeBlend(_ cmd: MTLCommandBuffer, final: PassTarget,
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
    func encodePasses(_ cmd: MTLCommandBuffer, final: PassTarget,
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
}
