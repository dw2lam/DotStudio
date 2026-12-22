//  CustomSceneValidate.swift — the checks a scene package passes before it is installed (dotstudio-mcp, the
//  gallery tool), and the offscreen renders they time.

import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd

extension CustomScenes {
    static func validate(packageAt url: URL, device: MTLDevice) -> CustomSceneReport {
        validate(packageAt: url, device: device, store: defaultStore)
    }

    /// Manifest, sizes, engine, compile (errors with the package's line numbers), a test frame
    /// (a flat or all-black frame is a warning) and the GPU cost at 5120×2880 (over 3 ms a
    /// frame is a warning; over 60 ms an error — the screensaver couldn't hold 15 fps).
    static func validate(packageAt url: URL, device: MTLDevice, store: URL) -> CustomSceneReport {
        let p = CustomSceneCompiler.prepare(packageAt: url, store: store)
        var report = CustomSceneReport(ok: false, diagnostics: p.diagnostics, gpuMsAt5K: nil, warnings: [],
                                       manifest: p.id.isEmpty && p.manifest.name.isEmpty ? nil : p.manifest,
                                       engine: p.engine.map { "\($0.id) \($0.version)" })
        report.warnings += p.diagnostics.filter { $0.severity == .warning }.map(\.formatted)
        if p.isFilm {
            let f = CustomFilm.validate(p)
            report.diagnostics += f.diagnostics
            report.warnings += f.warnings
        }
        report.warnings += inputAdvice(p)
        guard !p.hasErrors, p.source != nil, !report.diagnostics.contains(where: { $0.severity == .error }) else { return report }
        let t0 = CFAbsoluteTimeGetCurrent()
        switch CustomSceneCompiler.build(p, device: device, format: .bgra8Unorm) {
        case .failure(let f):
            report.diagnostics += f.diagnostics.filter { !report.diagnostics.contains($0) }
            return report
        case .success(let pso):
            let compileMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            if compileMs > 4000 { report.warnings.append(String(format: "compiling took %.1f s — the screensaver waits that long before its first frame", compileMs / 1000)) }
            let bench = CustomSceneBench(device: device, pso: pso, prepared: p)
            // A small frame first: a runaway loop shows here, before it costs seconds at 5K.
            guard let small = bench.render(width: 320, height: 180, time: 2.0) else {
                report.diagnostics.append(Diagnostic(message: "the GPU failed drawing a test frame (\(bench.lastError ?? "error")) — an endless or very long loop?"))
                return report
            }
            if small.ms > 40 {
                report.diagnostics.append(Diagnostic(message: String(format: "%.0f ms for a 320×180 frame: far too slow (a loop that never ends early?)", small.ms)))
                return report
            }
            if small.flat, !p.isFilm { report.warnings.append("the test frame is one flat colour (\(small.describe)) — is dsScene drawing anything?") }
            if let ms = bench.median5K() {
                report.gpuMsAt5K = ms
                if ms > 60 {
                    report.diagnostics.append(Diagnostic(message: String(format: "%.1f ms a frame at 5120×2880: too slow for a screensaver (keep it under 3 ms; 60 is the limit)", ms)))
                } else if ms > 3 {
                    report.warnings.append(String(format: "%.1f ms a frame at 5120×2880 (budget 3 ms): fewer fbm octaves / raymarch steps, or stepped fps, would make it lighter on battery", ms))
                }
            } else {
                report.diagnostics.append(Diagnostic(message: "the GPU failed at 5120×2880 (\(bench.lastError ?? "error"))"))
            }
        }
        report.ok = !report.diagnostics.contains { $0.severity == .error }
        return report
    }

    /// Advice about a package's inputs (warnings, never errors): declared but never read, read
    /// but never declared, or an input that seems to drive a static readout (burn-in).
    static func inputAdvice(_ p: PreparedScene) -> [String] {
        guard p.kind == "metal-source" || p.kind == "cells" || p.kind == "glsl-source",
              let entry = p.manifest.entry,
              let src = try? String(contentsOf: p.packageDir.appendingPathComponent(entry), encoding: .utf8) else { return [] }
        let code = src.components(separatedBy: "\n").map { l in l.range(of: "//").map { String(l[..<$0.lowerBound]) } ?? l }.joined(separator: "\n")
        let reads = code.contains("input[") || code.contains("inputLive[")
        let declared = p.manifest.inputSpecs
        var w: [String] = []
        if !declared.isEmpty && !reads {
            w.append("the manifest declares \(declared.count) input(s) (\(declared.map(\.key).joined(separator: ", "))) but the source never reads ctx.input[…]")
        }
        if declared.isEmpty && reads {
            w.append("the source reads ctx.input[…] but the manifest declares no \"inputs\": they'll all be 0")
        }
        if reads {
            let lower = code.lowercased()
            let readout = ["digit", "numeral", "segment", "readout", "sevenseg", "drawnumber", "printnumber"]
            if let hit = readout.first(where: { lower.contains($0) }) {
                w.append("burn-in: the source reads ctx.input and seems to draw a \(hit) — inputs should modulate colour, density or motion, never draw the value as a number or a fixed readout (a static readout burns in; read_guide burn-in)")
            }
        }
        return w
    }
}

