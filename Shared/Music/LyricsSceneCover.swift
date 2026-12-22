//  LyricsSceneCover.swift — lyrics over the song's cover, full screen: Zoom Blur, Expand, Close-Up
//  (LyricScene has the rules).
//
//  Every blur is rendered ONCE, with Core Image, into a small bitmap whose fall-off is baked into
//  its alpha (CoverArt); a frame only moves, scales and fades plain layers. Covers are small
//  (640–1400 px) beside a display, so the picture is never shown large, sharp and still: it is
//  resampled and sharpened once, kept moving, and melted into its own blur.
//
//  Words read on any cover because what's under them is the picture itself printed deeper
//  (CoverArt.toned): what's too bright for type comes down as more of its own colour, never as
//  grey, and what was dark enough already stays as it is.
//
//  Over the desktop the same scenes play inside a card (CoverLyricScene.view).

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import QuartzCore

// MARK: - The cover, prepared

/// A cover without its own film grain, for the styles that magnify it.
enum CalmCover {
    /// `i` smoothed where it's nearly flat and left alone where there's anything to see: each pixel goes to the mean
    /// around it by how little the picture varies there (a guided filter, the picture its own guide).
    static func of(_ i: CGImage) -> CGImage {
        let w = i.width, h = i.height, r = 5, eps: Float = 0.0015
        guard w > 2 * r, h > 2 * r else { return i }
        let g = CoverArt.canvas(w, h)
        g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow, side = Float(2 * r + 1)
        // Colour, and its squares summed, averaged over (2r + 1)² by running sums, along then down.
        var a = [SIMD4<Float>](repeating: .zero, count: w * h), b = a
        a.withUnsafeMutableBufferPointer { a in b.withUnsafeMutableBufferPointer { b in
            func at(_ x: Int, _ y: Int) -> SIMD4<Float> {
                let q = p + y * row + x * 4, c = SIMD3<Float>(Float(q[0]), Float(q[1]), Float(q[2])) / 255
                return SIMD4(c, (c * c).sum())
            }
            for y in 0..<h {
                var s = at(0, y) * Float(r)
                for x in 0...r { s += at(x, y) }
                for x in 0..<w {
                    a[y * w + x] = s / side
                    let new = min(x + r + 1, w - 1), old = max(x - r, 0)
                    let change: SIMD4<Float> = at(new, y) - at(old, y)
                    s += change
                }
            }
            for x in 0..<w {
                var s = a[x] * Float(r)
                for y in 0...r { s += a[y * w + x] }
                for y in 0..<h {
                    b[y * w + x] = s / side
                    let new = min(y + r + 1, h - 1) * w + x, old = max(y - r, 0) * w + x
                    let change: SIMD4<Float> = a[new] - a[old]
                    s += change
                }
            }
            var n: UInt32 = 1
            for y in 0..<h { for x in 0..<w {
                let m = b[y * w + x], mean = SIMD3(m.x, m.y, m.z), vary = max(m.w - (mean * mean).sum(), 0) / 3, k = vary / (vary + eps)
                let q = p + y * row + x * 4, c = SIMD3<Float>(Float(q[0]), Float(q[1]), Float(q[2])) / 255
                n = n &* 1_664_525 &+ 1_013_904_223
                let o = (mean + (c - mean) * k) * 255 + Float(n >> 8) / 16_777_216          // (rounded up or down at random: no bands)
                q[0] = UInt8(min(max(o.x, 0), 255)); q[1] = UInt8(min(max(o.y, 0), 255)); q[2] = UInt8(min(max(o.z, 0), 255))
            } }
        } }
        return g.makeImage()!
    }
}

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
    /// The one asked for last at the end.
    private var made: [(key: String, image: CGImage)] = []
    /// As much as two or three displays use. A colour being picked or a preview being resized asks for new ones all the time.
    private static let keeps = 96 << 20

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
        if let i = made.firstIndex(where: { $0.key == key }) { made.append(made.remove(at: i)); return made[made.count - 1].image }
        let i = make()
        made.append((key, i))
        // (A scene holds on to the ones it shows.)
        var bytes = made.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
        while bytes > Self.keeps, made.count > 1 { let old = made.removeFirst().image; bytes -= old.bytesPerRow * old.height }
        return i
    }

    /// The picture drawn `side` wide about `center`.
    private func placed(_ side: CGFloat, _ center: CGPoint, of i: CIImage? = nil) -> CIImage {
        let k = side / CGFloat(px)
        return (i ?? source).clampedToExtent().transformed(by: CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: center.x - side / 2, ty: center.y - side / 2))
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

    /// The picture without its own film grain: magnified and sharpened, it would be all you see of a plain sky.
    private lazy var smooth: CIImage = CIImage(cgImage: CalmCover.of(image))

    /// The picture resampled and sharpened for a layer `pixels` wide — up to 2048; itself when it's big enough.
    func crisp(for pixels: CGFloat) -> CGImage {
        guard pixels > CGFloat(px) * 1.25 else { return image }
        return once("crisp") {
            let n: CGFloat = 2048
            let up = CIFilter.lanczosScaleTransform()
            up.inputImage = smooth.clampedToExtent(); up.scale = Float(n / CGFloat(px)); up.aspectRatio = 1
            let s = CIFilter.unsharpMask()
            s.inputImage = up.outputImage!; s.radius = Float(1.6 * n / CGFloat(px)); s.intensity = 0.45
            return Self.bake(s.outputImage!, Int(n), Int(n))
        }
    }

    /// The whole picture a little out of focus and printed deeper: patches under the words are cut from it.
    func gel(_ ink: CoverInk) -> CGImage {
        once("gel \(ink.dark)") { toned(Self.bake(Self.vivid(placed(512, CGPoint(x: 256, y: 256)).applyingGaussianBlur(sigma: 5.5), 1.12), 512, 512), ink) }
    }

    /// `i` with nothing in it too bright for light type (too dark for dark): what's over the line is brought down
    /// the way a print is exposed longer, its colour deepening as it goes; what's under it isn't touched.
    private func toned(_ i: CGImage, _ ink: CoverInk) -> CGImage {
        let w = i.width, h = i.height, g = Self.canvas(w, h), dark = ink.dark, most = dark ? CoverInk.ceiling : 1 - CoverInk.floor
        g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        if table.map.isEmpty || table.dark != dark {
            var t = [UInt8](repeating: 0, count: 65536), k = [Double](repeating: 0, count: 256), f = k
            let knee = 0.62 * most
            for l in 0..<256 {
                let x = max(Double(l) / 255 * 0.97, 0.004), y = x <= knee ? x : knee + (most - knee) * (1 - exp((knee - x) / (most - knee)))
                let e = min(x <= knee ? 1 : log(y) / log(x), 3.4), gain = y / pow(x, e)
                k[l] = LyricsEase.smooth((x - y) / 0.30); f[l] = y / x
                for c in 0..<256 { t[l * 256 + c] = UInt8(LyricsEase.clamp(pow(Double(c) / 255 * 0.97, e) * gain) * 255) }
            }
            table = (dark, t, k, f)
        }
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow
        let own = strip(CGRect(x: 0, y: 0, width: 1, height: 1), 1)[0], top = max(own.r, own.g, own.b, 0.05), hue = ink.hue.mixed(RGBA(own.r / top, own.g / top, own.b / top), 0.6)
        let tint = [hue.b, hue.g, hue.r].map { (dark ? $0 : 1 - $0) * most * 255 }
        table.map.withUnsafeBufferPointer { m in table.tint.withUnsafeBufferPointer { k in table.gain.withUnsafeBufferPointer { f in
            for y in 0..<h {
                var q = p + y * row
                for _ in 0..<w {
                    let c = dark ? (Int(q[0]), Int(q[1]), Int(q[2])) : (255 - Int(q[0]), 255 - Int(q[1]), 255 - Int(q[2]))
                    let l = min(Int(Double((18 * c.0 * c.0 + 183 * c.1 * c.1 + 55 * c.2 * c.2) >> 8).squareRoot()), 255)
                    if k[l] > 0 {
                        // Pale colours deepen; one that's strong already mostly darkens, or it would turn on its neighbours;
                        // white, with none to deepen, takes the cover's.
                        let top = max(c.0, c.1, c.2), strong = Double(top - min(c.0, c.1, c.2)) / Double(max(top, 1))
                        let s = 0.7 * LyricsEase.smooth((strong - 0.30) / 0.30), a = k[l] * (0.16 + 0.34 * (1 - LyricsEase.smooth(strong / 0.25)))
                        func put(_ n: Int, _ v: Int) {
                            let o = UInt8(min((Double(m[l * 256 + v]) * (1 - s) + Double(v) * f[l] * s) * (1 - a) + tint[n] * a, 255))
                            q[n] = dark ? o : 255 - o
                        }
                        put(0, c.0); put(1, c.1); put(2, c.2)
                    }
                    q += 4
                }
            }
        } } }
        return g.makeImage()!
    }
    private var table: (dark: Bool, map: [UInt8], tint: [Double], gain: [Double]) = (true, [], [], [])

    /// The picture's lights alone, glowing past their edges, clear between them: laid over it, it comes alive.
    var bloom: CGImage {
        once("bloom") {
            let n = 320, all = CGRect(x: 0, y: 0, width: n, height: n), g = Self.canvas(n, n)
            g.interpolationQuality = .medium
            g.draw(image, in: all)
            let p = g.data!.assumingMemoryBound(to: UInt8.self), top = max(luma.sorted()[luma.count * 96 / 100], 0.18)
            for k in 0..<n * n {
                let q = p + k * 4, c = (Double(q[0]) / 255, Double(q[1]) / 255, Double(q[2]) / 255), lift = min(1.8, 1 / max(c.0, c.1, c.2, 0.05))
                let a = LyricsEase.smooth(((0.0722 * c.0 * c.0 + 0.7152 * c.1 * c.1 + 0.2126 * c.2 * c.2).squareRoot() / top - 0.62) / 0.38)
                q[0] = UInt8(c.0 * lift * a * 255); q[1] = UInt8(c.1 * lift * a * 255); q[2] = UInt8(c.2 * lift * a * 255); q[3] = UInt8(a * 255)
            }
            // (a halo more than a haze: what's inside keeps its features, and a cover that's bright all over barely has one)
            let much = (0..<n * n).reduce(0) { $0 + Double(p[$1 * 4 + 3]) } / Double(255 * n * n), k = CGFloat(0.62 * (1 - 0.8 * much))
            let i = CIImage(cgImage: g.makeImage()!), f = CIFilter.colorMatrix()
            f.inputImage = i.applyingGaussianBlur(sigma: 6).composited(over: i.applyingGaussianBlur(sigma: 18)).cropped(to: all)
            f.aVector = CIVector(x: 0, y: 0, z: 0, w: k)
            return Self.bake(f.outputImage!, n, n)
        }
    }

    /// The whole picture, sharp, as wide as `pixels`; edges the stage would show dissolve.
    func open(pixels: CGFloat, across: Bool, down: Bool) -> CGImage {
        let n = min(max(pixels.rounded(.up), 64), 1200)
        return once("open \(Int(n)) \(across) \(down)") {
            let s = CIFilter.unsharpMask(), all = CGRect(x: 0, y: 0, width: n, height: n), f = n * 0.16
            s.inputImage = placed(n, CGPoint(x: n / 2, y: n / 2), of: smooth); s.radius = Float(1.4 * max(n / CGFloat(px), 1)); s.intensity = 0.4
            var i = s.outputImage!.cropped(to: all)
            if across { i = Self.masked(Self.masked(i, Self.ramp(.zero, CGPoint(x: f, y: 0))), Self.ramp(CGPoint(x: n, y: 0), CGPoint(x: n - f, y: 0))) }
            if down { i = Self.masked(Self.masked(i, Self.ramp(.zero, CGPoint(x: 0, y: f))), Self.ramp(CGPoint(x: 0, y: n), CGPoint(x: 0, y: n - f))) }
            return Self.bake(i, Int(n), Int(n))
        }
    }

    /// The most telling colour in each of `n` upright strips of `r` (the picture's unit square), left to right.
    func strip(_ r: CGRect, _ n: Int) -> [RGBA] {
        if tints.isEmpty {
            let m = Self.cells, g = Self.canvas(m, m)
            g.interpolationQuality = .medium
            g.draw(image, in: CGRect(x: 0, y: 0, width: m, height: m))
            let p = g.data!.assumingMemoryBound(to: UInt8.self)
            tints = (0..<m * m).map { let q = p + (m - 1 - $0 / m) * g.bytesPerRow + ($0 % m) * 4; return RGBA(Double(q[2]) / 255, Double(q[1]) / 255, Double(q[0]) / 255) }
        }
        let m = Self.cells
        func i(_ v: CGFloat) -> Int { min(max(Int(v * CGFloat(m)), 0), m - 1) }
        return (0..<n).map { k in
            let x0 = i(r.minX + r.width * CGFloat(k) / CGFloat(n)), x1 = max(i(r.minX + r.width * CGFloat(k + 1) / CGFloat(n) - 0.001), x0)
            var sum = (0.0, 0.0, 0.0), all = 0.0
            for y in i(r.minY)...max(i(r.maxY), i(r.minY)) { for x in x0...x1 {
                let c = tints[y * m + x], hi = max(c.r, c.g, c.b), w = pow(hi - min(c.r, c.g, c.b) + 0.25 * hi, 3) + 0.0001
                sum.0 += c.r * w; sum.1 += c.g * w; sum.2 += c.b * w; all += w
            } }
            return RGBA(sum.0 / all, sum.1 / all, sum.2 / all)
        }
    }
    private var tints: [RGBA] = []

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
    /// `blaze`, for the chorus: longer, brighter streaks, some of them in these colours (made only for songs that have one).
    func rushing(_ size: CGSize, side: CGFloat, at: CGPoint, _ ink: CoverInk, blaze colors: [RGBA]?) -> (base: CGImage, streaks: CGImage, blaze: CGImage?, hush: CGImage) {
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
        let blaze = colors.map { colors in once("blaze \(name) \(colors.map { "\(Int($0.r * 255)) \(Int($0.g * 255)) \(Int($0.b * 255))" })") {
            let lit = Self.masked(Self.vivid(fast, 1.55, 1.32), Self.ring(c, s * 0.26, s * 0.66, rising: true))
            let rays = Self.masked(Self.rush(CIImage(cgImage: rays(Int(w), Int(h), c, s, colors)), c, 6), Self.ring(c, s * 0.24, s * 0.42, rising: true))
            return Self.bake(rays.composited(over: lit), Int(w), Int(h))
        } }
        let hush = once("hush \(name) \(ink.dark)") {
            let q = 384 / max(w, h), i = Self.masked(placed(s, c), Self.ring(c, s * 0.22, s * 0.39), over: still)
            return toned(Self.bake(i.clampedToExtent().applyingGaussianBlur(sigma: Double(s) * 0.016).transformed(by: CGAffineTransform(scaleX: q, y: q)), Int((w * q).rounded()), Int((h * q).rounded())), ink)
        }
        return (base, streaks, blaze, hush)
    }

    /// Slivers of light on their way out from `c`, each in the colour the picture has in that direction. A radial smear
    /// looks the same however it's scaled; these have ends, so the rush shows.
    /// With `colors`, more of them, longer, every third one in one of these.
    private func rays(_ w: Int, _ h: Int, _ c: CGPoint, _ s: CGFloat, _ colors: [RGBA] = []) -> CGImage {
        let n = 32, map = Self.canvas(n, n)
        map.interpolationQuality = .medium
        map.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = map.data!.assumingMemoryBound(to: UInt8.self), row = map.bytesPerRow
        let g = Self.canvas(w, h), far = hypot(max(c.x, CGFloat(w) - c.x), max(c.y, CGFloat(h) - c.y))
        var r = LyricsSeed(LyricsSeed.of(colors.isEmpty ? "rays" : "blaze"))
        for n1 in 0..<(colors.isEmpty ? 300 : 520) {
            let a = r.next() * 2 * .pi, dir = CGPoint(x: cos(a), y: sin(a)), from = 0.22 * s * CGFloat(pow(Double(far / (0.22 * s)), r.next()))
            let to = from * CGFloat(colors.isEmpty ? r.range(1.18, 1.85) : r.range(1.35, 2.5)), wide = from * CGFloat(0.003 + 0.017 * pow(r.next(), 2.2)) * (colors.isEmpty ? 1 : 1.5), d = r.range(0.22, 0.48)
            let x = min(max(Int((0.5 + Double(dir.x) * d) * Double(n)), 0), n - 1), y = min(max(Int((0.5 + Double(dir.y) * d) * Double(n)), 0), n - 1)
            let q = p + (n - 1 - y) * row + x * 4
            let color = !colors.isEmpty && n1 % 3 == 0 ? colors[n1 / 3 % colors.count] : RGBA(Double(q[2]) / 255, Double(q[1]) / 255, Double(q[0]) / 255)
            let top = max(color.r, color.g, color.b, 0.12)
            // (light can't show on white: there they're darker than what they cross)
            let white = colors.isEmpty ? r.range(0.10, 0.45) : r.range(0.10, 0.75), pale = LyricsEase.smooth((min(color.r, color.g, color.b) - 0.70) / 0.2)
            let lit = RGBA(color.r / top, color.g / top, color.b / top).mixed(.white, white).mixed(RGBA(color.r * 0.60, color.g * 0.60, color.b * 0.62), pale)
            let sliver = CGMutablePath()
            func at(_ d: CGFloat, _ off: CGFloat) -> CGPoint { CGPoint(x: c.x + dir.x * d - dir.y * off, y: c.y + dir.y * d + dir.x * off) }
            sliver.addLines(between: [at(from, 0), at(from + (to - from) * 0.72, wide), at(to, 0), at(from + (to - from) * 0.72, -wide)])
            sliver.closeSubpath()
            g.setFillColor(lit.withAlpha(r.range(colors.isEmpty ? 0.30 : 0.55, 0.95) * min(1, top * 1.6)).cg)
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
            s.inputImage = placed(n, c, of: smooth); s.radius = Float(1.4 * max(n / CGFloat(px), 1)); s.intensity = 0.4
            return Self.bake(Self.masked(s.outputImage!, Self.ring(c, n * 0.22, n * 0.39)), Int(n), Int(n))
        }
    }

    /// Expand's melt, laid over the whole picture (`side` wide, in the middle of `size`): nothing above `top + rise`
    /// (heights), a blur that deepens down from there and is printed deep enough for words from `top` on; and, where the
    /// screen is wider than the picture, its edges dissolving into the same blur. With how much of `size`'s height it takes, from the bottom.
    func melt(_ size: CGSize, side: CGFloat, top: CGFloat, rise: CGFloat, _ ink: CoverInk) -> (image: CGImage, height: CGFloat) {
        let (w, h, k) = Self.small(size, 640)
        let s = side * k, c = CGPoint(x: w / 2, y: h / 2), open = s < w - 1
        let tall = open ? h : min(((top + rise) * k).rounded(.up) + 2, h)       // (only the part with something on it)
        let i = once("melt \(Int(w))x\(Int(h)) \(Int(s)) \(Int(top * k)) \(Int(rise * k)) \(ink.dark)") {
            let unit = s * 0.62, t = top * k, r = rise * k
            func at(_ y: CGFloat) -> CGPoint { CGPoint(x: 0, y: y) }
            var alpha = Self.ramp(at(t + r), at(t + r * 0.45)), deep = Self.eased(Self.ramp(at(t + r), at(t - r * 0.35))), scene = placed(s, c)
            let under = Self.ramp(at(t + r * 0.72), at(t))
            if open {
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
            b.mask = deep; b.radius = Float(unit * 0.062)
            let soft = Self.bake(Self.vivid(b.outputImage!, 1.16), Int(w), Int(tall))
            let ready = Self.masked(CIImage(cgImage: toned(soft, ink)), under, over: CIImage(cgImage: soft))
            return Self.bake(Self.masked(ready, alpha), Int(w), Int(tall))
        }
        return (i, tall / h)
    }

    // MARK: Stock

    /// A box with soft edges, black: shadows.
    static let box: CGImage = {
        let n = 96, g = canvas(n, n), p = g.data!.assumingMemoryBound(to: UInt8.self)
        let e = (0..<n).map { i -> Double in let x = (Double(i) + 0.5) / Double(n); return LyricsEase.smooth(min(x, 1 - x) / 0.26) }
        for y in 0..<n { for x in 0..<n { p[(y * n + x) * 4 + 3] = UInt8(e[x] * e[y] * 255) } }
        return g.makeImage()!
    }()

    /// Light along a horizon in this colour: nearly white where it's brightest, deeper as it falls off.
    static func dawn(_ c: RGBA) -> CGImage {
        let w = 256, h = 96, g = canvas(w, h), p = g.data!.assumingMemoryBound(to: UInt8.self), top = max(c.r, c.g, c.b, 0.05)
        let deep = RGBA(pow(c.r / top, 2.2), pow(c.g / top, 2.2), pow(c.b / top, 2.2)), hot = c.mixed(.white, 0.55)
        for y in 0..<h { for x in 0..<w {
            let u = (Double(x) + 0.5) / Double(w) * 2 - 1, v = (Double(y) + 0.5) / Double(h) * 2 - 1, edge = LyricsEase.smooth((1 - abs(u)) / 0.5) * LyricsEase.smooth((1 - abs(v)) / 0.4)
            let wide = exp(-u * u * 5 - v * v * 9), line = exp(-u * u * 9 - v * v * 110), a = min(0.55 * wide + 0.36 * line, 1) * edge, k = deep.mixed(hot, line)
            let q = p + (y * w + x) * 4
            q[0] = UInt8(k.b * a * 255); q[1] = UInt8(k.g * a * 255); q[2] = UInt8(k.r * a * 255); q[3] = UInt8(a * 255)
        } }
        return g.makeImage()!
    }

    /// A soft pool of `c`, deepest in the middle.
    static func glow(_ c: RGBA) -> CGImage { inked(glowMask, c) }
    private static let glowMask: CGImage = {
        let n = 128, g = canvas(n, n), p = g.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<n { for x in 0..<n {
            let u = (Double(x) + 0.5) / Double(n) * 2 - 1, v = (Double(y) + 0.5) / Double(n) * 2 - 1, d = min((u * u + v * v).squareRoot(), 1)
            p[(y * n + x) * 4 + 3] = UInt8(pow(1 - LyricsEase.smooth(d), 1.6) * 255)
        } }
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
    /// `now` in the chorus: the cover's second colour, when it has one.
    let high: RGBA
    /// The cover's own hue, at full strength.
    let hue: RGBA
    /// What shades are made of: the cover's own colour, all but black (or white).
    let shade: RGBA
    let dark: Bool
    /// The brightest (darkest) the picture may stay under the words.
    static let ceiling = 0.385, floor = 0.80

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
        self.hue = hue
        sung = reads(c.text, 4.5); now = reads(c.highlight, 3.2); next = sung.withAlpha(0.42)
        high = c.accent.map { reads($0, 3.2) } ?? now
        reading = { reads($0, 3.2) }
    }

    /// A colour lifted (or sunk) until type in it reads.
    let reading: (RGBA) -> RGBA

    /// How opaque the shade has to be over a picture of this brightness.
    func cover(_ r: (lo: Double, hi: Double)) -> Double {
        let s = 0.2126 * shade.r + 0.7152 * shade.g + 0.0722 * shade.b
        return LyricsEase.clamp(dark ? (r.hi - Self.ceiling) / max(r.hi - s, 0.01) : (Self.floor - r.lo) / max(s - r.lo, 0.01))
    }
}

