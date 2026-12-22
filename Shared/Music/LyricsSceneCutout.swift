//  LyricsSceneCutout.swift — what is shared by the lyrics styles that repeat the song's cover, cut it up and
//  circle it: Repeat, Slices, Orbit (LyricScene has the rules).
//
//  Everything soft, rounded or darkened is drawn once per cover (`CutCover`) and then only moved,
//  scaled and cross-faded. Motion that follows the words is always a SUM of one eased step per
//  word, so it's a pure function of the song's time and stays smooth however fast they come.

import AppKit
import QuartzCore
import Accelerate

// MARK: - The cover, prepared

/// One cover's pictures. Built on first use, kept for the last cover only. Main thread only.
final class CutCover {
    /// Square, sRGB, at most 1600 px, very bright covers calmed a little.
    let square: CGImage
    let rim: RGBA, highlight: RGBA
    /// What the distance is made of: the cover's second colour, or its only one.
    private let haze: RGBA
    /// How bright the brightest parts of `square` are, a little blurred (luma, 0…1).
    private let peak: Double
    /// What things darken towards: the cover's own deepest colour, not a dead black.
    let deep: RGBA
    /// What words cast on the picture: darker still.
    var shadow: RGBA { deep.mixed(.black, 0.25) }

    private static var last: (artwork: CGImage?, palette: [RGBA], highlight: RGBA, cover: CutCover)?

    static func of(_ c: LyricSceneContext) -> CutCover {
        if let l = last, l.artwork === c.artwork, l.palette == c.palette, l.highlight == c.colors.highlight { return l.cover }
        let cover = CutCover(c)
        last = (c.artwork, c.palette, c.colors.highlight, cover)
        return cover
    }

    private init(_ c: LyricSceneContext) {
        let source = c.artwork ?? Self.standIn(c)
        let crop = min(source.width, source.height), n = max(min(crop, 1600), 64)
        func fill(_ g: CGContext, _ n: CGFloat) {
            let k = n / CGFloat(crop)
            let w = CGFloat(source.width) * k, h = CGFloat(source.height) * k
            g.draw(source, in: CGRect(x: (n - w) / 2, y: (n - h) / 2, width: w, height: h))
        }
        var lumas: [Double] = []
        let tiny = Cut.context(16, 16)
        tiny.setFillColor(CGColor(gray: 0, alpha: 1)); tiny.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        tiny.interpolationQuality = .medium
        fill(tiny, 16)
        let p = tiny.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<16 { for x in 0..<16 {
            let i = y * tiny.bytesPerRow + x * 4
            lumas.append((0.2126 * Double(p[i]) + 0.7152 * Double(p[i + 1]) + 0.0722 * Double(p[i + 2])) / 255)
        } }
        let raw = lumas.reduce(0, +) / 256
        let calm = 0.24 * LyricsEase.smooth((raw - 0.52) / 0.4)
        peak = lumas.sorted()[250] * (1 - calm)
        square = CalmCover.of(Cut.draw(n, n) { g in
            let box = CGRect(x: 0, y: 0, width: n, height: n)
            g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(box)
            g.interpolationQuality = n == crop ? .none : .medium
            fill(g, CGFloat(n))
            if calm > 0.01 { g.setFillColor(CGColor(gray: 0, alpha: calm)); g.fill(box) }
        })
        let dark = c.palette.min { max($0.r, $0.g, $0.b) < max($1.r, $1.g, $1.b) } ?? .black
        let k = min(1, 0.13 / max(dark.r, dark.g, dark.b, 0.001))
        deep = RGBA(dark.r * k, dark.g * k, dark.b * k)
        highlight = Cut.lift(c.colors.highlight, 0.40)
        rim = highlight.mixed(.white, 0.45)
        haze = c.colors.accent.map { $0.mixed(c.colors.highlight, 0.25) } ?? c.colors.highlight
    }

    /// The cover out of focus, opaque; `shade` of the deep colour is laid over it, its colours `rich` × as strong; `tint` of the haze's first.
    private func blurred(_ n: Int, radius: Double, shade: Double = 0, rich: Double = 1, tint: Double = 0) -> CGImage {
        Cut.blur(n, radius: radius * Double(n), rich: rich) { [square, deep, haze] g in
            g.interpolationQuality = .medium
            g.draw(square, in: CGRect(x: 0, y: 0, width: n, height: n))
            if tint > 0 { g.setFillColor(haze.cg.copy(alpha: tint)!); g.fill(CGRect(x: 0, y: 0, width: n, height: n)) }
            if shade > 0 { g.setFillColor(deep.cg.copy(alpha: shade)!); g.fill(CGRect(x: 0, y: 0, width: n, height: n)) }
        }
    }
    /// Shade to lay over the blurred cover so that even its bright parts are no brighter than `target`.
    private func shade(to target: Double) -> Double { max(0, 1 - target / max(peak, 0.01)) }

