//  LyricsSceneCover.swift — lyrics over the song's cover, full screen: Zoom Blur, Expand, Close-Up
//  (LyricScene has the rules).
//
//  Every blur is rendered ONCE, with Core Image, into a small bitmap whose fall-off is baked into
//  its alpha (CoverArt); a frame only moves, scales and fades plain layers. Covers are small
//  (640–1400 px) beside a display, so the picture is never shown large, sharp and still: it is
//  resampled and sharpened once, kept moving, melted into its own blur, and under a little grain.
//
//  Words read on any cover because what's under them is measured (CoverArt.grid) and shaded just
//  enough: a dark cover keeps its colour, a white one is brought down.
//
//  Over the desktop the same scenes play inside a card (CoverLyricScene.view).

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import QuartzCore

// MARK: - The cover, prepared

/// One cover and the bitmaps made from it, shared by every scene that shows it.
private final class CoverArt {
    /// Square, sRGB, opaque.
    let image: CGImage
    let px: Int
    /// `cells`² means of the picture, bottom row first: brightness (gamma space) and how much goes on there.
    static let cells = 32
    let luma: [Double], detail: [Double]
    let mean: RGBA
    private let source: CIImage
    private let origin: CGImage?
    private let palette: [RGBA]
    private var made: [String: CGImage] = [:]

    // MARK: Cache

    private struct Weak { weak var art: CoverArt? }
    private static var live: [Weak] = []

    /// The cover's bitmaps live as long as a scene shows them: other displays, and the scene that
    /// replaces this one, find them here.
    static func of(_ c: LyricSceneContext) -> CoverArt {
        live.removeAll { $0.art == nil }
        if let a = c.artwork {
            if let hit = live.lazy.compactMap(\.art).first(where: { $0.origin === a }) { return hit }
        } else if let hit = live.lazy.compactMap(\.art).first(where: { $0.origin == nil && $0.palette == c.palette }) { return hit }
        let art = CoverArt(c)
        // Another display's feed decodes its own copy of the same picture.
        if let hit = live.lazy.compactMap(\.art).first(where: { $0.px == art.px && $0.luma == art.luma && $0.detail == art.detail }) { return hit }
        live.append(Weak(art: art))
        return art
    }

    private init(_ c: LyricSceneContext) {
        origin = c.artwork
        palette = c.palette
        if let a = c.artwork {
            let side = min(a.width, a.height)
            px = min(max(side, 512), 1400)
            let g = Self.canvas(px, px), k = CGFloat(px) / CGFloat(max(side, 1))
            g.interpolationQuality = .high
            g.setFillColor(CGColor(gray: 0, alpha: 1))
            g.fill(CGRect(x: 0, y: 0, width: px, height: px))
            let w = CGFloat(a.width) * k, h = CGFloat(a.height) * k
            g.draw(a, in: CGRect(x: (CGFloat(px) - w) / 2, y: (CGFloat(px) - h) / 2, width: w, height: h))
            image = g.makeImage()!
        } else {
            px = 1000
            image = Self.standIn(c.palette, accent: c.colors.highlight, seed: c.seed, px: 1000)
        }
        source = CIImage(cgImage: image)
        (luma, detail, mean) = Self.measure(image)
    }

    // MARK: Measuring

    private static func measure(_ i: CGImage) -> ([Double], [Double], RGBA) {
        let n = cells, f = 4, m = n * f
        let g = canvas(m, m)
        g.interpolationQuality = .medium
        g.draw(i, in: CGRect(x: 0, y: 0, width: m, height: m))
        var y = [Double](repeating: 0, count: m * m), sum = (0.0, 0.0, 0.0)
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow
        for r in 0..<m { for c in 0..<m {
            let q = p + (m - 1 - r) * row + c * 4                       // BGRA, top row first
            sum.0 += Double(q[2]); sum.1 += Double(q[1]); sum.2 += Double(q[0])
            let b = Double(q[0]), g = Double(q[1]), r1 = Double(q[2])
            // Luminance, back on a gamma scale: a pure red is brighter than its code values' mean says.
            y[r * m + c] = (0.0722 * b * b + 0.7152 * g * g + 0.2126 * r1 * r1).squareRoot() / 255
        } }
        var l = [Double](repeating: 0, count: n * n), d = l
        for r in 0..<m { for c in 0..<m {
            let v = y[r * m + c], k = (r / f) * n + c / f
            l[k] += v / Double(f * f)
            d[k] += (abs(v - y[r * m + min(c + 1, m - 1)]) + abs(v - y[min(r + 1, m - 1) * m + c])) / Double(f * f)
        } }
        let k = 255 * Double(m * m)
        return (l, d, RGBA(sum.0 / k, sum.1 / k, sum.2 / k))
    }

    /// Sums over rectangles of cells in four reads: planning a long song asks for tens of thousands.
    struct Sums {
        private let s: [Double]
        init(_ v: [Double]) {
            let n = CoverArt.cells, m = n + 1
            var t = [Double](repeating: 0, count: m * m)
            for y in 0..<n { for x in 0..<n { t[(y + 1) * m + x + 1] = v[y * n + x] + t[y * m + x + 1] + t[(y + 1) * m + x] - t[y * m + x] } }
            s = t
        }
        func mean(_ r: CGRect) -> Double {
            let n = CoverArt.cells, m = n + 1
            func i(_ v: CGFloat) -> Int { min(max(Int(v * CGFloat(n)), 0), n - 1) }
            let x0 = i(r.minX), y0 = i(r.minY), x1 = max(i(r.maxX - 0.001), x0) + 1, y1 = max(i(r.maxY - 0.001), y0) + 1
            return (s[y1 * m + x1] - s[y0 * m + x1] - s[y1 * m + x0] + s[y0 * m + x0]) / Double((x1 - x0) * (y1 - y0))
        }
    }

    static func brightness(_ i: CGImage) -> [Double] { measure(i).0 }

    /// The cells under `r` (the picture's unit square, y up).
    func over(_ r: CGRect, _ v: [Double]) -> [Double] {
        let n = Self.cells
        func i(_ x: CGFloat) -> Int { min(max(Int(x * CGFloat(n)), 0), n - 1) }
        var out: [Double] = []
        for y in i(r.minY)...max(i(r.maxY - 0.001), i(r.minY)) { for x in i(r.minX)...max(i(r.maxX - 0.001), i(r.minX)) { out.append(v[y * n + x]) } }
        return out
    }

    /// Nearly the brightest and nearly the darkest of it (or of another picture's grid, `brightness`).
    func range(_ r: CGRect, _ grid: [Double]? = nil) -> (lo: Double, hi: Double) {
        let s = over(r, grid ?? luma).sorted()
        return (s[Int(Double(s.count - 1) * 0.03)], s[Int((Double(s.count - 1) * 0.97).rounded(.up))])
    }