// MARK: - Type

/// How a line is set. Each style has its own hand.
private enum CoverSetting {
    /// Rows of one size.
    case even
    /// Rows that widen and grow as they come towards us, each filling its measure.
    case nearing
    /// One of the line's words large, on a row of its own, the others small about it.
    case poster(Int)
}

/// One line of the song set in type, a layer per word.
private final class CoverLine {
    final class Word {
        let layer: CAShapeLayer
        /// Its centre in the block, and the scale that sets it.
        let at: CGPoint, k: CGFloat
        /// Its width and type size, as set.
        let width: CGFloat, em: CGFloat
        /// Which of the line's words it is (a part of).
        let index: Int
        let voice: LyricsFeel.Voice
        /// A colour for each letter, for a word that takes its light from somewhere.
        var inks: ((Int) -> [RGBA])?
        /// Light that streams off a held one.
        var beams: [CALayer] = []
        fileprivate let text: String, face: CTFont
        fileprivate var state = -1, letters: [CAShapeLayer] = [], keys: [Int] = [], colors: [RGBA] = []
        var start: Double { voice.start }

        init(layer: CAShapeLayer, at: CGPoint, k: CGFloat, width: CGFloat, em: CGFloat, part: Part, face: CTFont) {
            self.layer = layer; self.at = at; self.k = k; self.width = width; self.em = em; index = part.word; voice = part.voice; text = part.text; self.face = face
            layer.allowsGroupOpacity = false
        }
        /// What it may grow by without closing the gap to the next word.
        func grown(_ by: CGFloat) -> CGFloat { 1 + min(by, 0.13 * em / max(width, 1)) }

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
    /// Above the block's bottom edge: the top of the tallest letters of its first row.
    let top: CGFloat
    /// What tones the picture down under the block, and how far.
    var shade: (layer: CALayer, opacity: Double)?
    private let next: RGBA, now: RGBA

