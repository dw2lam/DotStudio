//  MusicArtImage.swift — a cover's pixels: decoded, made a JPEG of a sensible size, told from a blank
//  one, and compared with another.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a cover looks like, coarsely: 8×8 sRGB. Compares the same artwork across sources and
/// encodings (the player's own bytes vs the normalized JPEG cached from them or from a public
/// lookup) — byte hashes can't. `matches`: mean channel difference ≤ 10 of 255.
struct MusicArtLook: Equatable {
    static let side = 8
    let rgb: [UInt8]

    init?(_ image: CGImage) {
        guard let px = MusicArtImage.rgba(image, side: Self.side) else { return nil }
        var rgb: [UInt8] = []
        rgb.reserveCapacity(Self.side * Self.side * 3)
        for i in stride(from: 0, to: px.count, by: 4) { rgb += [px[i], px[i + 1], px[i + 2]] }
        self.rgb = rgb
    }

    init?(_ data: Data) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = MusicArtImage.thumbnail(src, maxPixels: 64) else { return nil }
        self.init(image)
    }

    func matches(_ other: MusicArtLook) -> Bool {
        guard rgb.count == other.rgb.count, !rgb.isEmpty else { return false }
        var sum = 0
        for i in rgb.indices { sum += abs(Int(rgb[i]) - Int(other.rgb[i])) }
        return Double(sum) / Double(rgb.count) <= 10
    }
}

enum MusicArtImage {
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func thumbnail(url: URL, maxPixels: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(src, maxPixels: maxPixels)
    }

    static func thumbnail(_ src: CGImageSource, maxPixels: Int) -> CGImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// JPEG bytes ≤ `maxPixels` on the long edge, or nil when undecodable, tiny or blank.
    /// Small-enough JPEGs are kept byte-for-byte (no generation loss).
    static func normalizedJPEG(_ data: Data, maxPixels: Int) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let probe = thumbnail(src, maxPixels: 32), probe.width >= 8, probe.height >= 8,
              !isBlank(probe) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let type = CGImageSourceGetType(src) as String?
        if type == UTType.jpeg.identifier, max(w, h) <= maxPixels + 200, min(w, h) >= 64 { return data }
        guard let image = thumbnail(src, maxPixels: maxPixels) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return nil }
        return out as Data
    }

    /// All-black (or fully transparent) art — Music returns this while art is still loading.
    static func isBlank(_ image: CGImage) -> Bool {
        let side = 24
        guard let px = rgba(image, side: side) else { return true }
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 16 {
            if max(px[i], px[i + 1], px[i + 2]) > 8 { return false }
        }
        return true
    }

    /// The image squashed to side×side straight RGBA8 sRGB.
    static func rgba(_ image: CGImage, side: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: side * side * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: srgb,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? buf : nil
    }
}
