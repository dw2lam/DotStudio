//  CustomSceneLink.swift — what a MetalRenderer uses to draw a Custom Scene (EffectKind.custom).
//
//  Every renderer owns one (like WeatherLink). For each Custom Scene pass it:
//    • finds the package (re-checking its files at most once a second, so an edit — a reinstall
//      from the MCP server — shows up live) and its prepared source (CustomSceneCompiler);
//    • fills the uniforms the engine's DSContext reads (params in manifest order, colours, sun,
//      weather, seed, stepped time, inputs; the renderer adds music) — layout in Engines/metal/1.1/Runtime.h;
//    • binds the package's own pipeline over the pass's stand-in (fx_scene_90, a calm gradient of
//      colour A) once it's built; until then, or if it can't be, the stand-in draws and the scene
//      is flagged (CustomSceneLink.status).

import Foundation
import Metal
import MetalKit
import QuartzCore
import simd

final class CustomSceneLink {
    let store: URL
    private let lock = NSLock()

    init(store: URL) { self.store = store }

    /// A package as last seen: its files' stamps, and what they prepared into.
    private final class Entry {
        var stamps: [FileStamp?] = []
        var checked: CFTimeInterval = -.infinity
        var prepared: PreparedScene?
        var assetsTex: [MTLTexture]?
        var film: CustomFilm?
        /// A layered film's mix this frame (prepass), per kind of render (live / one-off).
        var layered: [Bool: FilmLayers.Output] = [:]
    }
    private var entries: [String: Entry] = [:]

    /// Params packed per effect instance (id → (params it was packed from, vector)).
    private var packed: [UUID: (params: [String: Double], p: [Float], e: simd_float4)] = [:]

    // MARK: Resolving

    private func stamps(_ dir: URL, _ m: CustomSceneManifest?) -> [FileStamp?] {
        var paths = ["scene.json"]
        if let e = m?.entry { paths.append(e) }
        paths += (m?.assets ?? [])
        paths += m?.filmFiles ?? []
        // (other sources a package includes: the folder's own stamp moves when one is replaced)
        var out = paths.map { FileStamp(path: dir.appendingPathComponent($0).path) }
        out.append(FileStamp(path: dir.path))
        out.append(FileStamp(path: dir.appendingPathComponent(".gpu-fault.json").path))
        return out
    }

    /// The prepared package `id` (nil: not installed). Re-reads it when its files changed.
    func prepared(_ id: String, now: CFTimeInterval = CACurrentMediaTime()) -> PreparedScene? {
        guard CustomScenes.isValidID(id) else { return nil }
        lock.lock()
        let e = entries[id] ?? Entry()
        entries[id] = e
        if now - e.checked < 1, e.checked > -.infinity { lock.unlock(); return e.prepared }
        e.checked = now
        lock.unlock()
        let dir = CustomScenes.packageDir(id: id, store: store)
        let m = CustomScenes.manifest(id: id, store: store)
        let st = stamps(dir, m)
        lock.lock()
        let unchanged = st == e.stamps && e.prepared != nil
        lock.unlock()
        if unchanged { return e.prepared }
        let p: PreparedScene? = m == nil ? nil : CustomSceneCompiler.prepare(packageAt: dir, store: store)
        if let p, !p.hash.isEmpty, let reason = CustomScenePipelines.faultNoted(hash: p.hash, packageDir: dir) {
            CustomScenePipelines.markDisabled(hash: p.hash, reason: reason)
        }
        lock.lock()
        e.stamps = st
        if e.prepared?.hash != p?.hash { e.assetsTex = nil; e.film = nil; e.layered = [:] }
        e.prepared = p
        lock.unlock()
        return p
    }

    /// Where a Custom Scene stands (the Inspector's flag, the MCP server's preview).
    enum Status: Equatable {
        case ready
        case compiling
        case missing                       // no such package installed
        case failed([Diagnostic])          // the stand-in draws
        case disabled(String)              // faulted on the GPU: off until edited
    }

    /// One link per store for status queries outside a renderer (the Inspector).
    private static let sharedLock = NSLock()
    private static var sharedLinks: [String: CustomSceneLink] = [:]
    static func shared(store: URL) -> CustomSceneLink {
        sharedLock.lock(); defer { sharedLock.unlock() }
        if let l = sharedLinks[store.path] { return l }
        let l = CustomSceneLink(store: store)
        sharedLinks[store.path] = l
        return l
    }

