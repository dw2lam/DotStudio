//  MusicPalette.swift — a cover's colours.

import CoreGraphics
import Foundation

/// 3–5 dominant artwork colours, brightest-first, that keep the cover's vivid accents:
/// k-means (k = 5, k-means++ seeding with a deterministic per-image seed) in Oklab on a 64 px
/// thumbnail, with points weighted by chroma so saturated regions pull their own centre;
/// each cluster is then represented by its most colourful members (the mean of its top
/// chroma quartile+) rather than its plain mean — a plain mean blends an azure sky with the
/// greys beside it into slate. Tiny clusters dropped, near duplicates merged; padded with
/// lighter/darker variants when the cover is near-monochrome.
enum MusicPalette {
    struct Lab { var l: Double, a: Double, b: Double }

    /// Weight of a point in k-means: 1 for a neutral pixel, up to ~3 for a fully vivid one.
    static let chromaWeight = 6.0
    /// Members at or above this chroma percentile (within their cluster) represent it.
    static let representativePercentile = 0.7

    static func extract(from image: CGImage, maxColors: Int = 5) -> [RGBA] {
        let side = 64
        guard let px = MusicArtImage.rgba(image, side: side) else { return [] }
        var points: [Lab] = []
        points.reserveCapacity(side * side)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.5 else { continue }
            // Un-premultiply.
            let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
            points.append(oklab(r: min(1, r), g: min(1, g), b: min(1, b)))
            seed = (seed ^ UInt64(px[i]) ^ (UInt64(px[i + 1]) << 8) ^ (UInt64(px[i + 2]) << 16)) &* 0x100_0000_01b3
        }
        guard !points.isEmpty else { return [] }
        let weights = points.map { 1 + chromaWeight * chroma($0) }
        let (centers, assign) = kMeans(points, weights: weights, k: min(maxColors, points.count), seed: seed)
        // Represent each cluster by its colourful members; weight = share of pixels.
        var members = [[Int]](repeating: [], count: centers.count)
        for (i, a) in assign.enumerated() { members[a].append(i) }
        var clusters: [(c: Lab, weight: Double)] = []
        for m in members where !m.isEmpty {
            let sorted = m.sorted { chroma(points[$0]) < chroma(points[$1]) }
            let top = sorted[min(sorted.count - 1, Int(Double(sorted.count) * representativePercentile))...]
            var sum = Lab(l: 0, a: 0, b: 0)
            for i in top { sum.l += points[i].l; sum.a += points[i].a; sum.b += points[i].b }
            let n = Double(top.count)
            clusters.append((Lab(l: sum.l / n, a: sum.a / n, b: sum.b / n), Double(m.count)))
        }
        let total = Double(points.count)
        // Drop specks (<2.5 %) as long as three colours remain.
        clusters.sort { $0.weight > $1.weight }
        while clusters.count > 3, let last = clusters.last, last.weight / total < 0.025 { clusters.removeLast() }
        // Merge near-duplicates (ΔE_ok < 0.06): keep the more colourful one's hue.
        var merged: [(c: Lab, weight: Double)] = []
        for cl in clusters {
            if let i = merged.firstIndex(where: { distance($0.c, cl.c) < 0.06 }) {
                let w = merged[i].weight + cl.weight
                merged[i] = (chroma(cl.c) > chroma(merged[i].c) ? cl.c : merged[i].c, w)
            } else {
                merged.append(cl)
            }
        }
        var labs = merged.map(\.c)
        // Near-monochrome cover: add lighter / darker variants of the dominant colour.
        if let base = merged.max(by: { $0.weight < $1.weight })?.c {
            var step = 1.0
            while labs.count < 3 {
                let dl = 0.16 * step * (labs.count % 2 == 1 ? 1 : -1)
                var v = base
                v.l = min(0.97, max(0.06, base.l + dl))
                if labs.contains(where: { distance($0, v) < 0.03 }) { v.l = min(0.97, max(0.06, base.l - dl)) }
                labs.append(v)
                step += 0.5
            }
        }
        return labs.sorted { $0.l > $1.l }.prefix(maxColors).map { lab in
            let (r, g, b) = srgb(lab)
            return RGBA(round4(r), round4(g), round4(b), 1)
        }
    }

    /// Weighted k-means (k-means++ seeding): returns the centres and each point's cluster.
    private static func kMeans(_ pts: [Lab], weights: [Double], k: Int, seed: UInt64) -> ([Lab], [Int]) {
        var rng = seed == 0 ? 1 : seed
        func next() -> Double {   // SplitMix64
            rng &+= 0x9E37_79B9_7F4A_7C15
            var z = rng
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        var centers = [pts[Int(next() * Double(pts.count)) % pts.count]]
        var d2 = pts.indices.map { distance2(pts[$0], centers[0]) * weights[$0] }
        while centers.count < k {
            let sum = d2.reduce(0, +)
            guard sum > 1e-9 else { break }   // fewer distinct colours than k
            var target = next() * sum, idx = 0
            for (i, d) in d2.enumerated() { target -= d; if target <= 0 { idx = i; break } }
            centers.append(pts[idx])
            for i in pts.indices { d2[i] = min(d2[i], distance2(pts[i], pts[idx]) * weights[i]) }
        }
        var assign = [Int](repeating: 0, count: pts.count)
        for _ in 0..<12 {
            var moved = false
            for i in pts.indices {
                var best = 0, bestD = Double.infinity
                for (j, c) in centers.enumerated() {
                    let d = distance2(pts[i], c)
                    if d < bestD { bestD = d; best = j }
                }
                if assign[i] != best { assign[i] = best; moved = true }
            }
            var sums = [Lab](repeating: Lab(l: 0, a: 0, b: 0), count: centers.count)
            var wsum = [Double](repeating: 0, count: centers.count)
            for (i, p) in pts.enumerated() {
                let w = weights[i], j = assign[i]
                sums[j].l += p.l * w; sums[j].a += p.a * w; sums[j].b += p.b * w
                wsum[j] += w
            }
            for j in centers.indices where wsum[j] > 0 {
                centers[j] = Lab(l: sums[j].l / wsum[j], a: sums[j].a / wsum[j], b: sums[j].b / wsum[j])
            }
            if !moved { break }
        }
        return (centers, assign)
    }

    /// Oklab chroma (0 = grey; vivid sRGB colours reach ~0.3).
    static func chroma(_ c: Lab) -> Double { (c.a * c.a + c.b * c.b).squareRoot() }
    static func chroma(_ c: RGBA) -> Double { chroma(oklab(r: c.r, g: c.g, b: c.b)) }

    private static func distance2(_ x: Lab, _ y: Lab) -> Double {
        let dl = x.l - y.l, da = x.a - y.a, db = x.b - y.b
        return dl * dl + da * da + db * db
    }
    private static func distance(_ x: Lab, _ y: Lab) -> Double { distance2(x, y).squareRoot() }
    private static func round4(_ v: Double) -> Double { (min(1, max(0, v)) * 10000).rounded() / 10000 }

    // Oklab (Björn Ottosson) ↔ sRGB.
    private static func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static func gam(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    static func oklab(r: Double, g: Double, b: Double) -> Lab {
        let lr = lin(r), lg = lin(g), lb = lin(b)
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return Lab(l: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                   a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                   b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func srgb(_ c: Lab) -> (Double, Double, Double) {
        let l = pow(c.l + 0.3963377774 * c.a + 0.2158037573 * c.b, 3)
        let m = pow(c.l - 0.1055613458 * c.a - 0.0638541728 * c.b, 3)
        let s = pow(c.l - 0.0894841775 * c.a - 1.2914855480 * c.b, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return (gam(min(1, max(0, r))), gam(min(1, max(0, g))), gam(min(1, max(0, b))))
    }

    /// Relative luminance of an sRGB colour (for "brightest-first" checks).
    static func luminance(_ c: RGBA) -> Double { oklab(r: c.r, g: c.g, b: c.b).l }
}
