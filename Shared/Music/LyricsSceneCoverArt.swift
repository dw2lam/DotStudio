//  LyricsSceneCoverArt.swift — the song's cover, prepared for the lyrics styles that show it full screen
//  (LyricsSceneCover has what else they share).
//
//  Every blur is rendered ONCE, with Core Image, into a small bitmap whose fall-off is baked into
//  its alpha (CoverArt); a frame only moves, scales and fades plain layers. Covers are small
//  (640–1400 px) beside a display, so the picture is never shown large, sharp and still: it is
//  resampled and sharpened once, kept moving, and melted into its own blur.
//
//  Words read on any cover because what's under them is the picture itself printed deeper
//  (CoverArt.toned): what's too bright for type comes down as more of its own colour, never as
//  grey, and what was dark enough already stays as it is.

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import QuartzCore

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
final class CoverArt {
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

extension RGBA {
    func withAlpha(_ a: Double) -> RGBA { RGBA(r, g, b, a) }
    /// Relative luminance.
    var light: Double { 0.2126 * pow(r, 2.2) + 0.7152 * pow(g, 2.2) + 0.0722 * pow(b, 2.2) }
}