    /// The status on any GPU / format a renderer built it for (the Inspector's flag).
    func status(_ id: String) -> Status {
        guard let p = prepared(id) else { return .missing }
        if p.source == nil { return .failed(p.diagnostics) }
        switch CustomScenePipelines.anyState(p.hash) {
        case .ready: return .ready
        case .building: return .compiling
        case .failed(let d): return .failed(d)
        case .disabled(let r): return .disabled(r)
        }
    }

    func status(_ id: String, device: MTLDevice, format: MTLPixelFormat) -> Status {
        guard let p = prepared(id) else { return .missing }
        switch CustomScenePipelines.state(p, device: device, format: format) {
        case .ready: return .ready
        case .building: return .compiling
        case .failed(let d): return .failed(d)
        case .disabled(let r): return .disabled(r)
        }
    }

    /// Starts the builds a style needs (apply), and says whether all of them are done — built or
    /// failed (the screensaver's first frame waits for them, as for its own scene pipelines).
    func pipelinesReady(for preset: Preset, device: MTLDevice, format: MTLPixelFormat) -> Bool {
        var ready = true
        for id in preset.customSceneIDs {
            guard let p = prepared(id), p.source != nil else { continue }
            if CustomScenePipelines.pipeline(p, device: device, format: format, wait: false) == nil,
               case .building = CustomScenePipelines.state(p, device: device, format: format) { ready = false }
            guard p.manifest.isLayeredFilm else { continue }
            // its other passes too: mix, look, grain, the lean screen passes
            for (fragment, f, more) in FilmLayers.passes + FilmLayers.screenVariants.map({ ($0, format, [MTLPixelFormat]()) }) {
                if CustomScenePipelines.pipeline(p, device: device, format: f, wait: false, fragment: fragment, extraFormats: more) == nil,
                   case .building = CustomScenePipelines.state(p, device: device, format: f, fragment: fragment) { ready = false }
            }
        }
        return ready
    }

    // MARK: Filling a pass

    /// When a layered film runs its per-video-frame passes (benchmarks: .hold / .always measure the
    /// screen pass and those passes apart). Live hosts leave it at .auto.
    var filmMixMode: FilmLayers.MixMode = .auto

    /// Before a Custom Scene pass's encoder opens: a layered film encodes its passes (the mix only
    /// when its video frame or light changed, the grain lattice per grain frame), which `fill` then
    /// binds. Others: nothing.
    /// They go in a command buffer of their own on `cmd`'s queue, committed here, so ahead of the
    /// frame: on the GPU timeline the frame's own buffer then holds just its screen pass (small
    /// passes ahead of a big one in one command buffer measured ~1 ms more GPU time on an M5 Pro
    /// at idle clocks than the same passes committed apart).
    /// - size: the pass's size (the grain lattice is made for it).
    /// - committing: called with that command buffer before it's committed (GPU time accounting).
    func prepass(_ cmd: MTLCommandBuffer, inst: EffectInstance, wall: Date, location: (lat: Double, lon: Double)?,
                 weather: WeatherMix, time: Double, size: CGSize? = nil, live: Bool, wait: Bool,
                 now: CFTimeInterval = CACurrentMediaTime(), committing: ((MTLCommandBuffer) -> Void)? = nil) {
        guard let id = inst.custom?.id, let p = prepared(id, now: now), p.manifest.isLayeredFilm,
              let film = film(id), let layers = film.layers else { return }
        let w = CustomFilm.weather(inst, live: weather)
        let el = CustomSceneLink.sun(at: wall, location: location).elevation
        let halation = cachedPack(inst, p).e.y                   // (the screen pass's u.scene[8].y)
        let own = cmd.commandQueue.makeCommandBuffer()
        let out = layers.encode(own ?? cmd, device: cmd.device, elevation: el, weather: w, time: time, halation: halation,
                                screen: size.map { (Int($0.width), Int($0.height)) }, live: live, wait: wait, mode: filmMixMode)
        if let own, out?.encoded == true {
            own.label = "film layers"
            committing?(own)
            own.commit()
        }
        lock.lock(); entries[id]?.layered[live] = out; lock.unlock()
    }