    /// Set as large as `target` allows inside `room`, in at most `rows` rows. `next` is the colour of what's still to be
    /// sung, `now` of what's being sung.
    init(_ line: LyricsTrack.Line, voices: [LyricsFeel.Voice], font: LyricsFont, weight: NSFont.Weight = .bold, setting: CoverSetting = .even,
         target: CGFloat, room: CGSize, rows: Int, align: Align, next: RGBA, now: RGBA, scale: CGFloat) {
        self.next = next; self.now = now
        let face = LyricsText.font(font, size: Self.em, weight: weight)
        // (a colour emoji has no outline: it's left out, not left as a hole)
        let drawn = Self.parts(line, voices).map { ($0, LyricsText.outline($0.text, font: face)) }.filter { !$0.1.path.isEmpty }
        let parts = drawn.map(\.0), outlines = drawn.map(\.1), set = Self.set(drawn, face, setting, target: target, room: room, rows: rows)
        let backwards = Self.rightToLeft(line.text), wide = set.size.width
        size = set.size; top = set.top
        var out: [Word?] = Array(repeating: nil, count: parts.count)
        for row in set.rows {
            let w = row.width * row.k, left = align == .left ? 0 : align == .right ? wide - w : (wide - w) / 2
            var x: CGFloat = 0
            for (n, i) in row.items.enumerated() {
                if n > 0, !parts[i].glued { x += set.space }
                let o = outlines[i], px = left + (backwards ? row.width - x - o.width : x) * row.k
                x += o.width
                let l = LyricsText.layer(o, color: next, scale: scale)
                let word = Word(layer: l, at: CGPoint(x: px + o.width * row.k / 2, y: row.base + (o.ascent - o.descent) / 2 * row.k), k: row.k,
                                width: o.width * row.k, em: Self.em * row.k, part: parts[i], face: face)
                word.pose(word.at, scale: 1)
                out[i] = word
            }
        }
        words = out.compactMap { $0 }
        block.bounds = CGRect(origin: .zero, size: size)
        for w in words { block.addSublayer(w.layer) }
        group.addSublayer(block)
    }

    // MARK: Setting

    private static let em: CGFloat = 100
    /// A row: its words, its width at `em`, the scale that sets it and its baseline.
    private struct Row { var items: [Int], width: CGFloat, k: CGFloat = 1, base: CGFloat = 0 }
    private struct Set { var rows: [Row], size: CGSize, top: CGFloat, space: CGFloat }

    /// How big the line comes out, for choosing its place before it's set.
    static func measure(_ line: LyricsTrack.Line, voices: [LyricsFeel.Voice], font: LyricsFont, weight: NSFont.Weight, setting: CoverSetting,
                        target: CGFloat, room: CGSize, rows: Int) -> CGSize {
        let face = LyricsText.font(font, size: em, weight: weight)
        return set(parts(line, voices).map { ($0, LyricsText.outline($0.text, font: face)) }.filter { !$0.1.path.isEmpty }, face, setting, target: target, room: room, rows: rows).size
    }

    private static func set(_ drawn: [(Part, LyricsText.Outline)], _ face: CTFont, _ setting: CoverSetting, target: CGFloat, room: CGSize, rows most: Int) -> Set {
        let space = LyricsText.outline(" ", font: face).width * 0.94, ascent = CTFontGetAscent(face), descent = CTFontGetDescent(face), cap = CTFontGetCapHeight(face)
        guard !drawn.isEmpty else { return Set(rows: [], size: .zero, top: 0, space: space) }
        func row(_ r: Range<Int>) -> Row {
            Row(items: Array(r), width: r.reduce(0) { $0 + drawn[$1].1.width + ($1 > r.lowerBound && !drawn[$1].0.glued ? space : 0) })
        }
        /// `r` in rows no wider than `limit`, evened out: the narrowest measure that keeps their number.
        func lay(_ r: Range<Int>, _ limit: CGFloat) -> [Row] {
            func fill(_ limit: CGFloat) -> [Row] {
                var out: [Row] = [], from = r.lowerBound, x: CGFloat = 0
                for i in r {
                    let gap = i == from || drawn[i].0.glued ? 0 : space, w = drawn[i].1.width
                    if i > from, x + gap + w > limit { out.append(row(from..<i)); from = i; x = w } else { x += gap + w }
                }
                if !r.isEmpty { out.append(row(from..<r.upperBound)) }
                return out
            }
            let loose = fill(limit)
            guard loose.count > 1 else { return loose }
            var lo = r.map { drawn[$0].1.width }.max() ?? 0, hi = limit
            for _ in 0..<12 { let m = (lo + hi) / 2; if fill(m).count <= loose.count { hi = m } else { lo = m } }
            return fill(hi)
        }
        /// Baselines from the bottom up: each row clears the one under it by its own size.
        func stacked(_ rows: [Row]) -> Set {
            var rows = rows, y = descent * (rows.last?.k ?? 1)
            for i in rows.indices.reversed() {
                rows[i].base = y
                if i > 0 { y += em * (0.80 * rows[i].k + 0.25 * rows[i - 1].k) }
            }
            return Set(rows: rows, size: CGSize(width: rows.map { $0.width * $0.k }.max() ?? 0, height: y + ascent * rows[0].k), top: y + cap * rows[0].k, space: space)
        }
        func scaled(_ s: Set, _ k: CGFloat) -> Set { stacked(s.rows.map { Row(items: $0.items, width: $0.width, k: $0.k * k) }) }
        func shrunk(_ make: (CGFloat) -> [Row]) -> Set {
            var size = target
            while true {
                let s = stacked(make(size / em))
                if (s.rows.count <= most && s.size.width <= room.width + 0.5 && s.size.height <= room.height) || size <= 1 { return s }
                size *= 0.94
            }
        }
        let all = drawn.indices
        switch setting {
        case .even:
            return shrunk { k in lay(all, room.width / k).map { Row(items: $0.items, width: $0.width, k: k) } }
        case .poster(let key):
            guard let i = all.first(where: { drawn[$0].0.word == key }), all.filter({ drawn[$0].0.word == key }).count == 1, drawn.count > 1 else {
                return shrunk { k in lay(all, room.width / k).map { Row(items: $0.items, width: $0.width, k: k) } }
            }
            return shrunk { k in
                let big = min(k * (drawn.count > 9 ? 1.6 : 2.1), max(room.width / drawn[i].1.width, k)), measure = room.width / k * 0.94
                let small = (lay(0..<i, measure) + lay(i + 1..<drawn.count, measure)).map { Row(items: $0.items, width: $0.width, k: k) }, n = lay(0..<i, measure).count
                return small[..<n] + [Row(items: [i], width: drawn[i].1.width, k: big)] + small[n...]
            }
        case .nearing:
            // (A whole page on one line: too many ways to divide it to try them all.)
            if drawn.count > 200 { return shrunk { k in lay(all, room.width / k).map { Row(items: $0.items, width: $0.width, k: k) } } }
            // The sizes a number of rows comes out at, each filling a measure wider than the one before it.
            func filled(_ n: Int) -> Set? {
                guard let cut = split(n) else { return nil }
                var rows = cut, last: CGFloat = 0
                for i in rows.indices {
                    let measure = room.width * pow(0.88, CGFloat(n - 1 - i))
                    rows[i].k = min(measure / rows[i].width, target / em, last > 0 ? last * 1.62 : .infinity)
                    last = rows[i].k
                }
                for i in rows.indices.dropLast().reversed() { rows[i].k = min(rows[i].k, rows[i + 1].k) }     // never smaller as it nears
                let s = stacked(rows)
                return s.size.height > room.height ? scaled(s, room.height / s.size.height) : s
            }
            /// `n` rows whose letters grow by about a quarter each.
            func split(_ n: Int) -> [Row]? {
                guard n <= drawn.count else { return nil }
                let share = (0..<n).map { pow(0.84, CGFloat($0)) }, sum = share.reduce(0, +), total = row(all).width
                // (Only widths while it looks: the rows are made once it knows where they end.)
                let rest = all.map { row($0..<drawn.count).width }
                var best: [Int]?, least = CGFloat.infinity
                func go(_ from: Int, _ r: Int, _ ends: [Int], _ cost: CGFloat) {
                    guard cost < least else { return }
                    if r == n - 1 {
                        let c = cost + pow(log(rest[from] / (total * share[r] / sum)), 2)
                        if c < least { least = c; best = ends + [drawn.count] }
                        return
                    }
                    var width: CGFloat = 0
                    for to in from + 1...drawn.count - (n - 1 - r) {
                        width += drawn[to - 1].1.width
                        if to - 1 > from, !drawn[to - 1].0.glued { width += space }
                        let off = log(width / (total * share[r] / sum))
                        go(to, r + 1, ends + [to], cost + off * off)
                        if off > 0.9 { break }
                    }
                }
                go(0, 0, [], 0)
                return best.map { ends in zip([0] + ends, ends).map { row($0..<$1) } }
            }
            func mean(_ s: Set) -> CGFloat { s.rows.reduce(0) { $0 + $1.width * $1.k } / s.rows.reduce(0) { $0 + $1.width } }
            return (1...max(most, 1)).compactMap(filled).max { mean($0) < mean($1) * 1.0001 } ?? stacked([row(all)])
        }
    }

    // MARK: Singing

    /// The word at `t`: `next` until it's sung, its letters lit one after another as it is, white soon after.
    /// `heat` (0…1) takes what's lit towards the colour of the sung; `wave` lifts letter n of it (in type sizes).
    func light(_ w: Word, at t: Double, _ ink: CoverInk, heat: Double = 0, wave: ((Int) -> Double)? = nil) {
        let over = max(w.voice.end, w.voice.start + 0.2), k = w.voice.sung(t), settled = LyricsEase.smooth((t - over) / (0.24 + 0.3 * w.voice.held))
        let on = k > 0 && settled < 1, state = on ? 1 : k > 0 ? 2 : 0
        if w.state != state {
            w.state = state
            w.layer.fillColor = on ? nil : (state == 2 ? ink.sung : next).cg             // (its letters stand in for it)
            if !on { for l in w.letters { l.removeFromSuperlayer() }; w.letters = []; w.keys = [] }
        }
        guard on else { return }
        if w.letters.isEmpty {
            w.letters = LyricsText.letters(w.text, font: w.face).map { l in
                let s = CAShapeLayer()
                s.anchorPoint = .zero; s.bounds = w.layer.bounds; s.position = w.layer.bounds.origin
                s.path = l.path; s.contentsScale = w.layer.contentsScale
                w.layer.addSublayer(s)
                return s
            }
            w.colors = w.inks?(w.letters.count) ?? []; w.keys = w.letters.map { _ in -1 }
        }
        let n = Double(w.letters.count), edge = 1.5, box = w.layer.bounds.origin
        let white = Int((settled * 24).rounded()), hot = Int((LyricsEase.clamp(heat) * 16).rounded())
        for (j, l) in w.letters.enumerated() {
            let lit = Int((LyricsEase.smooth((k * (n - 1 + edge) - Double(j)) / edge) * 24).rounded()), key = (lit * 32 + white) * 32 + hot
            if w.keys[j] != key {
                w.keys[j] = key
                let c = (j < w.colors.count ? w.colors[j] : now).mixed(ink.sung, Double(hot) / 16)
                l.fillColor = next.mixed(c, Double(lit) / 24).mixed(ink.sung, Double(white) / 24).cg
            }
            if let wave { l.position = CGPoint(x: box.x, y: box.y + CGFloat(wave(j)) * Self.em) }
        }
    }