    // MARK: Bitmaps

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let ci = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false, .memoryTarget: 64, .name: "lyrics-cover"])

    static func canvas(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: max(w, 1), height: max(h, 1), bitsPerComponent: 8, bytesPerRow: max(w, 1) * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    }

    private static func bake(_ i: CIImage, _ w: Int, _ h: Int) -> CGImage {
        let g = canvas(w, h)
        ci.render(i, toBitmap: g.data!, rowBytes: g.bytesPerRow, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .BGRA8, colorSpace: nil)
        return g.makeImage()!
    }

    private func once(_ key: String, _ make: () -> CGImage) -> CGImage {
        if let i = made[key] { return i }
        let i = make()
        made[key] = i
        return i
    }

    /// The picture drawn `side` wide about `center`.
    private func placed(_ side: CGFloat, _ center: CGPoint) -> CIImage {
        let k = side / CGFloat(px)
        return source.clampedToExtent().transformed(by: CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: center.x - side / 2, ty: center.y - side / 2))
    }

    private static func masked(_ i: CIImage, _ mask: CIImage, over back: CIImage = .empty()) -> CIImage {
        let f = CIFilter.blendWithMask()
        f.inputImage = i; f.maskImage = mask; f.backgroundImage = back
        return f.outputImage!
    }

    /// White inside `r0`, black past `r1`, eased between (`rising`: the other way round).
    private static func ring(_ c: CGPoint, _ r0: CGFloat, _ r1: CGFloat, rising: Bool = false) -> CIImage {
        let f = CIFilter.radialGradient()
        f.center = c; f.radius0 = Float(r0); f.radius1 = Float(r1)
        f.color0 = rising ? .black : .white; f.color1 = rising ? .white : .black
        return eased(f.outputImage!)
    }

    private static func ramp(_ a: CGPoint, _ b: CGPoint) -> CIImage {       // black at a, white at b
        let f = CIFilter.smoothLinearGradient()
        f.point0 = a; f.point1 = b; f.color0 = .black; f.color1 = .white
        return f.outputImage!
    }

    /// k²(3 − 2k), so no fall-off shows where it starts or ends.
    private static func eased(_ i: CIImage) -> CIImage {
        let f = CIFilter.colorPolynomial(), v = CIVector(x: 0, y: 0, z: 3, w: -2)
        f.inputImage = i; f.redCoefficients = v; f.greenCoefficients = v; f.blueCoefficients = v
        return f.outputImage!
    }

    private static func rush(_ i: CIImage, _ c: CGPoint, _ amount: CGFloat) -> CIImage {
        let f = CIFilter.zoomBlur()
        f.inputImage = i; f.center = c; f.amount = Float(amount)
        return f.outputImage!
    }

    private static func vivid(_ i: CIImage, _ saturation: Float, _ contrast: Float = 1) -> CIImage {
        let f = CIFilter.colorControls()
        f.inputImage = i; f.saturation = saturation; f.contrast = contrast; f.brightness = 0
        return f.outputImage!
    }

    /// The picture resampled and sharpened for a layer `pixels` wide — up to 2048; itself when it's big enough.
    func crisp(for pixels: CGFloat) -> CGImage {
        guard pixels > CGFloat(px) * 1.25 else { return image }
        return once("crisp") {
            let n: CGFloat = 2048
            let up = CIFilter.lanczosScaleTransform()
            up.inputImage = source.clampedToExtent(); up.scale = Float(n / CGFloat(px)); up.aspectRatio = 1
            let s = CIFilter.unsharpMask()
            s.inputImage = up.outputImage!; s.radius = Float(1.6 * n / CGFloat(px)); s.intensity = 0.55
            return Self.bake(s.outputImage!, Int(n), Int(n))
        }
    }

    /// The whole picture, softly blurred: patches under the words are cut from it.
    var soft: CGImage { once("soft") { Self.bake(placed(384, CGPoint(x: 192, y: 192)).applyingGaussianBlur(sigma: 11), 384, 384) } }

    /// The picture filling a screen of this shape as soft colour only.
    func ground(_ size: CGSize) -> CGImage {
        let (w, h, _) = Self.small(size, 320)
        return once("ground \(w)x\(h)") {
            let i = placed(max(w, h) * 1.15, CGPoint(x: w / 2, y: h / 2)).applyingGaussianBlur(sigma: Double(min(w, h)) * 0.14)
            return Self.bake(Self.vivid(i, 1.25), Int(w), Int(h))
        }
    }

    private static func small(_ s: CGSize, _ most: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let k = min(1, most / max(s.width, s.height))
        return (max((s.width * k).rounded(), 2), max((s.height * k).rounded(), 2), k)
    }

    /// Zoom Blur's bitmaps for a stage of `size` whose focal point is at `at` (its unit square): the picture `side` wide
    /// about it, rushing outward; the light that flies out of it; and the whole scene hushed, for under the words.
    func rushing(_ size: CGSize, side: CGFloat, at: CGPoint) -> (base: CGImage, streaks: CGImage, hush: CGImage) {
        let (w, h, k) = Self.small(size, 1024)
        let c = CGPoint(x: w * at.x, y: h * at.y), s = side * k, name = "\(Int(w))x\(Int(h)) \(Int(s))"
        lazy var scene: CIImage = {
            let far = placed(max(w, h) * 1.25, c).applyingGaussianBlur(sigma: Double(s) * 0.02)
            return Self.vivid(Self.masked(placed(s, c), Self.ring(c, s * 0.34, s * 0.50), over: far), 1.28, 1.10)
        }()
        // An edge that points at the focal point isn't smeared by a radial blur: soften it across first.
        lazy var fast = Self.rush(Self.rush(scene.applyingGaussianBlur(sigma: Double(s) * 0.0035), c, 50), c, 34)
        lazy var still = Self.masked(Self.rush(scene.applyingGaussianBlur(sigma: Double(s) * 0.0025), c, 20), Self.ring(c, s * 0.14, s * 0.46), over: fast)
        let base = once("rush \(name)") { Self.bake(still, Int(w), Int(h)) }
        let streaks = once("streaks \(name)") {
            let lit = Self.masked(Self.vivid(fast, 1.20, 1.28), Self.ring(c, s * 0.24, s * 0.74, rising: true))
            let rays = Self.masked(Self.rush(CIImage(cgImage: rays(Int(w), Int(h), c, s)), c, 7), Self.ring(c, s * 0.20, s * 0.40, rising: true))
            return Self.bake(rays.composited(over: lit), Int(w), Int(h))
        }
        let hush = once("hush \(name)") {
            let q = 384 / max(w, h), i = Self.masked(placed(s, c), Self.ring(c, s * 0.22, s * 0.39), over: still)
            return Self.bake(i.clampedToExtent().applyingGaussianBlur(sigma: Double(s) * 0.022).transformed(by: CGAffineTransform(scaleX: q, y: q)), Int((w * q).rounded()), Int((h * q).rounded()))
        }
        return (base, streaks, hush)
    }

    /// Slivers of light on their way out from `c`, each in the colour the picture has in that direction. A radial smear
    /// looks the same however it's scaled; these have ends, so the rush shows.
    private func rays(_ w: Int, _ h: Int, _ c: CGPoint, _ s: CGFloat) -> CGImage {
        let n = 32, map = Self.canvas(n, n)
        map.interpolationQuality = .medium
        map.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = map.data!.assumingMemoryBound(to: UInt8.self), row = map.bytesPerRow
        let g = Self.canvas(w, h), far = hypot(max(c.x, CGFloat(w) - c.x), max(c.y, CGFloat(h) - c.y))
        var r = LyricsSeed(LyricsSeed.of("rays"))
        for _ in 0..<300 {
            let a = r.next() * 2 * .pi, dir = CGPoint(x: cos(a), y: sin(a)), from = 0.22 * s * CGFloat(pow(Double(far / (0.22 * s)), r.next()))
            let to = from * CGFloat(r.range(1.18, 1.85)), wide = from * CGFloat(0.003 + 0.017 * pow(r.next(), 2.2)), d = r.range(0.22, 0.48)
            let x = min(max(Int((0.5 + Double(dir.x) * d) * Double(n)), 0), n - 1), y = min(max(Int((0.5 + Double(dir.y) * d) * Double(n)), 0), n - 1)
            let q = p + (n - 1 - y) * row + x * 4, color = RGBA(Double(q[2]) / 255, Double(q[1]) / 255, Double(q[0]) / 255)
            let top = max(color.r, color.g, color.b, 0.12)
            // (light can't show on white: there they're darker than what they cross)
            let white = r.range(0.10, 0.45), pale = LyricsEase.smooth((min(color.r, color.g, color.b) - 0.70) / 0.2)
            let lit = RGBA(color.r / top, color.g / top, color.b / top).mixed(.white, white).mixed(RGBA(color.r * 0.60, color.g * 0.60, color.b * 0.62), pale)
            let sliver = CGMutablePath()
            func at(_ d: CGFloat, _ off: CGFloat) -> CGPoint { CGPoint(x: c.x + dir.x * d - dir.y * off, y: c.y + dir.y * d + dir.x * off) }
            sliver.addLines(between: [at(from, 0), at(from + (to - from) * 0.72, wide), at(to, 0), at(from + (to - from) * 0.72, -wide)])
            sliver.closeSubpath()
            g.setFillColor(lit.withAlpha(r.range(0.30, 0.95) * min(1, top * 1.6)).cg)
            g.addPath(sliver); g.fillPath()
        }
        return g.makeImage()!
    }

    /// The middle of the picture, sharp, fading into what's behind it (the whole square; clear past its inscribed circle).
    func focus(pixels: CGFloat) -> CGImage {
        let n = min(max(pixels.rounded(.up), 64), 1400)
        return once("focus \(Int(n))") {
            let c = CGPoint(x: n / 2, y: n / 2)
            let s = CIFilter.unsharpMask()
            s.inputImage = placed(n, c); s.radius = Float(1.4 * max(n / CGFloat(px), 1)); s.intensity = 0.4
            return Self.bake(Self.masked(s.outputImage!, Self.ring(c, n * 0.22, n * 0.39)), Int(n), Int(n))
        }
    }

    /// Expand's melt, laid over the whole picture (`side` wide, in the middle of `size`): nothing at the top, a blur that
    /// deepens from `from` down to `to` (heights), and, where the screen is wider than the picture, its edges
    /// dissolving into the same blur.
    func melt(_ size: CGSize, side: CGFloat, from: CGFloat, to: CGFloat) -> CGImage {
        let (w, h, k) = Self.small(size, 1024)
        let s = side * k, c = CGPoint(x: w / 2, y: h / 2)
        return once("melt \(Int(w))x\(Int(h)) \(Int(s)) \(Int(from * k)) \(Int(to * k))") {
            let unit = s * 0.62
            let down = Self.ramp(CGPoint(x: 0, y: from * k), CGPoint(x: 0, y: to * k))
            let start = Self.ramp(CGPoint(x: 0, y: from * k), CGPoint(x: 0, y: from * k - (from - to) * k * 0.42))
            var alpha = start, deep = Self.eased(down), scene = placed(s, c)
            if s < w - 1 {
                let l = c.x - s / 2, r = c.x + s / 2, f = s * 0.20
                let wide = placed(w * 1.05, c).applyingGaussianBlur(sigma: Double(unit) * 0.07)
                let sides = CIFilter.maximumCompositing()
                sides.inputImage = Self.ramp(CGPoint(x: l + f, y: 0), CGPoint(x: l, y: 0))
                sides.backgroundImage = Self.ramp(CGPoint(x: r - f, y: 0), CGPoint(x: r, y: 0))
                func both(_ a: CIImage) -> CIImage {
                    let m = CIFilter.maximumCompositing(); m.inputImage = a; m.backgroundImage = sides.outputImage!
                    return m.outputImage!
                }
                alpha = both(alpha); deep = both(deep)
                scene = Self.masked(wide, sides.outputImage!, over: scene)
            }
            let b = CIFilter.maskedVariableBlur()
            b.inputImage = scene.cropped(to: CGRect(x: -unit, y: -unit, width: w + 2 * unit, height: h + 2 * unit)).clampedToExtent()
            b.mask = deep; b.radius = Float(unit * 0.075)
            return Self.bake(Self.masked(Self.vivid(b.outputImage!, 1.12), alpha), Int(w), Int(h))
        }
    }

    // MARK: Stock

    /// A box with soft edges, black: shadows.
    static let box: CGImage = {
        let n = 96, g = canvas(n, n), p = g.data!.assumingMemoryBound(to: UInt8.self)
        let e = (0..<n).map { i -> Double in let x = (Double(i) + 0.5) / Double(n); return LyricsEase.smooth(min(x, 1 - x) / 0.26) }
        for y in 0..<n { for x in 0..<n { p[(y * n + x) * 4 + 3] = UInt8(e[x] * e[y] * 255) } }
        return g.makeImage()!
    }()

    /// A soft pool, black with the fall-off in its alpha — full over the middle third, rounding off to nothing
    /// at the edges: shades and (as a mask) patches.
    static let pool: CGImage = {
        let n = 128, g = canvas(n, n), p = g.data!.assumingMemoryBound(to: UInt8.self)
        let e = (0..<n).map { pow(abs((Double($0) + 0.5) / Double(n) * 2 - 1), 2.5) }
        for y in 0..<n { for x in 0..<n { p[(y * n + x) * 4 + 3] = UInt8(LyricsEase.smooth((1 - pow(e[x] + e[y], 0.4)) / 0.62) * 255) } }
        return g.makeImage()!
    }()

    /// Deepening from clear at the top, nearly all of it by half-way down, and a little more to the bottom.
    static func fall(_ c: RGBA) -> CGImage { inked(fallMask, c) }
    private static let fallMask: CGImage = {
        let n = 256, g = canvas(1, n), p = g.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<n { let d = (Double(y) + 0.5) / Double(n); p[y * 4 + 3] = UInt8(LyricsEase.smooth(d / 0.52) * (0.86 + 0.14 * d) * 255) }
        return g.makeImage()!
    }()

    /// A black one of these in another colour.
    static func inked(_ i: CGImage, _ c: RGBA) -> CGImage {
        let g = canvas(i.width, i.height), r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        g.draw(i, in: r)
        g.setBlendMode(.sourceIn)
        g.setFillColor(c.cg)
        g.fill(r)
        return g.makeImage()!
    }

    /// Black, clear in the middle, deepening to the corners.
    static let vignette: CGImage = {
        let n = 128, g = canvas(n, n), p = g.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<n { for x in 0..<n {
            let u = (Double(x) + 0.5) / Double(n) * 2 - 1, v = (Double(y) + 0.5) / Double(n) * 2 - 1
            p[(y * n + x) * 4 + 3] = UInt8(LyricsEase.smooth(((u * u + v * v).squareRoot() - 0.45) / 0.95) * 255)
        } }
        return g.makeImage()!
    }()

    /// Film grain: specks of white and black, clear between.
    static let grain: CGImage = {
        let n = 1024
        let noise = CIFilter.randomGenerator().outputImage!.settingAlphaOne(in: CGRect(x: 0, y: 0, width: n, height: n))
        func specks(_ channel: CIVector, _ white: CGFloat) -> CIImage {
            let f = CIFilter.colorMatrix()                                  // alpha = 0.6 × (channel − 0.62); colour after it
            f.inputImage = noise
            f.rVector = CIVector(x: 0, y: 0, z: 0, w: white); f.gVector = f.rVector; f.bVector = f.rVector
            f.aVector = channel; f.biasVector = CIVector(x: 0, y: 0, z: 0, w: -0.62 * 0.6)
            let clamp = CIFilter.colorClamp()
            clamp.inputImage = f.outputImage!
            return clamp.outputImage!.clampedToExtent().applyingGaussianBlur(sigma: 0.6)
        }
        return bake(specks(CIVector(x: 0.6, y: 0, z: 0, w: 0), 1).composited(over: specks(CIVector(x: 0, y: 0.6, z: 0, w: 0), 0)), n, n)
    }()

    /// A cover of our own from the song's colours, until its own is known: a low sun over folded hills.
    private static func standIn(_ palette: [RGBA], accent: RGBA, seed: UInt64, px: Int) -> CGImage {
        func luma(_ c: RGBA) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        let p = (palette.isEmpty ? [accent, accent.mixed(RGBA(0.16, 0.14, 0.30), 0.62), RGBA(0.09, 0.08, 0.18)] : palette).sorted { luma($0) > luma($1) }
        let hi = p[0], lo = p[p.count - 1].mixed(.black, 0.35), mid = p.count > 2 ? p[1] : hi.mixed(lo, 0.5)
        let g = canvas(px, px), s = CGFloat(px)
        var r = LyricsSeed(seed, 41)
        func sweep(_ a: RGBA, _ b: RGBA, _ from: CGPoint, _ to: CGPoint) {
            g.drawLinearGradient(CGGradient(colorsSpace: space, colors: [a.cg, b.cg] as CFArray, locations: nil)!, start: from, end: to,
                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        sweep(mid.mixed(lo, 0.45), hi.mixed(mid, 0.35), CGPoint(x: 0.3 * s, y: s), CGPoint(x: 0.5 * s, y: 0.25 * s))
        let sun = CGPoint(x: CGFloat(r.range(0.40, 0.60)) * s, y: 0.58 * s)
        for k in stride(from: 5, through: 0, by: -1) {
            let d = (0.19 + 0.055 * CGFloat(k)) * s
            g.setFillColor(hi.mixed(.white, 0.45).mixed(mid, Double(k) * 0.12).withAlpha(k == 0 ? 1 : 0.16).cg)
            g.fillEllipse(in: CGRect(x: sun.x - d, y: sun.y - d, width: 2 * d, height: 2 * d))
        }
        for k in 0..<6 {
            let base = s * (0.50 - 0.085 * CGFloat(k)), f = r.range(1.1, 2.4), o = r.range(0, 6.28), a = s * CGFloat(r.range(0.035, 0.075))
            let hill = CGMutablePath()
            hill.move(to: .zero)
            for i in 0...60 {
                let x = Double(i) / 60
                hill.addLine(to: CGPoint(x: CGFloat(x) * s, y: base + a * CGFloat(sin(x * 6.28 * f + o) + 0.4 * sin(x * 6.28 * f * 2.3 + o * 2))))
            }
            hill.addLine(to: CGPoint(x: s, y: 0)); hill.closeSubpath()
            g.saveGState()
            g.addPath(hill); g.clip()
            sweep(mid.mixed(lo, 0.15 + 0.15 * Double(k)).mixed(hi, 0.22), mid.mixed(lo, 0.35 + 0.13 * Double(k)), CGPoint(x: 0, y: base + a), CGPoint(x: 0, y: base - 0.22 * s))
            g.restoreGState()
        }
        return g.makeImage()!
    }
}

private extension RGBA {
    func withAlpha(_ a: Double) -> RGBA { RGBA(r, g, b, a) }
    /// Relative luminance.
    var light: Double { 0.2126 * pow(r, 2.2) + 0.7152 * pow(g, 2.2) + 0.0722 * pow(b, 2.2) }
}

/// The colours of the words, and the shade that makes them read: dark under light type, light under dark.
private struct CoverInk {
    let sung: RGBA, now: RGBA, next: RGBA
    /// What shades are made of: the cover's own colour, all but black (or white).
    let shade: RGBA
    let dark: Bool
    /// A pool of it.
    let pool: CGImage
    /// The brightest (darkest) the picture may stay under the words.
    private static let ceiling = 0.385, floor = 0.80

    init(_ c: LyricsColors, over art: CoverArt, palette: [RGBA]) {
        let dark = c.text.light > 0.2
        func reads(_ x: RGBA, _ least: Double) -> RGBA {
            let g = pow(dark ? Self.ceiling : Self.floor, 2.2)
            var o = x.withAlpha(1)
            for _ in 0..<24 {
                let l = o.light, ratio = (max(l, g) + 0.05) / (min(l, g) + 0.05)
                if ratio >= least, (l > g) == dark { break }
                o = o.mixed(dark ? .white : .black, 0.08)
            }
            return o
        }
        self.dark = dark
        // The mean greys a hue, so it's taken out a little; a cover with none borrows its palette's.
        func chroma(_ x: RGBA) -> Double { max(x.r, x.g, x.b) - min(x.r, x.g, x.b) }
        var m = art.mean
        if chroma(m) < 0.06, let v = palette.max(by: { chroma($0) < chroma($1) }) { m = m.mixed(v, 0.4) }
        let low = min(m.r, m.g, m.b) * 0.55, top = max(max(m.r, m.g, m.b) - low, 0.02)
        let hue = RGBA((m.r - low) / top, (m.g - low) / top, (m.b - low) / top), deep = 0.17 * LyricsEase.clamp(max(m.r, m.g, m.b) * 2.5)
        shade = dark ? RGBA(hue.r * deep, hue.g * deep, hue.b * deep) : RGBA.white.mixed(hue, 0.06)
        pool = CoverArt.inked(CoverArt.pool, shade)
        sung = reads(c.text, 4.5); now = reads(c.highlight, 3.2); next = sung.withAlpha(0.42)
    }

    /// How opaque the shade has to be over a picture of this brightness.
    func cover(_ r: (lo: Double, hi: Double)) -> Double {
        let s = 0.2126 * shade.r + 0.7152 * shade.g + 0.0722 * shade.b
        return LyricsEase.clamp(dark ? (r.hi - Self.ceiling) / max(r.hi - s, 0.01) : (Self.floor - r.lo) / max(s - r.lo, 0.01))
    }
}

// MARK: - Type

/// One line of the song set in type, a layer per word.
private final class CoverLine {
    final class Word {
        let layer: CAShapeLayer
        /// Its centre in the block, and the scale that sets it.
        let at: CGPoint, k: CGFloat
        let start: Double, end: Double
        fileprivate var tint = -1
        init(layer: CAShapeLayer, at: CGPoint, k: CGFloat, start: Double, end: Double) {
            self.layer = layer; self.at = at; self.k = k; self.start = start; self.end = end
        }
        func pose(_ p: CGPoint, scale: CGFloat) {
            layer.position = p
            layer.setAffineTransform(CGAffineTransform(scaleX: k * scale, y: k * scale))
        }
    }

    enum Align { case left, center, right }

    /// Everything of the line: `under` (its shade or patch) then the block.
    let group = CALayer(), block = CALayer()
    let words: [Word]
    let size: CGSize
    /// What darkens the picture under the block, and how far.
    var shade: (layer: CALayer, opacity: Double)?

    /// Set as large as `target` allows inside `room`, in at most `rows` rows.
    init(_ line: LyricsTrack.Line, font: LyricsFont, target: CGFloat, room: CGSize, rows: Int, align: Align, color: RGBA, scale: CGFloat) {
        let em: CGFloat = 100, face = LyricsText.font(font, size: em, weight: .bold)
        // (a colour emoji has no outline: it's left out, not left as a hole)
        let drawn = Self.parts(line).map { ($0, LyricsText.outline($0.text, font: face)) }.filter { !$0.1.path.isEmpty }
        let parts = drawn.map(\.0), outlines = drawn.map(\.1)
        let space = LyricsText.outline(" ", font: face).width
        let ascent = CTFontGetAscent(face), descent = CTFontGetDescent(face), leading = em * 1.06
        func lay(_ limit: CGFloat) -> (rows: [[Int]], widths: [CGFloat]) {
            var rows: [[Int]] = [], widths: [CGFloat] = [], x: CGFloat = 0
            for i in parts.indices {
                let gap = rows.isEmpty || parts[i].glued ? 0 : space, w = outlines[i].width
                if rows.isEmpty || x + gap + w > limit { rows.append([i]); widths.append(w); x = w } else {
                    rows[rows.count - 1].append(i); x += gap + w; widths[widths.count - 1] = x
                }
            }
            return (rows, widths)
        }
        var size = target, laid = lay(room.width / (size / em))
        func fits() -> Bool {
            let k = size / em
            return laid.rows.count <= rows && (laid.widths.max() ?? 0) * k <= room.width + 0.5
                && (leading * CGFloat(laid.rows.count - 1) + ascent + descent) * k <= room.height
        }
        while !fits(), size > 1 { size *= 0.94; laid = lay(room.width / (size / em)) }
        // Even rows out: the narrowest measure that keeps their number.
        if laid.rows.count > 1 {
            var lo = outlines.map(\.width).max() ?? 0, hi = room.width / (size / em)
            for _ in 0..<12 { let m = (lo + hi) / 2; if lay(m).rows.count <= laid.rows.count { hi = m } else { lo = m } }
            laid = lay(hi)
        }
        let k = size / em, wide = (laid.widths.max() ?? 0), tall = leading * CGFloat(laid.rows.count - 1) + ascent + descent
        let backwards = Self.rightToLeft(line.text)
        self.size = CGSize(width: wide * k, height: tall * k)
        var out: [Word?] = Array(repeating: nil, count: parts.count)
        for (r, row) in laid.rows.enumerated() {
            let w = laid.widths[r], left = align == .left ? 0 : align == .right ? wide - w : (wide - w) / 2
            let base = tall - ascent - leading * CGFloat(r)
            var x: CGFloat = 0
            for (n, i) in row.enumerated() {
                if n > 0, !parts[i].glued { x += space }
                let o = outlines[i], px = left + (backwards ? w - x - o.width : x)
                x += o.width
                let l = LyricsText.layer(o, color: color, scale: scale)
                let word = Word(layer: l, at: CGPoint(x: (px + o.width / 2) * k, y: (base + (o.ascent - o.descent) / 2) * k), k: k,
                                start: parts[i].start, end: parts[i].end)
                word.pose(word.at, scale: 1)
                out[i] = word
            }
        }
        words = out.compactMap { $0 }
        block.bounds = CGRect(origin: .zero, size: self.size)
        for w in words { block.addSublayer(w.layer) }
        group.addSublayer(block)
    }

    /// The word's colour: to come (nil: unseen) · being sung · sung.
    func tint(_ w: Word, at t: Double, _ ink: CoverInk, next: RGBA?) {
        let on = LyricsEase.ramp(t, from: w.start - 0.05, 0.14), off = LyricsEase.smooth(LyricsEase.ramp(t, from: max(w.end, w.start + 0.22), 0.55))
        let key = Int(on * 24) * 100 + Int(off * 24)
        guard key != w.tint else { return }
        w.tint = key
        let a = Double(key / 100) / 24, b = Double(key % 100) / 24
        w.layer.fillColor = (next ?? ink.now).mixed(ink.now, a).mixed(ink.sung, b).cg
    }

    private struct Part { var text: String, start: Double, end: Double, glued: Bool }

    /// The line's words; scripts written without spaces arrive as one long "word", set character by character
    /// over its time.
    private static func parts(_ line: LyricsTrack.Line) -> [Part] {
        line.words.flatMap { w -> [Part] in
            var bits: [(String, Bool)] = []                               // text, no space before it
            for chunk in w.text.split(whereSeparator: \.isWhitespace) {
                var first = true
                func add(_ s: String) { bits.append((s, !first)); first = false }
                guard chunk.filter(ideographic).count > 4 else { add(String(chunk)); continue }
                var run = ""
                for c in chunk {
                    if "、。，．！？…」』）》〉・ー~～!?,.)".contains(c), !run.isEmpty { run.append(c); continue }
                    if let l = run.last, ideographic(c) || ideographic(l), !"「『（《〈(".contains(l) { add(run); run = "" }
                    run.append(c)
                }
                if !run.isEmpty { add(run) }
            }
            guard bits.count > 1 else { return [Part(text: w.text, start: w.start, end: w.end, glued: false)] }
            let total = Double(bits.reduce(0) { $0 + $1.0.count })
            var t = w.start
            return bits.map { s, glued in
                let d = (w.end - w.start) * Double(s.count) / total
                defer { t += d }
                return Part(text: s, start: t, end: t + d, glued: glued)
            }
        }
    }

    private static func ideographic(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xAC00...0xD7AF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x3FFFF).contains(v)
    }

    private static func rightToLeft(_ s: String) -> Bool {
        for u in s.unicodeScalars where u.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(u.value) || (0xFB1D...0xFDFF).contains(u.value) || (0xFE70...0xFEFF).contains(u.value)
        }
        return false
    }
}