    /// Fills `u` for a Custom Scene pass and binds its pipeline and assets on `encoder` when
    /// they're there. Returns the hash of the pipeline bound (nil: the stand-in draws) so the
    /// renderer can watch the command buffer for a GPU fault.
    /// - live: a host drawing continuously (a film plays its clips); false = a one-off render
    ///   (thumbnails: a film shows its clips' poster frames).
    /// - signals: the renderer's SignalLink (the scene's inputs); nil = every input at its default.
    func fill(_ u: inout FXUniforms, inst: EffectInstance, wall: Date, location: (lat: Double, lon: Double)?,
              weather: WeatherMix, musicPlaying: Bool, musicLevel: Double, signals: SignalLink? = nil,
              encoder: MTLRenderCommandEncoder, format: MTLPixelFormat, wait: Bool, live: Bool = true,
              now: CFTimeInterval = CACurrentMediaTime()) -> String? {
        u.effect = CustomScenes.fallbackShaderID
        guard let id = inst.custom?.id, let p = prepared(id, now: now) else { return nil }
        let weather = p.isFilm ? CustomFilm.weather(inst, live: weather) : weather
        let specs = p.manifest.inputSpecs
        let inputs = specs.isEmpty ? nil
            : (signals?.values(for: inst, inputs: specs, oneOff: !live, now: now, wall: wall) ?? SceneInputValues.defaults(specs))
        CustomSceneLink.fillStatic(&u, inst: inst, prepared: p, wall: wall, location: location, weather: weather,
                                   musicPlaying: musicPlaying, musicLevel: musicLevel, inputs: inputs, cache: self)
        var tex: [MTLTexture]
        if p.manifest.isLayeredFilm {
            lock.lock(); let out = entries[id]?.layered[live]; lock.unlock()
            guard let out, out.screen.count >= 4 else { return nil }      // (no prepass yet: the stand-in)
            u.scene.0 = out.screen[0]; u.scene.1 = out.screen[1]; u.scene.2 = out.screen[2]; u.scene.3 = out.screen[3]
            tex = [out.hdr, out.light, out.mist, out.grain ?? CustomSceneAssets.placeholder(encoder.device)]
            // dry or damp glass: the lean screen pass for it (the same pixels) once it's built
            if let v = out.variant, let lean = CustomScenePipelines.pipeline(p, device: encoder.device, format: format,
                                                                               wait: wait, fragment: v) {
                encoder.setRenderPipelineState(lean)
                for i in 0..<4 { encoder.setFragmentTexture(tex[i], index: 9 + i) }
                encoder.setFragmentSamplerState(CustomSceneAssets.sampler(encoder.device), index: 0)
                return p.hash
            }
        } else if p.isFilm {
            guard let film = film(id),
                  let f = film.frame(device: encoder.device, now: now, wall: wall, location: location, weather: weather, live: live,
                                         timeMode: CustomFilm.timeMode(inst))
            else { return nil }
            u.scene.0 = simd_float4(Float(f.a.width), Float(f.a.height), Float(f.b.width), Float(f.b.height))
            u.scene.1 = simd_float4(f.mix, f.fps, 0, 0)
            let ph = CustomSceneAssets.placeholder(encoder.device)
            tex = [f.a, f.b, ph, ph]
        } else {
            tex = assets(p, device: encoder.device)
        }
        guard let pso = CustomScenePipelines.pipeline(p, device: encoder.device, format: format, wait: wait) else { return nil }
        encoder.setRenderPipelineState(pso)
        for i in 0..<4 { encoder.setFragmentTexture(tex[i], index: 9 + i) }
        encoder.setFragmentSamplerState(CustomSceneAssets.sampler(encoder.device), index: 0)
        return p.hash
    }

    /// The installed package whose prepared source has `hash` (the GPU fault note's folder).
    func packageDir(forHash hash: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return entries.values.first { $0.prepared?.hash == hash }?.prepared?.packageDir
    }

    /// Pauses (or resumes) every film this link plays (the hosts' media pause), and the ones it
    /// makes from here on.
    func setFilmsPaused(_ paused: Bool) {
        lock.lock(); filmsPaused = paused; let films = entries.values.compactMap(\.film); lock.unlock()
        for f in films { f.setPaused(paused) }
    }
    private var filmsPaused = false

    /// Lets go of every film but these packages': its player, decoded frames and layers. (A
    /// style no longer on screen; it is made again when it's back.)
    func keepFilms(_ ids: Set<String>) {
        lock.lock()
        var gone: [CustomFilm] = []
        for (id, e) in entries where !ids.contains(id) {
            if let f = e.film { gone.append(f) }
            e.film = nil
            e.layered = [:]
        }
        lock.unlock()
        for f in gone { f.setPaused(true) }
    }

