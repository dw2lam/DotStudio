//  CustomSceneAssets.swift — a scene package's own images as textures.

import Foundation
import Metal
import MetalKit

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