// MARK: - What the three share

/// The picture's stage, the lines' comings and goings, the title card, the grain.
class CoverLyricScene: LyricScene {
    fileprivate let art: CoverArt
    fileprivate let ink: CoverInk
    /// How far a bright cover is brought down everywhere: these play in dark rooms.
    fileprivate let dim: Double
    /// Where the scene plays: the screen, or a card over the desktop. Its own coordinates from here on.
    fileprivate let view = CALayer()
    fileprivate let size: CGSize
    fileprivate let safe: CGRect
    /// The design unit there.
    fileprivate let u: CGFloat
    fileprivate let still: Bool
    /// Lines' groups go here, in order.
    fileprivate let type = CALayer()

    /// When each line comes and goes, its first word's and its last word's times.
    fileprivate struct Span { var start: Double, last: Double, end: Double, enter: Double, leave: Double }
    fileprivate let spans: [Span]
    private var set: [Int: CoverLine] = [:]
    private var shown: [Int] = []

    private var grains: [CALayer] = []
    private var grainTile: CGFloat = 1
    private var cardShadow: CALayer?

    /// How long before its first word a line may appear, and how long it stays after its last.
    fileprivate class var lead: Double { 0.45 }
    fileprivate class var hold: Double { 1.8 }
    fileprivate static let leaveSeconds = 0.42