    fileprivate struct Part { var text: String, word: Int, voice: LyricsFeel.Voice, glued: Bool }

    /// The line's words; scripts written without spaces arrive as one long "word", set character by character
    /// over its time.
    private static func parts(_ line: LyricsTrack.Line, _ voices: [LyricsFeel.Voice]) -> [Part] {
        line.words.enumerated().flatMap { n, w -> [Part] in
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
            guard bits.count > 1 else { return [Part(text: w.text, word: n, voice: voices[n], glued: false)] }
            let total = Double(bits.reduce(0) { $0 + $1.0.count })
            var t = w.start
            return bits.map { s, glued in
                let d = (w.end - w.start) * Double(s.count) / total
                defer { t += d }
                return Part(text: s, word: n, voice: .init(start: t, end: t + d, held: 0), glued: glued)
            }
        }
    }

    fileprivate static func ideographic(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xAC00...0xD7AF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x3FFFF).contains(v)
    }

    static func rightToLeft(_ s: String) -> Bool {
        for u in s.unicodeScalars where u.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(u.value) || (0xFB1D...0xFDFF).contains(u.value) || (0xFE70...0xFEFF).contains(u.value)
        }
        return false
    }
}

// MARK: - What the three share

/// The picture's stage, the lines' comings and goings, the title card.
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
    fileprivate private(set) var spans: [Span] = []
    /// The held notes, in order.
    private var notes: [(line: Int, word: Int, voice: LyricsFeel.Voice)] = []
    private var set: [Int: CoverLine] = [:]
    private var shown: [Int] = []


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
        super.init(track: track, context: c)
        let lines = track.lines
        var s: [Span] = []
        for i in lines.indices {
            let w = lines[i].words, start = w.first?.start ?? lines[i].start, last = w.last?.start ?? start
            let earliest = i > 0 ? min(s[i - 1].last + 0.24, start) : -.infinity
            let enter = max(start - Self.lead, earliest)
            if i > 0 { s[i - 1].leave = min(s[i - 1].leave, enter) }
            let end = max(feel.voices[i].last?.end ?? lines[i].end, w.last?.end ?? lines[i].end)
            s.append(Span(start: start, last: last, end: end, enter: enter, leave: end + Self.hold))
        }
        spans = s
        for i in lines.indices { for j in lines[i].words.indices where feel.voice(i, j).held > 0.15 { notes.append((i, j, feel.voice(i, j))) } }
        view.frame = frame
        type.frame = view.bounds
        // (the window it's in gives the card its shadow)
        if c.overDesktop, clipped {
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

    /// How much of this brightness is too bright (too dark, for dark type) to read on, 0…1.
    fileprivate func glare(_ v: [Double]) -> Double { v.reduce(0) { $0 + LyricsEase.smooth(ink.cover(($1, $1)) / 0.3) } / Double(max(v.count, 1)) }

    /// A picture laid out over `size`, just around `r`: whole under it, gone `soft` away from it, its corners round. With where that is.
    fileprivate func patch(_ i: CGImage, _ size: CGSize, around r: CGRect, soft: CGFloat, shade: Double = 0) -> (image: CGImage, frame: CGRect) {
        var f = r.insetBy(dx: -soft, dy: -soft).intersection(CGRect(origin: .zero, size: size))
        if f.isEmpty { f = CGRect(x: 0, y: 0, width: size.width / 100, height: size.height / 100) }
        let k = 224 / max(f.width, f.height), w = max((f.width * k).rounded(), 2), h = max((f.height * k).rounded(), 2)
        let g = CoverArt.canvas(Int(w), Int(h))
        g.interpolationQuality = .low
        g.draw(i, in: CGRect(x: -f.minX * k, y: -f.minY * k, width: size.width * k, height: size.height * k))
        if shade > 0 { g.setFillColor(ink.shade.withAlpha(shade).cg); g.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow, round = 0.14 * min(r.width, r.height), r = r.insetBy(dx: round, dy: round), soft = soft + round
        let far = (0..<Int(w)).map { x in let v = f.minX + (CGFloat(x) + 0.5) / k; return Double(max(r.minX - v, v - r.maxX, 0) / soft) }
        for y in 0..<Int(h) {
            let v = f.minY + (h - CGFloat(y) - 0.5) / k, d = Double(max(r.minY - v, v - r.maxY, 0) / soft)
            for x in 0..<Int(w) {
                let a = 1 - LyricsEase.smooth((far[x] * far[x] + d * d).squareRoot())
                guard a < 1 else { continue }
                let q = p + y * row + x * 4
                for c in 0..<4 { q[c] = UInt8(Double(q[c]) * a) }
            }
        }
        return (g.makeImage()!, f)
    }

    /// The count-in: light over a dark picture, dark over a pale one, with a breath of shade behind it where it's neither.
    /// `lit`: the dimmest and the brightest it stands on.
    fileprivate func countIn(at p: CGPoint, over lit: (lo: Double, hi: Double)) -> (dots: LyricsCountIn, pool: CALayer, shaded: Double) {
        let pale = ink.dark && lit.lo > 0.56, c = pale ? ink.shade : ink.sung
        let d = LyricsCountIn(radius: 0.0125 * u, color: c, track: c.withAlpha(pale ? 0.24 : 0.34), scale: context.scale, still: still), w = d.layer.bounds.size
        let pool = picture(CoverArt.glow(ink.shade), CGRect(x: 0, y: 0, width: 4 * w.width, height: 9 * w.height), opacity: 0)
        d.layer.position = p; pool.position = p
        return (d, pool, pale ? 0 : 0.85 * LyricsEase.smooth((ink.dark ? lit.hi - 0.48 : 0.62 - lit.lo) / 0.35))
    }

    // MARK: The song

    /// How far the note being held has swelled, and which word it is.
    fileprivate func swell(at t: Double) -> (amount: Double, line: Int, word: Int) {
        var lo = 0, hi = notes.count
        while lo < hi { let m = (lo + hi) / 2; if notes[m].voice.start <= t { lo = m + 1 } else { hi = m } }
        guard lo > 0 else { return (0, 0, 0) }
        let n = notes[lo - 1], a = n.voice.swell(t), b = lo > 1 ? notes[lo - 2].voice.swell(t) : 0
        return (max(a, b), n.line, n.word)
    }

    /// How long a line is, in words (or what would be, in a script that doesn't space them).
    fileprivate func length(_ i: Int) -> Int { max(track.lines[i].words.count, track.lines[i].text.filter(CoverLine.ideographic).count / 3) }

    /// The colour of the word being sung, in line `i`.
    fileprivate func now(_ i: Int) -> RGBA { feel.chorus[i] ? ink.high : ink.now }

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

    /// A line has come on or gone, for a scene with something of it elsewhere.
    fileprivate func staged(_ l: CoverLine, _ on: Bool) {}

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
            for i in shown where !on.contains(i) { if let l = set[i] { l.group.removeFromSuperlayer(); staged(l, false) } }
            for i in on where !shown.contains(i) {
                let g = line(i).group
                staged(line(i), true)
                if let above = on.first(where: { $0 > i && set[$0]?.group.superlayer != nil }) { type.insertSublayer(g, below: set[above]!.group) } else { type.addSublayer(g) }
            }
            shown = on
            let near = (c ?? -1) - 3 ... (c ?? -1) + 3
            set = set.filter { near.contains($0.key) || on.contains($0.key) }
        } else if let n = ((c ?? -1) + 1 ... (c ?? -1) + 2).first(where: { $0 < spans.count && set[$0] == nil }) {
            _ = line(n)
        } else if let l = set[(c ?? -1) + 1] { prepare(l, (c ?? -1) + 1) }
        for i in on { pose(line(i), i, at: t) }
    }

    /// A little more of what line `i` will need, while there's a frame to spare before it.
    fileprivate func prepare(_ l: CoverLine, _ i: Int) {}

    /// How present the words are (0…1).
    fileprivate func presence(_ i: Int, at t: Double, over seconds: Double = 0.35) -> Double {
        LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].enter, seconds)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].leave, Self.leaveSeconds)))
    }

    fileprivate func renderFrame(at t: Double) {
        if context.overDesktop {
            // The host's title leaves the middle first.
            let first = spans.first?.start ?? 0
            let o = first < 2 ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: first - 0.75, 0.5))
            fade(view, o)
        }
    }
}

// MARK: - Zoom Blur