    // Repeat: one frame of the corridor. The frame before it throws a narrow shadow on its edge and
    // a thin rim catches the light, so nested copies read as steps into the distance.
    private func frame(_ n: Int, _ picture: CGImage, rim k: Double) -> CGImage {
        Cut.draw(n, n) { [rim, deep] g in
            let s = CGFloat(n), box = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: max(2, s * 0.003), dy: max(2, s * 0.003))
            let shape = CGPath(roundedRect: box, cornerWidth: s * 0.035, cornerHeight: s * 0.035, transform: nil)
            g.saveGState()
            g.addPath(shape); g.clip()
            g.interpolationQuality = .medium
            g.draw(picture, in: box)
            let dark = CGGradient(colorsSpace: Cut.space, colors: [0.46, 0.15, 0].map { deep.cg.copy(alpha: $0)! } as CFArray, locations: [0, 0.4, 1])!
            for (a, b) in [(CGPoint(x: 0, y: 0), CGPoint(x: s * 0.10, y: 0)), (CGPoint(x: s, y: 0), CGPoint(x: s * 0.90, y: 0)),
                           (CGPoint(x: 0, y: 0), CGPoint(x: 0, y: s * 0.10)), (CGPoint(x: 0, y: s), CGPoint(x: 0, y: s * 0.90))] {
                g.drawLinearGradient(dark, start: a, end: b, options: [])
            }
            g.restoreGState()
            g.addPath(shape)
            g.setStrokeColor(rim.cg.copy(alpha: k)!)
            g.setLineWidth(max(1.2, s * 0.0034))
            g.strokePath()
        }
    }
    private(set) lazy var tile = frame(min(square.width, 1024), square, rim: 0.70)
    /// Far away: out of focus, its colours deeper and stronger, never sooty.
    private(set) lazy var tileSoft = frame(320, blurred(256, radius: 0.022, shade: shade(to: 0.62), rich: 1.35), rim: 0.55)
    /// A frame's edge lit up, 1.12 × the frame's side: a bright line with its glow.
    static let litSide: CGFloat = 1.12
    func lit(_ c: RGBA) -> CGImage {
        let n = 560, s = CGFloat(n) / Self.litSide, box = CGRect(x: 0, y: 0, width: n, height: n).insetBy(dx: (CGFloat(n) - s) / 2, dy: (CGFloat(n) - s) / 2)
        let shape = CGPath(roundedRect: box, cornerWidth: s * 0.035, cornerHeight: s * 0.035, transform: nil)
        let glow = Cut.blur(n, radius: 9) { g in g.addPath(shape); g.setStrokeColor(c.cg); g.setLineWidth(s * 0.016); g.strokePath() }
        return Cut.draw(n, n) { g in
            g.draw(glow, in: CGRect(x: 0, y: 0, width: n, height: n))
            g.addPath(shape); g.setStrokeColor(c.mixed(.white, 0.25).cg); g.setLineWidth(s * 0.0065); g.strokePath()
        }
    }
    /// The light at the end, and a frame's silhouette in it: what a far copy fades into.
    private(set) lazy var light = Cut.draw(256, 256) { [glow = rim.mixed(highlight, 0.6)] g in
        let k = CGGradient(colorsSpace: Cut.space, colors: [glow.mixed(.white, 0.35).cg, glow.cg.copy(alpha: 0.75)!, glow.cg.copy(alpha: 0.22)!, glow.cg.copy(alpha: 0)!] as CFArray, locations: [0, 0.18, 0.5, 1])!
        g.drawRadialGradient(k, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: 128, y: 128), endRadius: 128, options: [])
    }
    private(set) lazy var mist = Cut.draw(128, 128) { [haze] g in
        g.addPath(CGPath(roundedRect: CGRect(x: 1, y: 1, width: 126, height: 126), cornerWidth: 4.4, cornerHeight: 4.4, transform: nil))
        g.setFillColor(haze.cg); g.fillPath()
    }
    /// Very soft and dark, to fill a screen with.
    private(set) lazy var ground = blurred(192, radius: 0.10, shade: shade(to: 0.21))

    /// Slices: the picture with its lights down, for the strips the words are on: only as dark as reading needs, all of it
    /// still there. In the chorus the second colour is the light that's left.
    func dim(_ chorus: Bool) -> CGImage { chorus ? dimChorus : dimVerse }
    private lazy var dimVerse = dimmed(haze.mixed(.white, 0.66), 0.25)
    private lazy var dimChorus = dimmed(haze.mixed(.white, 0.22), 0.27)
    private func dimmed(_ c: RGBA, _ most: Double) -> CGImage {
        let n = min(square.width, 800), l = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b, k = min(most / max(peak * l, 0.01), 0.62 / l, 1)
        return Cut.draw(n, n) { [square, deep] g in
            let box = CGRect(x: 0, y: 0, width: n, height: n)
            g.interpolationQuality = .medium
            g.draw(square, in: box)
            g.setBlendMode(.multiply)
            g.setFillColor(RGBA(c.r * k, c.g * k, c.b * k).cg); g.fill(box)
            // Its blacks are the cover's deep colour, not soot.
            g.setBlendMode(.screen)
            g.setFillColor(deep.mixed(c, 0.06).cg.copy(alpha: 0.75)!); g.fill(box)
        }
    }

    // Orbit: a picture disc. The picture runs from edge to edge under fine grooves, smooth round the label and at the rim.
    private(set) lazy var disc: CGImage = {
        let n = min(max(square.width, 900), 1400)
        return Cut.draw(n, n) { [square, rim, deep] g in
            let s = CGFloat(n), r = s / 2 - 2, c = CGPoint(x: s / 2, y: s / 2)
            func circle(_ k: CGFloat) -> CGRect { CGRect(x: c.x - r * k, y: c.y - r * k, width: 2 * r * k, height: 2 * r * k) }
            g.saveGState()
            g.addEllipse(in: circle(1)); g.clip()
            g.interpolationQuality = .medium
            g.draw(square, in: circle(1))
            var k: CGFloat = 0.36, i = 0
            g.setLineWidth(max(s * 0.0011, 1))
            while k < 0.955 {
                // A wider gap now and then, between one track and the next.
                let gap = i % 17 == 16
                g.setStrokeColor(gap ? deep.cg.copy(alpha: 0.34)! : CGColor(gray: i % 2 == 0 ? 0 : 1, alpha: i % 2 == 0 ? 0.13 : 0.07))
                g.strokeEllipse(in: circle(k))
                k += gap ? 0.010 : 0.0058; i += 1
            }
            // The rim: a bead of clear vinyl, dark then bright.
            let edge = CGGradient(colorsSpace: Cut.space, colors: [0, 0.34, 0.10].map { deep.cg.copy(alpha: $0)! } as CFArray, locations: [0, 0.45, 1])!
            g.drawRadialGradient(edge, startCenter: c, startRadius: r * 0.945, endCenter: c, endRadius: r, options: [])
            g.setStrokeColor(rim.cg.copy(alpha: 0.75)!); g.setLineWidth(s * 0.0042); g.strokeEllipse(in: circle(0.994))
            g.setStrokeColor(deep.cg.copy(alpha: 0.30)!); g.setLineWidth(s * 0.0022); g.strokeEllipse(in: circle(0.345))
            // The hole.
            g.setBlendMode(.clear); g.fillEllipse(in: circle(0.026)); g.setBlendMode(.normal)
            g.setStrokeColor(rim.cg.copy(alpha: 0.8)!); g.setLineWidth(s * 0.003); g.strokeEllipse(in: circle(0.030))
            g.restoreGState()
        }
    }()
    /// The light on any record: two bright fans across the grooves, and two faint ones between them.
    static let sheen: CGImage = {
        let n = 420, c = Cut.context(n, n), p = c.data!.assumingMemoryBound(to: UInt8.self), h = Double(n) / 2
        for y in 0..<n { for x in 0..<n {
            let dx = (Double(x) + 0.5 - h) / h, dy = (h - Double(y) - 0.5) / h, r = (dx * dx + dy * dy).squareRoot()
            guard r < 0.99, r > 0.035 else { continue }
            // cos 2(a − 52°) without the angle.
            let q = ((dx * dx - dy * dy) * -0.2419 + 2 * dx * dy * 0.9703) / (r * r), one = max(q, 0), two = max(-q, 0)
            let fan = 0.34 * one * one * one * one * one * one * one * one * one * one + 0.10 * two * two * two * two * two * two * two * two
            let grooves = r > 0.35 && r < 0.955 ? 1.0 : 0.45, v = fan * grooves * min((r - 0.035) / 0.2, 1)
            let i = y * c.bytesPerRow + x * 4, b = UInt8(255 * v)
            p[i] = b; p[i + 1] = b; p[i + 2] = b; p[i + 3] = b
        } }
        return c.makeImage()!
    }()
    /// A ring of light, as wide as the disc: a held note on its way out through the grooves.
    func wave(_ c: RGBA) -> CGImage {
        let n = 512, s = CGFloat(n), box = CGRect(x: 0, y: 0, width: n, height: n).insetBy(dx: 26, dy: 26)
        let soft = Cut.blur(n, radius: 11) { g in g.setStrokeColor(c.cg); g.setLineWidth(18); g.strokeEllipse(in: box) }
        return Cut.draw(n, n) { g in
            g.draw(soft, in: CGRect(x: 0, y: 0, width: s, height: s))
            g.setStrokeColor(c.mixed(.white, 0.55).cg); g.setLineWidth(5); g.strokeEllipse(in: box)
        }
    }
    /// What's behind the record: its colours, far out of focus, quiet enough to set words on.
    private(set) lazy var around = blurred(192, radius: 0.14, shade: shade(to: 0.27), rich: 1.4, tint: 0.20)
    /// The disc's colours spilling out around it: twice its width, calm enough to set words on.
    private(set) lazy var glow: CGImage = {
        let n = 384, shade = shade(to: 0.38), dark = 1 - min(peak / 0.2, 1)
        return Cut.blur(n, radius: 0.075 * Double(n), rich: 1.25) { [square, deep, rim] g in
            let box = CGRect(x: 0, y: 0, width: n, height: n).insetBy(dx: CGFloat(n) * 0.22, dy: CGFloat(n) * 0.22)
            g.addEllipse(in: box); g.clip()
            g.interpolationQuality = .medium
            g.draw(square, in: box)
            g.setFillColor(deep.cg.copy(alpha: shade)!); g.fill(box)
            // A black cover has no light of its own to give.
            if dark > 0 { g.setFillColor(rim.cg.copy(alpha: 0.30 * dark)!); g.fill(box) }
        }
    }()

    /// A cover of our own from the palette, while the real one isn't known.
    private static func standIn(_ c: LyricSceneContext) -> CGImage {
        let p = c.palette.isEmpty ? [c.colors.highlight, c.colors.highlight.mixed(RGBA(0.1, 0.1, 0.3), 0.6), RGBA(0.10, 0.10, 0.18)] : c.palette
        let light = p[0], mid = p[min(1, p.count - 1)], deep = p[p.count - 1].mixed(.black, 0.45)
        return Cut.draw(1000, 1000) { g in
            let sky = CGGradient(colorsSpace: Cut.space, colors: [deep.cg, mid.cg, light.cg] as CFArray, locations: [0, 0.6, 1])!
            g.drawLinearGradient(sky, start: CGPoint(x: 150, y: 1000), end: CGPoint(x: 850, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            for i in 0..<9 {
                let r = 860 - CGFloat(i) * 92, k = Double(i) / 8
                g.setFillColor((i % 2 == 0 ? deep.mixed(mid, k) : mid.mixed(light.mixed(.white, 0.35), k)).cg)
                g.fillEllipse(in: CGRect(x: 640 - r * 0.62, y: 420 - r * 0.62, width: r * 1.24, height: r * 1.24))
            }
            g.setFillColor(light.mixed(.white, 0.55).cg)
            g.fillEllipse(in: CGRect(x: 575, y: 355, width: 130, height: 130))
        }
    }
}

extension LyricsText.Outline {
    /// The type's box, as `LyricsText.layer` has it.
    var box: CGRect { CGRect(x: 0, y: -descent, width: width, height: height) }
}

enum Cut {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func context(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    static func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> CGImage {
        let c = context(w, h)
        body(c)
        return c.makeImage()!
    }
    /// `body`'s drawing, n × n, blurred: three box passes are as good as a Gaussian.
    static func blur(_ n: Int, radius: Double, rich: Double = 1, _ body: (CGContext) -> Void) -> CGImage {
        let a = context(n, n)
        body(a)
        soften(a, radius, times: 2)
        if rich != 1 {                  // colours pushed away from their grey
            let p = a.data!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<n { for x in 0..<n {
                let i = y * a.bytesPerRow + x * 4, r = Double(p[i]), g = Double(p[i + 1]), b = Double(p[i + 2]), l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                p[i] = UInt8(min(max(l + (r - l) * rich, 0), 255)); p[i + 1] = UInt8(min(max(l + (g - l) * rich, 0), 255)); p[i + 2] = UInt8(min(max(l + (b - l) * rich, 0), 255))
            } }
        }
        return a.makeImage()!
    }
    private static func soften(_ a: CGContext, _ radius: Double, times: Int) {
        let b = context(a.width, a.height), k = UInt32(max(radius, 1)) | 1
        var pa = vImage_Buffer(data: a.data, height: vImagePixelCount(a.height), width: vImagePixelCount(a.width), rowBytes: a.bytesPerRow)
        var pb = vImage_Buffer(data: b.data, height: vImagePixelCount(b.height), width: vImagePixelCount(b.width), rowBytes: b.bytesPerRow)
        for _ in 0..<times {
            vImageBoxConvolve_ARGB8888(&pa, &pb, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
            vImageBoxConvolve_ARGB8888(&pb, &pa, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        }
    }

    /// The shade words need and no more: their own outlines spread a little and softened, drawn once, small, a line's in
    /// one bitmap. Each lies under its word's layer (`box` is its bounds) with the same position and transform. `em` is
    /// the type's size in the paths.
    static func halos(_ words: [(path: CGPath, box: CGRect)], em: CGFloat, color: RGBA) -> [CALayer] {
        let pad = 0.52 * em, k = 13 / em, frames = words.map { $0.box.insetBy(dx: -pad, dy: -pad) }
        let w = max(Int(((frames.map(\.width).max() ?? 1) * k).rounded(.up)), 1), rows = frames.map { max(Int(($0.height * k).rounded(.up)), 1) }, h = max(rows.reduce(0, +), 1)
        // A page of words on one line, or one as long as a page, would take gigabytes: those go without.
        guard w * h < 4_000_000 else { return frames.map { let l = CALayer(); l.bounds = $0; return l } }
        let c = context(w, h)
        c.setFillColor(color.cg)
        var y = 0
        for (i, f) in frames.enumerated() {
            c.saveGState()
            c.translateBy(x: 0, y: CGFloat(y)); c.scaleBy(x: k, y: k); c.translateBy(x: -f.minX, y: -f.minY)
            c.addPath(words[i].path)
            c.fillPath()
            c.restoreGState()
            y += rows[i]
        }
        soften(c, 4, times: 2)
        // Laid over itself, its soft edge is wider and its middle solid: as good as an outline, and much quicker.
        let once = c.makeImage()!, image = draw(w, h) { g in
            g.setAlpha(0.64)
            for _ in 0..<3 { g.draw(once, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        }
        y = 0
        return frames.enumerated().map { i, f in
            let l = picture(image, .zero)
            l.bounds = f
            // (A picture's rectangle is measured from its foot, like everything here.)
            l.contentsRect = CGRect(x: 0, y: CGFloat(y) / CGFloat(h), width: f.width * k / CGFloat(w), height: f.height * k / CGFloat(h))
            y += rows[i]
            return l
        }
    }
    static func halo(_ path: CGPath, box: CGRect, em: CGFloat, color: RGBA) -> CALayer { halos([(path, box)], em: em, color: color)[0] }

    /// A cut's edge: a hairline of light, then a shadow that's gone by the other end.
    static func cutShade(vertical: Bool) -> CGImage {
        draw(vertical ? 64 : 1, vertical ? 1 : 64) { g in
            let k = CGGradient(colorsSpace: space, colors: [0.62, 0.22, 0].map { CGColor(gray: 0, alpha: $0) } as CFArray, locations: [0, 0.35, 1])!
            g.drawLinearGradient(k, start: vertical ? .zero : CGPoint(x: 0, y: 64), end: vertical ? CGPoint(x: 64, y: 0) : .zero, options: [])
            g.setFillColor(CGColor(gray: 1, alpha: 0.30))
            g.fill(vertical ? CGRect(x: 0, y: 0, width: 1, height: 1) : CGRect(x: 0, y: 63, width: 1, height: 1))
        }
    }

    static func picture(_ i: CGImage?, _ frame: CGRect, scale: CGFloat = 1) -> CALayer {
        let l = CALayer()
        l.frame = frame
        l.contents = i
        l.contentsGravity = .resize
        l.contentsScale = scale
        return l
    }

    /// Lighter until its relative luminance is `floor`, so it reads on the shade behind the words.
    static func lift(_ c: RGBA, _ floor: Double) -> RGBA {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        var h = RGBA(c.r, c.g, c.b)
        for _ in 0..<24 where 0.2126 * lin(h.r) + 0.7152 * lin(h.g) + 0.0722 * lin(h.b) < floor { h = h.mixed(.white, 0.08) }
        return h
    }
    static func colors(_ c: LyricsColors) -> LyricsColors {
        LyricsColors(text: lift(c.text, 0.62), highlight: lift(c.highlight, 0.44), secondary: lift(c.secondary, 0.30), accent: c.accent.map { lift($0, 0.44) })
    }

    static func isRTL(_ words: [LyricsTrack.Word]) -> Bool {
        for w in words { for u in w.text.unicodeScalars {
            if (0x0590...0x08FF).contains(u.value) || (0xFB1D...0xFEFC).contains(u.value) { return true }
            if u.properties.isAlphabetic { return false }
        } }
        return false
    }

    static func set(_ l: CALayer, _ opacity: Double) {
        let o = Float(min(max(opacity, 0), 1))
        if l.opacity != o { l.opacity = o }
        let gone = o < 0.004
        if l.isHidden != gone { l.isHidden = gone }
    }
    static func fill(_ l: CAShapeLayer, _ c: CGColor) { if l.fillColor != c { l.fillColor = c } }
}

/// The song's lines, with text written without spaces (Japanese, Chinese, Thai: often a whole line
/// as one "word") taken apart so it can wrap and light up as it goes.
struct CutLines {
    var track: LyricsTrack
    /// The words that follow the one before without a space, by line.
    private var glued: [Int: Set<Int>] = [:]

    init(_ t: LyricsTrack) {
        track = t
        for (i, l) in t.lines.enumerated() where l.words.contains(where: { Self.unspaced($0.text) }) {
            var out: [LyricsTrack.Word] = [], joins: Set<Int> = []
            for w in l.words {
                let parts = Self.unspaced(w.text) ? Self.parts(w.text) : [w.text]
                let d = (w.end - w.start) / Double(max(w.text.count, 1))
                var at = w.start
                for (k, p) in parts.enumerated() {
                    if k > 0 { joins.insert(out.count) }
                    let next = k == parts.count - 1 ? w.end : at + d * Double(p.count)
                    out.append(.init(text: p, start: at, end: next))
                    at = next
                }
            }
            track.lines[i].words = out
            glued[i] = joins
        }
    }

    /// The space before each word of a line, in ems.
    func spaces(_ line: Int, _ em: CGFloat) -> [CGFloat] {
        track.lines[line].words.indices.map { $0 == 0 || glued[line]?.contains($0) == true ? 0 : em }
    }

    private static func unspaced(_ s: String) -> Bool {
        s.count > 4 && s.unicodeScalars.contains { (0x0E00...0x0EFF).contains($0.value) || (0x1780...0x17FF).contains($0.value) || (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0x20000...0x3FFFF).contains($0.value) }
    }
    private static func parts(_ s: String) -> [String] {
        let n = s as NSString
        guard let k = CFStringTokenizerCreate(nil, s as CFString, CFRange(location: 0, length: n.length), kCFStringTokenizerUnitWordBoundary, nil) else { return [s] }
        var out: [String] = []
        while !CFStringTokenizerAdvanceToNextToken(k).isEmpty {
            let r = CFStringTokenizerGetCurrentTokenRange(k), p = n.substring(with: NSRange(location: r.location, length: r.length))
            // Punctuation and lone endings stay with what they follow.
            if let last = out.last, p.count == 1, last.count < 5 { out[out.count - 1] = last + p } else { out.append(p) }
        }
        return out.joined() == s ? out : [s]
    }
}

/// When each line comes and goes. A line arrives a moment before its first word — as early as
/// the line before allows — and leaves when the next arrives, or a while after its last word.
struct CutClock {
    let appear: [Double], leave: [Double]
    /// The title's fade, in step with the one LyricsLayer draws.
    private let first: Double

    init(_ track: LyricsTrack) {
        var a: [Double] = [], lastWord = -Double.infinity
        for l in track.lines {
            let s = l.words[0].start
            let lead = min(max((s - lastWord) * 0.4, 0), 0.42)
            a.append(max(s - lead, (a.last ?? -1) + 0.02))
            lastWord = l.words[l.words.count - 1].start
        }
        appear = a
        leave = track.lines.indices.map { i in
            let rest = track.lines[i].end + 2.4
            return i + 1 < a.count ? min(a[i + 1], rest) : rest
        }
        first = track.lines.first?.start ?? .infinity
    }

    /// The last line that has arrived.
    func current(_ t: Double) -> Int? {
        var lo = 0, hi = appear.count
        while lo < hi { let m = (lo + hi) / 2; if appear[m] <= t { lo = m + 1 } else { hi = m } }
        return lo > 0 ? lo - 1 : nil
    }
    func title(_ t: Double) -> Double { first < 2 ? 0 : 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: first - 0.9, 0.6)) }
    /// How long into a break its count-in starts: when the line before it has gone.
    func quiet(_ r: LyricsFeel.Rest, _ least: Double) -> Double { max(least, leave[max((r.next ?? leave.count) - 1, 0)] + 0.1 - r.start) }
    /// How much there is to read: 1 under words, 0 in the long gaps.
    func presence(_ t: Double) -> Double {
        guard let i = current(t) else { return first < 2 ? 0 : 1 }
        let fade = 0.7
        var k = i == 0 && first >= 2 ? 1 : LyricsEase.ramp(t, from: appear[i], 0.35)
        if i > 0 { k = leave[i - 1] >= appear[i] ? 1 : max(k, 1 - LyricsEase.ramp(t, from: leave[i - 1], fade)) }
        return LyricsEase.smooth(min(k, 1 - LyricsEase.ramp(t, from: leave[i], fade)))
    }
}

/// One line set large: in the middle of the screen, along its foot, or down its leading side.
struct CutBlock {
    enum Place { case middle, foot, side }
    static let ref: CGFloat = 100, leading: CGFloat = 1.06
    /// Outlines at `ref` points, and the size they're to be drawn at.
    let words: [LyricsText.Outline]
    let size: CGFloat, rtl: Bool
    /// Each word's origin on its baseline, in the scene.
    let origins: [CGPoint]
    /// The rows from the top: each word's, and where each starts, ends and has its baseline.
    let row: [Int], rows: [(lo: CGFloat, hi: CGFloat, base: CGFloat)]
    private let safe: CGRect

    init(_ lines: CutLines, _ i: Int, _ c: LyricSceneContext, base: CGFloat, weight: NSFont.Weight, box: CGSize, place: Place = .middle, rows few: Int = .max) {
        let line = lines.track.lines[i], gaps = lines.spaces(i, 0.25), font = LyricsText.font(c.font, size: Self.ref, weight: weight)
        words = line.words.map { LyricsText.outline($0.text, font: font) }
        let widths = words.map { max($0.width, 1) / Self.ref }, leading = Self.leading
        var f = min(base * c.typeScale, box.width / (widths.max() ?? 1))
        var laid = Self.wrap(widths, gaps, width: box.width / f)
        while CGFloat(laid.lines.count) * leading * f > box.height, f > 1 {
            f *= 0.94
            laid = Self.wrap(widths, gaps, width: box.width / f)
        }
        // A little smaller, if that saves a row.
        if laid.lines.count > few {
            var g = f
            while g > 0.74 * f, laid.lines.count > few { g *= 0.97; laid = Self.wrap(widths, gaps, width: box.width / g) }
            if laid.lines.count > few { laid = Self.wrap(widths, gaps, width: box.width / f) } else { f = g }
        }
        size = f
        safe = c.safe
        let n = CGFloat(laid.lines.count), rtl = Cut.isRTL(line.words), wide = c.isWide && place != .side
        self.rtl = rtl
        row = laid.place.map(\.line)
        var left = laid.lines.map { w -> CGFloat in
            switch place {
            case .middle, .foot: return c.safe.midX - w * f / 2
            case .side: return rtl ? c.safe.maxX - w * f : c.safe.minX
            }
        }
        // Two displays side by side meet in the middle: a space goes there, not a word.
        if wide { for r in left.indices {
            var cuts = laid.place.indices.filter { laid.place[$0].line == r && laid.place[$0].x > 0 && gaps[$0] > 0 }.map { (laid.place[$0].x - gaps[$0] / 2) * f }
            cuts += [-0.4 * f, laid.lines[r] * f + 0.4 * f]
            guard let k = cuts.min(by: { abs($0 - laid.lines[r] * f / 2) < abs($1 - laid.lines[r] * f / 2) }) else { continue }
            left[r] = min(max(c.safe.midX - (rtl ? laid.lines[r] * f - k : k), c.safe.minX), max(c.safe.maxX - laid.lines[r] * f, c.safe.minX))
        } }
        // 0.36 em: half a capital's height, so the capitals sit centred.
        let mid = place == .foot ? c.safe.minY + (n / 2 * leading + 0.12) * f : c.safe.midY
        rows = laid.lines.indices.map { (left[$0], left[$0] + laid.lines[$0] * f, mid + ((n - 1) / 2 - CGFloat($0)) * leading * f - 0.36 * f) }
        let rows = self.rows
        origins = laid.place.enumerated().map { i, p in
            CGPoint(x: left[p.line] + (rtl ? laid.lines[p.line] - p.x - widths[i] : p.x) * f, y: rows[p.line].base)
        }
    }

    /// How wide word `k` is drawn.
    func width(_ k: Int) -> CGFloat { words[k].width * size / Self.ref }
    /// The most word `k` can grow (×) with its row still inside the safe area, its neighbours making way.
    func room(_ k: Int) -> CGFloat {
        let r = rows[row[k]], side = max(min(r.lo - safe.minX, safe.maxX - r.hi), 0)
        return 1 + 2 * side / max(width(k), 1)
    }

    /// `LyricsText.wrap` with a space of its own before each word; in ems.
    private static func wrap(_ widths: [CGFloat], _ gaps: [CGFloat], width: CGFloat) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat]) {
        func lay(_ limit: CGFloat) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat]) {
            var place: [(line: Int, x: CGFloat)] = [], lines: [CGFloat] = [0]
            for (w, g) in zip(widths, gaps) {
                var x = lines[lines.count - 1]
                if x > 0, x + g + w > limit + 0.001 { lines.append(0); x = 0 }
                if x > 0 { x += g }
                place.append((lines.count - 1, x))
                lines[lines.count - 1] = x + w
            }
            return (place, lines)
        }
        let loose = lay(width)
        guard loose.lines.count > 1 else { return loose }
        var lo = widths.max() ?? 0, hi = width
        for _ in 0..<12 { let m = (lo + hi) / 2; if lay(m).lines.count <= loose.lines.count { hi = m } else { lo = m } }
        return lay(hi)
    }
}

