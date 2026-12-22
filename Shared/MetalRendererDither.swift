//  MetalRendererDither.swift — the error-diffusion dithers: compute passes that make a coarse grid the
//  blit pass (effect 38) then upscales.

import Metal
import simd

extension MetalRenderer {
    func isSerialDither(_ inst: EffectInstance) -> Bool {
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

    func encodeSerialDither(_ cmd: MTLCommandBuffer, inst: EffectInstance, input: MTLTexture, size: CGSize) {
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
}