    /// `clipped`: the stage is one picture with corners of its own when it's a card.
    fileprivate init(track: LyricsTrack, context c: LyricSceneContext, clipped: Bool) {
        art = CoverArt.of(c)
        ink = CoverInk(c.colors, over: art, palette: c.palette)
        dim = max(art.luma.reduce(0, +) / Double(art.luma.count) - 0.42, 0) * 0.62
        still = c.reduceMotion
        let frame = Self.stage(c)
        if c.overDesktop {
            let w = frame.width, h = frame.height
            size = frame.size
            u = min(h, w / 1.6) * 1.1
            safe = CGRect(origin: .zero, size: size).insetBy(dx: 0.07 * h, dy: 0.07 * h)
        } else {
            size = c.size; safe = c.safe; u = c.unit
        }
        let lines = track.lines
        var s: [Span] = []
        for i in lines.indices {
            let w = lines[i].words, start = w.first?.start ?? lines[i].start, last = w.last?.start ?? start
            let earliest = i > 0 ? min(s[i - 1].last + 0.24, start) : -.infinity
            let enter = max(start - Self.lead, earliest)
            if i > 0 { s[i - 1].leave = min(s[i - 1].leave, enter) }
            let end = w.last?.end ?? lines[i].end
            s.append(Span(start: start, last: last, end: end, enter: enter, leave: end + Self.hold))
        }
        spans = s
        super.init(track: track, context: c)
        view.frame = frame
        type.frame = view.bounds
        if c.overDesktop, clipped {
            let shadow = shadowLayer()
            shadow.frame = Self.shadowFrame(frame)
            root.addSublayer(shadow)
            cardShadow = shadow
            view.cornerRadius = 0.05 * size.height
            view.masksToBounds = true
        }
        root.addSublayer(view)
    }

    fileprivate static func stage(_ c: LyricSceneContext) -> CGRect {
        guard c.overDesktop else { return CGRect(origin: .zero, size: c.size) }
        let w = min(0.86 * c.unit, c.safe.width * 0.94), h = min(0.46 * c.unit, c.safe.height * 0.94)
        return CGRect(x: c.safe.midX - w / 2, y: c.safe.midY - h / 2, width: w, height: h)
    }

    // MARK: Pieces

    fileprivate func picture(_ i: CGImage, _ frame: CGRect, opacity: Double = 1) -> CALayer {
        let l = CALayer()
        l.contents = i
        l.contentsGravity = .resize
        l.frame = frame
        l.opacity = Float(opacity)
        return l
    }

    fileprivate func plain(_ c: RGBA, _ frame: CGRect, opacity: Double = 1) -> CALayer {
        let l = CALayer()
        l.backgroundColor = c.cg
        l.frame = frame
        l.opacity = Float(opacity)
        return l
    }

    fileprivate func shadowLayer() -> CALayer { picture(CoverArt.box, .zero, opacity: 0.55) }
    fileprivate static func shadowFrame(_ r: CGRect) -> CGRect {
        let m = min(r.width, r.height)
        return r.insetBy(dx: -0.20 * m, dy: -0.20 * m).offsetBy(dx: 0, dy: -0.05 * m)
    }

    /// Grain over everything but the words. Call where it belongs in the stacking.
    fileprivate func addGrain(to l: CALayer, opacity: Double) {
        let tile = 1024 * max(1.25, min(size.height * context.scale / 1100, 2)) / context.scale
        grainTile = tile
        let box = CALayer()
        box.frame = CGRect(origin: .zero, size: size)
        box.opacity = Float(opacity * min(max(Double(size.height * context.scale) / 900, 0.35), 1))
        for y in 0...Int(size.height / tile) + 1 { for x in 0...Int(size.width / tile) + 1 {
            let g = picture(CoverArt.grain, CGRect(x: CGFloat(x - 1) * tile, y: CGFloat(y - 1) * tile, width: tile, height: tile))
            box.addSublayer(g)
        } }
        l.addSublayer(box)
        grains = [box]
    }