    private func assets(_ p: PreparedScene, device: MTLDevice) -> [MTLTexture] {
        lock.lock()
        if let t = entries[p.id]?.assetsTex { lock.unlock(); return t }
        lock.unlock()
        let t = CustomSceneAssets.textures(for: p, device: device)
        lock.lock(); entries[p.id]?.assetsTex = t; lock.unlock()
        return t
    }

    /// The film player for a film package (made on first use).
    func film(_ id: String) -> CustomFilm? {
        guard let p = prepared(id), p.isFilm, !p.hasErrors else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let e = entries[id] else { return nil }
        if e.film == nil {
            e.film = CustomFilm(prepared: p)
            if filmsPaused { e.film?.setPaused(true) }       // (before it makes its player)
        }
        return e.film
    }

    private func cachedPack(_ inst: EffectInstance, _ p: PreparedScene) -> (p: [Float], e: simd_float4) {
        lock.lock()
        if let c = packed[inst.id], c.params == inst.params { lock.unlock(); return (c.p, c.e) }
        lock.unlock()
        let v = CustomSceneLink.pack(inst, p)
        lock.lock()
        if packed.count > 64 { packed.removeAll() }
        packed[inst.id] = (inst.params, v.p, v.e)
        lock.unlock()
        return v
    }

    /// The manifest's params from the instance (clamped to their ranges, missing → default), in
    /// manifest order; and the engine's own params (cells: Render, Cell Size, Glow).
    static func pack(_ inst: EffectInstance, _ p: PreparedScene) -> (p: [Float], e: simd_float4) {
        var v = [Float](repeating: 0, count: 16)
        for (i, s) in p.manifest.paramSpecs.enumerated() where i < 16 {
            v[i] = Float(s.sanitize(inst.params[s.key] ?? s.def))
        }
        var e = simd_float4(0, 0, 0, 0)
        for (i, s) in (p.engine?.engineParamSpecs ?? []).enumerated() where i < 4 {
            e[i] = Float(s.sanitize(inst.params[s.key] ?? s.def))
        }
        return (v, e)
    }

    /// The uniforms DSContext is built from (Engines/metal/1.1/Runtime.h).
    /// - inputs: the scene's inputs (SignalLink); nil = each at its manifest default, not live.
    static func fillStatic(_ u: inout FXUniforms, inst: EffectInstance, prepared p: PreparedScene, wall: Date,
                           location: (lat: Double, lon: Double)?, weather: WeatherMix, musicPlaying: Bool,
                           musicLevel: Double, inputs: SceneInputValues? = nil, cache: CustomSceneLink? = nil) {
        let m = p.manifest
        u.effect = CustomScenes.fallbackShaderID
        u.colorA = (inst.colorA ?? m.defaultColorA).simd
        u.colorB = (inst.colorB ?? m.defaultColorB).simd
        (u.clock, u.date) = u.clock == .zero ? MetalRenderer.wallClock(wall) : (u.clock, u.date)
        let packed = cache?.cachedPack(inst, p) ?? pack(inst, p)
        withUnsafeMutableBytes(of: &u.scene) { raw in
            let f = raw.bindMemory(to: Float.self)
            for i in 0..<16 { f[i] = packed.p[i] }
        }
        let sun = CustomSceneLink.sun(at: wall, location: location)
        u.scene.4 = simd_float4(Float(sun.elevation), Float(sun.azimuth), sun.elevation > -0.833 ? 1 : 0, location != nil ? 1 : 0)
        let rain = weather.precip * (1 - weather.snow), snow = weather.precip * weather.snow
        u.scene.5 = simd_float4(Float(weather.cover), Float(rain), Float(snow), Float(weather.fog))
        u.scene.6 = simd_float4(Float(min(max(weather.wind / 20, 0), 1)), seed(inst.id), Float(m.steppedFPS ?? 0),
                                Float(min(max(weather.storm, 0), 1)))
        u.scene.7 = simd_float4(musicPlaying ? 1 : 0, Float(min(max(musicLevel, 0), 1)),
                                Float(min(max(weather.gust / 30, 0), 1)), Float(weather.condition.index))
        u.scene.8 = packed.e
        // ctx.input[0…7] / ctx.inputLive[0…7] (engine 1.1; zero for a package without inputs)
        let iv = inputs ?? (m.inputs == nil ? SceneInputValues() : SceneInputValues.defaults(m.inputSpecs))
        u.scene.9 = simd_float4(iv.value[0], iv.value[1], iv.value[2], iv.value[3])
        u.scene.10 = simd_float4(iv.value[4], iv.value[5], iv.value[6], iv.value[7])
        u.scene.11 = simd_float4(iv.live[0], iv.live[1], iv.live[2], iv.live[3])
        u.scene.12 = simd_float4(iv.live[4], iv.live[5], iv.live[6], iv.live[7])
    }