/// Renders a compiled custom pipeline offscreen with GPU timestamps (validate; tools/gallery).
final class CustomSceneBench {
    let device: MTLDevice
    let pso: MTLRenderPipelineState
    let prepared: PreparedScene
    private let queue: MTLCommandQueue?
    private(set) var lastError: String?
    var params: [String: Double] = [:]
    /// Scene inputs by key (the rest at their defaults, as an unconnected style draws them).
    var inputs: [String: Double] = [:]
    private let instanceID = UUID()
    /// Textures for slots 9…12 in place of the package's assets (tools: a film's clip frames).
    var textures: [MTLTexture]?
    /// A layered film's light (its first frame is mixed for the sun and weather here).
    var sunElevation: Double = 30
    var weather: WeatherMix = .clear
    /// A layered film's grain from the grain pass's lattice (false: hashed in the screen pass).
    var grainLattice = true
    private lazy var layers: FilmLayers? = prepared.manifest.layers.map { FilmLayers(prepared: prepared, layers: $0) }

    init(device: MTLDevice, pso: MTLRenderPipelineState, prepared: PreparedScene) {
        self.device = device; self.pso = pso; self.prepared = prepared
        queue = device.makeCommandQueue()
    }

    struct Frame { var ms: Double; var flat: Bool; var describe: String; var image: CGImage? }

    /// One frame (and `extra` more in the same command buffer: the time is per frame).
    func render(width: Int, height: Int, time: Float, frames: Int = 1, readBack: Bool = true) -> Frame? {
        guard let queue, let cmd = queue.makeCommandBuffer() else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = readBack ? .shared : .private
        guard let target = device.makeTexture(descriptor: td) else { return nil }
        var inst = EffectInstance.customScene(prepared.manifest)
        inst.id = instanceID                     // (one ctx.seed for every frame of this bench)
        var u = FXUniforms()
        inst.pack(into: &u)
        var vals = inst.params
        vals.merge(params) { _, b in b }
        var instP = inst; instP.params = vals
        CustomSceneLink.fillStatic(&u, inst: instP, prepared: prepared, wall: Date(), location: nil,
                                   weather: weather, musicPlaying: false, musicLevel: 0,
                                   inputs: SignalLink.target(prepared.manifest.inputSpecs, bindings: nil, state: nil, wall: Date(),
                                                             forced: inputs.isEmpty ? nil : inputs))
        u.resolution = simd_float2(Float(width), Float(height))
        var assets = textures.map { $0 + CustomSceneAssets.textures(for: prepared, device: device) }
            ?? CustomSceneAssets.textures(for: prepared, device: device)
        if let layers {
            // (the mix pass runs once per command buffer, as live: only a new frame re-mixes)
            // (the grain lattice is the first frame's: the others hash their grain, as they would)
            guard let out = layers.encode(cmd, device: device, elevation: sunElevation, weather: weather, time: Double(time),
                                          halation: u.scene.8.y, screen: grainLattice ? (width, height) : nil,
                                          live: false, wait: true)
            else { lastError = "the layers video has no frame"; return nil }
            u.scene.0 = out.screen[0]; u.scene.1 = out.screen[1]; u.scene.2 = out.screen[2]; u.scene.3 = out.screen[3]
            u.scene.4.x = Float(sunElevation)
            assets[0] = out.hdr; assets[1] = out.light; assets[2] = out.mist
            assets[3] = out.grain ?? CustomSceneAssets.placeholder(device)
        }
        for f in 0..<frames {
            u.time = time + Float(f) * 0.37
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = target
            rpd.colorAttachments[0].loadAction = .dontCare
            rpd.colorAttachments[0].storeAction = .store
            guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return nil }
            enc.setRenderPipelineState(pso)
            enc.setFragmentBytes(&u, length: MemoryLayout<FXUniforms>.stride, index: 0)
            for i in 0..<4 { enc.setFragmentTexture(assets[i], index: 9 + i) }
            enc.setFragmentSamplerState(CustomSceneAssets.sampler(device), index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        cmd.commit()
        cmd.waitUntilCompleted()
        if cmd.status == .error {
            lastError = cmd.error?.localizedDescription ?? "command buffer error"
            return nil
        }
        let ms = (cmd.gpuEndTime - cmd.gpuStartTime) * 1000 / Double(frames)
        guard readBack else { return Frame(ms: ms, flat: false, describe: "", image: nil) }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        var lo = [255, 255, 255], hi = [0, 0, 0]
        var sum = [0, 0, 0]
        for i in stride(from: 0, to: bytes.count, by: 4) {
            for c in 0..<3 {
                let v = Int(bytes[i + 2 - c])               // BGRA → R, G, B
                lo[c] = min(lo[c], v); hi[c] = max(hi[c], v); sum[c] += v
            }
        }
        let n = max(width * height, 1)
        let flat = (0..<3).allSatisfy { hi[$0] - lo[$0] <= 3 }
        let desc = "rgb \(sum[0] / n), \(sum[1] / n), \(sum[2] / n)"
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        let img = CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: cs,
                    bitmapInfo: info, provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        return Frame(ms: ms, flat: flat, describe: desc, image: img)
    }

    /// GPU ms a frame at 5120×2880: the median of 5 command buffers of 2 frames (after a warm-up).
    func median5K(width: Int = 5120, height: Int = 2880) -> Double? {
        guard render(width: width, height: height, time: 1, frames: 1, readBack: false) != nil else { return nil }
        var ms: [Double] = []
        for i in 0..<5 {
            guard let f = render(width: width, height: height, time: Float(i) * 3.1 + 2, frames: 2, readBack: false) else { return nil }
            ms.append(f.ms)
        }
        ms.sort()
        return ms[ms.count / 2]
    }
}