    /// The song's name under a centred cover, as the Stage layout sets it; `top` is the cover's bottom edge.
    fileprivate func titleBlock(top: CGFloat) -> CALayer {
        typealias S = MusicGeometry.Stage
        let box = CALayer()
        box.frame = CGRect(origin: .zero, size: size)
        var y = top - S.artGap * u
        func row(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ c: RGBA) {
            guard !s.isEmpty else { return }
            let o = LyricsText.outline(s, font: LyricsText.font(context.font, size: size, weight: weight))
            let l = LyricsText.layer(o, color: c, scale: context.scale), k = min(1, safe.width * 0.86 / max(o.width, 1))
            l.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            l.position = CGPoint(x: safe.midX, y: y - size * MusicGeometry.lineBox / 2)
            box.addSublayer(l)
            y -= size * MusicGeometry.lineBox + S.artistGap * u
        }
        row(context.title, S.title * u, .bold, ink.sung)
        row(context.artist, S.artist * u, .medium, ink.sung.withAlpha(0.74))
        return box
    }

    /// The centred cover `side` units wide with its title under it, as one block in the middle of `safe`.
    fileprivate func card(_ side: CGFloat) -> CGRect {
        typealias S = MusicGeometry.Stage
        let s = side * u
        let text = S.artGap * u + (S.title + S.artist) * u * MusicGeometry.lineBox + S.artistGap * u
        let top = safe.midY + (s + text) / 2
        return CGRect(x: safe.midX - s / 2, y: top - s, width: s, height: s)
    }

    /// The part `p` of a blurred picture laid out `size`, under the shade, its edges fading as a pool over `full` does.
    fileprivate func soften(_ i: CGImage, _ size: CGSize, _ p: CGRect, full: CGRect, shade: Double) -> CGImage {
        let k = 160 / max(p.width, p.height), w = max((p.width * k).rounded(), 2), h = max((p.height * k).rounded(), 2)
        let g = CoverArt.canvas(Int(w), Int(h))
        g.interpolationQuality = .low
        g.draw(i, in: CGRect(x: -p.minX * k, y: -p.minY * k, width: size.width * k, height: size.height * k))
        g.setFillColor(ink.shade.withAlpha(max(shade, 0.10)).cg)
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        g.setBlendMode(.destinationIn)
        // (a pixel over, so rounding leaves no edge unfaded)
        g.draw(CoverArt.pool, in: CGRect(x: (full.minX - p.minX) * k, y: (full.minY - p.minY) * k, width: full.width * k, height: full.height * k).insetBy(dx: -1, dy: -1))
        return g.makeImage()!
    }

    // MARK: Each frame

    fileprivate func fade(_ l: CALayer, _ o: Double) {
        let o = Float(LyricsEase.clamp(o))
        if l.opacity != o { l.opacity = o }
        if l.isHidden != (o <= 0.001) { l.isHidden = o <= 0.001 }
    }

    /// Set line `i` (its group's layers, at rest).
    fileprivate func compose(_ i: Int) -> CoverLine { fatalError() }
    /// Pose a line that's on stage.
    fileprivate func pose(_ l: CoverLine, _ i: Int, at t: Double) {}

    /// The last line that has come in by `t`.
    fileprivate func current(_ t: Double) -> Int? {
        var lo = 0, hi = spans.count
        while lo < hi { let m = (lo + hi) / 2; if spans[m].enter <= t { lo = m + 1 } else { hi = m } }
        return lo > 0 ? lo - 1 : nil
    }

    /// Line `i`, set the first time it's asked for.
    fileprivate func line(_ i: Int) -> CoverLine {
        if let l = set[i] { return l }
        let l = compose(i)
        set[i] = l
        return l
    }

    /// Bring on the lines of this moment, pose them, take off the others, and set the next one ahead of time.
    fileprivate func renderLines(at t: Double) {
        let c = current(t)
        var on: [Int] = []
        if let c { for i in max(c - 2, 0)...c where t < spans[i].leave + Self.leaveSeconds { on.append(i) } }
        if on != shown {
            for i in shown where !on.contains(i) { set[i]?.group.removeFromSuperlayer() }
            for i in on where !shown.contains(i) {
                let g = line(i).group
                if let above = on.first(where: { $0 > i && set[$0]?.group.superlayer != nil }) { type.insertSublayer(g, below: set[above]!.group) } else { type.addSublayer(g) }
            }
            shown = on
            let near = (c ?? -1) - 3 ... (c ?? -1) + 3
            set = set.filter { near.contains($0.key) || on.contains($0.key) }
        } else if let n = ((c ?? -1) + 1 ... (c ?? -1) + 2).first(where: { $0 < spans.count && set[$0] == nil }) {
            _ = line(n)
        }
        for i in on { pose(line(i), i, at: t) }
    }

    /// How present the words are (0…1).
    fileprivate func presence(_ i: Int, at t: Double, over seconds: Double = 0.35) -> Double {
        LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].enter, seconds)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].leave, Self.leaveSeconds)))
    }

    fileprivate func renderFrame(at t: Double) {
        if let g = grains.first, !still {
            // A new sheet of grain twelve times a second, like film.
            var r = LyricsSeed(context.seed, 7919 &* Int((max(min(t, 1e6), -1e6) * 12).rounded(.down)))
            g.position = CGPoint(x: size.width / 2 + CGFloat(r.next()) * grainTile * 0.98, y: size.height / 2 + CGFloat(r.next()) * grainTile * 0.98)
        }
        if context.overDesktop {
            // The host's title leaves the middle first.
            let first = spans.first?.start ?? 0
            let o = first < 2 ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: first - 0.75, 0.5))
            fade(view, o)
            if let cardShadow { fade(cardShadow, o * 0.55) }
        }
    }
}

// MARK: - Zoom Blur

/// The cover's middle in focus and everything past it rushing outward, for ever; each word lands out of
/// the depth and nudges the picture forward, and a finished line flies past.
final class ZoomLyricScene: CoverLyricScene {
    private let base = CALayer(), focus = CALayer()
    private var streaks: [CALayer] = []
    private var title: CALayer?
    /// Words' times, how hard each pushes (less when they tumble over each other), and the pushes before it.
    private let beats: [Double], push: [Double], before: [Double]
    private let side: CGFloat
    /// The point everything rushes out of: a little above the middle, the words under it.
    private static let eye = CGPoint(x: 0.5, y: 0.575)
    private let focal: CGPoint
    private var hush: CGImage!, light: [Double] = []

