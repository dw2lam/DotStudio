//  LyricsSceneCutout.swift — the song's cover repeated, cut up and circled: Repeat, Slices, Orbit
//  (LyricScene has the rules).
//
//  Everything soft, rounded or darkened is drawn once per cover (`CutCover`) and then only moved,
//  scaled and cross-faded. Motion that follows the words is always a SUM of one eased step per
//  word, so it's a pure function of the song's time and stays smooth however fast they come.

import AppKit
import QuartzCore
import Accelerate

// MARK: - The cover, prepared

/// One cover's pictures. Built on first use, kept for the last cover only. Main thread only.
private final class CutCover {
    /// Square, sRGB, at most 1600 px, very bright covers calmed a little.
    let square: CGImage
    let rim: RGBA, highlight: RGBA
    /// What the distance is made of: the cover's second colour, or its only one.
    private let haze: RGBA
    /// How bright the brightest parts of `square` are, a little blurred (luma, 0…1).
    private let peak: Double
    /// And on the whole.
    let mean: Double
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
        mean = raw * (1 - calm)
        square = Cut.draw(n, n) { g in
            let box = CGRect(x: 0, y: 0, width: n, height: n)
            g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(box)
            g.interpolationQuality = n == crop ? .none : .medium
            fill(g, CGFloat(n))
            if calm > 0.01 { g.setFillColor(CGColor(gray: 0, alpha: calm)); g.fill(box) }
        }
        let dark = c.palette.min { max($0.r, $0.g, $0.b) < max($1.r, $1.g, $1.b) } ?? .black
        let k = min(1, 0.13 / max(dark.r, dark.g, dark.b, 0.001))
        deep = RGBA(dark.r * k, dark.g * k, dark.b * k)
        highlight = Cut.lift(c.colors.highlight, 0.40)
        rim = highlight.mixed(.white, 0.45)
        haze = c.colors.accent.map { $0.mixed(c.colors.highlight, 0.25) } ?? c.colors.highlight
    }

    /// The cover out of focus, opaque; `shade` of the deep colour is laid over it, its colours `rich` × as strong.
    private func blurred(_ n: Int, radius: Double, shade: Double = 0, rich: Double = 1) -> CGImage {
        Cut.blur(n, radius: radius * Double(n), rich: rich) { [square, deep] g in
            g.interpolationQuality = .medium
            g.draw(square, in: CGRect(x: 0, y: 0, width: n, height: n))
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
        let n = min(square.width, 1024), l = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b, k = min(most / max(peak * l, 0.01), 0.62 / l, 1)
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

    // Orbit
    private(set) lazy var disc: CGImage = {
        let n = min(square.width, 1200)
        return Cut.draw(n, n) { [square, rim] g in
            let s = CGFloat(n), box = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: 3, dy: 3)
            g.saveGState()
            g.addEllipse(in: box); g.clip()
            g.interpolationQuality = .medium
            g.draw(square, in: box)
            let edge = CGGradient(colorsSpace: Cut.space, colors: [0, 0.10, 0.42].map { CGColor(gray: 0, alpha: $0) } as CFArray, locations: [0, 0.7, 1])!
            let c = CGPoint(x: s / 2, y: s / 2)
            g.drawRadialGradient(edge, startCenter: c, startRadius: s * 0.40, endCenter: c, endRadius: s * 0.5, options: [])
            g.restoreGState()
            g.setStrokeColor(rim.cg.copy(alpha: 0.55)!)
            g.setLineWidth(s * 0.004)
            g.strokeEllipse(in: box.insetBy(dx: s * 0.002, dy: s * 0.002))
        }
    }()
    /// The disc's colours spilling out around it: twice its width, calm enough to set words on.
    private(set) lazy var glow: CGImage = {
        let n = 384, shade = shade(to: 0.38), dark = 1 - min(peak / 0.2, 1)
        return Cut.blur(n, radius: 0.075 * Double(n)) { [square, deep, rim] g in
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

private enum Cut {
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

    /// The shade a word needs and no more: its own outline spread a little and softened, drawn once, small. Lies under
    /// the word's layer (`box` is its bounds) with the same position and transform. `em` is the type's size in the path.
    static func halo(_ path: CGPath, box: CGRect, em: CGFloat, color: RGBA) -> CALayer {
        let pad = 0.52 * em, k = 20 / em, f = box.insetBy(dx: -pad, dy: -pad), w = max(Int((f.width * k).rounded(.up)), 1), h = max(Int((f.height * k).rounded(.up)), 1)
        let c = context(w, h)
        c.scaleBy(x: CGFloat(w) / f.width, y: CGFloat(h) / f.height)
        c.translateBy(x: -f.minX, y: -f.minY)
        c.addPath(path)
        c.setFillColor(color.cg); c.setStrokeColor(color.cg)
        c.setLineWidth(0.17 * em); c.setLineJoin(.round)
        c.setAlpha(0.80)
        c.drawPath(using: .fillStroke)
        soften(c, 6, times: 2)
        let l = picture(c.makeImage(), .zero)
        l.bounds = f
        return l
    }

    /// A pool of shade: black, solid in the middle, melting away to nothing at the edges.
    static let pool: CGImage = {
        let n = 128, c = context(n, n), p = c.data!.assumingMemoryBound(to: UInt8.self)
        func edge(_ i: Int) -> Double { LyricsEase.smooth((1 - abs(2 * (Double(i) + 0.5) / Double(n) - 1)) / 0.58) }
        for y in 0..<n { for x in 0..<n {
            let i = y * c.bytesPerRow + x * 4
            p[i] = 0; p[i + 1] = 0; p[i + 2] = 0; p[i + 3] = UInt8(255 * edge(x) * edge(y))
        } }
        return c.makeImage()!
    }()
    /// Shade for a block of words: solid behind it, melting away over `pad` around it.
    static func shade(_ words: CGRect, pad: CGFloat, color: RGBA) -> CALayer {
        // It starts to melt just inside the words' edges, so no edge of its own shows.
        let block = words.insetBy(dx: min(pad * 0.2, words.width / 4), dy: min(pad * 0.2, words.height / 4))
        let cell = max(pad / 14, 0.5), w = Int((block.width + 2 * pad) / cell) + 1, h = Int((block.height + 2 * pad) / cell) + 1
        let c = context(w, h), p = c.data!.assumingMemoryBound(to: UInt8.self), box = block.insetBy(dx: -pad, dy: -pad)
        func out(_ i: Int, _ n: Int, _ length: CGFloat) -> Double {
            Double(max(abs((CGFloat(i) + 0.5) / CGFloat(n) - 0.5) * (length + 2 * pad) - length / 2, 0) / pad)
        }
        let xs = (0..<w).map { out($0, w, block.width) }
        for y in 0..<h {
            let dy = out(y, h, block.height)
            for x in 0..<w {
                let i = y * c.bytesPerRow + x * 4
                let a = 255 * LyricsEase.smooth(1 - hypot(xs[x], dy))
                p[i] = UInt8(a * color.r); p[i + 1] = UInt8(a * color.g); p[i + 2] = UInt8(a * color.b); p[i + 3] = UInt8(a)
            }
        }
        return picture(c.makeImage(), box)
    }
    /// Over a desktop there's no pool behind a line, which would show as a black box: each word
    /// casts its own shade, its outline's. `k`: how much smaller than its path the word is drawn.
    static func cast(_ l: CAShapeLayer, unit u: CGFloat, drawn k: CGFloat) {
        l.shadowPath = l.path
        l.shadowColor = CGColor(gray: 0, alpha: 1)
        l.shadowOpacity = 0.9
        l.shadowRadius = 0.016 * u / max(k, 0.01)
        l.shadowOffset = .zero
    }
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
private struct CutLines {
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
private struct CutClock {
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
private struct CutBlock {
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
        let mid = place == .foot ? c.safe.minY + (n / 2 * leading - 0.18) * f : c.safe.midY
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
private func cutTitle(_ c: LyricSceneContext, _ colors: LyricsColors) -> CALayer {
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

/// The held note sounding at a moment.
private struct CutNote { var line: Int, word: Int, voice: LyricsFeel.Voice }

private extension LyricScene {
    /// A note held long enough to show, from its start until it has died away.
    func note(at t: Double, line now: Int) -> CutNote? {
        for i in [now, now - 1] where i >= 0 {
            for (k, v) in feel.voices[i].enumerated().reversed() where v.held > 0.12 && t > v.start && t < v.end + 1.2 { return CutNote(line: i, word: k, voice: v) }
        }
        return nil
    }
    func inChorus(_ i: Int) -> Bool { feel.chorus[i] }
}

// MARK: - Repeat

/// A corridor of covers, each inside the last, bending and slowly twisting as the view glides
/// down it. Every word is a step forward; the words fly up from the far end and stop in front.
/// A held note runs out through the frames one after another; the chorus winds them into a spiral;
/// in a break the corridor has an end — the whole cover — and the view flies to it.
final class TilesLyricScene: LyricScene {
    /// Each copy's side, × the one in front of it; closer together in the chorus.
    private static let ratio = 0.62, wound = 0.70

    private struct Copy { let layer: CALayer, sharp: CALayer, soft: CALayer, mist: CALayer, lit: CALayer }
    private struct Word { let layer: CAShapeLayer, halo: CALayer, at: CGPoint }
    private final class Row {
        let layer = CALayer(), block: CutBlock
        var words: [Word] = []
        init(_ b: CutBlock) { block = b }
    }

    private let lines: CutLines, clock: CutClock
    private let colors: LyricsColors, accent: RGBA
    /// The side of the copy that just fills the view (a card's, over the desktop).
    private let side: CGFloat
    private var copies: [Copy] = []
    private let title: CALayer?
    private let hall = CALayer(), front = CALayer(), light: CALayer?
    private let litNow: CGImage, litChorus: CGImage
    private var rows: [Int: Row] = [:]
    /// Every word's start, in order, with the steps taken before it.
    private var beats: [(at: Double, step: Double, before: Double)] = []
    /// How far the glide alone has come, every tenth of a second.
    private var road: [Double] = []
    /// For each break, the copy the corridor ends with.
    private var ends: [Int: Int] = [:]
    private let count: LyricsCountIn, countShade: CALayer

    override init(track: LyricsTrack, context: LyricSceneContext) {
        lines = CutLines(track)
        clock = CutClock(lines.track)
        colors = Cut.colors(context.colors)
        accent = colors.accent ?? colors.highlight
        let u = context.unit, desk = context.overDesktop
        side = desk ? min(0.72 * u, context.safe.height * 0.80) : max(context.size.width, context.size.height) * 1.30
        title = desk ? nil : cutTitle(context, colors)
        let cover = CutCover.of(context)
        litNow = cover.lit(colors.highlight); litChorus = cover.lit(accent)
        light = desk ? nil : Cut.picture(cover.light, CGRect(x: context.safe.midX - 0.30 * u, y: context.safe.midY - 0.30 * u, width: 0.60 * u, height: 0.60 * u))
        count = LyricsCountIn(radius: 0.017 * u, color: colors.text, track: RGBA(1, 1, 1, 0.36), scale: context.scale, still: context.reduceMotion)
        let dots = CGPath(roundedRect: count.layer.bounds, cornerWidth: 0.02 * u, cornerHeight: 0.02 * u, transform: nil)
        countShade = Cut.halo(dots, box: count.layer.bounds, em: 0.09 * u, color: cover.shadow)
        super.init(track: lines.track, context: context)

        var all: [(Double, Double)] = []
        for (i, l) in lines.track.lines.enumerated() {
            let step = min(max(1.0 / Double(l.words.count), 0.10), 0.30) * (feel.chorus[i] ? 1.35 : 1)
            for w in l.words { all.append((w.start, step)) }
        }
        var sum = 0.0
        for (at, step) in all.sorted(by: { $0.0 < $1.0 }) { beats.append((at, step, sum)); sum += step }
        pave()

        let box = CGRect(origin: .zero, size: context.size)
        if !desk { root.addSublayer(Cut.picture(cover.ground, box)) }
        hall.frame = box; front.frame = box
        root.addSublayer(hall)
        let n = Int((log(0.035 * u / side) / log(CGFloat(feel.choruses.isEmpty ? Self.ratio : Self.wound))).rounded(.up)) + 2
        let unitBox = CGRect(x: 0, y: 0, width: 1, height: 1), around = unitBox.insetBy(dx: (1 - CutCover.litSide) / 2, dy: (1 - CutCover.litSide) / 2)
        for _ in 0..<max(n, 4) {
            let l = CALayer()
            l.bounds = unitBox
            let c = Copy(layer: l, sharp: Cut.picture(cover.tile, unitBox), soft: Cut.picture(cover.tileSoft, unitBox),
                         mist: Cut.picture(cover.mist, unitBox), lit: Cut.picture(litNow, around))
            for s in [c.sharp, c.soft, c.mist, c.lit] { s.minificationFilter = .trilinear; l.addSublayer(s) }
            c.lit.opacity = 0; c.lit.isHidden = true
            hall.addSublayer(l)
            copies.append(c)
        }
        if let light { root.addSublayer(light) }
        root.addSublayer(front)
        root.addSublayer(countShade); root.addSublayer(count.layer)
        if let title { root.addSublayer(title) }
    }

    /// The glide's speed summed up: faster in a chorus, a slow flight in a break that arrives at a whole copy.
    private func pave() {
        var p = 0.0
        for k in 0...Int(((lines.track.lines.last?.end ?? 0) + 8) * 10) {
            road.append(p)
            let t = (Double(k) + 0.5) / 10
            p += 0.1 * (0.12 + 0.46 * feel.lift(at: t) + 0.26 * feel.calm(at: t, after: 0.3, rise: 2, fall: 1.4, lead: 0))
        }
        for (r, rest) in feel.rests.enumerated() where rest.end.isFinite {
            let from = Int(rest.start * 10), to = min(Int(rest.end * 10), road.count - 1), there = travelled(rest.end)
            guard to > from else { continue }
            let end = (there + 0.62).rounded(.up), more = end - 0.24 - there
            for k in from..<road.count { road[k] += more * LyricsEase.smooth(Double(k - from) / Double(to - from)) }
            ends[r] = Int(end)
        }
    }

    /// How many copies the view has passed.
    private func travelled(_ t: Double) -> Double {
        guard !context.reduceMotion else { return 0.4 }
        var lo = 0, hi = beats.count
        while lo < hi { let m = (lo + hi) / 2; if beats[m].at <= t { lo = m + 1 } else { hi = m } }
        let x = max(t, 0) * 10, k = Int(x), last = road.count - 1
        var p = k < last ? road[k] + (road[k + 1] - road[k]) * (x - Double(k)) : road[last] + (road[last] - road[last - 1]) * (x - Double(last))
        if lo > 0 {
            p += beats[lo - 1].before + beats[lo - 1].step
            var i = lo - 1
            while i >= 0, t - beats[i].at < 0.7 {
                p -= beats[i].step * (1 - LyricsEase.outCubic((t - beats[i].at) / 0.7))
                i -= 1
            }
        }
        return p
    }

    override func render(at t: Double) {
        let u = context.unit, desk = context.overDesktop, still = context.reduceMotion, here = clock.presence(t)
        let intro = clock.title(t), lift = feel.lift(at: t), rest = feel.rest(at: t), now = clock.current(t)
        if let title { Cut.set(title, intro) }
        Cut.set(hall, desk ? 1 - intro : 1)

        // The corridor's end, while there is one: shut soon after the last word, open again with the next.
        var end: Int?, shut = 0.0
        if !still, let i = feel.rests.lastIndex(where: { $0.start <= t }), let e = ends[i], t < feel.rests[i].end + 1.6 {
            let r = feel.rests[i]
            end = e
            shut = LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + 0.4, 1.4)) * (t < r.end - 0.2 ? 1 : 1 - LyricsEase.ramp(t, from: r.end - 0.2, 1.7))
        }

        // The corridor
        let p = travelled(t), base = Int(p.rounded(.down)) - (desk ? 1 : 0), ratio = Self.ratio + (still ? 0 : (Self.wound - Self.ratio) * lift)
        func path(_ z: Double) -> (x: Double, y: Double, turn: Double) {
            (0.19 * sin(0.47 * z) + 0.03 * sin(1.13 * z + 2), 0.13 * sin(0.38 * z + 1.3), 0.40 * sin(0.24 * z + 0.6))
        }
        let eye = path(p), mid = CGPoint(x: context.safe.midX, y: context.safe.midY), held = now.flatMap { note(at: t, line: $0) }
        let lit = lift > 0.02 ? litChorus : litNow
        var last: (x: CGFloat, foot: CGFloat)?
        for (j, c) in copies.enumerated() {
            let i = Double(base + j), d = i - p, at = path(i)
            var s = side * CGFloat(pow(ratio, d)), su = Double(s / u)
            var a = LyricsEase.smooth((su - 0.028) / 0.03)
            // Beyond the end there's nothing yet; it opens from the inside out.
            if let end, base + j > end {
                let o = LyricsEase.smooth((1 - shut) * 2.2 - 0.22 * Double(base + j - end))
                s *= CGFloat(o); a *= LyricsEase.smooth(o * 4)
            }
            guard a > 0.004 else { Cut.set(c.layer, 0); continue }
            // The held note, running out through the frames from the far end like the skin of a drum.
            var ring = 0.0
            if let held {
                let deep = LyricsEase.clamp((su - 0.10) / 1.5), late = t - 0.55 * deep, e = held.voice.swell(late)
                let wave = still ? 0 : cos((late - held.voice.start) * 2 * .pi / 1.05 + .pi)
                ring = e * (still ? 0.7 : 0.30 + 0.70 * LyricsEase.smooth(0.5 + 0.5 * wave))
                s *= 1 + CGFloat(0.045 * e * wave)
            }
            let turn = CGFloat(at.turn - eye.turn + (still ? 0 : 0.20 * lift * d)), k = desk ? 0.5 : 1
            su = Double(s / u)
            c.layer.position = CGPoint(x: mid.x + s * CGFloat((at.x - eye.x) * k), y: mid.y + s * CGFloat((at.y - eye.y) * k))
            c.layer.setAffineTransform(CGAffineTransform(rotationAngle: turn).scaledBy(x: s, y: s))
            // Focus rests on the frames around the words; far ones and the one we're passing go soft.
            let far = 1 - LyricsEase.smooth((su - 0.30) / 0.4), near = desk ? 0 : LyricsEase.smooth((su - 2.2) / 1.2), isEnd = base + j == end
            let soft = max(far * (isEnd ? 1 - min(shut * 1.4, 1) : 1), near)
            Cut.set(c.soft, soft)
            if c.sharp.isHidden != (soft >= 1) { c.sharp.isHidden = soft >= 1 }
            // And the farther, the more of the light at the end is in them.
            Cut.set(c.mist, isEnd ? 0 : 0.80 * pow(1 - LyricsEase.clamp((su - 0.03) / 0.62), 1.7) * (1 - 0.85 * shut))
            if c.lit.contents as! CGImage? !== lit { c.lit.contents = lit }
            Cut.set(c.lit, max(ring, 0.80 * lift, isEnd ? 0.85 * shut * (1 - LyricsEase.smooth((su - 1.1) / 0.5)) : 0))
            if desk, d < 0 { a *= LyricsEase.smooth(1 + d * 2.4) }
            Cut.set(c.layer, a)
            if isEnd { last = (c.layer.position.x, c.layer.position.y - s / 2 * (abs(cos(turn)) + abs(sin(turn)))) }
        }
        if let light { Cut.set(light, (1 - 0.25 * here) * (1 - shut)) }

        // The count-in hangs under the end of the corridor, and stops at the foot of the screen.
        count.pose(rest, at: t)
        if Double(count.layer.opacity) > 0.002 {
            let foot = context.safe.minY + 0.05 * u, y = last.map { $0.foot - 0.05 * u } ?? foot, x = last?.x ?? mid.x
            let low = LyricsEase.smooth(Double((y - foot) / (0.12 * u)))
            count.layer.position = CGPoint(x: mid.x + (x - mid.x) * CGFloat(low), y: max(y, foot))
            countShade.position = count.layer.position
        }
        Cut.set(countShade, 0.8 * Double(count.layer.opacity))

        // The words
        guard let now else { for (_, r) in rows { r.layer.removeFromSuperlayer() }; rows = [:]; return }
        for i in rows.keys where i > now || i < now - 1 { rows.removeValue(forKey: i)!.layer.removeFromSuperlayer() }
        for i in max(now - 1, 0)...now {
            let gone = LyricsEase.ramp(t, from: clock.leave[i], 0.34)
            if gone >= 1 { rows.removeValue(forKey: i)?.layer.removeFromSuperlayer(); continue }
            pose(row(i), i, t, gone: gone, held: held?.line == i ? held : nil)
        }
    }

    private func row(_ i: Int) -> Row {
        if let r = rows[i] { return r }
        let u = context.unit, safe = context.safe, desk = context.overDesktop
        let b = CutBlock(lines, i, context, base: (desk ? 0.115 : 0.158) * (inChorus(i) ? 1.14 : 1) * u, weight: .bold,
                         box: CGSize(width: desk ? min(0.84 * u, safe.width) : safe.width * 0.88, height: desk ? min(0.56 * u, safe.height) : safe.height * 0.70))
        let r = Row(b), mid = CGPoint(x: safe.midX, y: safe.midY)
        r.layer.bounds = CGRect(origin: .zero, size: context.size)
        r.layer.anchorPoint = CGPoint(x: mid.x / max(context.size.width, 1), y: mid.y / max(context.size.height, 1))
        r.layer.position = mid
        let shadow = CutCover.of(context).shadow
        for (o, at) in zip(b.words, b.origins) {
            let l = LyricsText.layer(o, color: colors.highlight, scale: context.scale), k = b.size / CutBlock.ref
            let h = Cut.halo(o.path, box: l.bounds, em: CutBlock.ref, color: shadow)
            for x in [l, h] { x.opacity = 0; x.isHidden = true }
            // Every word's shade is under every word.
            r.layer.insertSublayer(h, at: 0); r.layer.addSublayer(l)
            r.words.append(Word(layer: l, halo: h, at: CGPoint(x: at.x + o.width * k / 2, y: at.y + (o.ascent - o.descent) * k / 2)))
        }
        // Under newer lines' words, over older ones.
        front.insertSublayer(r.layer, at: UInt32(rows.keys.filter { $0 < i }.count))
        rows[i] = r
        return r
    }

    private func pose(_ r: Row, _ i: Int, _ t: Double, gone: Double, held: CutNote?) {
        let still = context.reduceMotion, line = track.lines[i], mid = CGPoint(x: context.safe.midX, y: context.safe.midY), k = r.block.size / CutBlock.ref
        let bright = inChorus(i) ? accent : colors.highlight
        Cut.set(r.layer, 1 - LyricsEase.smooth(gone))
        // On past the viewer.
        let pass = still ? 1 : 1 + 0.13 * CGFloat(gone * gone)
        r.layer.setAffineTransform(CGAffineTransform(scaleX: pass, y: pass))
        // A held word comes closer for as long as it lasts, and its row makes way.
        var grow: CGFloat = 1
        if let held, !still { grow = min(1 + 0.30 * CGFloat(held.voice.swell(t)), r.block.room(held.word)) }
        for (j, w) in r.words.enumerated() {
            let since = t - line.words[j].start, a = LyricsEase.smooth(since / (still ? 0.25 : 0.16))
            Cut.set(w.layer, a); Cut.set(w.halo, a)
            guard since > 0 else { continue }
            var at = w.at, s = still ? 1 : CGFloat(LyricsEase.spring(since, response: 0.42, damping: 0.74))
            if let held, grow > 1, r.block.row[j] == r.block.row[held.word], j != held.word {
                at.x += (w.at.x < r.words[held.word].at.x ? -0.5 : 0.5) * (grow - 1) * r.block.width(held.word)
            }
            s = 0.55 + 0.45 * s
            w.layer.position = CGPoint(x: mid.x + (at.x - mid.x) * (0.30 + 0.70 * s), y: mid.y + (at.y - mid.y) * (0.30 + 0.70 * s))
            if j == held?.word { s *= grow }
            w.layer.setAffineTransform(CGAffineTransform(scaleX: k * s, y: k * s))
            w.halo.position = w.layer.position
            w.halo.setAffineTransform(CGAffineTransform(scaleX: k * s, y: k * s))
            let done = j + 1 < line.words.count ? LyricsEase.ramp(t, from: line.words[j + 1].start, 0.28) : LyricsEase.ramp(t, from: feel.voice(i, j).end + 0.25, 0.5)
            Cut.fill(w.layer, (done <= 0 ? bright : done >= 1 ? colors.text : bright.mixed(colors.text, done)).cg)
        }
    }
}

// MARK: - Slices

/// The cover cut into strips. A new line knocks them out of true; every word sung brings them a
/// step closer, in a wave from where it lands, so picture and line come together at once — and
/// while the picture is whole, the cuts change direction for the next line.
///
/// The words have strips of their own: under each word the strips it's on turn to the cover's dark side, from the
/// foot of the screen up to the word, or from its edge out to it, and the rest of the picture is left alone. Each word
/// is cut once and closes as it lands; a held note opens it, and its strips, again, and snaps shut when it's let go. The chorus has more and narrower
/// strips that beat with the words. In a break the cover is whole, and a blade crosses it, cutting it open for the next line.
final class SlicesLyricScene: LyricScene {
    /// One line's way of cutting the picture.
    private final class Cuts {
        let vertical: Bool
        /// Strip edges across the picture, on whole pixels.
        let edges: [CGFloat]
        /// How far (and which way) each strip is thrown: −1…1, neighbours opposed.
        let throwing: [CGFloat]
        /// Where the blade that opens this line goes.
        let blade: CGFloat
        init(vertical: Bool, edges: [CGFloat], throwing: [CGFloat], blade: CGFloat) { self.vertical = vertical; self.edges = edges; self.throwing = throwing; self.blade = blade }
        func mid(_ s: Int) -> CGFloat { (edges[s] + edges[s + 1]) / 2 }
        var strips: Range<Int> { 0..<edges.count - 1 }
    }
    private struct Strip { let layer: CALayer, shade: CALayer }
    /// A strip's dark side under a line: how far it reaches with each word on it, in the order they come.
    private struct Bar { let layer: CALayer, edge: CALayer, strip: Int, reach: [(at: Double, to: CGFloat)], jag: CGFloat, words: [Int] }
    private final class Row {
        let layer = CALayer(), block: CutBlock, cuts: Cuts
        var bars: [Bar] = []
        /// Each word's two halves (or its one piece), and which way each goes.
        var pieces: [[(layer: CAShapeLayer, way: CGFloat, above: Bool)]] = []
        /// Over the desktop: each word's own shade.
        var halos: [CALayer] = []
        init(_ b: CutBlock, _ c: Cuts) { block = b; cuts = c }
    }

    private let lines: CutLines, clock: CutClock
    private let colors: LyricsColors, accent: RGBA
    /// Where the picture is, the side of the (square) picture it's a window on, how far strips move.
    private let area: CGRect, side: CGFloat, reach: CGFloat
    private let cover: CutCover
    private let title: CALayer?, whole = CALayer(), front = CALayer()
    private let blade = CALayer(), bladeLine = CALayer(), bladeShade = CALayer(), glint: CALayer
    private let sideShade = Cut.cutShade(vertical: true), topShade = Cut.cutShade(vertical: false)
    private var strips: [Strip] = []
    /// The cuts the strips are laid out for.
    private var laid: Cuts?
    private var rows: [Int: Row] = [:]

    override init(track: LyricsTrack, context: LyricSceneContext) {
        lines = CutLines(track)
        clock = CutClock(lines.track)
        colors = Cut.colors(context.colors)
        accent = colors.accent ?? colors.highlight
        let u = context.unit, size = context.size, desk = context.overDesktop
        if desk {
            let s = min(0.66 * u, context.safe.width * 0.8, context.safe.height * 0.8)
            area = CGRect(x: (context.safe.midX - s / 2).rounded(), y: (context.safe.midY - s / 2).rounded(), width: s.rounded(), height: s.rounded())
            side = area.width
            reach = min(0.12 * u, max((context.safe.height - s) / 2, 0))
        } else {
            area = CGRect(origin: .zero, size: size)
            side = max(size.width, size.height) * 1.17
            reach = min(0.16 * u, max(size.width, size.height) * 0.078)
        }
        title = desk ? nil : cutTitle(context, colors)
        cover = CutCover.of(context)
        glint = Cut.picture(cover.light, CGRect(x: 0, y: 0, width: 0.11 * u, height: 0.11 * u))
        super.init(track: lines.track, context: context)
        whole.frame = CGRect(origin: .zero, size: size); front.frame = whole.frame; blade.frame = whole.frame
        root.addSublayer(whole)
        bladeLine.backgroundColor = cover.rim.mixed(.white, 0.5).cg
        bladeShade.backgroundColor = cover.shadow.cg.copy(alpha: 0.55)
        for l in [bladeShade, bladeLine, glint] { blade.addSublayer(l) }
        blade.isHidden = true; blade.opacity = 0
        root.addSublayer(blade)
        root.addSublayer(front)
        if let title { root.addSublayer(title) }
    }

    /// Which way the cuts run for a line.
    private func isVertical(_ line: Int) -> Bool { line % 2 == 0 }

    private func cuts(_ i: Int, _ block: CutBlock) -> Cuts {
        let v = isVertical(i), more = inChorus(i), u = context.unit, px = context.scale
        // The same cuts for every verse, and for every chorus — but the rows of a line set in strips have their own.
        var r = LyricsSeed(context.seed, (v ? 1 : 2) + (more ? 2 : 0))
        func snap(_ x: CGFloat) -> CGFloat { (x * px).rounded() / px }
        /// `a` to `b` in uneven strips, without the edge at `b`.
        func split(_ a: CGFloat, _ b: CGFloat) -> [CGFloat] {
            guard b - a > 1 else { return [] }
            let n = min(max(Int(((b - a) / ((v ? 0.150 : 0.105) * (more ? 0.62 : 1) * u)).rounded()), 1), 40)
            let w = (0..<n).map { _ in r.range(0.62, 1.38) }, total = w.reduce(0, +)
            var x = a
            return [a] + w.dropLast().map { x += (b - a) * CGFloat($0 / total); return snap(x) }
        }
        let lo = v ? area.minX : area.minY, hi = v ? area.maxX : area.maxY
        var edges: [CGFloat], blade: CGFloat
        if v || context.overDesktop {
            edges = split(lo, hi) + [hi]
            let aim = v ? block.origins[0].x + block.width(0) / 2 : block.rows[0].base + 0.34 * block.size
            blade = edges.dropFirst().dropLast().min { abs($0 - aim) < abs($1 - aim) } ?? aim
        } else {
            // A strip and its neighbour for every row, meeting in the middle of its letters.
            let f = block.size, foot = snap(max(block.rows.last!.base - 0.27 * f, lo)), top = snap(min(block.rows[0].base + 0.79 * f, hi))
            edges = split(lo, foot)
            for q in block.rows.reversed() { edges += [max(snap(q.base - 0.27 * f), lo), snap(q.base + 0.26 * f)] }
            edges += split(top, hi) + [hi]
            blade = snap(block.rows[0].base + 0.26 * f)
        }
        let throwing = (0..<edges.count - 1).map { CGFloat(($0 % 2 == 0 ? 1 : -1) * r.range(0.35, 1)) }
        return Cuts(vertical: v, edges: edges, throwing: throwing, blade: blade)
    }

    /// Strip `s` of the picture: its frame on the screen.
    private func frame(_ c: Cuts, _ s: Int) -> CGRect {
        c.vertical ? CGRect(x: c.edges[s], y: area.minY, width: c.edges[s + 1] - c.edges[s], height: area.height)
                   : CGRect(x: area.minX, y: c.edges[s], width: area.width, height: c.edges[s + 1] - c.edges[s])
    }

    /// The picture's strips, laid out the way `c` cuts.
    private func lay(_ c: Cuts) {
        guard laid !== c else { return }
        laid = c
        while strips.count < c.edges.count - 1 {
            let l = Cut.picture(cover.square, .zero, scale: context.scale), d = CALayer()
            d.contentsGravity = .resize
            l.addSublayer(d); whole.addSublayer(l)
            strips.append(Strip(layer: l, shade: d))
        }
        for (s, p) in strips.enumerated() {
            guard c.strips.contains(s) else { p.layer.isHidden = true; continue }
            let f = frame(c, s), w = min(0.034 * context.unit, (c.vertical ? f.width : f.height) * 0.6)
            p.layer.isHidden = false
            p.layer.frame = f
            // The shadow its neighbour (to the left, or above) casts on it.
            p.shade.contents = c.vertical ? sideShade : topShade
            p.shade.frame = c.vertical ? CGRect(x: 0, y: 0, width: w, height: f.height) : CGRect(x: 0, y: f.height - w, width: f.width, height: w)
        }
    }

    /// 1, falling to 0 as the next line comes: everything is whole by then, even if the words ran
    /// right up to it, so the cuts can change direction unseen.
    private func open(_ i: Int, _ t: Double) -> Double {
        guard i + 1 < clock.appear.count else { return 1 }
        let end = clock.appear[i + 1], close = max(min(0.24, (end - clock.appear[i]) * 0.4), 0.01)
        return 1 - LyricsEase.smooth((t - (end - close)) / close)
    }

    /// How far a held note has pulled its strips apart: slowly for as long as it lasts, shut with a snap.
    private func pull(_ v: LyricsFeel.Voice, _ t: Double) -> Double {
        let end = v.end - 0.06
        return t < end ? v.swell(t) : v.swell(end) * (1 - LyricsEase.spring(t - end, response: 0.26, damping: 0.62))
    }

    /// How far out of true strip `s` is at `t`, in line `i`: −1…1 (and past it in the chorus).
    private func shift(_ c: Cuts, _ s: Int, _ t: Double, line i: Int, _ block: CutBlock, held: CutNote?, pull: Double) -> CGFloat {
        let words = track.lines[i].words, n = Double(words.count), end = i + 1 < clock.appear.count ? clock.appear[i + 1] : .infinity
        let room = end - clock.appear[i], more = inChorus(i)
        var apart = LyricsEase.smooth((t - clock.appear[i]) / min(0.30, max(room * 0.4, 0.01))), wave = 0.0
        for (k, w) in words.enumerated() where t > w.start {
            let from = c.vertical ? block.origins[k].x + block.width(k) / 2 : block.origins[k].y + block.size * 0.36
            let far = Double(abs(c.mid(s) - from) / context.unit)
            let x = (t - w.start - far * 0.28) / 0.62
            guard x > 0 else { continue }
            apart -= LyricsEase.outCubic(x) / n
            if x < 1 { wave += sin(.pi * x) * (1 - x) * exp((more ? -0.5 : -1.6) * far) }
        }
        var off = max(apart, 0) + (more ? 0.75 : 0.45) * min(wave, 1)
        if let held, held.line == i {
            let at = c.vertical ? block.origins[held.word].x + block.width(held.word) / 2 : block.origins[held.word].y + block.size * 0.30
            off += 0.55 * pull * exp(-3 * Double(abs(c.mid(s) - at) / context.unit))
        }
        return c.throwing[s] * CGFloat(off * open(i, t)) * (more ? 1.35 : 1)
    }

    override func render(at t: Double) {
        let still = context.reduceMotion, desk = context.overDesktop, intro = clock.title(t)
        if let title { Cut.set(title, intro) }
        Cut.set(whole, desk ? 1 - intro : 1)
        let now = clock.current(t)
        for i in rows.keys where now == nil || i > now! || i < now! - 1 { rows.removeValue(forKey: i)!.layer.removeFromSuperlayer() }
        let held = now.flatMap { note(at: t, line: $0) }, pull = held.map { still ? 0 : self.pull($0.voice, t) } ?? 0

        // The picture
        let line = now ?? 0, r = row(line), c = r.cuts, v = c.vertical
        lay(c)
        let p = side * (still || desk ? 1 : 1 + 0.018 * CGFloat(sin(t * 2 * .pi / 47)))
        /// The part of the picture behind `f`, slid `off` along its strip.
        func part(_ f: CGRect, _ off: CGFloat) -> CGRect {
            let x = f.minX - (area.midX - p / 2) - (v ? 0 : off), y = f.minY - (area.midY - p / 2) - (v ? off : 0)
            return CGRect(x: min(max(x / p, 0), 1 - f.width / p), y: min(max(y / p, 0), 1 - f.height / p), width: f.width / p, height: f.height / p)
        }
        var offs = [CGFloat](repeating: 0, count: c.edges.count - 1)
        if !still, now != nil { for s in c.strips { offs[s] = shift(c, s, t, line: line, r.block, held: held, pull: pull) } }
        for s in c.strips {
            let q = strips[s], f = frame(c, s), move = offs[s] * reach
            if desk {
                let at = CGPoint(x: f.midX + (v ? 0 : move), y: f.midY + (v ? move : 0))
                if q.layer.position != at { q.layer.position = at }
            }
            // Over the whole screen the strips stay put and the picture slides inside them.
            let k = part(f, desk ? 0 : move)
            if q.layer.contentsRect != k { q.layer.contentsRect = k }
            // The strip to the left is before it, the one above after it.
            let beside = v ? (s > 0 ? offs[s - 1] : offs[s]) : (s + 1 < offs.count ? offs[s + 1] : offs[s])
            Cut.set(q.shade, Double(min(abs(offs[s] - beside) * 1.4, 1)))
        }
        cutOpen(t, now)

        // The words
        guard let now else { return }
        for i in max(now - 1, 0)...now {
            let gone = LyricsEase.ramp(t, from: clock.leave[i], 0.28)
            if gone >= 1 { if i < now { rows.removeValue(forKey: i)?.layer.removeFromSuperlayer() } else { rows[i]?.layer.removeFromSuperlayer() }; continue }
            let r = row(i)
            if r.layer.superlayer == nil { front.insertSublayer(r.layer, at: 0) }
            pose(r, i, t, gone: gone, held: held?.line == i ? held : nil, pull: pull, offs: i == now ? offs : nil)
            for b in r.bars where !b.layer.isHidden {
                let k = part(b.layer.frame, i == now ? offs[b.strip] * reach : 0)
                if b.layer.contentsRect != k { b.layer.contentsRect = k }
            }
        }
    }

    /// The count-in: over a break a blade crosses the whole cover where the next line will open it, and is through as it does.
    private func cutOpen(_ t: Double, _ now: Int?) {
        guard let rest = feel.rest(at: t) ?? feel.rests.last(where: { $0.end <= t && t < $0.end + 0.1 }), let next = rest.next else { Cut.set(blade, 0); return }
        let from = rest.start + 1.2, to = clock.appear[next], x = LyricsEase.clamp((t - from) / max(to - from, 0.1))
        let a = LyricsEase.smooth(LyricsEase.ramp(t, from: from, 0.5)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: to, 0.25)))
        Cut.set(blade, a)
        guard a > 0.004 else { return }
        let c = coming(next), u = context.unit, w = 0.006 * u, done = area.width * CGFloat(x), down = area.height * CGFloat(x), rtl = !c.vertical && Cut.isRTL(track.lines[next].words)
        let line = c.vertical ? CGRect(x: c.blade - w / 2, y: area.maxY - down, width: w, height: down) : CGRect(x: rtl ? area.maxX - done : area.minX, y: c.blade - w / 2, width: done, height: w)
        if bladeLine.frame != line {
            bladeLine.frame = line
            bladeShade.frame = c.vertical ? line.offsetBy(dx: w, dy: 0).insetBy(dx: -w / 2, dy: 0) : line.offsetBy(dx: 0, dy: -w).insetBy(dx: 0, dy: -w / 2)
            glint.position = c.vertical ? CGPoint(x: c.blade, y: line.minY) : CGPoint(x: rtl ? line.minX : line.maxX, y: c.blade)
        }
    }
    private var ahead: (line: Int, cuts: Cuts)?
    private func coming(_ i: Int) -> Cuts {
        if let a = ahead, a.line == i { return a.cuts }
        let c = cuts(i, block(i))
        ahead = (i, c)
        return c
    }

    private func block(_ i: Int) -> CutBlock {
        let u = context.unit, safe = context.safe
        if context.overDesktop {
            return CutBlock(lines, i, context, base: 0.125 * u, weight: .heavy, box: CGSize(width: min(0.84 * u, safe.width), height: min(0.56 * u, safe.height)))
        }
        return CutBlock(lines, i, context, base: (inChorus(i) ? 0.196 : 0.168) * u, weight: .heavy,
                        box: CGSize(width: safe.width * (isVertical(i) ? 0.94 : 0.90), height: safe.height * 0.72), place: isVertical(i) ? .foot : .side, rows: 2)
    }

    private func row(_ i: Int) -> Row {
        if let r = rows[i] { return r }
        let b = block(i), c = cuts(i, b), r = Row(b, c), desk = context.overDesktop
        r.layer.frame = CGRect(origin: .zero, size: context.size)
        if desk {
            for (o, at) in zip(b.words, b.origins) {
                let k = b.size / CutBlock.ref, box = CGRect(x: 0, y: -o.descent, width: o.width, height: o.height), h = Cut.halo(o.path, box: box, em: CutBlock.ref, color: cover.shadow)
                h.position = CGPoint(x: at.x + o.width * k / 2, y: at.y + (o.ascent - o.descent) * k / 2)
                h.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
                r.layer.addSublayer(h); r.halos.append(h)
            }
        } else { r.bars = bars(i, r) }
        r.pieces = zip(b.words, b.origins).map { o, at in halves(o, at, r) }
        rows[i] = r
        return r
    }

    /// The dark strips under a line's words.
    private func bars(_ i: Int, _ r: Row) -> [Bar] {
        let b = r.block, c = r.cuts, f = b.size, words = track.lines[i].words, u = context.unit
        var out: [Bar] = []
        for s in c.strips {
            var on: [Int], reach: [(at: Double, to: CGFloat)] = [], jag = abs(c.throwing[s])
            if c.vertical {
                on = words.indices.filter { b.origins[$0].x + b.width($0) + 0.05 * f > c.edges[s] && b.origins[$0].x - 0.05 * f < c.edges[s + 1] }
                for k in on { reach.append((words[k].start, b.origins[k].y + 0.90 * f - area.minY)) }
                jag *= 0.13 * u
            } else {
                on = words.indices.filter { b.rows[b.row[$0]].base + 0.7 * f > c.edges[s] && b.rows[b.row[$0]].base < c.edges[s + 1] }
                for k in on { reach.append((words[k].start, (b.rtl ? area.maxX - b.origins[k].x : b.origins[k].x + b.width(k) - area.minX) + 0.30 * f)) }
                jag *= 0.16 * u
            }
            guard !on.isEmpty else { continue }
            let l = Cut.picture(cover.dim(inChorus(i)), .zero, scale: context.scale), e = CALayer()
            e.backgroundColor = (inChorus(i) ? accent : cover.rim).cg.copy(alpha: 0.9)
            l.isHidden = true; l.opacity = 1
            l.addSublayer(e); r.layer.addSublayer(l)
            out.append(Bar(layer: l, edge: e, strip: s, reach: reach, jag: jag, words: on))
        }
        return out
    }

    /// A word in two along the strip edge nearest its middle: one clean cut.
    private func halves(_ o: LyricsText.Outline, _ at: CGPoint, _ r: Row) -> [(layer: CAShapeLayer, way: CGFloat, above: Bool)] {
        let k = r.block.size / CutBlock.ref, v = r.cuts.vertical, polygons = Self.flat(o.path, CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: at.x, ty: at.y))
        var lo = CGFloat.infinity, hi = -CGFloat.infinity
        for g in polygons { for q in g { let x = v ? q.x : q.y; lo = min(lo, x); hi = max(hi, x) } }
        guard lo < hi else { return [] }
        let mid = v ? (lo + hi) / 2 : at.y + 0.30 * r.block.size, near = r.cuts.edges.dropFirst().dropLast().min { abs($0 - mid) < abs($1 - mid) } ?? mid
        // No strip edge near enough: it's cut where it would look best.
        let e = near > lo + 0.22 * (hi - lo) && near < hi - 0.22 * (hi - lo) ? near : (v ? mid : min(max(mid, lo + 0.3 * (hi - lo)), hi - 0.3 * (hi - lo)))
        let s = r.cuts.edges.lastIndex { $0 <= e + 0.01 } ?? 0, way: CGFloat = r.cuts.throwing[min(s, r.cuts.throwing.count - 1)] < 0 ? -1 : 1
        return [true, false].compactMap { above in
            let path = CGMutablePath()
            for g in polygons {
                let a = Self.clip(g, at: e, keepAbove: above, vertical: v)
                if a.count > 2 { path.addLines(between: a); path.closeSubpath() }
            }
            guard !path.isEmpty else { return nil }
            let l = CAShapeLayer()
            l.path = path
            l.contentsScale = context.scale
            l.isHidden = true
            r.layer.addSublayer(l)
            return (l, above ? way : -way, above)
        }
    }

    /// A path as polygons.
    private static func flat(_ p: CGPath, _ m: CGAffineTransform) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], now: [CGPoint] = [], last = CGPoint.zero
        p.applyWithBlock { e in
            let q = e.pointee.points
            func curve(_ f: (CGFloat) -> CGPoint, _ n: Int) { for i in 1...n { now.append(f(CGFloat(i) / CGFloat(n)).applying(m)) } }
            switch e.pointee.type {
            case .moveToPoint: if now.count > 2 { out.append(now) }; now = [q[0].applying(m)]; last = q[0]
            case .addLineToPoint: now.append(q[0].applying(m)); last = q[0]
            case .addQuadCurveToPoint:
                let a = last, b = q[0], c = q[1]
                curve({ t in let s = 1 - t; return CGPoint(x: s * s * a.x + 2 * s * t * b.x + t * t * c.x, y: s * s * a.y + 2 * s * t * b.y + t * t * c.y) }, 10)
                last = c
            case .addCurveToPoint:
                let a = last, b = q[0], c = q[1], d = q[2]
                curve({ t in
                    let s = 1 - t, k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
                    return CGPoint(x: k0 * a.x + k1 * b.x + k2 * c.x + k3 * d.x, y: k0 * a.y + k1 * b.y + k2 * c.y + k3 * d.y)
                }, 14)
                last = d
            default: if now.count > 2 { out.append(now) }; now = []
            }
        }
        if now.count > 2 { out.append(now) }
        return out
    }

    /// The part of a polygon on one side of a line across x (or y). Winding survives, so counters
    /// stay open.
    private static func clip(_ g: [CGPoint], at e: CGFloat, keepAbove: Bool, vertical v: Bool) -> [CGPoint] {
        guard var a = g.last else { return [] }
        var out: [CGPoint] = []
        func inside(_ p: CGPoint) -> Bool { let x = v ? p.x : p.y; return keepAbove ? x >= e : x <= e }
        for b in g {
            if inside(a) != inside(b) {
                let k = v ? (e - a.x) / (b.x - a.x) : (e - a.y) / (b.y - a.y)
                out.append(v ? CGPoint(x: e, y: a.y + (b.y - a.y) * k) : CGPoint(x: a.x + (b.x - a.x) * k, y: e))
            }
            if inside(b) { out.append(b) }
            a = b
        }
        return out
    }

    private func pose(_ r: Row, _ i: Int, _ t: Double, gone: Double, held: CutNote?, pull: Double, offs: [CGFloat]?) {
        let still = context.reduceMotion, line = track.lines[i], v = r.cuts.vertical, f = r.block.size, u = context.unit
        let out = CGFloat(LyricsEase.smooth(gone)), here = 1 - LyricsEase.smooth(gone * 1.5), bright = inChorus(i) ? accent : colors.highlight

        // The dark strips come up under the words, a moment ahead of them.
        let hair = max(0.0035 * u, 1), most = v ? area.height : area.width
        for b in r.bars {
            var x: CGFloat = 0, seen = 0.0
            for q in b.reach {
                let since = t - q.at + 0.09
                guard since > 0 else { continue }
                seen = max(seen, LyricsEase.smooth(since / 0.25))
                let to = q.to + b.jag
                if to > x { x += (to - x) * (still ? 1 : CGFloat(LyricsEase.spring(since, response: 0.40, damping: 0.80))) }
            }
            if !still {
                if let held, b.words.contains(held.word) { x += (v ? 0.15 : 0.34) * u * CGFloat(pull) * (0.45 + 0.55 * b.jag / ((v ? 0.13 : 0.16) * u)) }
                // They beat with the picture's strips.
                if let offs, x > 0 { x += min(abs(offs[b.strip]), 1.4) * (inChorus(i) ? 0.085 : 0.04) * u }
                x *= 1 - out
            }
            x = min(x, most)
            Cut.set(b.layer, still ? seen * here : x > 0.5 ? 1 : 0)
            guard x > 0.5 else { continue }
            let s = frame(r.cuts, b.strip)
            b.layer.frame = v ? CGRect(x: s.minX, y: s.minY, width: s.width, height: x) : CGRect(x: r.block.rtl ? s.maxX - x : s.minX, y: s.minY, width: x, height: s.height)
            b.edge.frame = v ? CGRect(x: 0, y: x - hair, width: s.width, height: hair) : CGRect(x: r.block.rtl ? 0 : x - hair, y: 0, width: hair, height: s.height)
        }

        for (k, word) in line.words.enumerated() {
            let done = k + 1 < line.words.count ? LyricsEase.ramp(t, from: line.words[k + 1].start, 0.28) : LyricsEase.ramp(t, from: feel.voice(i, k).end + 0.25, 0.5)
            let color = (done <= 0 ? bright : done >= 1 ? colors.text : bright.mixed(colors.text, done)).cg
            let since = t - word.start, a = LyricsEase.smooth(since / (still ? 0.25 : 0.09)) * here
            if !r.halos.isEmpty { Cut.set(r.halos[k], a) }
            for q in r.pieces[k] {
                Cut.set(q.layer, a)
                guard since > 0 else { continue }
                Cut.fill(q.layer, color)
                var off: CGFloat = 0, apart: CGFloat = 0
                if !still {
                    off = q.way * f * (0.34 * CGFloat(1 - LyricsEase.spring(since, response: 0.30, damping: 0.86)) + 0.30 * out)
                    if held?.word == k { if v { off += 0.09 * f * q.way * CGFloat(pull) } else { apart = 0.055 * f * (q.above ? 1 : -1) * CGFloat(pull) } }
                }
                if abs(off) < 0.05 { off = 0 }
                let at = v ? CGPoint(x: 0, y: off) : CGPoint(x: off, y: apart)
                if q.layer.position != at { q.layer.position = at }
            }
        }
    }
}

// MARK: - Orbit

/// The cover as a turning disc with the line set around it. The ring eases round so the word
/// being sung is at the top; a finished line spreads outwards like a ripple.
final class OrbitLyricScene: LyricScene {
    private final class Ring {
        let layer = CALayer()
        /// Each word's layer, its place round the ring (clockwise from the top) and its half-extent.
        var words: [(layer: CAShapeLayer, angle: Double, half: CGSize)] = []
        var radius: CGFloat = 0
    }

    /// A finished line's ring, × the radius of the next.
    private static let spread = 1.36

    private let lines: CutLines, clock: CutClock
    private let colors: LyricsColors
    private let mid: CGPoint, half: CGFloat, disc: CGFloat, base: CGFloat
    private let plate = CALayer(), glow: CALayer, stage = CALayer(), ringsHost = CALayer()
    private let title: CALayer?
    private var rings: [Int: Ring] = [:]
    /// When line i's ring fades for good: the first long gap after it.
    private var quiet: [Double] = []

    override init(track: LyricsTrack, context: LyricSceneContext) {
        lines = CutLines(track)
        clock = CutClock(lines.track)
        colors = Cut.colors(context.colors)
        let u = context.unit, desk = context.overDesktop, safe = context.safe
        mid = CGPoint(x: safe.midX, y: safe.midY)
        // As large as the screen's short side allows; a portrait screen keeps room for older rings.
        half = min(min(safe.width, safe.height) / 2, 0.66 * u) * (desk ? 0.82 : 1)
        let v = half / 0.45
        base = 0.100 * v * context.typeScale
        disc = half - 1.12 * base - 0.034 * v
        let cover = CutCover.of(context)
        glow = Cut.picture(cover.glow, CGRect(x: mid.x - disc * 2.1, y: mid.y - disc * 2.1, width: disc * 4.2, height: disc * 4.2))
        title = desk ? nil : CALayer()
        super.init(track: lines.track, context: context)

        let box = CGRect(origin: .zero, size: context.size)
        stage.frame = box; ringsHost.frame = box
        if !desk { root.addSublayer(Cut.picture(cover.ground, box)) }
        root.addSublayer(stage)
        if !desk { stage.addSublayer(glow) }       // (its haze would be a smudge on a desktop)
        stage.addSublayer(ringsHost)
        plate.contents = cover.disc
        plate.bounds = CGRect(x: 0, y: 0, width: 2 * disc, height: 2 * disc)
        plate.position = mid
        plate.minificationFilter = .trilinear
        stage.addSublayer(plate)
        if let title {
            title.frame = box
            for (s, top) in [(context.title, true), (context.artist, false)] where !s.isEmpty {
                var f = (top ? 0.066 : 0.040) * v, w = outline(s, f, top ? .semibold : .medium).width
                let fit = min(1, 2.5 * disc / max(w, 1)); f *= fit; w *= fit
                let r = disc + 0.034 * v + (top ? 0.22 : 0.80) * f
                let l = CAShapeLayer()
                l.path = bend(s, f, top ? .semibold : .medium, radius: r, from: -w / 2, under: !top)
                l.fillColor = (top ? colors.text : colors.text.mixed(colors.secondary, 0.5)).cg
                l.position = mid
                l.contentsScale = context.scale
                title.addSublayer(l)
            }
            root.addSublayer(title)
        }
        var k = Double.infinity
        quiet = lines.track.lines.indices.reversed().map { i in
            let next = i + 1 < clock.appear.count ? clock.appear[i + 1] : .infinity
            if clock.leave[i] < next { k = clock.leave[i] }
            return k
        }.reversed()
    }

    private func outline(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> (line: CTLine, width: CGFloat) {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: LyricsText.font(context.font, size: size, weight: weight) as NSFont]))
        return (l, CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)))
    }

    /// Text along a circle about the origin, glyph by glyph, starting `from` points clockwise of
    /// the top — or, `under`, of the bottom, anticlockwise with its feet outwards.
    private func bend(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, radius r: CGFloat, from: CGFloat, under: Bool = false) -> CGPath {
        let out = CGMutablePath()
        for run in CTLineGetGlyphRuns(outline(s, size, weight).line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n), adv = [CGSize](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &at)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &adv)
            for i in 0..<n {
                let a = (from + at[i].x + adv[i].width / 2) / r
                var m = CGAffineTransform(translationX: r * sin(a), y: (under ? -r : r) * cos(a)).rotated(by: under ? a : -a)
                    .translatedBy(x: -adv[i].width / 2, y: at[i].y)
                if let p = CTFontCreatePathForGlyph(f, glyphs[i], &m) { out.addPath(p) }
            }
        }
        return out
    }

    private func ring(_ i: Int) -> Ring {
        if let r = rings[i] { return r }
        let words = track.lines[i].words, r = Ring(), still = context.reduceMotion
        let widths = words.map { max(outline($0.text, 100, .bold).width, 1) / 100 }, gaps = lines.spaces(i, 0.30)
        let length = widths.reduce(0, +) + gaps.reduce(0, +)
        // Smaller type sits on a wider circle. A long line shrinks to go round once; past that it
        // runs on, and only the part near the top shows. One word never wraps past the sides.
        func radius(_ f: CGFloat) -> CGFloat { half - 0.84 * f }
        var f = base
        let least = still ? 0 : base * 0.66
        while f > least, length * f / radius(f) > 5.2 { f *= 0.96 }
        while f > 1, widths.max()! * f / radius(f) > 2.3 { f *= 0.96 }
        r.radius = radius(f)
        r.layer.position = mid
        let way: CGFloat = Cut.isRTL(words) ? -1 : 1
        var x: CGFloat = still ? -length * f / 2 : 0
        for (k, w) in words.enumerated() {
            x += gaps[k] * f
            let wide = widths[k] * f, centre = x + wide / 2
            let path = bend(w.text, f, .bold, radius: r.radius, from: way * centre - wide / 2)
            let l = CAShapeLayer(), b = path.isEmpty ? CGRect(x: 0, y: r.radius, width: 1, height: 1) : path.boundingBoxOfPath
            l.bounds = b
            l.position = CGPoint(x: b.midX, y: b.midY)
            l.path = path
            l.contentsScale = context.scale
            r.layer.addSublayer(l)
            r.words.append((l, Double(way * centre / r.radius), CGSize(width: wide / 2, height: 0.5 * f)))
            x += wide
        }
        ringsHost.addSublayer(r.layer)
        rings[i] = r
        return r
    }

    override func render(at t: Double) {
        let still = context.reduceMotion, desk = context.overDesktop, intro = clock.title(t)
        if let title { Cut.set(title, intro) }
        Cut.set(stage, desk ? 1 - intro : 1)
        let now = clock.current(t)

        // The disc: a slow turn, and a small kick on every word.
        var kick = 0.0
        if let now, !still {
            for l in max(now - 1, 0)...now { for w in track.lines[l].words {
                let s = t - w.start
                if s > 0, s < 0.6 { kick += s < 0.07 ? s / 0.07 : pow(1 - (s - 0.07) / 0.53, 2) }
            } }
            kick = min(kick, 1.2)
        }
        if !still { plate.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(t * 0.13)).scaledBy(x: 1 + 0.016 * CGFloat(kick), y: 1 + 0.016 * CGFloat(kick))) }
        Cut.set(glow, 0.72 + 0.23 * min(kick, 1))
        if !still { let g = 1 + 0.05 * CGFloat(kick); glow.setAffineTransform(CGAffineTransform(scaleX: g, y: g)) }

        // The rings
        let first = now.map { max($0 - 3, 0) } ?? 0
        for i in rings.keys where now == nil || i > now! || i < first { rings.removeValue(forKey: i)!.layer.removeFromSuperlayer() }
        guard let now else { return }
        for i in first...now { pose(i, now: now, t) }
    }

    private func pose(_ i: Int, now: Int, _ t: Double) {
        let still = context.reduceMotion, desk = context.overDesktop
        // −1 behind the disc, 0 the line being sung, then further out with every line since.
        var out = -1.0
        for j in i...now {
            let room = j + 1 < clock.appear.count ? clock.appear[j + 1] - clock.appear[j] : 1
            out += LyricsEase.smooth((t - clock.appear[j]) / min(0.62, max(room, 0.05)))
        }
        var a = out < 0 ? LyricsEase.smooth((out + 1) * 1.5 - 0.5) : 0
        if out >= 0 { a = still || desk ? 1 - LyricsEase.smooth(out * 1.6) : out < 1 ? 1 - 0.62 * out : out < 2 ? 0.38 - 0.22 * (out - 1) : 0.16 * (3 - out) }
        a *= 1 - LyricsEase.smooth((t - quiet[i]) / 1.2)
        guard a > 0.004 else { if let r = rings[i] { Cut.set(r.layer, 0) }; return }
        let r = ring(i), words = track.lines[i].words
        Cut.set(r.layer, a)
        let k = still ? 1 : CGFloat(pow(Self.spread, out))

        var turn = 0.0
        if !still {
            turn = r.words[0].angle
            for n in words.indices.dropFirst() {
                let s = t - words[n].start + 0.10
                guard s > 0 else { break }
                turn += (r.words[n].angle - r.words[n - 1].angle) * LyricsEase.smooth(s / 0.44)
            }
            // Older rings keep turning, slowly.
            if i + 1 < clock.appear.count { turn += 0.05 * max(t - clock.appear[i + 1], 0) * (r.words.last!.angle < 0 ? -1 : 1) }
        }
        r.layer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(turn)).scaledBy(x: k, y: k))

        for (n, w) in r.words.enumerated() {
            let word = words[n], since = t - word.start, at = w.angle - turn
            let next = n + 1 < words.count ? words[n + 1].start : word.end + 0.4
            let lit = LyricsEase.smooth(since / 0.12), done = LyricsEase.smooth((t - next) / 0.35)
            // To come: quiet. Sung: bright. Round the back: gone, so a long line never meets itself.
            var o = 0.74 + 0.26 * lit - 0.10 * done
            if !still { o *= 1 - LyricsEase.smooth((abs(at) - 2.35) / 0.5) }
            if out > 0 {
                // Nothing leaves the safe area: wider rings fade where they would.
                let p = CGPoint(x: CGFloat(sin(at)) * r.radius * k, y: CGFloat(cos(at)) * r.radius * k), c = CGFloat(abs(cos(at))), s = CGFloat(abs(sin(at)))
                let ex = (w.half.width * c + w.half.height * s) * k, ey = (w.half.width * s + w.half.height * c) * k
                let room = min(context.safe.width / 2 - abs(p.x) - ex, context.safe.height / 2 - abs(p.y) - ey)
                let allowed = LyricsEase.smooth(Double(room / (0.05 * context.unit)) + 0.2)
                o *= 1 - (1 - allowed) * min(out * 4, 1)
            }
            Cut.set(w.layer, o)
            guard o > 0 else { continue }
            Cut.fill(w.layer, (lit <= 0 ? colors.secondary : done >= 1 ? colors.text
                               : lit < 1 ? colors.secondary.mixed(colors.highlight, lit) : colors.highlight.mixed(colors.text, done)).cg)
            let pop = still ? 1 : 1 + 0.07 * CGFloat(lit * (1 - done))
            w.layer.setAffineTransform(CGAffineTransform(scaleX: pop, y: pop))
        }
    }
}
