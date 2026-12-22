//  LyricsSceneSkyPaint.swift — what the Sky style is painted with (LyricsSceneSky has the style).

import AppKit
import QuartzCore
import Accelerate

private typealias E = LyricsEase

/// The sky's pictures: its air, its clouds and its light, each painted once.
enum SkyPaint {
    typealias Lab = SIMD3<Double>
    /// A cloud as two planes: how much of it there is, and how much light it takes.
    struct Mask { var w: Int, h: Int, a: [Float], l: [Float], lap = 0 }
    struct Tones { var lit: RGBA, mid: RGBA, shade: RGBA }

    // Colour, in OKLab: even steps of lightness whatever the cover's hue.

    static func lab(_ c: RGBA) -> Lab {
        func f(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let r = f(c.r), g = f(c.g), b = f(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b), s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return Lab(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func rgb(_ c: Lab) -> RGBA {
        let l = pow(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, 3), m = pow(c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, 3), s = pow(c.x - 0.0894841775 * c.y - 1.2914855480 * c.z, 3)
        func f(_ x: Double) -> Double { let k = min(max(x, 0), 1); return k <= 0.0031308 ? 12.92 * k : 1.055 * pow(k, 1 / 2.4) - 0.055 }
        return RGBA(f(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), f(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s), f(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }

    static func shine(_ c: RGBA) -> Double {
        func f(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b)
    }

    /// The sky's colours for a song, kept so its words read on them.
    struct Light {
        /// Top, middle, low and horizon, for early light, day and dusk.
        let air: [[Lab]]
        private let tones: [[Lab]]
        let text: RGBA, sun: RGBA, deep: RGBA, dim: RGBA, quiet: RGBA, bird: RGBA
        /// The cloud a line has behind it over the desktop.
        let shelter: Tones
        /// Dark words, on a pale sky.
        let pale: Bool
        private let ground: Double

        init(_ c: LyricsColors) {
            text = c.text
            let y = SkyPaint.shine(c.text)
            let pale = y < 0.18
            self.pale = pale
            // As light as the words allow.
            let k = pale ? 1 : min(max(cbrt(max((y + 0.05) / (y < 0.5 ? 3.4 : 4.2) - 0.05, 0.02)) / 0.60, 0.42), 1)
            let dusky = pale ? 1 : 1 - 0.6 * (1 - k)
            // Hues mix the way a sunset does, from blue through violet and pink to gold, and never through green.
            func way(_ parts: [(Double, Double)], _ chroma: Double, _ l: Double) -> Lab {
                let a = parts.reduce(0) { $0 + $1.0 * $1.1 } / parts.reduce(0) { $0 + $1.1 } * .pi / 180
                return Lab(l, cos(a) * chroma * dusky, sin(a) * chroma * dusky)
            }
            func hue(_ c: RGBA, or plain: Double) -> Double {
                let v = SkyPaint.lab(c), a = atan2(v.z, v.y) * 180 / .pi
                guard (v.y * v.y + v.z * v.z).squareRoot() > 0.03 else { return plain }
                // A green cover gives an aqua sky, a yellow one gold.
                return a > 116 ? max(a - 360, -250) < -168 ? -168 : a - 360 : min(a, 74)
            }
            // The cover's two colours, against the blue and the peach every sky has.
            let blue = -106.0, peach = 42.0, one = hue(c.highlight, or: 30), two = c.accent.map { hue($0, or: one) } ?? one * 0.7 + (one < -60 ? -20 : -4)
            func at(_ l: Double, _ up: Double) -> Double { pale ? up : l * k }
            let early = [way([(blue, 0.84), (one, 0.16)], 0.092, at(0.485, 0.80)), way([(blue, 0.62), (one, 0.27), (two, 0.11)], 0.080, at(0.590, 0.87)),
                         way([(one, 0.50), (peach, 0.30), (blue, 0.20)], 0.074, at(0.765, 0.91)), way([(one, 0.45), (peach, 0.55)], 0.072, at(0.895, 0.945))]
            let day = [way([(blue, 0.94), (one, 0.06)], 0.105, at(0.485, 0.80)), way([(blue, 0.88), (one, 0.12)], 0.092, at(0.600, 0.87)),
                       way([(blue, 0.62), (one, 0.30), (two, 0.08)], 0.066, at(0.755, 0.92)), way([(one, 0.50), (blue, 0.20), (peach, 0.30)], 0.050, at(0.895, 0.955))]
            let dusk = [way([(blue, 0.82), (two, 0.18)], 0.085, at(0.290, 0.74)), way([(blue, 0.56), (two, 0.34), (one, 0.10)], 0.098, at(0.440, 0.82)),
                        way([(two, 0.55), (one, 0.30), (peach, 0.15)], 0.108, at(0.635, 0.88)), way([(one, 0.55), (two, 0.20), (peach, 0.25)], 0.100, at(0.790, 0.92))]
            air = [early, day, dusk]
            tones = [early, day, dusk].enumerated().map { i, a in
                let low = a[3], over = a[1], l = [[0.930, 0.785, 0.625], [0.965, 0.850, 0.705], [0.850, 0.640, 0.455]][i], ch = [[0.035, 0.060, 0.070], [0.014, 0.034, 0.052], [0.062, 0.088, 0.088]][i]
                let up = [[0.985, 0.950, 0.895], [0.990, 0.962, 0.915], [0.975, 0.925, 0.860]][i]
                func angle(_ v: Lab) -> Double { let a = atan2(v.z, v.y) * 180 / .pi; return a > 116 ? a - 360 : a }
                let h = (angle(low), angle(over))
                return [way([(h.0, 1)], ch[0], at(l[0], up[0])), way([(h.0, 0.62), (h.1, 0.38)], ch[1], at(l[1], up[1])), way([(h.1, 0.75), (h.0, 0.25)], ch[2], at(l[2], up[2]))]
            }
            ground = (SkyPaint.shine(SkyPaint.rgb(day[1])) + SkyPaint.shine(SkyPaint.rgb(day[2]))) / 2
            sun = SkyPaint.rgb(way([(one, 0.45), (peach, 0.55)], pale ? 0.03 : 0.075, pale ? 0.99 : 0.93 * (0.45 + 0.55 * k)))
            deep = pale ? SkyPaint.rgb(Lab(0.97, early[1].y * 0.3, early[1].z * 0.3)) : SkyPaint.rgb(Lab(0.36 * k, day[0].y, day[0].z))
            dim = SkyPaint.rgb(pale ? Lab(0.74, day[1].y, day[1].z) : Lab(0.42 * k, day[1].y, day[1].z))
            quiet = c.text.mixed(SkyPaint.rgb(day[1]), 0.24)
            shelter = pale ? Tones(lit: SkyPaint.rgb(Lab(0.985, 0, 0)), mid: SkyPaint.rgb(early[1]), shade: SkyPaint.rgb(day[0]))
                : Tones(lit: SkyPaint.rgb(Lab(0.60 * k, early[1].y, early[1].z)), mid: SkyPaint.rgb(Lab(0.47 * k, day[0].y * 0.9, day[0].z * 0.9)), shade: SkyPaint.rgb(Lab(0.38 * k, day[0].y * 0.8, day[0].z * 0.8)))
            bird = SkyPaint.rgb(pale ? Lab(0.55, day[0].y, day[0].z) : Lab(0.30 * k, dusk[1].y * 0.7, dusk[1].z * 0.7))
        }

        /// A colour moved towards white (or black, on a pale sky) until it reads against the sky.
        func reads(_ c: RGBA) -> RGBA {
            var out = c
            for _ in 0..<20 {
                let y = SkyPaint.shine(out)
                if pale ? (ground + 0.05) / (y + 0.05) >= 3.4 : (y + 0.05) / (ground + 0.05) >= 2.5 { break }
                out = out.mixed(pale ? .black : RGBA(1, 1, 1), 0.08)
            }
            return out
        }

        /// The clouds' colours `part` of the way through the song; the far ones fade into the air.
        func cloud(_ part: Double, depth: Int = 1) -> Tones {
            let x = min(max(part, 0), 1) * 2, i = min(Int(x), 1), k = x - Double(i)
            let t = (0..<3).map { j -> RGBA in
                let c = tones[i][j] + (tones[i + 1][j] - tones[i][j]) * k, haze = air[i][2] + (air[i + 1][2] - air[i][2]) * k
                return SkyPaint.rgb(c + (haze - c) * [0.42, 0.16, 0][depth])
            }
            return Tones(lit: t[0], mid: t[1], shade: t[2])
        }
    }

    // Noise and randomness

    /// Smooth noise, 0…1, that comes round every `period` cells in x.
    struct Noise {
        private let p: [Float]
        init(_ seed: UInt64) { var r = LyricsSeed(seed); p = (0..<4096).map { _ in Float(r.next()) } }
        func at(_ x: Float, _ y: Float, _ period: Int) -> Float {
            let xf = x.rounded(.down), yf = y.rounded(.down)
            var fx = x - xf, fy = y - yf
            fx = fx * fx * fx * (fx * (fx * 6 - 15) + 10); fy = fy * fy * fy * (fy * (fy * 6 - 15) + 10)
            var a = Int(xf) % period; if a < 0 { a += period }
            let b = a + 1 == period ? 0 : a + 1, y0 = Int(yf) &* 57, y1 = y0 &+ 57
            func v(_ i: Int, _ j: Int) -> Float { p[(i &* 13 &+ j &* 7) & 4095] }
            let t = v(a, y0) + (v(b, y0) - v(a, y0)) * fx, u = v(a, y1) + (v(b, y1) - v(a, y1)) * fx
            return t + (u - t) * fy
        }
    }

    struct Puff { var x: Float, y: Float, r: Float, k: Float }

    /// Heaps of soft puffs on a bed of them, wide enough to go round, with `lap` pixels over that the next copy fades in on.
    static func bank(_ w: Int, _ h: Int, seed: UInt64, heaps: Int, top: Float, puff: Float, bed: Int) -> Mask {
        var r = LyricsSeed(seed, 5), ps: [Puff] = []
        let W = Float(w), H = Float(h), step = W / Float(heaps)
        func f(_ a: Double, _ b: Double) -> Float { Float(r.range(a, b)) }
        for row in 0..<bed { for i in 0..<heaps * 5 { ps.append(Puff(x: (Float(i) + f(-0.3, 0.3)) * step / 5, y: H * top * (f(0.05, 0.30) + 0.12 * Float(row)), r: H * puff * f(0.8, 1.15), k: 0.8)) } }
        for i in 0..<heaps {
            let x = (Float(i) + 0.5 + f(-0.28, 0.28)) * step
            heap(&ps, &r, x: x, tall: H * top * f(bed > 1 ? 0.70 : 0.55, 1), wide: step * f(0.46, 0.74), radius: H * puff, count: 40)
        }
        return painted(ps, w, h, top: H * top, seed: seed, cells: max(heaps * 4, 4), foot: 1, lap: min(Int(0.10 * W), w / 4))
    }

    /// Small clouds on their own.
    static func lone(seed: UInt64, low: Bool) -> [Mask] {
        let w = 440, h = 180
        var out = [Mask?](repeating: nil, count: 5)
        out.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: 5) { i in
                var r = LyricsSeed(seed, 40 + i), ps: [Puff] = []
                let W = Float(w), H = Float(h)
                func f(_ a: Double, _ b: Double) -> Float { Float(r.range(a, b)) }
                for j in 0..<30 { let x = (Float(j) + f(0, 1)) / 15 - 1; ps.append(Puff(x: W * (0.5 + 0.36 * x), y: H * f(0.30, 0.38), r: H * 0.21 * (1 - 0.70 * x * x), k: 0.60 * (1 - 0.55 * x * x))) }
                // (Behind a line over the desktop: long and even, so every word has cloud behind it.)
                if low { for j in 0..<6 { heap(&ps, &r, x: W * (0.29 + 0.084 * Float(j) + f(-0.02, 0.02)), tall: H * f(0.22, 0.30) * (j == 0 || j == 5 ? 0.55 : 1), wide: W * f(0.06, 0.09), radius: H * (j == 0 || j == 5 ? 0.20 : 0.25), count: 12, base: H * 0.27) } }
                else { for j in 0..<3 { heap(&ps, &r, x: W * (0.36 + 0.14 * Float(j) + f(-0.05, 0.05)), tall: H * f(0.16, 0.42), wide: W * f(0.12, 0.20), radius: H * 0.24, count: 16, base: H * 0.27) } }
                out[i] = painted(ps, w, h, top: H * 0.84, seed: seed &+ UInt64(i), cells: 9, foot: 0.86, lap: 0)
            }
        }
        return out.map { $0! }
    }

    private static func heap(_ ps: inout [Puff], _ r: inout LyricsSeed, x: Float, tall: Float, wide: Float, radius: Float, count: Int, base: Float = 0) {
        for _ in 0..<count {
            let u = Float(r.range(-1, 1)), roof = tall * pow(max(1 - u * u, 0), 0.62), y = roof * pow(Float(r.next()), 0.55)
            ps.append(Puff(x: x + u * wide, y: base + y, r: radius * (1 - 0.34 * y / max(tall, 1) * Float(r.range(0.6, 1))) * Float(r.range(0.70, 1.05)), k: 0.9))
        }
    }

    /// The puffs back to front, each lit from above on its own round side; then drawn out a little by a slow wind.
    private static func painted(_ puffs: [Puff], _ w: Int, _ h: Int, top: Float, seed: UInt64, cells: Int, foot: Float, lap: Int) -> Mask {
        let ps = puffs.sorted { $0.y > $1.y }, H = Float(h), round = lap > 0
        var A = [Float](repeating: 0, count: w * h), L = A
        A.withUnsafeMutableBufferPointer { A in L.withUnsafeMutableBufferPointer { L in
            for p in ps {
                let R = p.r * 1.35, hi = p.y / top, y0 = max(Int(H - p.y - R), 0), y1 = min(Int(H - p.y + R) + 1, h)
                guard y0 < y1 else { continue }
                for y in y0..<y1 {
                    let dy = (H - Float(y)) - p.y, half = (max(R * R - dy * dy, 0)).squareRoot()
                    var x0 = Int(p.x - half), x1 = Int(p.x + half)
                    if !round { x0 = max(x0, 0); x1 = min(x1, w - 1) }
                    guard x0 <= x1 else { continue }
                    for X in x0...x1 {
                        let dx = Float(X) - p.x, q = max(1 - (dx * dx + dy * dy) / (R * R), 0), a = q * q * (3 - 2 * q) * p.k
                        let lit: Float = 0.5 + 0.625 * (dx * 0.507 + dy * 0.862) / R
                        let bright: Float = -0.06 + 0.92 * lit * (0.55 + 0.45 * hi) + 0.24 * hi, l = min(max(bright, 0.17), 1)
                        var x = X % w; if x < 0 { x += w }
                        let i = y * w + x
                        A[i] = a + A[i] * (1 - a); L[i] = l * a + L[i] * (1 - a)
                    }
                }
            }
        } }
        let wide = w + lap, n = Noise(seed), scale = Float(cells) / Float(w)
        var a = [Float](repeating: 0, count: wide * h), l = a
        a.withUnsafeMutableBufferPointer { a in l.withUnsafeMutableBufferPointer { l in A.withUnsafeBufferPointer { A in L.withUnsafeBufferPointer { L in
            nonisolated(unsafe) let a = a, l = l, A = A, L = L
            DispatchQueue.concurrentPerform(iterations: (h + 15) / 16) { band in
                for y in band * 16..<min(band * 16 + 16, h) {
                    let v = Float(y) / H, thin = 1 - min(max((v - (foot < 1 ? foot - 0.30 : 0.90)) / (foot < 1 ? 0.30 : 0.10), 0), 1)
                    for x in 0..<wide {
                        let X = Float(x) * scale, Y = Float(y) * scale
                        var sx: Float = (n.at(X, Y, cells) - 0.5) * (round ? 0.13 : 0.30)
                        sx += (n.at(X * 2, Y * 2 + 60, cells * 2) - 0.5) * 0.12
                        sx += (n.at(X * 4, Y * 4 + 130, cells * 4) - 0.5) * (round ? 0.08 : 0.07)
                        var sy: Float = (n.at(X, Y + 77, cells) - 0.5) * 0.10
                        sy += (n.at(X * 2, Y * 2 + 11, cells * 2) - 0.5) * 0.09
                        sy += (n.at(X * 4, Y * 4 + 190, cells * 4) - 0.5) * (round ? 0.06 : 0.05)
                        let px = Float(x) + sx * H * 0.5, py = min(max(Float(y) + sy * H * 0.5, 0), H - 2), xf = px.rounded(.down), yf = py.rounded(.down), kx = px - xf, ky = py - yf
                        var i0 = Int(xf), i1 = i0 + 1
                        if round { i0 = (i0 % w + w) % w; i1 = (i1 % w + w) % w } else { i0 = min(max(i0, 0), w - 1); i1 = min(max(i1, 0), w - 1) }
                        let r0 = Int(yf) * w, r1 = r0 + w
                        func between(_ m: UnsafeBufferPointer<Float>) -> Float {
                            let up: Float = m[r0 + i0] * (1 - kx) + m[r0 + i1] * kx
                            let down: Float = m[r1 + i0] * (1 - kx) + m[r1 + i1] * kx
                            return up * (1 - ky) + down * ky
                        }
                        let p = between(A), q = between(L)
                        // One copy fades in over the last one's end before that goes: no seam.
                        var side: Float = 1
                        if round { side = min(Float(x) / (Float(lap) * 0.5), min((Float(wide - x)) / (Float(lap) * 0.5), 1)); side = side * side * (3 - 2 * side) }
                        a[y * wide + x] = p * thin * thin * (3 - 2 * thin) * side
                        l[y * wide + x] = p > 0.001 ? min(q / p, 1) : 0
                    }
                }
            }
        } } } }
        // (small clouds are looked at closer: softer still)
        if !round { soften(&a, wide, h, 5); soften(&l, wide, h, 3) }
        return Mask(w: wide, h: h, a: a, l: l, lap: lap)
    }

    private static func soften(_ v: inout [Float], _ w: Int, _ h: Int, _ side: UInt32) {
        var t = v
        v.withUnsafeMutableBytes { a in t.withUnsafeMutableBytes { b in
            var one = vImage_Buffer(data: a.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4), two = vImage_Buffer(data: b.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            let k = [Float](repeating: 1 / Float(side), count: Int(side))
            for _ in 0..<2 {
                vImageConvolve_PlanarF(&one, &two, nil, 0, 0, k, 1, side, 0, vImage_Flags(kvImageEdgeExtend))
                vImageConvolve_PlanarF(&two, &one, nil, 0, 0, k, side, 1, 0, vImage_Flags(kvImageEdgeExtend))
            }
        } }
    }

    // Pictures

    private static func picture(_ w: Int, _ h: Int, _ fill: (UnsafeMutableBufferPointer<UInt8>) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        fill(UnsafeMutableBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        return c.makeImage()
    }

    private static func vector(_ c: RGBA) -> SIMD3<Float> { SIMD3(Float(c.r), Float(c.g), Float(c.b)) }

    /// A cloud in three tones: its shade, its body and where the light falls.
    static func tint(_ m: Mask, _ t: Tones, _ strength: Float) -> CGImage? {
        let lit = vector(t.lit), mid = vector(t.mid), shade = vector(t.shade)
        let ramp = (0..<256).map { i -> SIMD3<Float> in let l = Float(i) / 255; return (l > 0.5 ? mid + (lit - mid) * (l - 0.5) * 2 : shade + (mid - shade) * l * 2) * 255 }
        return picture(m.w, m.h) { px in
            m.a.withUnsafeBufferPointer { a in m.l.withUnsafeBufferPointer { l in ramp.withUnsafeBufferPointer { ramp in
                for i in 0..<m.w * m.h where a[i] > 0.002 {
                    let k = a[i] * strength, c = ramp[Int(l[i] * 255)] * k + 0.5
                    px[i * 4] = UInt8(c.x); px[i * 4 + 1] = UInt8(c.y); px[i * 4 + 2] = UInt8(c.z); px[i * 4 + 3] = UInt8(k * 255 + 0.5)
                }
            } } }
        }
    }

    /// The light alone, along the tops, for when the sun comes through.
    static func rim(_ m: Mask, _ c: RGBA) -> CGImage? {
        let v = vector(c) * 255
        return picture(m.w, m.h) { px in
            for i in 0..<m.w * m.h where m.a[i] > 0.002 {
                let l = min(max((m.l[i] - 0.42) / 0.50, 0), 1), k = m.a[i] * l * l * (3 - 2 * l), p = v * k + 0.5
                px[i * 4] = UInt8(p.x); px[i * 4 + 1] = UInt8(p.y); px[i * 4 + 2] = UInt8(p.z); px[i * 4 + 3] = UInt8(k * 255 + 0.5)
            }
        }
    }

    /// The air itself, top to horizon. Rounded up or down at random, by less than one step of brightness: no bands, and nothing to see.
    static func air(_ light: Light, key: Int, seed: UInt64) -> CGImage? {
        let w = 160, h = 720, stops = light.air[key], at = [0, 0.46, 0.72, 1.0]
        var s = seed | 1
        let rows = (0..<h).map { y -> SIMD3<Float> in
            let v = Double(y) / Double(h - 1), i = v < at[1] ? 0 : v < at[2] ? 1 : 2, d = at[i + 1] - at[i], k = (v - at[i]) / d
            func slope(_ j: Int) -> Lab { j == 0 ? (stops[1] - stops[0]) / (at[1] - at[0]) : j == 3 ? (stops[3] - stops[2]) / (at[3] - at[2]) : (stops[j + 1] - stops[j - 1]) / (at[j + 1] - at[j - 1]) }
            let k2 = k * k, k3 = k2 * k, h00 = 2 * k3 - 3 * k2 + 1, h10 = k3 - 2 * k2 + k, h01 = 3 * k2 - 2 * k3, h11 = k3 - k2
            let c = stops[i] * h00 + slope(i) * (h10 * d) + stops[i + 1] * h01 + slope(i + 1) * (h11 * d)
            return vector(rgb(c)) * 255
        }
        return picture(w, h) { px in
            for y in 0..<h { for x in 0..<w {
                s ^= s << 13; s ^= s >> 7; s ^= s << 17
                let n = SIMD3<Float>(Float(s & 255), Float(s >> 8 & 255), Float(s >> 16 & 255)) / 256, c = rows[y] + n, i = (y * w + x) * 4
                px[i] = UInt8(min(c.x, 255)); px[i + 1] = UInt8(min(c.y, 255)); px[i + 2] = UInt8(min(c.z, 255)); px[i + 3] = 255
            } }
        }
    }

    /// A round light with no edge.
    static func glow(_ c: RGBA) -> CGImage? {
        let n = 256, v = vector(c) * 255
        return picture(n, n) { px in
            for y in 0..<n { for x in 0..<n {
                let dx = (Float(x) + 0.5) / Float(n) * 2 - 1, dy = (Float(y) + 0.5) / Float(n) * 2 - 1, d = min((dx * dx + dy * dy).squareRoot(), 1)
                let q = 1 - d, k = (0.62 * q * q * q + 0.38 * pow(q, 9)) * 1.0, p = v * k + 0.5, i = (y * n + x) * 4
                px[i] = UInt8(p.x); px[i + 1] = UInt8(p.y); px[i + 2] = UInt8(p.z); px[i + 3] = UInt8(k * 255 + 0.5)
            } }
        }
    }

    /// A breath of vapour: long, thin and with no shape of its own.
    static func wisp(_ c: RGBA, seed: UInt64) -> CGImage? {
        let w = 192, h = 96, v = vector(c) * 255, n = Noise(seed &+ 3)
        return picture(w, h) { px in
            for y in 0..<h { for x in 0..<w {
                let X = (Float(x) + 0.5) / Float(w) * 2 - 1, Y = (Float(y) + 0.5) / Float(h) * 2 - 1
                let wave = (n.at(X * 2.2 + 5, Y * 1.2 + 3, 512) - 0.5) * 0.55, thick = 0.45 + 0.9 * n.at(X * 3 + 20, Y * 2.4 + 9, 512)
                let d = X * X + (Y + wave * (1 - X * X)) * (Y + wave * (1 - X * X)) * 2.2, q = max(1 - d, 0), rim = max(1 - Y * Y, 0), k = min(q * q * thick * rim, 1), p = v * k + 0.5, i = (y * w + x) * 4
                px[i] = UInt8(p.x); px[i + 1] = UInt8(p.y); px[i + 2] = UInt8(p.z); px[i + 3] = UInt8(k * 255 + 0.5)
            } }
        }
    }

    /// Broad, faint beams, upwards out of the bank.
    static func rays(_ c: RGBA, seed: UInt64) -> CGImage? {
        let n = 320, v = vector(c) * 255
        var r = LyricsSeed(seed, 9)
        var beams: [(at: Float, wide: Float, strong: Float)] = []
        for i in 0..<8 {
            let place: Double = Double(i) + 0.5 + r.range(-0.28, 0.28)
            let at = Float(0.16 + 0.68 * place / 8), wide = Float(r.range(0.018, 0.040)), strong = Float(r.range(0.45, 1))
            beams.append((at: at, wide: wide, strong: strong))
        }
        return picture(n, n) { px in
            for y in 0..<n / 2 { for x in 0..<n {
                let dx = (Float(x) + 0.5) / Float(n) * 2 - 1, dy = 1 - (Float(y) + 0.5) / Float(n) * 2, d = (dx * dx + dy * dy).squareRoot()
                guard d < 1, d > 0.01 else { continue }
                let a: Float = atan2(dy, dx) / Float.pi
                var beam: Float = 0
                for b in beams {
                    let off: Float = b.at - a, spread: Float = 2 * b.wide * b.wide
                    beam += b.strong * exp(-off * off / spread)
                }
                let q = 1 - d, k = 0.26 * min(beam, 1) * q * min(d / 0.22, 1), p = v * k + 0.5, i = (y * n + x) * 4
                px[i] = UInt8(p.x); px[i + 1] = UInt8(p.y); px[i + 2] = UInt8(p.z); px[i + 3] = UInt8(k * 255 + 0.5)
            } }
        }
    }

    static let dot: CGImage? = {
        let n = 32
        return picture(n, n) { px in
            for y in 0..<n { for x in 0..<n {
                let dx = (Float(x) + 0.5) / Float(n) * 2 - 1, dy = (Float(y) + 0.5) / Float(n) * 2 - 1, q = max(1 - (dx * dx + dy * dy).squareRoot(), 0), k = min(q * q * 1.7, 1), b = UInt8(k * 255 + 0.5)
                for j in 0..<4 { px[(y * n + x) * 4 + j] = b }
            } }
        }
    }()

    /// A bird far off: two wings and nothing else.
    static func bird(_ r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -r, y: 0.10 * r))
        p.addQuadCurve(to: .zero, control: CGPoint(x: -0.45 * r, y: 0.62 * r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0.10 * r), control: CGPoint(x: 0.45 * r, y: 0.62 * r))
        return p
    }

    /// A word out of focus, in one colour, at no more pixels than the blur leaves anything to see in.
    static func blur(_ path: CGPath, box: CGRect, radius r: CGFloat, color: RGBA, gain: Double) -> (image: CGImage, box: CGRect)? {
        let k = min(3.2 / max(r, 0.01), 4), pad = 3.1 * r, b = box.union(path.isEmpty ? box : path.boundingBoxOfPath).insetBy(dx: -pad, dy: -pad), w = Int((b.width * k).rounded(.up)), h = Int((b.height * k).rounded(.up))
        guard w > 0, h > 0, w < 4000, h < 4000, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        g.scaleBy(x: k, y: k); g.translateBy(x: -b.minX, y: -b.minY)
        g.setFillColor(CGColor(gray: 1, alpha: 1)); g.addPath(path); g.fillPath()
        var tmp = [UInt8](repeating: 0, count: w * h)
        let side = UInt32(max(Int((4 * Double(r * k) * Double(r * k) + 1).squareRoot()) | 1, 3))
        tmp.withUnsafeMutableBytes { t in
            var one = vImage_Buffer(data: g.data!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w), two = vImage_Buffer(data: t.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            vImageBoxConvolve_Planar8(&one, &two, nil, 0, 0, side, side, 0, vImage_Flags(kvImageEdgeExtend))
            vImageBoxConvolve_Planar8(&two, &one, nil, 0, 0, side, side, 0, vImage_Flags(kvImageEdgeExtend))
            vImageBoxConvolve_Planar8(&one, &two, nil, 0, 0, side, side, 0, vImage_Flags(kvImageEdgeExtend))
        }
        let v = vector(color) * 255, gain = Float(gain)
        guard let i = picture(w, h, { px in
            for j in 0..<w * h where tmp[j] > 0 {
                let a = min(Float(tmp[j]) / 255 * gain, 1), p = v * a + 0.5
                px[j * 4] = UInt8(p.x); px[j * 4 + 1] = UInt8(p.y); px[j * 4 + 2] = UInt8(p.z); px[j * 4 + 3] = UInt8(a * 255 + 0.5)
            }
        }) else { return nil }
        return (i, CGRect(x: b.minX, y: b.minY, width: CGFloat(w) / k, height: CGFloat(h) / k))
    }
}