    init(track: LyricsTrack, context: LyricSceneContext) {
        beats = track.lines.flatMap { $0.words.map(\.start) }.sorted()
        var p: [Double] = [], sum: [Double] = [0]
        for i in beats.indices {
            p.append(i == 0 ? 1 : 0.15 + 0.85 * LyricsEase.clamp((beats[i] - beats[i - 1]) / 0.3))
            sum.append(sum[i] + p[i])
        }
        push = p; before = sum
        let stage = Self.stage(context).size
        side = 1.22 * min(stage.width, stage.height)
        focal = CGPoint(x: stage.width * Self.eye.x, y: stage.height * Self.eye.y)
        super.init(track: track, context: context, clipped: true)
        let all = CGRect(origin: .zero, size: size)
        let rush = art.rushing(size, side: side, at: Self.eye)
        hush = rush.hush
        light = CoverArt.brightness(hush)
        view.backgroundColor = RGBA.black.cg
        func add(_ l: CALayer, _ i: CGImage) {
            l.contents = i
            l.bounds = all; l.anchorPoint = Self.eye; l.position = focal                // grows out of the focal point
            view.addSublayer(l)
        }
        add(base, rush.base)
        streaks = still ? [] : [CALayer(), CALayer()]
        for s in streaks { add(s, rush.streaks) }
        focus.contents = art.focus(pixels: side * context.scale)
        focus.frame = CGRect(x: focal.x - side / 2, y: focal.y - side / 2, width: side, height: side)
        view.addSublayer(focus)
        view.addSublayer(plain(ink.shade, all, opacity: min(dim * 0.6, 0.12)))
        view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.26))
        addGrain(to: view, opacity: 0.45)
        if !context.overDesktop, (spans.first?.start ?? 0) >= 2 {
            let box = CALayer()
            box.frame = all
            let top = 0.34 * size.height
            box.addSublayer(bed(CGRect(x: size.width / 2 - 0.22 * u, y: top - 0.155 * u, width: 0.44 * u, height: 0.11 * u)))
            box.addSublayer(titleBlock(top: top))
            view.addSublayer(box)
            title = box
        }
        view.addSublayer(type)
    }

    /// The scene hushed and shaded just around `r`, no further than it must to read.
    private func bed(_ r: CGRect) -> CALayer {
        let full = r.insetBy(dx: -0.22 * r.width - 0.13 * u, dy: -0.34 * r.height - 0.10 * u), p = full.intersection(CGRect(origin: .zero, size: size))
        let lit = art.range(CGRect(x: r.minX / size.width, y: r.minY / size.height, width: r.width / size.width, height: r.height / size.height), light)
        return picture(soften(hush, size, p, full: full, shade: ink.cover(lit)), p)
    }

    fileprivate override func compose(_ i: Int) -> CoverLine {
        let n = track.lines[i].words.count, big = max(context.typeScale, 1)
        let target = (n <= 2 ? 0.185 : n <= 4 ? 0.150 : n <= 8 ? 0.122 : 0.102) * u * context.typeScale
        let l = CoverLine(track.lines[i], font: context.font, target: target,
                          room: CGSize(width: min(safe.width * 0.92, 1.7 * u), height: size.height * min(0.34 * big, 0.5)),
                          rows: 3, align: .center, color: ink.now, scale: context.scale)
        let y = max(0.225 * size.height, safe.minY + 0.035 * u + l.size.height / 2)
        l.block.position = CGPoint(x: safe.midX, y: y)
        l.shade = (bed(CGRect(x: safe.midX - l.size.width / 2, y: y - l.size.height / 2, width: l.size.width, height: l.size.height)), l.words.isEmpty ? 0 : 1)
        l.group.insertSublayer(l.shade!.layer, at: 0)
        return l
    }

    fileprivate override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        let s = spans[i], out = LyricsEase.ramp(t, from: s.leave, Self.leaveSeconds)
        fade(l.shade!.layer, presence(i, at: t) * l.shade!.opacity)
        fade(l.block, 1 - LyricsEase.smooth(out * 1.7))
        let creep = still ? 0 : 0.030 * LyricsEase.ramp(t, from: s.start, max(s.leave - s.start, 1.5))
        // (no further towards us than the safe area has room for)
        let c = l.block.position, half = CGSize(width: max(l.size.width / 2, 1), height: max(l.size.height / 2, 1))
        let fit = min(min(c.x - safe.minX, safe.maxX - c.x) / half.width, min(c.y - safe.minY, safe.maxY - c.y) / half.height) - 1.02
        let k = still ? 1 : 1 + (creep + 0.5 * pow(out, 1.5)) * min(max(Double(fit) / 0.53, 0), 1)
        l.block.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        // Out of the focal point, towards the viewer.
        let from = CGPoint(x: l.size.width / 2, y: l.size.height / 2 + focal.y - l.block.position.y)
        for w in l.words {
            let x = t - w.start + 0.06
            fade(w.layer, LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.15))
            guard x > 0 else { continue }
            l.tint(w, at: t, ink, next: nil)
            guard !still else { continue }
            let k = CGFloat(LyricsEase.spring(x, response: 0.52, damping: 0.78)), near = 0.84 + 0.16 * k
            w.pose(CGPoint(x: from.x + (w.at.x - from.x) * near, y: from.y + (w.at.y - from.y) * near), scale: 0.36 + 0.64 * k)
        }
    }

    override func render(at t: Double) {
        renderFrame(at: t)
        if let title { fade(title, 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: (spans.first?.start ?? 0) - 1.0, 0.6))) }
        if !still {
            // How far in we've come, in laps of the streaks, and the jolt of the last few words.
            var lo = 0, hi = beats.count
            while lo < hi { let m = (lo + hi) / 2; if beats[m] <= t { lo = m + 1 } else { hi = m } }
            var jolt = 0.0, laps = before[lo], j = lo - 1
            while j >= 0, t - beats[j] < 1.2 {
                let x = (t - beats[j])
                laps -= push[j] * (1 - LyricsEase.outCubic(x / 1.2))
                jolt += push[j] * x / 0.12 * exp(1 - x / 0.12)
                j -= 1
            }
            jolt = tanh(jolt * 0.9)
            let phase = 0.085 * t + 0.17 * laps, breath = 0.5 - 0.5 * cos(t * 2 * .pi / 17)
            let turn = CGFloat(0.016 * sin(t * 2 * .pi / 29)) * min(1, 1.2 * size.height / size.width)
            func grow(_ l: CALayer, _ k: Double) { l.setAffineTransform(CGAffineTransform(rotationAngle: turn).scaledBy(x: CGFloat(k), y: CGFloat(k))) }
            grow(base, 1.05 + 0.05 * breath + 0.11 * jolt)
            for (n, s) in streaks.enumerated() {
                let lap = phase + Double(n) * 0.5, f = lap - lap.rounded(.down), w = sin(f * .pi)
                grow(s, 1.04 * exp(f * 0.80))
                fade(s, w * w * (0.74 + 0.26 * jolt))
            }
            grow(focus, 1 + 0.045 * breath + 0.050 * jolt)
        }
        renderLines(at: t)
    }
}

// MARK: - Expand

/// The Stage layout's centred cover, growing until it is the screen, its lower part melting into a blur
/// that holds the line; a long gap folds it back into the card.
final class ExpandLyricScene: CoverLyricScene {
    private let cover = CALayer(), face = CALayer(), melt = CALayer(), fall = CALayer()
    private var shadow: CALayer!, title: CALayer?
    private var closed = CGRect.zero
    /// The open picture's side and centre.
    private let side: CGFloat, center: CGPoint
    /// (starts, seconds) of each opening, and of the closing after it.
    private var moves: [(open: Double, openFor: Double, close: Double)] = []
    private static let closeSeconds = 2.4, opens = 2.6

    fileprivate override class var lead: Double { 0.5 }

    init(track: LyricsTrack, context: LyricSceneContext) {
        let s = Self.stage(context).size
        side = min(max(s.width, s.height), 1.9 * min(s.width, s.height))
        // A little more of the picture's top than of its bottom, which the words take.
        center = CGPoint(x: s.width / 2, y: s.height / 2 - min(0.035 * side, max(side - s.height, 0) / 2))
        super.init(track: track, context: context, clipped: false)
        let all = CGRect(origin: .zero, size: size)
        if context.overDesktop {
            let c = size.height * 0.86
            closed = CGRect(x: size.width / 2 - c / 2, y: size.height / 2 - c / 2, width: c, height: c)
        } else {
            closed = card(MusicGeometry.Stage.art)
            view.addSublayer(picture(art.ground(size), all.insetBy(dx: -2, dy: -2)))
            let r = art.range(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.5))
            view.addSublayer(plain(ink.shade, all, opacity: max(ink.cover((r.lo, r.hi * 0.94)), 0.34)))
            view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.5))
        }
        shadow = shadowLayer()
        view.addSublayer(shadow)
        cover.masksToBounds = true
        face.contents = art.crisp(for: side * context.scale)
        canvas = CGSize(width: max(size.width, side), height: max(size.height, side))
        let floor = canvas.height / 2 - center.y                         // the screen's bottom edge, on the melt
        melt.contents = art.melt(canvas, side: side, from: floor + (0.28 + Self.zone(context)) * size.height, to: floor + 0.14 * size.height)
        fall.contents = CoverArt.fall(ink.shade)
        let band = art.range(CGRect(x: 0.5 - size.width / side / 2, y: 0.5 - center.y / side, width: size.width / side, height: (0.06 + Self.zone(context)) * size.height / side))
        depth = min(max(ink.cover((band.lo, band.hi * 0.96)), 0.22) * 1.10, 0.95)
        cover.addSublayer(face); cover.addSublayer(melt); cover.addSublayer(fall)
        addGrain(to: cover, opacity: 0.5)
        view.addSublayer(cover)
        if !context.overDesktop { let b = titleBlock(top: closed.minY); view.addSublayer(b); title = b }
        view.addSublayer(type)

        for i in spans.indices {
            let before = i > 0 ? spans[i - 1].end : -.infinity
            if i > 0, spans[i].start - before < Self.closeSeconds + Self.opens + 2.4 { moves[moves.count - 1].close = spans[i].end + 1.4; continue }
            // Words at once: it still opens from the card, quicker, the first of them over it as it grows.
            let start = spans[i].start, early = i == 0 && start < Self.opens
            moves.append((early ? 0.1 : start - Self.opens + 0.1, early ? max(start + 0.15, 1.0) : Self.opens, spans[i].end + 1.4))
        }
    }
    /// The height of the top of the line on stage, eased from one line to the next.
    private func level(_ t: Double) -> CGFloat {
        // (a line of nothing but emoji has no words to shade: it stays where it was)
        func top(_ i: Int) -> CGFloat { i > 0 && line(i).words.isEmpty ? top(i - 1) : safe.minY + 0.05 * u + line(i).size.height }
        guard let c = current(t) else { return spans.isEmpty ? 0.3 * size.height : top(0) }
        func at(_ i: Int) -> CGFloat {
            let k = i > max(c - 3, 0) ? LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].enter, 0.5)) : 1
            return k >= 1 ? top(i) : at(i - 1) * CGFloat(1 - k) + top(i) * CGFloat(k)
        }
        return at(c)
    }
    private var depth = 0.0, canvas = CGSize.zero
    /// How much of the stage's height the words may take.
    private static func zone(_ c: LyricSceneContext) -> CGFloat { min(0.31 * max(c.typeScale, 1), 0.46) }

    /// 0 the card, 1 the whole screen.
    private func open(_ t: Double) -> Double {
        var e = 0.0
        for m in moves where t > m.open && t < m.close + Self.closeSeconds {
            func ease(_ x: Double) -> Double { let k = LyricsEase.clamp(x); return k * k * k * (k * (6 * k - 15) + 10) }
            e = max(e, ease((t - m.open) / m.openFor) * (1 - ease((t - m.close) / Self.closeSeconds)))
        }
        return e
    }

    fileprivate override func compose(_ i: Int) -> CoverLine {
        let n = track.lines[i].words.count
        let target = (n <= 2 ? 0.17 : n <= 5 ? 0.135 : n <= 9 ? 0.112 : 0.094) * u * context.typeScale
        let l = CoverLine(track.lines[i], font: context.font, target: target,
                          room: CGSize(width: min(safe.width * 0.94, 1.7 * u), height: Self.zone(context) * size.height),
                          rows: 3, align: .center, color: ink.next, scale: context.scale)
        return l
    }

    fileprivate override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        let s = spans[i]
        let come = LyricsEase.ramp(t, from: s.enter + (i > 0 ? 0.10 : 0), 0.34), go = LyricsEase.ramp(t, from: s.leave, 0.26)
        fade(l.block, LyricsEase.smooth(come) * (1 - LyricsEase.smooth(go)) * LyricsEase.smooth((open(t) - 0.20) / 0.35))
        let rise = still ? 0 : CGFloat((LyricsEase.outCubic(come) - 1) + go * go) * 0.06 * u
        l.block.position = CGPoint(x: safe.midX, y: safe.minY + 0.05 * u + l.size.height / 2 + rise)
        for w in l.words {
            l.tint(w, at: t, ink, next: ink.next)
            guard !still else { continue }
            let x = max(t - w.start + 0.05, 0), k = x < 2 ? x / 0.16 * exp(1 - x / 0.16) : 0
            w.pose(CGPoint(x: w.at.x, y: w.at.y + CGFloat(k) * 0.05 * l.size.height / CGFloat(max(1, Int(l.size.height / (0.1 * u))))), scale: 1 + 0.035 * CGFloat(k))
        }
    }

    override func render(at t: Double) {
        renderFrame(at: t)
        let o = open(t)
        var e = o
        if still { e = o > 0.5 ? 1 : 0; fade(cover, LyricsEase.smooth(abs(2 * o - 1))) }
        func grow(_ a: CGFloat, _ b: CGFloat) -> CGFloat { e <= 0 ? a : e >= 1 ? b : a * pow(b / a, CGFloat(e)) }
        let w = grow(closed.width, size.width), h = grow(closed.height, size.height)
        let across = size.width > closed.width ? (w - closed.width) / (size.width - closed.width) : CGFloat(e)
        let mid = CGPoint(x: closed.midX + (size.width / 2 - closed.midX) * across, y: closed.midY + (size.height / 2 - closed.midY) * across)
        let box = CGRect(x: mid.x - w / 2, y: mid.y - h / 2, width: w, height: h)
        // Its own coordinates are the stage's.
        cover.bounds = box; cover.position = mid
        let rounded = context.overDesktop ? 0.05 * size.height : MusicGeometry.Stage.art * 0.057 * u * CGFloat(1 - e)
        if cover.cornerRadius != rounded { cover.cornerRadius = rounded }
        // Open, it never rests: a long push in and out, a wander, and each line's arrival nudging it forward.
        var push = 0.0, wander = CGPoint.zero
        if !still {
            push = 0.045 + 0.055 * (0.5 - 0.5 * cos(t * 2 * .pi / 22))
            if let i = current(t) { for j in max(i - 2, 0)...i { let x = max(t - spans[j].enter, 0) / 0.32; push += 0.022 * x * exp(1 - x) } }
            let room = CGFloat(0.020 * e) * side
            wander = CGPoint(x: room * CGFloat(sin(t * 2 * .pi / 19)), y: 0.7 * room * CGFloat(sin(t * 2 * .pi / 14 + 1)))
        }
        let s = grow(closed.width, side) * CGFloat(1 + push * e)
        let c = CGPoint(x: mid.x + (center.x - size.width / 2) * CGFloat(e) + wander.x, y: mid.y + (center.y - size.height / 2) * CGFloat(e) + wander.y)
        face.frame = CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
        let q = s / side
        melt.frame = CGRect(x: c.x - canvas.width * q / 2, y: c.y - canvas.height * q / 2, width: canvas.width * q, height: canvas.height * q)
        fade(melt, LyricsEase.smooth(side < size.width - 1 ? e / 0.3 : (e - 0.25) / 0.6))
        // The shade is deep enough at the top of the line, and gone not far above it.
        let top = level(t) / size.height + 0.015
        fall.frame = CGRect(x: box.minX, y: box.minY, width: w, height: top * 1.68 * h)
        fade(fall, depth * LyricsEase.smooth((e - 0.3) / 0.6))
        shadow.frame = Self.shadowFrame(box)
        fade(shadow, context.overDesktop ? 0.55 : 0.6 * (1 - e) * Double(cover.opacity))
        if let title {
            fade(title, 1 - LyricsEase.smooth(o / 0.24))
            if !still { title.position = CGPoint(x: size.width / 2, y: size.height / 2 - CGFloat(o) * 0.5 * u) }
        }
        renderLines(at: t)
    }
}