/// The cover's middle in focus and everything past it rushing outward: a ride. It starts from the whole cover, in focus
/// and at rest; each word lands out of the depth and nudges the picture forward, and a finished line flies past. A held
/// note streams light for as long as it lasts, the chorus goes faster and closer, and in a break the rush slows until the
/// whole cover is in focus again, then sets off just ahead of the next line.
final class ZoomLyricScene: CoverLyricScene {
    private let base = CALayer(), focus = CALayer(), clear = CALayer()
    private var streaks: [CALayer] = [], blaze: [CALayer] = []
    private var title: CALayer?
    private var count: (dots: LyricsCountIn, pool: CALayer, shaded: Double)?
    /// Words' times, how hard each pushes (less when they tumble over each other), and the pushes before it.
    private let beats: [Double], push: [Double], before: [Double]
    /// The rush's speed (laps of the streaks a second) every `step` seconds from `setOff`, and how far it has gone by then.
    private var speeds: [Double] = [], miles: [Double] = []
    private static let step = 0.1, setOff = -2.0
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
        let rush = art.rushing(size, side: side, at: Self.eye, ink, blaze: feel.choruses.isEmpty || still ? nil : [ink.now, ink.high])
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
        if let b = rush.blaze { blaze = [CALayer(), CALayer()]; for s in blaze { add(s, b) } }
        let middle = CGRect(x: focal.x - side / 2, y: focal.y - side / 2, width: side, height: side)
        focus.contents = art.focus(pixels: side * context.scale)
        clear.contents = art.open(pixels: side * context.scale, across: side < size.width, down: middle.minY > 0 || middle.maxY < size.height)
        for l in [focus, clear] { l.frame = middle; view.addSublayer(l) }
        view.addSublayer(plain(ink.shade, all, opacity: min(dim * 0.6, 0.12)))
        view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.26))
        if !context.overDesktop, (spans.first?.start ?? 0) >= 2 {
            let box = CALayer()
            box.frame = all
            let top = 0.34 * size.height
            box.addSublayer(bed(CGRect(x: size.width / 2 - 0.22 * u, y: top - 0.155 * u, width: 0.44 * u, height: 0.11 * u)))
            box.addSublayer(titleBlock(top: top))
            view.addSublayer(box)
            title = box
        }
        if feel.rests.contains(where: { !$0.isLast }) {
            let at = CGPoint(x: size.width / 2, y: max(0.20 * size.height, safe.minY + 0.10 * u))
            let c = countIn(at: at, over: art.range(CGRect(x: (at.x - middle.minX) / side - 0.06, y: (at.y - middle.minY) / side - 0.02, width: 0.12, height: 0.04)))
            view.addSublayer(c.pool); view.addSublayer(c.dots.layer)
            count = c
        }
        view.addSublayer(type)
        if !still { chart() }
    }

    /// The scene hushed just around `r`, no deeper than it must be to read.
    private func bed(_ r: CGRect) -> CALayer {
        let lit = art.range(CGRect(x: r.minX / size.width, y: r.minY / size.height, width: r.width / size.width, height: r.height / size.height), light)
        // (over a cover that's pale all round, or the bright sides of a span, it spreads, or it would look like a box)
        let mean = art.luma.reduce(0, +) / Double(art.luma.count), pale = CGFloat(LyricsEase.smooth(((ink.dark ? mean : 1 - mean) - 0.60) / 0.2))
        let i = patch(hush, size, around: r.insetBy(dx: -0.35 * r.width * pale, dy: 0.10 * r.height), soft: (0.17 + 0.20 * max(pale, min(max(size.width / size.height - 2.2, 0), 1))) * u, shade: max(ink.cover(lit), 0.05))
        return picture(i.image, i.frame)
    }

    // MARK: The ride

    /// At rest, the whole cover in focus (0…1): before the song's first line, in a break, and after the last one.
    private func rest(_ t: Double) -> Double {
        let first = spans.first?.start ?? 0
        if t < first { return first < 2.5 ? 0 : 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: first - 1.7, 1.6)) }
        return feel.calm(at: t, after: 0.8, rise: 2.4, fall: 1.7, lead: 0)
    }

    /// Works out the speed over the whole song: a verse cruises, a chorus flies, a held note surges for as long as it's
    /// held, a break slows to nearly nothing and sets off again hard, a moment before its line.
    private func chart() {
        let end = max(spans.last?.end ?? 0, 0) + 8, n = Int((end - Self.setOff) / Self.step) + 1
        speeds = (0..<n).map { i in
            let t = Self.setOff + Double(i) * Self.step, lift = feel.lift(at: t)
            return (0.085 + 0.20 * lift + 0.34 * swell(at: t).amount) * (1 - 0.93 * rest(t))
        }
        let starts = feel.rests.filter { !$0.isLast }.map(\.end) + ((spans.first?.start ?? 0) >= 2.5 ? [spans[0].start] : [])
        for s in starts {
            for i in max(Int((s - 1.0 - Self.setOff) / Self.step), 0)...max(min(Int((s + 1.2 - Self.setOff) / Self.step), n - 1), 0) {
                let x = Self.setOff + Double(i) * Self.step - s
                speeds[i] += 0.62 * (x < 0 ? LyricsEase.smooth(1 + x) : 1 - LyricsEase.smooth(x / 1.2))
            }
        }
        miles = [0]
        for i in 1..<n { miles.append(miles[i - 1] + Self.step * (speeds[i - 1] + speeds[i]) / 2) }
    }

    private func distance(_ t: Double) -> Double {
        let x = (t - Self.setOff) / Self.step
        guard x > 0 else { return x * Self.step * speeds[0] }
        guard x < Double(speeds.count - 1) else { return miles[miles.count - 1] + (x - Double(speeds.count - 1)) * Self.step * speeds[speeds.count - 1] }
        let i = Int(x), f = x - Double(i)
        return miles[i] + Self.step * f * (speeds[i] + (speeds[i + 1] - speeds[i]) * f / 2)
    }

    // MARK: Lines

    fileprivate override func compose(_ i: Int) -> CoverLine {
        let n = length(i), loud = feel.chorus[i], big = max(context.typeScale, 1)
        // The nearest row is the largest: a word or two on their own could fill the screen, so there's an end to it.
        let most = (n <= 2 ? 0.24 : 0.205) * u * context.typeScale * (loud ? 1.30 : 1)
        let measure = min(safe.width * (loud ? 0.96 : 0.84), (loud ? 1.62 : 1.36) * u) * min(max(context.typeScale, 0.75), 1.15)
        let l = CoverLine(track.lines[i], voices: feel.voices[i], font: context.font, weight: .heavy, setting: .nearing, target: most,
                          room: CGSize(width: min(measure, safe.width * 0.96), height: size.height * min((loud ? 0.40 : 0.32) * big, 0.5)),
                          rows: n <= 3 ? 1 : n <= 6 ? 2 : n <= 11 ? 3 : 4, align: .center, next: ink.sung.withAlpha(0.34), now: now(i), scale: context.scale)
        let y = max((loud ? 0.235 : 0.215) * size.height, safe.minY + 0.02 * u + l.size.height / 2)
        l.block.position = CGPoint(x: safe.midX, y: y)
        l.shade = (bed(CGRect(x: safe.midX - l.size.width / 2, y: y - l.size.height / 2, width: l.size.width, height: l.size.height)), l.words.isEmpty ? 0 : 1)
        l.group.insertSublayer(l.shade!.layer, at: 0)
        return l
    }

    fileprivate override func prepare(_ l: CoverLine, _ i: Int) {
        if !still, let w = l.words.first(where: { $0.voice.held > 0.3 && $0.beams.isEmpty }) { stream(w, in: l, now(i)) }
    }

    /// Light on its way outward from a held word: the word smeared away from the focal point, once.
    private func stream(_ w: CoverLine.Word, in l: CoverLine, _ color: RGBA) {
        let f = eye(l), reach: CGFloat = 1.9, tall = w.layer.bounds.height * w.k
        let near = CGRect(x: w.at.x - w.width / 2, y: w.at.y - tall / 2, width: w.width, height: tall)
        let far = CGRect(x: f.x + (near.minX - f.x) * reach, y: f.y + (near.minY - f.y) * reach, width: near.width * reach, height: near.height * reach)
        let r = near.union(far), q = 220 / max(r.width, r.height), cw = max(Int(r.width * q), 2), ch = max(Int(r.height * q), 2)
        let g = CoverArt.canvas(cw, ch), b = w.layer.bounds
        g.translateBy(x: (w.at.x - r.minX) * q, y: (w.at.y - r.minY) * q); g.scaleBy(x: w.k * q, y: w.k * q); g.translateBy(x: -b.midX, y: -b.midY)
        // (from the edges of its letters, so there's air between the rays)
        g.setStrokeColor(.white); g.setLineWidth(4); g.addPath(w.layer.path!); g.strokePath()
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow, n = cw * ch
        let cx = Float((f.x - r.minX) * q) - 0.5, cy = Float(CGFloat(ch) - (f.y - r.minY) * q) - 0.5
        var ink = [Float](unsafeUninitializedCapacity: n) { o, count in for i in 0..<n { o[i] = Float(p[i / cw * row + i % cw * 4 + 3]) / 255 }; count = n }, next = ink
        // Laid over itself a little further out, six times: sixty-four steps, each fainter than the last.
        for j in 1...6 {
            let part = pow(0.5, Float(j)), k = 1 / pow(Float(reach), part), dim = 0.7 * exp(-2.6 * part)
            ink.withUnsafeBufferPointer { a in next.withUnsafeMutableBufferPointer { o in
                for y in 0..<ch {
                    let v = cy + (Float(y) - cy) * k, y0 = Int(v), fy = v - Float(y0)
                    for x in 0..<cw {
                        let u = cx + (Float(x) - cx) * k, x0 = Int(u), fx = u - Float(x0), i = y * cw + x
                        var s: Float = 0
                        if u >= 0, v >= 0, x0 < cw - 1, y0 < ch - 1 {
                            let m = y0 * cw + x0
                            s = (a[m] * (1 - fx) + a[m + 1] * fx) * (1 - fy) + (a[m + cw] * (1 - fx) + a[m + cw + 1] * fx) * fy
                        }
                        o[i] = 0.7 * a[i] + dim * s
                    }
                }
            } }
            swap(&ink, &next)
        }
        // Where they pile up it burns through to white.
        let c = (Float(color.b) * 255, Float(color.g) * 255, Float(color.r) * 255)
        for y in 0..<ch { for x in 0..<cw {
            let v = 1.35 * ink[y * cw + x], o = p + y * row + x * 4
            o[0] = UInt8(min(v * c.0, 255)); o[1] = UInt8(min(v * c.1, 255)); o[2] = UInt8(min(v * c.2, 255)); o[3] = UInt8(min(v * 255, 255))
        } }
        let i = g.makeImage()!
        w.beams = (0..<2).map { _ in
            let s = picture(i, r, opacity: 0)
            s.anchorPoint = CGPoint(x: (f.x - r.minX) / r.width, y: (f.y - r.minY) / r.height); s.position = f; s.isHidden = true
            l.block.insertSublayer(s, at: 0)
            return s
        }
    }

    /// The focal point, in the line's own block.
    private func eye(_ l: CoverLine) -> CGPoint { CGPoint(x: l.size.width / 2, y: l.size.height / 2 + focal.y - l.block.position.y) }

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
        let from = eye(l)
        for w in l.words {
            let x = t - w.start + 0.12, held = still ? 0 : w.voice.swell(t)
            fade(w.layer, LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.14))
            guard x > 0 else { for b in w.beams { fade(b, 0) }; continue }       // (skipped back to before it)
            l.light(w, at: t, ink, heat: 0.30 * held)
            guard !still else { continue }
            let k = CGFloat(LyricsEase.spring(x, response: 0.44, damping: 0.80)), near = 0.84 + 0.16 * k
            w.pose(CGPoint(x: from.x + (w.at.x - from.x) * near, y: from.y + (w.at.y - from.y) * near), scale: (0.36 + 0.64 * k) * w.grown(0.035 * CGFloat(held)))
            if held > 0, w.voice.held > 0.3, w.beams.isEmpty { stream(w, in: l, now(i)) }
            for (n, b) in w.beams.enumerated() {
                let lap = (t - w.start) * 0.62 + Double(n) * 0.5, f = lap - lap.rounded(.down), a = sin(f * .pi)
                fade(b, held * a * a * 0.85)
                if held > 0 { let k = CGFloat(1 + 0.24 * f); b.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
            }
        }
    }

    // MARK: Each frame

    override func render(at t: Double) {
        renderFrame(at: t)
        if let title { fade(title, 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: (spans.first?.start ?? 0) - 1.0, 0.6))) }
        let rest = rest(t)
        fade(clear, rest)
        fade(focus, rest >= 1 ? 0 : 1)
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
            let lift = feel.lift(at: t), held = swell(at: t).amount
            // Nearer as the song goes on, nearer still in a chorus, and back to see it whole in a break.
            let first = spans.first?.start ?? 0, along = LyricsEase.ramp(t, from: first, max((spans.last?.end ?? 0) - first, 20))
            let near = (0.20 * along + 0.25 * lift + 0.05 * held) * (1 - rest)
            let phase = distance(t) + 0.17 * laps, breath = 0.5 - 0.5 * cos(t * 2 * .pi / 17)
            let turn = CGFloat(0.016 * sin(t * 2 * .pi / 29) * (1 - rest) + 0.022 * lift * sin(t * 2 * .pi / 11)) * min(1, 1.2 * size.height / size.width)
            func grow(_ l: CALayer, _ k: Double) { l.setAffineTransform(CGAffineTransform(rotationAngle: turn).scaledBy(x: CGFloat(k), y: CGFloat(k))) }
            grow(base, 1.05 + 0.05 * breath + 0.11 * jolt + 1.1 * near)
            let go = (1 - rest) * (1 - rest)
            for (n, s) in streaks.enumerated() {
                let lap = phase + Double(n) * 0.5, f = lap - lap.rounded(.down), w = sin(f * .pi)
                fade(s, w * w * min(0.62 + 0.14 * along + 0.24 * jolt + 0.3 * held, 1) * go * (1 - lift))
                grow(s, 1.04 * exp(f * 0.80))
                guard n < blaze.count else { continue }
                fade(blaze[n], w * w * (0.86 + 0.14 * jolt) * go * lift)
                grow(blaze[n], 1.04 * exp(f * 1.05))
            }
            let k = 1 + 0.045 * breath + 0.050 * jolt + near
            grow(focus, k); grow(clear, k)
        }
        if let count {
            let r = feel.rest(at: t)
            count.dots.pose(r, at: t)
            fade(count.pool, Double(count.dots.layer.opacity) * count.shaded)
        }
        renderLines(at: t)
    }
}

// MARK: - Expand