/// The song's title and artist before the first line. These scenes cover the one LyricsLayer
/// draws, so they draw it again in the same place.
func cutTitle(_ c: LyricSceneContext, _ colors: LyricsColors) -> CALayer {
    let box = CALayer()
    box.frame = CGRect(origin: .zero, size: c.size)
    let u = c.unit
    for (s, size, weight, color, y) in [(c.title, 0.062, NSFont.Weight.semibold, colors.text, 0.028),
                                        (c.artist, 0.032, .regular, colors.text.mixed(colors.secondary, 0.5), -0.040)] where !s.isEmpty {
        let o = LyricsText.outline(s, font: LyricsText.font(c.font, size: CGFloat(size) * u, weight: weight))
        let l = LyricsText.layer(o, color: color, scale: c.scale), k = min(1, c.safe.width * 0.86 / max(o.width, 1))
        l.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        l.position = CGPoint(x: c.safe.midX, y: c.safe.midY + CGFloat(y) * u)
        box.addSublayer(l)
    }
    return box
}

/// A speed summed up over the song, looked up by time: how far something has come that goes faster in a chorus.
struct CutRoad {
    /// Every tenth of a second.
    var far: [Double] = [0, 0]
    init() {}
    init(until end: Double, _ speed: (Double) -> Double) {
        var p = 0.0
        far = (0...max(Int(end * 10), 1)).map { k in defer { p += 0.1 * speed((Double(k) + 0.5) / 10) }; return p }
    }
    func at(_ t: Double) -> Double {
        let x = max(t, 0) * 10, last = far.count - 1, k = min(Int(x), last - 1)
        return far[k] + (far[k + 1] - far[k]) * (x - Double(k))
    }
}

/// The held note sounding at a moment.
struct CutNote { var line: Int, word: Int, voice: LyricsFeel.Voice }

extension LyricScene {
    /// A note held long enough to show, from its start until it has died away.
    func note(at t: Double, line now: Int) -> CutNote? {
        for i in [now, now - 1] where i >= 0 {
            for (k, v) in feel.voices[i].enumerated().reversed() where v.held > 0.12 && t > v.start && t < v.end + 1.2 { return CutNote(line: i, word: k, voice: v) }
        }
        return nil
    }
    func inChorus(_ i: Int) -> Bool { feel.chorus[i] }
}