// MARK: - Close-Up

/// A camera over the cover: each line has its own close-up and its own place in it. The words are set on
/// the picture itself, so they travel with it as the camera glides on.
final class RoamLyricScene: CoverLyricScene {
    /// A framing: where the camera is (the picture's unit square), how close, its tilt, the point of the
    /// stage it's aimed through, and the slow drift it keeps once there.
    private struct Pose {
        var c: CGPoint, zoom: CGFloat, tilt: CGFloat = 0, aim: CGPoint
        var drift = CGPoint.zero, creep: CGFloat = 0, whole: CGFloat = 0
        func at(_ x: Double) -> Pose {                                     // x seconds after arriving
            let k = CGFloat(tanh(x / 7))
            var p = self
            p.c.x += drift.x * k; p.c.y += drift.y * k; p.zoom *= 1 + creep * k; p.tilt += creep * 0.22 * k
            return p
        }
        func to(_ o: Pose, _ k: CGFloat) -> Pose {
            func m(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
            return Pose(c: CGPoint(x: m(c.x, o.c.x), y: m(c.y, o.c.y)), zoom: zoom * pow(o.zoom / zoom, k), tilt: m(tilt, o.tilt),
                        aim: CGPoint(x: m(aim.x, o.aim.x), y: m(aim.y, o.aim.y)), whole: m(whole, o.whole))
        }
    }
    private struct Stop { var depart: Double, arrive: Double, pose: Pose }
    private struct Place { var box: CGRect, align: CoverLine.Align }

    private var stops: [Stop] = []
    /// Each line's framing and place in it.
    private var lines: [(pose: Pose, place: Place, big: Bool)] = []
    /// When the camera sets off from each line.
    private var leaves: [Double] = []
    private let world = CALayer(), veil: CALayer
    private var title: CALayer?
    /// The picture's side at zoom 1: it fills the stage.
    private let side: CGFloat