/// The Stage layout's centred cover, growing until it is the screen, its foot melting into a blur that holds the line; a
/// long break folds it back into the card. The melt is no higher than the line needs: it breathes with a held note, light
/// coming up from behind it, and stays low in a chorus, when the picture comes alive.
final class ExpandLyricScene: CoverLyricScene {
    private let cover = CALayer(), face = CALayer(), bloom = CALayer(), fall = CALayer(), dawn = CALayer()
    /// The melt for one row of words, for two, and for as many as there may be: between them, a little of both.
    private var melts: [(layer: CALayer, top: CGFloat, height: CGFloat)] = []
    private var shadow: CALayer!, title: CALayer?, count: LyricsCountIn?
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
        // Up a little, so the picture's middle is above the words, as far as its edge allows.
        let spare = max(side - s.height, 0) / 2
        center = CGPoint(x: s.width / 2, y: s.height / 2 + min(0.085 * side, 0.55 * spare))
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
        cover.addSublayer(face)
        bloom.contents = art.bloom; bloom.isHidden = true
        cover.addSublayer(bloom)
        canvas = CGSize(width: max(size.width, side), height: max(size.height, side))
        let floor = canvas.height / 2 - center.y                         // the screen's bottom edge, on the melt
        let row = 0.128 * u * context.typeScale, most = foot + 0.90 * Self.zone(context) * size.height
        for top in [foot + 0.98 * row, min(foot + 2.02 * row, most - 0.06 * size.height), most] {
            let l = CALayer(), m = art.melt(canvas, side: side, top: floor + top, rise: 0.16 * size.height, ink)
            l.contents = m.image; l.isHidden = true
            cover.addSublayer(l)
            melts.append((l, top, m.height))
        }
        fall.contents = CoverArt.fall(ink.shade)
        cover.addSublayer(fall)
        if !still {
            dawn.contents = CoverArt.dawn(context.colors.highlight); dawn.isHidden = true
            dawn.bounds = CGRect(x: 0, y: 0, width: 2.4 * u, height: 0.42 * u)
            cover.addSublayer(dawn)
        }
        view.addSublayer(cover)
        if !context.overDesktop { let b = titleBlock(top: closed.minY); view.addSublayer(b); title = b }
        view.addSublayer(type)
        if feel.rests.contains(where: { !$0.isLast }) {
            let c = LyricsCountIn(radius: 0.0125 * u, color: ink.sung, track: ink.sung.withAlpha(0.28), scale: context.scale, still: still)
            view.addSublayer(c.layer)
            count = c
        }

        for i in spans.indices {
            let before = i > 0 ? spans[i - 1].end : -.infinity
            if i > 0, spans[i].start - before < Self.closeSeconds + Self.opens + 2.4 { moves[moves.count - 1].close = spans[i].end + 1.4; continue }
            // Words at once: it still opens from the card, quicker, the first of them over it as it grows.
            let start = spans[i].start, early = i == 0 && start < Self.opens
            moves.append((early ? 0.1 : start - Self.opens + 0.1, early ? max(start + 0.15, 1.0) : Self.opens, spans[i].end + 1.4))
        }
    }

    private var canvas = CGSize.zero
    /// Where the lines stand: just inside the safe area.
    private var foot: CGFloat { safe.minY + 0.012 * u }
    /// How much of the stage's height the words may take.
    private static func zone(_ c: LyricSceneContext) -> CGFloat { min(0.33 * max(c.typeScale, 1), 0.46) }

    /// The height of the top of the line on stage, eased from one line to the next.
    private func level(_ t: Double) -> CGFloat {
        // (a line of nothing but emoji has no words to shade: it stays where it was)
        func top(_ i: Int) -> CGFloat { i > 0 && line(i).words.isEmpty ? top(i - 1) : foot + line(i).top }
        guard let c = current(t) else { return spans.isEmpty ? 0.3 * size.height : top(0) }
        func at(_ i: Int) -> CGFloat {
            let k = i > max(c - 3, 0) ? LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].enter, 0.5)) : 1
            return k >= 1 ? top(i) : at(i - 1) * CGFloat(1 - k) + top(i) * CGFloat(k)
        }
        return at(c)
    }

    /// 0 the card, 1 the whole screen.
    private func open(_ t: Double) -> Double {
        var e = 0.0
        for m in moves where t > m.open && t < m.close + Self.closeSeconds {
            func ease(_ x: Double) -> Double { let k = LyricsEase.clamp(x); return k * k * k * (k * (6 * k - 15) + 10) }
            e = max(e, ease((t - m.open) / m.openFor) * (1 - ease((t - m.close) / Self.closeSeconds)))
        }
        return e
    }

    // MARK: Lines

    fileprivate override func compose(_ i: Int) -> CoverLine {
        let n = length(i), loud = feel.chorus[i]
        let target = (n <= 2 ? 0.20 : n <= 5 ? 0.150 : n <= 9 ? 0.128 : 0.104) * u * context.typeScale * (loud ? 1.28 : 1)
        // Set from the left like a page (from the right in scripts that are), and on two displays, on one of them.
        let wide = context.isWide ? safe.width / 2 - 0.06 * u : safe.width
        return CoverLine(track.lines[i], voices: feel.voices[i], font: context.font, weight: .bold, target: target,
                         room: CGSize(width: min(wide * 0.985, 1.9 * u), height: Self.zone(context) * size.height),
                         rows: n > 9 ? 3 : 2, align: backwards(i) ? .right : .left, next: ink.next, now: now(i), scale: context.scale)
    }

    private func backwards(_ i: Int) -> Bool { CoverLine.rightToLeft(track.lines[i].text) }
    private func middle(_ i: Int, _ width: CGFloat) -> CGFloat {
        backwards(i) ? safe.maxX - 0.008 * u - width / 2 : safe.minX + 0.008 * u + width / 2
    }

    fileprivate override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        let s = spans[i]
        let come = LyricsEase.ramp(t, from: s.enter + (i > 0 ? 0.10 : 0), 0.34), go = LyricsEase.ramp(t, from: s.leave, 0.26)
        fade(l.block, LyricsEase.smooth(come) * (1 - LyricsEase.smooth(go)) * LyricsEase.smooth((open(t) - 0.20) / 0.35))
        let rise = still ? 0 : CGFloat((LyricsEase.outCubic(come) - 1) + go * go) * 0.06 * u
        l.block.position = CGPoint(x: middle(i, l.size.width), y: foot + l.size.height / 2 + rise)
        for w in l.words {
            // A held word floats, its letters riding the swell one after another.
            let held = still ? 0 : w.voice.swell(t)
            var wave: ((Int) -> Double)?
            if w.voice.held > 0, !still {
                let turn: Double = (t - w.start) * 2 * Double.pi / 2.3
                wave = { (n: Int) -> Double in held * 0.030 * sin(turn - Double(n) * 0.62) }
            }
            l.light(w, at: t, ink, heat: 0.25 * held, wave: wave)
            guard !still else { continue }
            let x = max(t - w.start + 0.05, 0), k = x < 2 ? x / 0.16 * exp(1 - x / 0.16) : 0
            w.pose(CGPoint(x: w.at.x, y: w.at.y + (CGFloat(k) * 0.045 + CGFloat(held) * 0.05) * w.em), scale: w.grown(0.03 * CGFloat(k)))
        }
    }

    // MARK: Each frame

    override func render(at t: Double) {
        renderFrame(at: t)
        let o = open(t), lift = feel.lift(at: t), note = swell(at: t), held = still ? 0 : note.amount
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
        // Open, it never rests: a long push in and out, a wander, and each line's arrival nudging it forward; through a
        // chorus it keeps coming.
        var push = 0.0, wander = CGPoint.zero
        if !still {
            push = 0.045 + 0.055 * (0.5 - 0.5 * cos(t * 2 * .pi / 22))
            if let i = current(t) { for j in max(i - 2, 0)...i { let x = max(t - spans[j].enter, 0) / 0.32; push += 0.022 * x * exp(1 - x) } }
            if lift > 0, let c = feel.choruses.last(where: { t > $0.start - 0.4 }) { push += lift * (0.05 + 0.13 * LyricsEase.ramp(t, from: c.start, max(c.end - c.start, 6))) }
            let room = CGFloat(0.020 * e) * side
            wander = CGPoint(x: room * CGFloat(sin(t * 2 * .pi / 19)), y: 0.7 * room * CGFloat(sin(t * 2 * .pi / 14 + 1)))
        }
        let s = grow(closed.width, side) * CGFloat(1 + push * e)
        let c = CGPoint(x: mid.x + (center.x - size.width / 2) * CGFloat(e) + wander.x, y: mid.y + (center.y - size.height / 2) * CGFloat(e) + wander.y)
        face.frame = CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
        fade(bloom, e * min(0.62 * lift + 0.40 * held, 0.8))
        if !bloom.isHidden { bloom.frame = face.frame }
        let q = s / side, there = LyricsEase.smooth(side < size.width - 1 ? e / 0.3 : (e - 0.25) / 0.6)
        // The melt reaches the top of the words, rising and sinking like breath while a note is held.
        let breath = held * (0.105 + 0.040 * sin((t - (held > 0 ? feel.voice(note.line, note.word).start : 0)) * 2 * .pi / 3.1 - 1.2))
        let top = level(t) + CGFloat(breath) * size.height
        let above = zip(melts, melts.dropFirst()).map { LyricsEase.smooth(Double((top - $0.top) / max($1.top - $0.top, 1))) }
        for (n, m) in melts.enumerated() {
            fade(m.layer, there * (n < above.count && above[n] >= 1 ? 0 : n == 0 ? 1 : above[n - 1]))
            if !m.layer.isHidden { m.layer.frame = CGRect(x: c.x - canvas.width * q / 2, y: c.y - canvas.height * q / 2, width: canvas.width * q, height: canvas.height * q * m.height) }
        }
        // A last breath of shade at the foot.
        fall.frame = CGRect(x: box.minX, y: box.minY, width: w, height: (top / size.height + 0.015) * 1.5 * h)
        fade(fall, 0.20 * LyricsEase.smooth((e - 0.3) / 0.6))
        if !still {
            fade(dawn, held * 0.95 * e)
            if held > 0, let l = Optional(line(note.line)), let v = l.words.first(where: { $0.index == note.word }) {
                dawn.position = CGPoint(x: middle(note.line, l.size.width) - l.size.width / 2 + v.at.x, y: top + CGFloat(0.010 + 0.025 * held) * u)
                let k = CGFloat(0.7 + 0.4 * held)
                dawn.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            }
        }
        shadow.frame = Self.shadowFrame(box)
        fade(shadow, context.overDesktop ? 0 : 0.6 * (1 - e) * Double(cover.opacity))
        if let title {
            fade(title, 1 - LyricsEase.smooth(o / 0.24))
            if !still { title.position = CGPoint(x: size.width / 2, y: size.height / 2 - CGFloat(o) * 0.22 * u) }
        }
        if let count {
            // Under the song's name, then down to where the line will start as the picture opens.
            let r = feel.rest(at: t), d = count.layer.bounds.size
            // Gone before the line it counts in, which is there ahead of its first word.
            count.pose(r, at: t, presence: r?.next.map { 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: spans[$0].enter - 0.12, 0.20)) } ?? 1)
            if let n = r?.next, !count.layer.isHidden {
                let from = CGPoint(x: safe.midX, y: context.overDesktop ? closed.minY + 0.12 * size.height : closed.minY - 0.215 * u)
                let edge = middle(n, d.width), to = CGPoint(x: min(max(edge, box.minX + 0.07 * u), box.maxX - 0.07 * u), y: foot + 0.06 * u), k = CGFloat(still ? (o > 0.5 ? 1 : 0) : LyricsEase.smooth(o))
                count.layer.position = CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)
            }
        }
        renderLines(at: t)
    }
}

// MARK: - Close-Up

