//  MusicOverlayBitmaps.swift — the pictures MusicOverlayLayer keeps: the corner's scrim and the artwork at
//  the size it's shown.

import AppKit

enum MusicScrim {
    /// The scrim's darkest point (black alpha), where the type sits. Over a dark scene it's
    /// invisible; over a bright Look it sinks the corner enough for the type to read.
    static let peak: CGFloat = 0.56

    /// An elliptical Gaussian falloff of black, `peak` at the centre, essentially zero at
    /// `reach` radii (the bitmap's edge), dithered. Cached for the last few sizes.
    static func image(width w: Int, height h: Int, reach: CGFloat, peak: CGFloat) -> CGImage? {
        if let hit = cache.first(where: { $0.w == w && $0.h == h }) { return hit.image }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        var seed: UInt32 = 0x9E3779B9
        let fx = 2 * reach / CGFloat(w), fy = 2 * reach / CGFloat(h)
        for j in 0..<h {
            let ny = (CGFloat(j) + 0.5) * fy - reach
            for i in 0..<w {
                let nx = (CGFloat(i) + 0.5) * fx - reach
                let d2 = nx * nx + ny * ny
                // Gaussian (exp(−1.35 r²)), eased to exactly zero at the bitmap's edge.
                var a = exp(-1.35 * d2)
                let edge = min(max((reach * reach - d2) / (reach * reach * 0.35), 0), 1)
                a *= edge * edge * (3 - 2 * edge)
                seed = seed &* 1664525 &+ 1013904223
                let noise = CGFloat(seed >> 8) / CGFloat(1 << 24) - 0.5
                let v = min(max(a * peak * 255 + noise, 0), 255)
                px[(j * w + i) * 4 + 3] = UInt8(v.rounded())     // premultiplied black: rgb 0
            }
        }
        guard let img = bitmap(px, width: w, height: h) else { return nil }
        cache.insert((w, h, img), at: 0)
        if cache.count > 4 { cache.removeLast() }
        return img
    }

    /// `px`: premultiplied sRGB, four bytes a pixel, from the top row down.
    static func bitmap(_ px: [UInt8], width w: Int, height h: Int) -> CGImage? {
        CGDataProvider(data: Data(px) as CFData).flatMap {
            CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// Drop the cached bitmaps (the saver's teardown).
    static func purge() { cache.removeAll(); MissingCover.purge() }
    private static var cache: [(w: Int, h: Int, image: CGImage)] = []
}

// MARK: - Artwork bitmaps

enum MusicArtwork {
    /// The artwork redrawn at exactly `side` px, so a 1400 px cover shown at 160 px in a card
    /// stays crisp instead of aliasing. A square-ish cover fills the square; a clearly
    /// non-square one (video art, user art) is shown whole, fitted over a soft, dimmed blow-up
    /// of itself, instead of losing its sides. Cached for the last few requests. Main thread.
    static func scaled(_ art: CGImage, side: Int) -> CGImage {
        // Identity, not address: the entry holds its source, so a new cover can never be
        // mistaken for a freed one that happened to live at the same address.
        if let hit = cache.first(where: { $0.art === art && $0.side == side }) { return hit.image }
        guard side > 0, let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return art }
        ctx.interpolationQuality = .high
        let w = CGFloat(art.width), h = CGFloat(art.height), S = CGFloat(side)
        func draw(_ img: CGImage, scale s: CGFloat, in c: CGContext, side: CGFloat) {
            c.draw(img, in: CGRect(x: (side - w * s) / 2, y: (side - h * s) / 2, width: w * s, height: h * s))
        }
        if abs(w / max(h, 1) - 1) > 0.05 {
            if let fill = backdrop(art) {
                ctx.draw(fill, in: CGRect(x: 0, y: 0, width: S, height: S))
                ctx.setFillColor(CGColor(gray: 0, alpha: 0.30))
                ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
            }
            draw(art, scale: S / max(w, h), in: ctx, side: S)           // aspect-fit
        } else {
            draw(art, scale: S / min(w, h), in: ctx, side: S)           // aspect-fill (≤ 5% crop)
        }
        let out = ctx.makeImage() ?? art
        cache.insert(Entry(art: art, side: side, image: out), at: 0)
        if cache.count > 4 { cache.removeLast() }
        return out
    }

    /// Drop the cached bitmaps (the saver calls this when it tears down: the host process
    /// outlives every activation, and a 5K cover is ~8 MB).
    static func purge() { cache.removeAll(); MissingCover.purge() }

    /// The art aspect-filled into a few pixels: smoothly upscaled, a soft blur of its colours.
    private static func backdrop(_ art: CGImage) -> CGImage? {
        let n = 6
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        let w = CGFloat(art.width), h = CGFloat(art.height), s = CGFloat(n) / min(w, h)
        c.draw(art, in: CGRect(x: (CGFloat(n) - w * s) / 2, y: (CGFloat(n) - h * s) / 2, width: w * s, height: h * s))
        return c.makeImage()
    }

    private struct Entry { let art: CGImage; let side: Int; let image: CGImage }
    private static var cache: [Entry] = []
}