    init(track: LyricsTrack, context: LyricSceneContext) {
        let s = Self.stage(context).size
        side = max(s.width, s.height)
        veil = CALayer()
        super.init(track: track, context: context, clipped: true)
        let all = CGRect(origin: .zero, size: size)
        view.backgroundColor = RGBA.black.cg
        view.addSublayer(picture(art.ground(size), all.insetBy(dx: -2, dy: -2)))
        let r = art.range(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.5))
        view.addSublayer(plain(ink.shade, all, opacity: max(ink.cover((r.lo, r.hi * 0.94)), 0.34)))
        let flat = CGRect(x: 0, y: 0, width: side, height: side)
        for l in [world, type] { l.bounds = flat; l.anchorPoint = .zero; l.position = .zero }
        let shadow = shadowLayer()
        shadow.frame = Self.shadowFrame(flat)
        world.addSublayer(shadow)
        let face = picture(art.crisp(for: side * context.scale * 1.3), flat)
        face.cornerRadius = 0.024 * side; face.masksToBounds = true
        world.addSublayer(face)
        view.addSublayer(world)
        view.addSublayer(plain(ink.shade, all, opacity: 0.6 * dim))
        view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.45))
        addGrain(to: view, opacity: 0.5)
        view.addSublayer(type)
        veil.contents = art.ground(size); veil.frame = all; veil.isHidden = true
        if still { view.addSublayer(veil) }
        let whole = card(0.56)
        let b = titleBlock(top: whole.minY)
        view.addSublayer(b); title = b
        plan(whole)
    }

    // MARK: Planning

    private func half(_ zoom: CGFloat, _ tilt: CGFloat) -> CGSize {
        let w = size.width / side / zoom / 2, h = size.height / side / zoom / 2, c = abs(cos(tilt)), s = abs(sin(tilt))
        return CGSize(width: w * c + h * s, height: w * s + h * c)
    }

    /// The camera kept off the picture's edge.
    private func kept(_ c: CGPoint, _ zoom: CGFloat, _ tilt: CGFloat) -> CGPoint {
        let h = half(zoom, tilt)
        func k(_ v: CGFloat, _ e: CGFloat) -> CGFloat { e >= 0.5 ? 0.5 : min(max(v, e), 1 - e) }
        return CGPoint(x: k(c.x, h.width), y: k(c.y, h.height))
    }

    private func places() -> [Place] {
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            let s = safe.insetBy(dx: 0.02 * u, dy: 0.02 * u)
            return CGRect(x: s.minX + x * s.width, y: s.minY + y * s.height, width: w * s.width, height: h * s.height)
        }
        if size.width < size.height {
            return [Place(box: r(0, 0.02, 1, 0.34), align: .left), Place(box: r(0, 0.64, 1, 0.34), align: .left),
                    Place(box: r(0, 0.02, 1, 0.34), align: .right), Place(box: r(0, 0.64, 1, 0.34), align: .right), Place(box: r(0, 0.33, 1, 0.34), align: .center)]
        }
        return [Place(box: r(0, 0.22, 0.54, 0.56), align: .left), Place(box: r(0.46, 0.22, 0.54, 0.56), align: .right),
                Place(box: r(0, 0.02, 0.62, 0.44), align: .left), Place(box: r(0.38, 0.02, 0.62, 0.44), align: .right),
                Place(box: r(0, 0.54, 0.62, 0.44), align: .left), Place(box: r(0.38, 0.54, 0.62, 0.44), align: .right)]
    }

    private func plan(_ card: CGRect) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let whole = Pose(c: CGPoint(x: 0.5, y: 0.5), zoom: card.width / side, aim: CGPoint(x: card.midX, y: card.midY), creep: 0.03, whole: 1)
        let spots = places(), most = art.detail.max() ?? 1, busy = CoverArt.Sums(art.detail.map { $0 / max(most, 0.02) }), light = CoverArt.Sums(art.luma)
        // No closer than the picture can bear.
        let near = min(max(4.4 * CGFloat(art.px) / (side * context.scale), 1.24), 1.85)
        stops = [Stop(depart: -.infinity, arrive: spans.first.map { min($0.start, 0) } ?? 0, pose: whole)]
        let middleOnly = [Place(box: safe.insetBy(dx: 0.05 * safe.width, dy: 0.14 * safe.height), align: .center)]
        var lastPlace = -1, sinceBig = 2, recent: [CGPoint] = []
        for i in spans.indices {
            var r = LyricsSeed(context.seed, i &* 131 &+ 17)
            let s = spans[i], gap = i > 0 ? s.start - spans[i - 1].end : .infinity
            let arrived = stops[stops.count - 1].arrive
            // Long without words: back to see it whole.
            if i > 0, gap > 6.5 {
                let go = max(spans[i - 1].end + 1.3, arrived + 0.2)
                stops.append(Stop(depart: go, arrive: go + 2.4, pose: whole))
            }
            let from = stops[stops.count - 1]
            // Not before the last line has been sung, if it can wait.
            let sung = i > 0 ? min(max(spans[i - 1].last + 0.26, min(spans[i - 1].end + 0.1, s.start - 0.5)), s.start) : -.infinity
            let wish = max(s.start - (from.pose.whole > 0 ? 1.5 : 0.95), sung)
            let depart = i == 0 && s.start < 1.3 ? -10 : max(min(wish, s.start - 0.15), from.arrive + 0.1)
            let late = i > 0 && depart > s.start - 0.34, next = i + 1 < spans.count ? spans[i + 1].start : .infinity
            if late, depart > s.start - 0.05 || next - s.start < 0.9 {     // no time to go anywhere: stay, and set the line here
                let free = spots.indices.filter { $0 != lastPlace }
                let calm = free.max { busy.mean(patch(spots[$0].box, from.pose)) > busy.mean(patch(spots[$1].box, from.pose)) } ?? 0
                lastPlace = calm
                lines.append((from.pose, spots[calm], false)); continue
            }
            let arrive = late ? depart + 0.5 : max(s.start + 0.14, depart + 0.62)
            let reach = late ? 0.32 : LyricsEase.clamp((arrive - depart) / 0.95)
            let words = track.lines[i].words.count
            let big = sinceBig >= 3 && (words <= 2 || (gap > 2.4 && gap < .infinity) || sinceBig >= 7)
            sinceBig = big ? 0 : sinceBig + 1
            var best = -Double.infinity, pose = whole, place = spots[0]
            var spot = 0
            for _ in 0..<(big ? 6 : 26) {
                let zoom = big ? CGFloat(r.range(1.04, 1.10)) : min(CGFloat(r.range(1.22, 1.85)), near)
                let tilt = still ? 0 : CGFloat(r.range(0.008, big ? 0.014 : 0.032) * (r.next() < 0.5 ? -1 : 1))
                let h = half(zoom, tilt), m: CGFloat = 0.022
                func pick(_ e: CGFloat) -> CGFloat { e + m >= 0.5 ? 0.5 : CGFloat(r.range(Double(e + m), Double(1 - e - m))) }
                let p = Pose(c: CGPoint(x: pick(h.width), y: pick(h.height)), zoom: zoom, tilt: tilt, aim: middle,
                             drift: still ? .zero : CGPoint(x: CGFloat(r.range(-0.016, 0.016)), y: CGFloat(r.range(-0.012, 0.012))), creep: still ? 0 : 0.035)
                let sees = busy.mean(CGRect(x: p.c.x - h.width * 0.8, y: p.c.y - h.height * 0.8, width: h.width * 1.6, height: h.height * 1.6))
                var far = 0.0
                if from.pose.whole == 0 {
                    let d = Double(hypot(p.c.x - from.pose.c.x, p.c.y - from.pose.c.y))
                    far = d < 0.12 ? -0.5 : -max(d - 0.42 * reach, 0) * 3
                }
                for (n, q) in recent.suffix(3).enumerated() where hypot(p.c.x - q.x, p.c.y - q.y) < 0.17 { far -= 0.16 * Double(n + 1) }
                for (n, at) in (big ? middleOnly : spots).enumerated() {
                    let b = patch(at.box, p), v = light.mean(b)
                    let score = sees * 1.3 - busy.mean(b) * 1.5 - ink.cover((v, v)) * 0.35 + far + r.next() * 0.12 - (n == lastPlace ? 0.45 : 0)
                    if score > best { best = score; pose = p; place = at; spot = n }
                }
            }
            lastPlace = big ? -1 : spot
            recent.append(pose.c)
            stops.append(Stop(depart: depart, arrive: arrive, pose: pose))
            lines.append((pose, place, big))
        }
        leaves = spans.map { s in stops.first { $0.depart > s.start }?.depart ?? .infinity }
        if let l = spans.last {
            let go = max(l.end + 1.9, stops[stops.count - 1].arrive + 0.2)
            stops.append(Stop(depart: go, arrive: go + 3, pose: whole))
        }
    }

    /// A point of the stage, on the picture (its own points) as `p` frames it.
    private func onPicture(_ v: CGPoint, _ p: Pose) -> CGPoint {
        let c = kept(p.c, p.zoom, p.tilt), d = CGPoint(x: (v.x - p.aim.x) / p.zoom, y: (v.y - p.aim.y) / p.zoom)
        return CGPoint(x: c.x * side + d.x * cos(p.tilt) + d.y * sin(p.tilt), y: c.y * side - d.x * sin(p.tilt) + d.y * cos(p.tilt))
    }

    /// The part of the picture (its unit square) under `r`.
    private func patch(_ r: CGRect, _ p: Pose) -> CGRect {
        let a = onPicture(CGPoint(x: r.midX, y: r.midY), p), w = r.width / p.zoom / side, h = r.height / p.zoom / side
        return CGRect(x: a.x / side - w / 2, y: a.y / side - h / 2, width: w, height: h)
    }

    // MARK: Lines

    fileprivate override func compose(_ i: Int) -> CoverLine {
        let (pose, place, big) = lines[i], n = track.lines[i].words.count
        let target = (n <= 2 ? 0.22 : big ? 0.17 : n <= 5 ? 0.135 : n <= 9 ? 0.115 : 0.095) * u * context.typeScale
        let l = CoverLine(track.lines[i], font: context.font, target: target, room: place.box.size, rows: n > 9 ? 5 : 4,
                          align: place.align, color: ink.now, scale: context.scale * pose.zoom)
        let b = place.box, x = place.align == .left ? b.minX + l.size.width / 2 : place.align == .right ? b.maxX - l.size.width / 2 : b.midX
        let y = b.midY > size.height * 0.6 ? b.maxY - l.size.height / 2 : b.midY < size.height * 0.4 ? b.minY + l.size.height / 2 : b.midY
        let at = CGRect(x: x - l.size.width / 2, y: y - l.size.height / 2, width: l.size.width, height: l.size.height)
        l.block.position = onPicture(CGPoint(x: x, y: y), pose)
        l.block.setAffineTransform(CGAffineTransform(rotationAngle: -pose.tilt).scaledBy(x: 1 / pose.zoom, y: 1 / pose.zoom))
        // The picture under them, blurred and shaded, let in softly.
        // It comes in from the side of the stage they're set against, the words well inside it.
        func span(_ lo: CGFloat, _ hi: CGFloat, low: Bool, high: Bool, _ end: CGFloat) -> (CGFloat, CGFloat) {
            let past = 0.35 * (hi - lo) + 0.12 * u
            let a = low ? min(lo - past, -0.1 * u) : lo, b = high ? max(hi + past, end + 0.1 * u) : hi
            let soft = (b - a) * (low || high ? 0.45 : 0.62) + 0.13 * u
            return (low ? a : a - soft, high ? b : b + soft)
        }
        let (x0, x1) = span(at.minX, at.maxX, low: place.align == .left, high: place.align == .right, size.width)
        let (y0, y1) = span(at.minY, at.maxY, low: b.midY < size.height * 0.4, high: b.midY > size.height * 0.6, size.height)
        let reach = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        let p = patch(reach, pose).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let bed = picture(soften(art.soft, CGSize(width: 1, height: 1), p, full: patch(reach, pose), shade: ink.cover(art.range(patch(at, pose)))),
                          CGRect(x: p.minX * side, y: p.minY * side, width: p.width * side, height: p.height * side))
        l.shade = (bed, 1)
        l.group.insertSublayer(bed, at: 0)
        return l
    }

    fileprivate override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        // Gone before the glide carries them off.
        let gone = 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: min(spans[i].leave, i < leaves.count ? leaves[i] : .infinity), 0.34))
        fade(l.shade!.layer, min(presence(i, at: t, over: 0.25), gone))
        fade(l.block, gone)
        for w in l.words {
            let x = t - w.start + 0.06
            fade(w.layer, LyricsEase.smooth(LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.2)))
            guard x > 0 else { continue }
            l.tint(w, at: t, ink, next: nil)
            guard !still else { continue }
            let k = CGFloat(LyricsEase.spring(x, response: 0.46, damping: 0.82))
            w.pose(CGPoint(x: w.at.x, y: w.at.y - (1 - k) * 0.06 * u), scale: 0.90 + 0.10 * k)
        }
    }

    override func render(at t: Double) {
        renderFrame(at: t)
        var lo = 0, hi = stops.count
        while lo < hi { let m = (lo + hi) / 2; if stops[m].depart <= t { lo = m + 1 } else { hi = m } }
        let s = stops[max(lo - 1, 0)]
        var p = still ? s.pose : s.pose.at(t - s.arrive), x = 1.0
        if lo > 1 {
            let from = stops[lo - 2], a = still ? from.pose : from.pose.at(t - from.arrive)
            x = LyricsEase.clamp((t - s.depart) / max(s.arrive - s.depart, 0.01))
            let k = x * x * x * (x * (6 * x - 15) + 10)
            if still { p = k < 0.5 ? a : p; x = k } else {
                let travel = Double(hypot(p.c.x - a.c.x, p.c.y - a.c.y))
                p = a.to(p, CGFloat(k))
                // Up and over, when it's far.
                if s.pose.whole + from.pose.whole == 0 { p.zoom = max(p.zoom * CGFloat(1 - 0.45 * travel * sin(k * .pi)), min(p.zoom, 1.04)) }
            }
        }
        if still { fade(veil, 1 - abs(2 * x - 1)) }
        if let title { fade(title, LyricsEase.smooth((Double(p.whole) - 0.7) / 0.3)) }
        let c = kept(p.c, p.zoom, p.tilt)
        let m = CGAffineTransform(translationX: p.aim.x, y: p.aim.y).rotated(by: p.tilt).scaledBy(x: p.zoom, y: p.zoom).translatedBy(x: -c.x * side, y: -c.y * side)
        world.setAffineTransform(m)
        type.setAffineTransform(m)
        renderLines(at: t)
    }
}