/// A camera over the cover. In a verse it glides: each line has its own close-up and its own quiet place in it, the words
/// set on the picture itself, one of them large. It pushes in for as long as a note is held. A chorus is cut, not
/// glided: a wide shot on its first word, a new one with each line, the words across the whole of it. In a break it travels
/// slowly over the cover from end to end; the card with the song's name is for the start and the finish.
final class RoamLyricScene: CoverLyricScene {
    /// A slow shot from one end of the picture to the other (and back, if there's time).
    private struct Travel { var from: CGPoint, to: CGPoint, seconds: Double, lead: Double }
    /// A framing: where the camera is (the picture's unit square), how close, its tilt, the point of the
    /// stage it's aimed through, and the slow drift it keeps once there.
    private struct Pose {
        var c: CGPoint, zoom: CGFloat, tilt: CGFloat = 0, aim: CGPoint
        var drift = CGPoint.zero, creep: CGFloat = 0, whole: CGFloat = 0
        var travel: Travel? = nil
        func at(_ x: Double) -> Pose {                                     // x seconds after arriving
            let k = CGFloat(tanh(x / 7))
            var p = self
            if let v = travel {
                let s = max(x + v.lead, 0) / v.seconds * .pi, a = CGFloat(0.5 - 0.5 * cos(s * 0.94)), b = CGFloat(0.5 - 0.5 * cos(s))
                p.c = CGPoint(x: v.from.x + (v.to.x - v.from.x) * a, y: v.from.y + (v.to.y - v.from.y) * b)
                p.zoom *= CGFloat(1 + 0.07 * sin(s * 0.5))
                return p
            }
            p.c.x += drift.x * k; p.c.y += drift.y * k; p.zoom *= 1 + creep * k; p.tilt += creep * 0.22 * k
            return p
        }
        func to(_ o: Pose, _ k: CGFloat) -> Pose {
            func m(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
            return Pose(c: CGPoint(x: m(c.x, o.c.x), y: m(c.y, o.c.y)), zoom: zoom * pow(o.zoom / zoom, k), tilt: m(tilt, o.tilt),
                        aim: CGPoint(x: m(aim.x, o.aim.x), y: m(aim.y, o.aim.y)), whole: m(whole, o.whole))
        }
    }
    /// `lines`: those sung in this framing. `cut`: the camera doesn't travel there.
    private struct Stop { var depart: Double, arrive: Double, pose: Pose, lines: Range<Int> = 0..<0, cut = false }
    /// A corner (or side, or the middle) of the stage: −1 low, 0 between, 1 high.
    private struct Place { var align: CoverLine.Align, level: Int }

    private var stops: [Stop] = []
    /// Each line's framing and place in it.
    private var lines: [(pose: Pose, place: Place, fit: CGFloat)] = []
    /// When the camera sets off from each line.
    private var leaves: [Double] = []
    private let world = CALayer(), beds = CALayer(), bloom = CALayer(), veil = CALayer()
    private var title: CALayer?
    /// A count-in for each break, by the line it ends with: where the travelling picture leaves it the quietest place.
    private var counts: [Int: (dots: LyricsCountIn, pool: CALayer, shaded: Double)] = [:]
    /// The picture's side at zoom 1: it fills the stage.
    private let side: CGFloat
    private var gel: CGImage!