    /// 0…1, fixed per style instance.
    static func seed(_ id: UUID) -> Float {
        var h: UInt64 = 0xcbf29ce484222325
        for b in id.uuidString.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return Float(h >> 40) / Float(1 << 24)
    }

    // MARK: The sun

    private static let sunLock = NSLock()
    private static var sunCache: (key: Int, loc: String, v: (elevation: Double, azimuth: Double))?

    /// The sun's apparent elevation and azimuth (degrees; azimuth clockwise from north) at `date`
    /// where the Mac is (40° N on the time zone's meridian without a location, like liveSky).
    /// Cached per second.
    static func sun(at date: Date, location: (lat: Double, lon: Double)?) -> (elevation: Double, azimuth: Double) {
        let key = Int(date.timeIntervalSince1970.rounded(.down))
        let loc = location.map { "\($0.lat),\($0.lon)" } ?? "tz"
        sunLock.lock()
        if let c = sunCache, c.key == key, c.loc == loc { sunLock.unlock(); return c.v }
        sunLock.unlock()
        let d2r = Double.pi / 180
        let latDeg = location?.lat ?? 40
        let lonDeg = location?.lon ?? (Double(TimeZone.current.secondsFromGMT(for: date)) / 3600 * 15)
        let lat = latDeg * d2r
        let n = date.timeIntervalSince1970 / 86400 - 10957.5
        let eps = (23.439 - 4e-7 * n) * d2r
        let lst = (280.46061837 + 360.98564736629 * n + lonDeg) * d2r
        let L = (280.460 + 0.9856474 * n) * d2r, g = (357.528 + 0.9856003 * n) * d2r
        let lam = L + (1.915 * sin(g) + 0.020 * sin(2 * g)) * d2r
        let ra = atan2(cos(eps) * sin(lam), cos(lam)), dec = asin(sin(eps) * sin(lam))
        let H = lst - ra
        var h = asin(sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(H))
        let hd = max(h / d2r, -1)
        h += 1.02 / tan((hd + 10.3 / (hd + 5.11)) * d2r) / 60 * d2r * max(0, min(1, 1 + (h / d2r + 1) / 2))
        // azimuth from the south, westward → from the north, clockwise
        let az = atan2(sin(H), cos(H) * sin(lat) - tan(dec) * cos(lat)) / d2r + 180
        let v = (h / d2r, az.truncatingRemainder(dividingBy: 360))
        sunLock.lock(); sunCache = (key, loc, v); sunLock.unlock()
        return v
    }
}

// MARK: - Assets

enum CustomSceneAssets {
    private static let lock = NSLock()
    private static var placeholders: [UInt64: MTLTexture] = [:]
    private static var samplers: [UInt64: MTLSamplerState] = [:]

    /// Transparent black, for asset slots a package doesn't fill.
    static func placeholder(_ device: MTLDevice) -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        if let t = placeholders[device.registryID] { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        let t = device.makeTexture(descriptor: d)!
        var z: UInt32 = 0
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &z, bytesPerRow: 4)
        placeholders[device.registryID] = t
        return t
    }

    static func sampler(_ device: MTLDevice) -> MTLSamplerState {
        lock.lock(); defer { lock.unlock() }
        if let s = samplers[device.registryID] { return s }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear; sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        let s = device.makeSamplerState(descriptor: sd)!
        samplers[device.registryID] = s
        return s
    }

    /// The package's assets as textures (y up, as the scene's uv; colours raw sRGB values), four
    /// slots, placeholders where there's none. Images over 4096 px are refused.
    static func textures(for p: PreparedScene, device: MTLDevice) -> [MTLTexture] {
        let ph = placeholder(device)
        var out = [MTLTexture](repeating: ph, count: 4)
        let loader = MTKTextureLoader(device: device)
        for (i, a) in (p.manifest.assets ?? []).prefix(4).enumerated() {
            let url = p.packageDir.appendingPathComponent(a)
            guard let t = try? loader.newTexture(URL: url, options: [
                .SRGB: false, .origin: MTKTextureLoader.Origin.bottomLeft.rawValue, .generateMipmaps: true,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
                .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)]),
                  t.width <= 4096, t.height <= 4096 else { continue }
            out[i] = t
        }
        return out
    }
}
