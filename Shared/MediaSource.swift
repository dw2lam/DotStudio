//  MediaSource.swift — what a style's source pass draws from: a Metal texture per frame. The still image is
//  here; VideoSource.swift and CollectionSource.swift have the others.

import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit

protocol MediaSource: AnyObject {
    var size: CGSize { get }
    func currentTexture() -> MTLTexture?
}

/// A still image, decoded once.
final class ImageSource: MediaSource {
    private var texture: MTLTexture?
    private(set) var size: CGSize
    private let lock = NSLock()
    private var loading = false

    private static let loaderOptions: [MTKTextureLoader.Option: Any] = [
        .SRGB: false,
        .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
        .origin: MTKTextureLoader.Origin.topLeft.rawValue
    ]

    init?(url: URL, device: MTLDevice) {
        let loader = MTKTextureLoader(device: device)
        guard let t = try? loader.newTexture(URL: url, options: Self.loaderOptions) else { return nil }
        texture = t
        size = CGSize(width: t.width, height: t.height)
    }

    /// Decodes off the calling thread (the screensaver draws every display on its one main
    /// thread: a 24 MP photo decoded there stalled them all), at most `maxPixel` on its long
    /// side. `currentTexture()` is nil until it's there (`isLoading`); a file that can't be read
    /// stays nil with `isLoading` false.
    init(loading url: URL, device: MTLDevice, maxPixel: Int = 6144) {
        size = .zero
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t = autoreleasepool { () -> MTLTexture? in
                let opts = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let src = CGImageSourceCreateWithURL(url as CFURL, opts) else { return nil }
                let thumb: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                              kCGImageSourceCreateThumbnailWithTransform: true,
                                              kCGImageSourceShouldCacheImmediately: true,
                                              kCGImageSourceThumbnailMaxPixelSize: maxPixel]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb as CFDictionary) else { return nil }
                return Self.texture(cg, device: device)
            }
            guard let self else { return }
            self.lock.lock()
            self.texture = t
            if let t { self.size = CGSize(width: t.width, height: t.height) }
            self.loading = false
            self.lock.unlock()
        }
    }

    /// A CGImage as raw sRGB RGBA8 values (what MTKTextureLoader makes of a file with SRGB off),
    /// drawn into a known layout first: a decoder's thumbnail can be alpha-first, which the
    /// loader's CGImage path reads with its channels shifted. `mipmapped` makes room for the mip
    /// chain; the caller fills it.
    static func texture(_ cg: CGImage, device: MTLDevice, mipmapped: Bool = false) -> MTLTexture? {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: mipmapped)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        return t
    }

    /// An asynchronous decode still running.
    var isLoading: Bool { lock.lock(); defer { lock.unlock() }; return loading }

    func currentTexture() -> MTLTexture? { lock.lock(); defer { lock.unlock() }; return texture }
}