    init(track: LyricsTrack, context: LyricSceneContext) {
        let s = Self.stage(context).size
        side = max(s.width, s.height)
        super.init(track: track, context: context, clipped: true)
        let all = CGRect(origin: .zero, size: size)
        gel = art.gel(ink)
        view.backgroundColor = RGBA.black.cg
        view.addSublayer(picture(art.ground(size), all.insetBy(dx: -2, dy: -2)))
        let r = art.range(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.5))
        view.addSublayer(plain(ink.shade, all, opacity: max(ink.cover((r.lo, r.hi * 0.94)), 0.34)))
        let flat = CGRect(x: 0, y: 0, width: side, height: side)
        for l in [world, beds, type] { l.bounds = flat; l.anchorPoint = .zero; l.position = .zero }
        let shadow = shadowLayer()
        shadow.frame = Self.shadowFrame(flat)
        world.addSublayer(shadow)
        let face = picture(art.crisp(for: side * context.scale * 1.3), flat)
        face.cornerRadius = 0.024 * side; face.masksToBounds = true
        world.addSublayer(face)
        bloom.contents = art.bloom; bloom.frame = flat; bloom.isHidden = true
        world.addSublayer(bloom)
        view.addSublayer(world)
        view.addSublayer(plain(ink.shade, all, opacity: 0.40 * dim))
        view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.26))
        view.addSublayer(beds)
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

    private var tall: Bool { size.width < size.height }
    private var places: [Place] {
        tall ? [Place(align: .left, level: -1), Place(align: .left, level: 1), Place(align: .right, level: -1), Place(align: .right, level: 1), Place(align: .center, level: 0)]
             : [Place(align: .left, level: 0), Place(align: .right, level: 0), Place(align: .left, level: -1), Place(align: .right, level: -1), Place(align: .left, level: 1), Place(align: .right, level: 1)]
    }
    /// The chorus's: the words run nearly the width of the stage.
    private var wides: [Place] {
        [Place(align: .left, level: -1), Place(align: .right, level: -1), Place(align: .left, level: 1), Place(align: .right, level: 1), Place(align: .center, level: 0)]
    }

    /// A block of this size, in its place on the stage.
    private func stand(_ s: CGSize, _ p: Place) -> CGRect {
        let r = safe.insetBy(dx: 0.022 * u, dy: 0.014 * u)
        return CGRect(x: p.align == .left ? r.minX : p.align == .right ? r.maxX - s.width : r.midX - s.width / 2,
                      y: p.level < 0 ? r.minY + 0.036 * u : p.level > 0 ? r.maxY - s.height : r.midY - s.height / 2, width: s.width, height: s.height)
    }

    /// How a line is set: one word large — the longest held, or else the last — and the rest small about it.
    private func hand(_ i: Int) -> (setting: CoverSetting, target: CGFloat, room: CGSize, rows: Int) {
        let words = track.lines[i].words, n = words.count, loud = feel.chorus[i], v = feel.voices[i], big = max(context.typeScale, 1)
        var key = n - 1
        if let k = v.indices.max(by: { v[$0].held < v[$1].held }), v[k].held > 0.3 { key = k } else if n > 2, words[key].text.count < 3 {
            key = words.indices.max { words[$0].text.count < words[$1].text.count } ?? key
        }
        let long = length(i), target = (long <= 1 ? 0.27 : long == 2 ? 0.155 : long <= 5 ? 0.118 : long <= 9 ? 0.104 : 0.086) * u * context.typeScale * (loud ? 1.38 : 1)
        let room = CGSize(width: tall ? 0.94 * safe.width : loud ? min(0.95 * safe.width, 1.9 * u) : min(0.60 * safe.width, 1.05 * u),
                          height: safe.height * min((tall ? 0.40 : loud ? 0.66 : 0.58) * (tall ? 1 : big), 0.9))
        return (.poster(key), target, room, long > 9 ? 5 : 4)
    }

    private func plan(_ card: CGRect) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let whole = Pose(c: CGPoint(x: 0.5, y: 0.5), zoom: card.width / side, aim: CGPoint(x: card.midX, y: card.midY), creep: 0.03, whole: 1)
        let most = art.detail.max() ?? 1, busy = CoverArt.Sums(art.detail.map { let d = $0 / max(most, 0.02); return 0.5 * d + 0.8 * LyricsEase.smooth((d - 0.12) / 0.4) })
        // What the picture would have to give up for words there.
        let glare = CoverArt.Sums(art.luma.map { LyricsEase.smooth(ink.cover(($0, $0)) / 0.3) })
        // No closer than the picture can bear.
        let near = min(max(4.4 * CGFloat(art.px) / (side * context.scale), 1.24), 1.85)
        stops = [Stop(depart: -.infinity, arrive: spans.first.map { min($0.start, 0) } ?? 0, pose: whole)]
        var last = -1, sinceBig = 2, recent: [CGPoint] = [], shot = 0
        for i in spans.indices {
            var r = LyricsSeed(context.seed, i &* 131 &+ 17)
            let s = spans[i], gap = i > 0 ? s.start - spans[i - 1].end : .infinity, loud = feel.chorus[i]
            let how = hand(i), words = track.lines[i].words.count
            func measure(_ fit: CGFloat) -> CGSize {
                CoverLine.measure(track.lines[i], voices: feel.voices[i], font: context.font, weight: .bold, setting: how.setting, target: how.target * fit, room: how.room, rows: how.rows)
            }
            let block = measure(1)
            // Long without words: over the whole of it, slowly, from the end that's nearer to the other.
            if i > 0, gap >= LyricsFeel.longEnough {
                let go = max(spans[i - 1].end + 1.0, stops[stops.count - 1].arrive + 0.2), last = stops[stops.count - 1].pose, zoom = min(1.30, near), h = half(zoom * 1.0, 0)
                let ends = [0, 1].map { x in CGPoint(x: x == 0 ? h.width + 0.01 : 0.99 - h.width, y: last.c.y < 0.5 ? h.height + 0.01 : 0.99 - h.height) }
                let from = ends[abs(ends[0].x - last.c.x) <= abs(ends[1].x - last.c.x) ? 0 : 1]
                stops.append(Stop(depart: go, arrive: go + 2.6, pose: Pose(c: from, zoom: zoom, aim: middle, travel: still ? nil : Travel(from: from, to: CGPoint(x: 1 - from.x, y: 1 - from.y), seconds: min(max(s.start - go - 1.2, 3.5), 14), lead: 2.2))))
                let shot = stops[stops.count - 1], seen = still ? [0.0] : stride(from: 0, to: max(s.start - go - 3.2, 0.1), by: 0.7).map { $0 }
                func lit(_ v: CGPoint) -> (lo: Double, hi: Double) {
                    seen.reduce((1, 0)) { m, t in
                        let r = art.range(patch(CGRect(x: v.x - 0.07 * u, y: v.y - 0.02 * u, width: 0.14 * u, height: 0.04 * u), shot.pose.at(t)))
                        return (min(m.0, r.lo), max(m.1, r.hi))
                    }
                }
                let y = safe.minY + 0.07 * u, inset = 0.075 * u
                let spots = [safe.midX, safe.minX + inset, safe.maxX - inset].map { let p = CGPoint(x: $0, y: y); return (at: p, lit: lit(p)) }
                let c = spots.first { ink.dark && $0.lit.lo > 0.56 } ?? spots.min { ink.cover($0.lit) + 0.0001 < ink.cover($1.lit) }!
                let count = countIn(at: c.at, over: c.lit)
                view.addSublayer(count.pool); view.addSublayer(count.dots.layer)
                counts[i] = count
            }
            let from = stops[stops.count - 1], next = i + 1 < spans.count ? spans[i + 1].start : .infinity
            func stay() {                                                  // no time to go anywhere: set the line here
                let free = (loud ? wides : places).indices.filter { $0 != last }, all = loud ? wides : places
                func cost(_ n: Int) -> Double { let b = patch(stand(block, all[n]), from.pose); return busy.mean(b) + glare.mean(b) * 3 }
                last = free.min { cost($0) < cost($1) } ?? 0
                stops[stops.count - 1].lines = (stops[stops.count - 1].lines.isEmpty ? i : stops[stops.count - 1].lines.lowerBound)..<i + 1
                lines.append((from.pose, all[last], 1))
            }
            var depart: Double, arrive: Double, reach = 1.0
            let cut = loud && !still && from.pose.whole == 0
            if cut {
                guard s.start - from.arrive > 1.9 || !from.cut, next - s.start > 0.9 else { stay(); continue }
                depart = max(s.start - 0.05, from.arrive); arrive = depart
            } else {
                // Not before the last line has been sung, if it can wait.
                let sung = i > 0 ? min(max(spans[i - 1].last + 0.26, min(spans[i - 1].end + 0.1, s.start - 0.5)), s.start) : -.infinity
                let wish = max(s.start - (from.pose.whole > 0 || from.pose.travel != nil ? 1.5 : 0.95), sung)
                depart = i == 0 && s.start < 1.3 ? -10 : max(min(wish, s.start - 0.15), from.arrive + 0.1)
                let late = i > 0 && depart > s.start - 0.34
                if late, depart > s.start - 0.05 || next - s.start < 0.9 { stay(); continue }
                arrive = late ? depart + 0.5 : max(s.start + 0.14, depart + 0.62)
                reach = late ? 0.32 : LyricsEase.clamp((arrive - depart) / 0.95)
            }
            shot = loud && i > 0 && feel.chorus[i - 1] ? shot + 1 : 0
            // (a song with a chorus keeps its wide shots for it, but for a word or two alone)
            let big = !loud && sinceBig >= 3 && (words <= 2 || feel.choruses.isEmpty && (gap > 2.4 && gap < .infinity || sinceBig >= 7))
            sinceBig = big ? 0 : sinceBig + 1
            let spots = loud ? wides : big ? [Place(align: .center, level: 0), Place(align: .center, level: -1), Place(align: .center, level: 1)] + places : places
            var best = -Double.infinity, pose = whole, spot = 0
            for _ in 0..<(big ? 8 : 32) {
                let zoom = big ? CGFloat(r.range(1.04, 1.10)) : loud ? (shot == 0 ? 1.05 : min(CGFloat(r.range(1.06, 1.30)), near)) : min(CGFloat(r.range(1.26, 1.85)), near)
                let tilt = still ? 0 : CGFloat(r.range(0.008, big || loud ? 0.014 : 0.032) * (r.next() < 0.5 ? -1 : 1))
                let h = half(zoom, tilt), m: CGFloat = 0.022
                func pick(_ e: CGFloat) -> CGFloat { e + m >= 0.5 ? 0.5 : CGFloat(r.range(Double(e + m), Double(1 - e - m))) }
                let p = Pose(c: CGPoint(x: pick(h.width), y: pick(h.height)), zoom: zoom, tilt: tilt, aim: middle,
                             drift: still ? .zero : CGPoint(x: CGFloat(r.range(-0.016, 0.016)), y: CGFloat(r.range(-0.012, 0.012))), creep: still ? 0 : loud ? 0.06 : 0.035)
                let sees = busy.mean(CGRect(x: p.c.x - h.width * 0.8, y: p.c.y - h.height * 0.8, width: h.width * 1.6, height: h.height * 1.6))
                var far = 0.0
                if from.pose.whole == 0 {
                    let d = Double(hypot(p.c.x - from.pose.c.x, p.c.y - from.pose.c.y))
                    far = d < 0.12 ? -0.5 : cut ? 0 : -max(d - 0.42 * reach, 0) * 3
                }
                for (n, q) in recent.suffix(3).enumerated() where hypot(p.c.x - q.x, p.c.y - q.y) < 0.25 { far -= 0.24 * Double(n + 1) }
                for (n, at) in spots.enumerated() {
                    // Where the picture is quiet, and dark enough for type (light enough, for dark) as it is.
                    let block = stand(block, at), b = patch(block, p)
                    let lost = glare.mean(patch(block.insetBy(dx: -0.07 * u, dy: -0.07 * u), p))
                    let cost = busy.mean(b) * 2.15 + lost * 9 + 1.2 * LyricsEase.smooth(lost / 0.03) + (big ? (n > 2 ? 0.25 : 0) : n == last ? 0.30 : 0)
                    let score = sees * 1.3 + far + r.next() * 0.10 - cost
                    if score > best { best = score; pose = p; spot = n }
                }
            }
            last = big ? -1 : spot
            recent.append(pose.c)
            stops.append(Stop(depart: depart, arrive: arrive, pose: pose, lines: i..<i + 1, cut: cut))
            // A little smaller, if that keeps it off the brightest part of the picture.
            func over(_ fit: CGFloat) -> Double { glare.mean(patch(stand(fit == 1 ? block : measure(fit), spots[spot]).insetBy(dx: -0.02 * u, dy: -0.02 * u), pose)) }
            let much = over(1), fit = much > 0.004 ? [0.92, 0.84, 0.76].first { over($0) < much * 0.15 } ?? 1 : 1
            lines.append((pose, spots[spot], fit))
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

    /// Where line `i` sits on the picture. It rides along with it, but no further than the edge of the safe area: there it
    /// waits, and the picture goes on behind it.
    private func seat(_ l: CoverLine, _ i: Int) -> CGPoint {
        let (pose, place, _) = lines[i], at = stand(l.size, place), home = onPicture(CGPoint(x: at.midX, y: at.midY), pose)
        let m = type.affineTransform(), c = home.applying(m), k = hypot(m.a, m.b) / pose.zoom, turn = abs(atan2(m.b, m.a) - pose.tilt)
        let w = (l.size.width + l.size.height * turn) * k / 2, h = (l.size.height + l.size.width * turn) * k / 2
        let p = CGPoint(x: 2 * w > safe.width ? safe.midX : min(max(c.x, safe.minX + w), safe.maxX - w), y: 2 * h > safe.height ? safe.midY : min(max(c.y, safe.minY + h), safe.maxY - h))
        return p == c ? home : p.applying(m.inverted())
    }

    /// The part of the picture (its unit square) under `r`.
    private func patch(_ r: CGRect, _ p: Pose) -> CGRect {
        let a = onPicture(CGPoint(x: r.midX, y: r.midY), p), w = r.width / p.zoom / side, h = r.height / p.zoom / side
        return CGRect(x: a.x / side - w / 2, y: a.y / side - h / 2, width: w, height: h)
    }

    // MARK: Lines

    fileprivate override func compose(_ i: Int) -> CoverLine {
        let (pose, place, fit) = lines[i], how = hand(i)
        let l = CoverLine(track.lines[i], voices: feel.voices[i], font: context.font, setting: how.setting, target: how.target * fit, room: how.room, rows: how.rows,
                          align: place.align, next: ink.sung.withAlpha(0.30), now: now(i), scale: context.scale * pose.zoom)
        let at = stand(l.size, place)
        l.block.setAffineTransform(CGAffineTransform(rotationAngle: -pose.tilt).scaledBy(x: 1 / pose.zoom, y: 1 / pose.zoom))
        // A held word takes its light from the picture: each letter the colour of what the camera sees above or below it.
        let seen = half(pose.zoom, pose.tilt), c = kept(pose.c, pose.zoom, pose.tilt), own = now(i)
        for w in l.words where w.voice.held > 0.3 {
            w.inks = { [art, ink] n in
                art.strip(CGRect(x: c.x - seen.width, y: c.y - seen.height, width: 2 * seen.width, height: 2 * seen.height), n).map { c in
                    let top = max(c.r, c.g, c.b, 0.05)
                    return ink.reading(RGBA(c.r / top, c.g / top, c.b / top).mixed(own, 0.35))
                }
            }
        }
        // The picture just under them, printed deeper: under those words it's too bright or too busy for, as far as it is.
        var under = CGRect.null, need = 0.0
        for w in l.words {
            let h = w.layer.bounds.height * w.k, b = patch(CGRect(x: at.minX + w.at.x - w.width / 2, y: at.minY + w.at.y - h / 2, width: w.width, height: h), pose), r = art.range(b)
            let n = LyricsEase.smooth(max(ink.cover(r) * 2.2, (r.hi - r.lo) * 2.8))
            if n > 0.12 { under = under.union(b); need = max(need, n) }
        }
        if under.isNull { under = patch(at, pose) }
        let r = art.range(under), bright = glare(art.over(under, art.luma)), busy = art.over(under, art.detail)
        let lights = LyricsEase.smooth(busy.reduce(0, +) / Double(max(busy.count, 1)) / max(art.detail.max() ?? 1, 0.02) * 4)
        let i = patch(gel, CGSize(width: 1, height: 1), around: under.insetBy(dx: -0.02 * u / side, dy: -0.01 * u / side), soft: (0.08 + 0.12 * (1 - lights) + 0.30 * bright) * u / pose.zoom / side,
                      shade: 0.55 * lights * LyricsEase.smooth((r.hi - r.lo) * 1.7) * (1 - bright))
        let bed = picture(i.image, CGRect(x: i.frame.minX * side, y: i.frame.minY * side, width: i.frame.width * side, height: i.frame.height * side))
        l.shade = (bed, need)
        return l
    }

    fileprivate override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        // Gone before the glide (or the cut) carries them off.
        let off = i < leaves.count ? leaves[i] : .infinity, cut = i + 1 < spans.count && stops.contains { $0.cut && $0.depart == off }
        let gone = 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: min(spans[i].leave, cut ? off - 0.24 : off), cut ? 0.22 : 0.34))
        fade(l.shade!.layer, min(presence(i, at: t, over: 0.25), gone) * l.shade!.opacity)
        fade(l.block, gone)
        let seat = seat(l, i)
        if l.block.position != seat { l.block.position = seat }
        for w in l.words {
            let x = t - w.start + 0.08, held = still ? 0 : w.voice.swell(t)
            fade(w.layer, LyricsEase.smooth(LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.16)))
            guard x > 0 else { continue }
            l.light(w, at: t, ink)
            guard !still else { continue }
            let k = CGFloat(LyricsEase.spring(x, response: 0.46, damping: 0.82))
            w.pose(CGPoint(x: w.at.x, y: w.at.y - (1 - k) * 0.05 * u), scale: (0.92 + 0.08 * k) * w.grown(0.03 * CGFloat(held)))
        }
    }

    // MARK: Each frame

    /// How much closer the camera has come over the notes held in this framing: it keeps coming while they last, and stays.
    private func pushed(_ s: Stop, at t: Double) -> CGFloat {
        var k = 0.0
        for i in s.lines { for v in feel.voices[i] where v.held > 0.15 && t > v.start {
            let d = v.end - v.start, x = min(t - v.start, d + 0.6)
            k += v.held * 0.040 * min(d, 5) * LyricsEase.smooth(x / (d + 0.6))
        } }
        return CGFloat(1 + min(k, 0.24))
    }

    override func render(at t: Double) {
        renderFrame(at: t)
        var lo = 0, hi = stops.count
        while lo < hi { let m = (lo + hi) / 2; if stops[m].depart <= t { lo = m + 1 } else { hi = m } }
        let s = stops[max(lo - 1, 0)]
        func framed(_ s: Stop) -> Pose { still ? s.pose : s.pose.at(t - s.arrive) }
        var p = framed(s), x = 1.0, push = still ? 1 : pushed(s, at: t)
        if lo > 1, !s.cut {
            let from = stops[lo - 2], a = framed(from)
            x = LyricsEase.clamp((t - s.depart) / max(s.arrive - s.depart, 0.01))
            let k = x * x * x * (x * (6 * x - 15) + 10)
            if still { p = k < 0.5 ? a : p; x = k } else {
                let travel = Double(hypot(p.c.x - a.c.x, p.c.y - a.c.y))
                p = a.to(p, CGFloat(k))
                push = pushed(from, at: t) + (push - pushed(from, at: t)) * CGFloat(k)
                // Up and over, when it's far.
                if s.pose.whole + from.pose.whole == 0 { p.zoom = max(p.zoom * CGFloat(1 - 0.45 * travel * sin(k * .pi)), min(p.zoom, 1.04)) }
            }
        }
        if still { fade(veil, 1 - abs(2 * x - 1)) }
        if let title { fade(title, LyricsEase.smooth((Double(p.whole) - 0.7) / 0.3)) }
        func seen(_ zoom: CGFloat) -> CGAffineTransform {
            let c = kept(p.c, zoom, p.tilt)
            return CGAffineTransform(translationX: p.aim.x, y: p.aim.y).rotated(by: p.tilt).scaledBy(x: zoom, y: zoom).translatedBy(x: -c.x * side, y: -c.y * side)
        }
        // (the words keep their size and their distance as the picture comes on behind them)
        let near = seen(p.zoom * push)
        world.setAffineTransform(near); beds.setAffineTransform(near)
        type.setAffineTransform(push == 1 ? near : seen(p.zoom))
        fade(bloom, (0.42 * feel.lift(at: t) + (still ? 0 : 0.5 * swell(at: t).amount)) * Double(1 - p.whole))
        if !counts.isEmpty {
            let r = feel.rest(at: t)
            for (n, c) in counts {
                c.dots.pose(r?.next == n ? r : nil, at: t)
                fade(c.pool, Double(c.dots.layer.opacity) * c.shaded)
            }
        }
        renderLines(at: t)
    }

    fileprivate override func staged(_ l: CoverLine, _ on: Bool) {
        if on { beds.addSublayer(l.shade!.layer) } else { l.shade!.layer.removeFromSuperlayer() }
    }
}
