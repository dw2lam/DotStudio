//  LyricsScenePicture.swift — what is shared by the lyrics styles whose words draw a picture: Terminal, Branch, Web,
//  Constellation, Sky (LyricScene has the rules). `PictureScene` knows when each line takes the stage and how warm
//  each word is; `LineWindow` keeps the built lines around the cursor.

import AppKit
import QuartzCore
import CoreText

private typealias E = LyricsEase

/// One line's layers, in coordinates of its own.
class PictureLine {
    let layer = CALayer()
}

/// The lines near the cursor, built when they're first needed and dropped when they've gone by.
final class LineWindow<L: PictureLine> {
    private(set) var live: [Int: L] = [:]
    private var range = 0..<0
    private let host: CALayer, count: Int, make: (Int) -> L

    init(host: CALayer, count: Int, make: @escaping (Int) -> L) { self.host = host; self.count = count; self.make = make }

    func keep(_ lo: Int, _ hi: Int) {
        let a = min(max(lo, 0), count), r = a..<max(min(hi + 1, count), a)
        guard r != range else { return }
        range = r
        for (i, l) in live where !r.contains(i) { l.layer.removeFromSuperlayer(); live[i] = nil }
        for i in r where live[i] == nil {
            let l = make(i)
            live[i] = l
            // Song order, whichever way the song was sought.
            if let above = live.filter({ $0.key > i }).min(by: { $0.key < $1.key })?.value { host.insertSublayer(l.layer, below: above.layer) }
            else { host.addSublayer(l.layer) }
        }
    }
}

/// A curve as points, measured along itself (so `strokeEnd` and a point on it agree).
struct Curve {
    private(set) var points: [CGPoint]
    private(set) var along: [CGFloat] = []
    var length: CGFloat { along.last ?? 0 }

    init(_ p: [CGPoint]) {
        points = p
        var sum: CGFloat = 0
        for i in p.indices { if i > 0 { sum += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y) }; along.append(sum) }
    }

    static func bezier(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, steps: Int = 24) -> [CGPoint] {
        (0...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps), s = 1 - t
            let k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
            return CGPoint(x: k0 * a.x + k1 * b.x + k2 * c.x + k3 * d.x, y: k0 * a.y + k1 * b.y + k2 * c.y + k3 * d.y)
        }
    }

    /// The point a share of the way along, and the direction there.
    func at(_ f: Double) -> (point: CGPoint, angle: CGFloat) {
        guard points.count > 1 else { return (points.first ?? .zero, 0) }
        let want = CGFloat(E.clamp(f)) * length
        var lo = 1, hi = points.count - 1
        while lo < hi { let m = (lo + hi) / 2; if along[m] < want { lo = m + 1 } else { hi = m } }
        let a = points[lo - 1], b = points[lo], d = along[lo] - along[lo - 1]
        let k = d > 0 ? (want - along[lo - 1]) / d : 0
        return (CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), atan2(b.y - a.y, b.x - a.x))
    }

    var path: CGPath {
        let p = CGMutablePath()
        p.addLines(between: points)
        return p
    }
}

extension CALayer {
    /// Opacity in whole 8-bit steps, so a settled layer isn't touched again. `keep` leaves it hidden if it is.
    func fade(_ v: Double, keep: Bool = false) {
        let o = Float((E.clamp(v) * 255).rounded() / 255)
        if opacity != o { opacity = o }
        if !keep, isHidden != (o == 0) { isHidden = o == 0 }
    }
    func move(_ p: CGPoint) { if position != p { position = p } }
    func size(_ k: CGFloat, turn: CGFloat = 0) {
        let m = CATransform3DMakeAffineTransform(CGAffineTransform(rotationAngle: turn).scaledBy(x: k, y: k))
        if !CATransform3DEqualToTransform(transform, m) { transform = m }
    }
}

extension CAShapeLayer {
    func draw(_ from: Double = 0, to end: Double) {
        let a = CGFloat(E.clamp(from)), b = CGFloat(E.clamp(end))
        if strokeStart != a { strokeStart = a }
        if strokeEnd != b { strokeEnd = b }
        let gone = b <= a
        if isHidden != gone { isHidden = gone }
    }
}

/// A line that keeps a soft dark edge under it where it has to read over anything.
final class Strand: CAShapeLayer {
    private(set) var casing: CAShapeLayer?

    func dress(_ c: CAShapeLayer) { casing = c }
    override var strokeStart: CGFloat { didSet { casing?.strokeStart = strokeStart } }
    override var strokeEnd: CGFloat { didSet { casing?.strokeEnd = strokeEnd } }
    override var opacity: Float { didSet { casing?.opacity = opacity } }
    override var isHidden: Bool { didSet { casing?.isHidden = isHidden } }
}

extension CALayer {
    func hang(_ s: Strand) {
        if let c = s.casing { addSublayer(c) }
        addSublayer(s)
    }
}

/// A shape that takes the word's colour: cold, sung, or anything between that and being sung.
final class Tinted {
    let layer: CAShapeLayer
    private let cold: RGBA, hot: RGBA, stroke: Bool
    private var step = -1

    init(_ l: CAShapeLayer, cold: RGBA, hot: RGBA, stroke: Bool = false) {
        layer = l; self.cold = cold; self.hot = hot; self.stroke = stroke
        heat(0)
    }

    func heat(_ h: Double) {
        let s = Int((E.clamp(h) * 48).rounded())
        guard s != step else { return }
        step = s
        let c = cold.mixed(hot, Double(s) / 48).cg
        if stroke { layer.strokeColor = c } else { layer.fillColor = c }
    }
}

/// A word that warms as it's sung: whole when it's quick, letter by letter when it lasts.
final class Sung {
    let layer: CALayer
    private let letters: [Tinted], voice: LyricsFeel.Voice
    /// How much of a letter shows before it's sung.
    static let unsung = 0.36
    var lettered: Bool { letters.count > 1 }

    init(_ l: CALayer, _ letters: [Tinted], voice: LyricsFeel.Voice) { layer = l; self.letters = letters; self.voice = voice }

    func pose(_ h: Double, _ t: Double) {
        guard letters.count > 1 else { letters.first?.heat(h); return }
        let s = voice.sung(t) * Double(letters.count)
        for (j, l) in letters.enumerated() {
            let k = E.smooth(s - Double(j))
            l.heat(h * k)
            l.layer.fade(Self.unsung + (1 - Self.unsung) * k)
        }
    }
}

class PictureScene: LyricScene {
    let u: CGFloat, colors: LyricsColors, still: Bool
    /// When each line takes the stage: a moment before its first word, once the line before is done.
    let enter: [Double]
    /// When each word gives the highlight up, and how long it takes to.
    private(set) var cool: [[(at: Double, over: Double)]] = []

    init(track: LyricsTrack, context: LyricSceneContext, lead: Double) {
        u = context.unit; colors = context.colors; still = context.reduceMotion
        var enter: [Double] = []
        for (i, l) in track.lines.enumerated() {
            let first = l.words[0].start, before = i > 0 ? track.lines[i - 1].words.last!.end : -.infinity
            enter.append(max(min(max(first - lead, before), first), enter.last ?? -.infinity))
        }
        self.enter = enter
        super.init(track: track, context: context)
        cool = track.lines.indices.map { i in
            let l = track.lines[i], after = i + 1 < track.lines.count ? track.lines[i + 1].words[0].start : .infinity
            return l.words.indices.map { k in
                let w = l.words[k], next = k + 1 < l.words.count ? l.words[k + 1].start : after
                return (min(next, max(w.end, feel.voice(i, k).end, w.start + 0.4) + 0.4), min(max(next - w.start, 0.05), 0.2))
            }
        }
        var n = 0
        for i in track.lines.indices { if feel.rests.contains(where: { $0.next == i }) { n += 1 }; act.append(n) }
    }

    /// Japanese, Chinese or Thai often comes as a whole line with no spaces in it: its words, so each has a place of its own in the picture.
    static func apart(_ t: LyricsTrack) -> LyricsTrack {
        var t = t
        for (i, l) in t.lines.enumerated() {
            let ws = l.words.flatMap { w -> [LyricsTrack.Word] in
                let parts = pieces(w.text), each = (w.end - w.start) / Double(max(parts.reduce(0) { $0 + $1.count }, 1))
                var at = w.start
                return parts.map { p in defer { at += each * Double(p.count) }; return .init(text: p, start: at, end: at + each * Double(p.count)) }
            }
            if ws.count > l.words.count { t.lines[i].words = ws }
        }
        return t
    }

    private static func pieces(_ s: String) -> [String] {
        guard s.count > 4, s.unicodeScalars.contains(where: { (0x0E00...0x0EFF).contains($0.value) || (0x1780...0x17FF).contains($0.value) || (0x3040...0x30FF).contains($0.value)
            || (0x3400...0x9FFF).contains($0.value) || (0x20000...0x3FFFF).contains($0.value) }) else { return [s] }
        let n = s as NSString
        guard let k = CFStringTokenizerCreate(nil, s as CFString, CFRange(location: 0, length: n.length), kCFStringTokenizerUnitWordBoundary, nil) else { return [s] }
        var out: [String] = []
        while !CFStringTokenizerAdvanceToNextToken(k).isEmpty {
            let r = CFStringTokenizerGetCurrentTokenRange(k), p = n.substring(with: NSRange(location: r.location, length: r.length))
            // Marks and endings (in Japanese, what's written in hiragana) stay with what they follow; single characters pair up.
            let ending = (0x3040...0x309F).contains(p.unicodeScalars.first!.value), mark = !p.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains)
            if let last = out.last, mark || last.count + p.count <= (ending ? 6 : 2) { out[out.count - 1] = last + p } else { out.append(p) }
        }
        return out.joined() == s ? out : [s]
    }

    /// The line that has the stage.
    func onStage(_ t: Double) -> Int? {
        var lo = 0, hi = enter.count
        while lo < hi { let m = (lo + hi) / 2; if enter[m] <= t { lo = m + 1 } else { hi = m } }
        return lo > 0 ? lo - 1 : nil
    }

    /// How many lines have come since line `i`, the latest counting in over `d` seconds.
    func age(_ i: Int, _ t: Double, over d: Double) -> Double {
        var a = 0.0, j = i + 1
        while j < enter.count, enter[j] <= t { a += t >= enter[j] + d ? 1 : E.smooth((t - enter[j]) / d); j += 1 }
        return a
    }

    /// With no motion one line is gone before the next fades up in its place.
    static let clear = 0.10
    func arrive(_ i: Int, _ t: Double) -> Double { E.ramp(t, from: enter[i] + (i > 0 ? Self.clear : 0), 0.15) }

    /// 1 while the word is being sung.
    func heat(_ t: Double, _ i: Int, _ k: Int) -> Double {
        guard t >= track.lines[i].words[k].start else { return 0 }
        let c = cool[i][k]
        return 1 - E.smooth((t - c.at) / c.over)
    }

    func word(_ i: Int, _ k: Int) -> LyricsTrack.Word { track.lines[i].words[k] }

    // The song's shape

    /// How many breaks come before each line: what's drawn on one side of a break isn't still fading on the other.
    private(set) var act: [Int] = []

    /// The colour a line's words are sung in: the cover's second one in the chorus.
    func hot(_ i: Int) -> RGBA { colors.highlight(lift: feel.chorus[i] ? 1 : 0) }

    /// How strongly a held note has opened: it grows for as long as it's sung, and is let go in half a second.
    func hold(_ i: Int, _ k: Int, _ t: Double) -> Double {
        let v = feel.voice(i, k)
        guard v.held > 0, t > v.start, t < v.end + 0.5 else { return 0 }
        return v.swell(t) * (0.5 + 0.5 * E.ramp(t, from: v.start, v.end - v.start))
    }

    /// Stepping back in a break: 0 close on a line … 1 the whole picture. `near` is the line it's close to:
    /// the last one sung, then the next.
    struct StepBack { var rest: LyricsFeel.Rest, z: Double, last: Int, near: Int, count: Double }

    func stepBack(_ t: Double) -> StepBack? {
        guard let r = feel.rest(at: t), t > r.start + 0.7 else { return nil }
        let long = min(r.end - r.start, 30), rise = still ? 0.6 : min(2.6, 0.34 * long), fall = still ? 0.5 : min(2.2, 0.30 * long), lead = still ? 0.6 : 0.12
        let z = feel.calm(at: t, after: 0.7, rise: rise, fall: fall, lead: lead), last = (r.next ?? track.lines.count) - 1
        guard z > 0 else { return nil }
        return StepBack(rest: r, z: z, last: last, near: t > r.end - lead - fall ? r.next ?? last : last,
                        count: r.end.isFinite ? E.ramp(t, from: r.start + 0.7 + rise * 0.6, long - 0.7 - rise * 0.6 - lead - 0.1) : 0)
    }

    private static let small: Set<String> = ["a", "an", "the", "i", "of", "to", "in", "on", "and", "or", "is", "it", "at", "by", "for", "my", "your", "me", "be", "as", "so", "but",
                                             "with", "from", "that", "this", "we", "he", "she", "are", "was", "if", "its", "our", "their", "will", "i'm", "it's", "you", "there's", "we'll", "i'll"]

    /// What each word of a line weighs: little words small, the ones that are held or carry the line big.
    func weights(_ i: Int) -> [CGFloat] {
        let ws = track.lines[i].words
        guard ws.count > 1 else { return [1.35] }
        let voices = ws.indices.map { feel.voice(i, $0) }, small = ws.indices.map { Self.small.contains(LyricsIcons.fold(ws[$0].text)) && voices[$0].held < 0.4 }
        guard small.contains(false) else { return ws.map { _ in 1 } }
        func pull(_ k: Int) -> Double { small[k] ? 0 : (voices[k].end - voices[k].start) * (0.6 + 0.1 * Double(min(ws[k].text.count, 6))) }
        let key = ws.indices.max { pull($0) < pull($1) }!
        return ws.indices.map { k in small[k] ? 0.68 : 1 + 0.26 * CGFloat(voices[k].held) + (k == key ? 0.12 : 0) }
    }

    func between(_ table: [Double], _ x: Double) -> Double {
        let i = Int(x), last = table.count - 1
        return i >= last ? table[last] : table[i] + (table[i + 1] - table[i]) * (x - Double(i))
    }

    // Layers

    func box(_ p: CGPath, pad: CGFloat) -> CAShapeLayer {
        let l = CAShapeLayer(), b = p.isEmpty ? .zero : p.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)
        l.bounds = b
        l.position = CGPoint(x: b.midX, y: b.midY)
        l.path = p
        l.contentsScale = context.scale
        return l
    }

    func stroke(_ p: CGPath, _ width: CGFloat, _ c: RGBA) -> Strand {
        let w = max(width, 0.6), l = Strand(), edge = min(0.0030 * u, w * 0.7)
        line(l, p, w, c, pad: w)
        if context.overDesktop {
            let under = CAShapeLayer()
            line(under, p, w + 2 * edge, RGBA(0, 0, 0, 0.30), pad: w + 2 * edge)
            l.dress(under)
        }
        return l
    }

    private func line(_ l: CAShapeLayer, _ p: CGPath, _ width: CGFloat, _ c: RGBA, pad: CGFloat) {
        let b = p.isEmpty ? .zero : p.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)
        l.bounds = b
        l.position = CGPoint(x: b.midX, y: b.midY)
        l.path = p
        l.contentsScale = context.scale
        l.fillColor = nil
        l.strokeColor = c.cg
        l.lineWidth = width
        l.lineCap = .round
        l.lineJoin = .round
    }

    /// A filled shape drawn about the origin, which is its anchor.
    func shape(_ p: CGPath, _ c: RGBA) -> CAShapeLayer {
        let b = p.boundingBoxOfPath, r = max(abs(b.minX), abs(b.maxX), abs(b.minY), abs(b.maxY), 0.5) + 1
        let l = CAShapeLayer()
        l.bounds = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        l.path = p
        l.fillColor = c.cg
        l.contentsScale = context.scale
        return l
    }

    /// A soft round light, or a ring of it.
    static func glow(_ c: RGBA, ring: Bool = false) -> CGImage? {
        let n = ring ? 512 : 128, space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let g = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let stops = stride(from: 0.0, through: 1.0, by: ring ? 0.005 : 0.1).map { $0 }
        let cs = stops.map { x in RGBA(c.r, c.g, c.b, ring ? pow(max(1 - abs(x - 0.96) * 28, 0), 1.6) : pow(1 - x, 2.6)).cg } as CFArray
        guard let grad = CGGradient(colorsSpace: space, colors: cs, locations: stops.map { CGFloat($0) }) else { return nil }
        let m = CGPoint(x: n / 2, y: n / 2)
        g.drawRadialGradient(grad, startCenter: m, startRadius: 0, endCenter: m, endRadius: CGFloat(n / 2), options: [])
        return g.makeImage()
    }

    func sprite(_ i: CGImage?, radius r: CGFloat) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
        l.contents = i
        return l
    }

    /// A picture drawn once, the size of the screen, for what would be too many layers. At most `most` million pixels.
    func bake(_ most: Double, _ draw: (CGContext) -> Void) -> CGImage? {
        let s = context.size, k = min(max(context.scale, 1), CGFloat((most * 1e6 / Double(max(s.width * s.height, 1))).squareRoot()))
        guard let g = CGContext(data: nil, width: max(Int(s.width * k), 1), height: max(Int(s.height * k), 1), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.scaleBy(x: k, y: k)
        draw(g)
        return g.makeImage()
    }

    /// A four-pointed glint.
    static func glint(_ r: CGFloat) -> CGPath {
        let p = CGMutablePath(), w = r * 0.045
        for k in 0..<4 {
            let a = CGFloat(k) * .pi / 2, tip = CGPoint(x: cos(a) * r, y: sin(a) * r), m = CGPoint(x: cos(a + .pi / 4) * w * 1.6, y: sin(a + .pi / 4) * w * 1.6)
            if k == 0 { p.move(to: tip) } else { p.addLine(to: tip) }
            p.addLine(to: m)
        }
        p.closeSubpath()
        return p
    }

    // Type

    struct Lettering {
        let text: String, font: CTFont, outline: LyricsText.Outline
        var width: CGFloat { outline.width }
        var height: CGFloat { outline.height }
    }

    /// A word at `size`, smaller if it must be to fit `width`.
    func type(_ s: String, size: CGFloat, width: CGFloat, weight: NSFont.Weight = .semibold) -> Lettering {
        let f = LyricsText.font(context.font, size: size, weight: weight), o = LyricsText.outline(s, font: f)
        guard o.width > width else { return Lettering(text: s, font: f, outline: o) }
        let g = LyricsText.font(context.font, size: max(size * width / o.width * 0.995, 1), weight: weight)
        return Lettering(text: s, font: g, outline: LyricsText.outline(s, font: g))
    }

    func label(_ w: Lettering) -> CAShapeLayer {
        let l = LyricsText.layer(w.outline, color: colors.text, scale: context.scale)
        if let e = Self.emoji(w.text, font: w.font, scale: context.scale) { l.addSublayer(e) }
        if context.overDesktop {
            l.shadowPath = w.outline.path
            l.shadowColor = CGColor(gray: 0, alpha: 1)
            l.shadowOffset = .zero
            l.shadowRadius = 0.0065 * u
            l.shadowOpacity = 1
        }
        return l
    }

    /// The word as it's sung: its letters one by one when there's time to see them.
    func sung(_ w: Lettering, _ i: Int, _ k: Int) -> Sung {
        let v = feel.voice(i, k), hot = hot(i)
        guard v.end - v.start > 0.42, !w.text.unicodeScalars.contains(where: { $0.value > 0x2000 && $0.properties.isEmoji }) else {
            let l = label(w)
            return Sung(l, [Tinted(l, cold: colors.text, hot: hot)], voice: v)
        }
        let parts = LyricsText.letters(w.text, font: w.font)
        guard parts.count > 1, parts.count < 24 else { let l = label(w); return Sung(l, [Tinted(l, cold: colors.text, hot: hot)], voice: v) }
        let all = label(w)
        all.path = nil
        return Sung(all, parts.map { p in
            let l = CAShapeLayer(), b = p.path.boundingBoxOfPath.insetBy(dx: -1, dy: -1)
            l.bounds = b
            l.position = CGPoint(x: b.midX, y: b.midY)
            l.path = p.path
            l.contentsScale = context.scale
            all.addSublayer(l)
            return Tinted(l, cold: colors.text, hot: hot)
        }, voice: v)
    }

    /// Dark air behind a word, for over the desktop.
    func shade(_ w: Lettering) -> CALayer {
        let l = CALayer()
        l.contents = dark
        l.bounds = CGRect(x: 0, y: 0, width: w.width * 1.25 + 2.8 * w.height, height: w.height * 3.4)
        l.anchorPoint = CGPoint(x: 0.5, y: 0.54)
        return l
    }
    private(set) lazy var dark = Self.glow(RGBA(0, 0, 0))
    private(set) lazy var lights = [Self.glow(colors.highlight), Self.glow(colors.highlight(lift: 1))]
    /// The glow of a line's colour.
    func light(_ i: Int) -> CGImage? { lights[feel.chorus[i] ? 1 : 0] }
    /// How dark that pool is: hardly there, as the window the scene is in shades the words too.
    static let pool = 0.14

    /// The colour glyphs of a text, which have no outline to fill; in the coordinates of its outline.
    static func emoji(_ s: String, font: CTFont, scale: CGFloat) -> CALayer? {
        guard s.unicodeScalars.contains(where: { $0.value > 0x2000 && $0.properties.isEmoji }) else { return nil }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font as NSFont]))
        var a: CGFloat = 0, d: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, nil)), k = max(scale, 1)
        let runs = (CTLineGetGlyphRuns(line) as! [CTRun]).filter {
            CTFontGetSymbolicTraits((CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName] as! CTFont).contains(.traitColorGlyphs)
        }
        guard !runs.isEmpty, w > 0, let c = CGContext(data: nil, width: Int((w * k).rounded(.up)), height: Int(((a + d) * k).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: k, y: k)
        c.textPosition = .zero
        c.translateBy(x: 0, y: d)
        for r in runs { CTRunDraw(r, c, CFRange(location: 0, length: 0)) }
        let l = CALayer()
        l.frame = CGRect(x: 0, y: -d, width: w, height: a + d)
        l.contents = c.makeImage()
        return l
    }

    static func isRTL(_ s: String) -> Bool {
        for c in s.unicodeScalars where c.properties.isAlphabetic {
            return (0x590...0x8FF).contains(c.value) || (0xFB1D...0xFEFC).contains(c.value)
        }
        return false
    }

    /// Widths dealt in order into at most `rows` rows, as evenly as they go.
    static func rows(_ widths: [CGFloat], space: CGFloat, rows n: Int) -> [Range<Int>] {
        func deal(_ limit: CGFloat) -> [Range<Int>] {
            var out: [Range<Int>] = [], from = 0, x: CGFloat = 0
            for (i, w) in widths.enumerated() {
                if i > from, x + space + w > limit { out.append(from..<i); from = i; x = w } else { x += (i > from ? space : 0) + w }
            }
            if from < widths.count { out.append(from..<widths.count) }
            return out
        }
        var lo = widths.max() ?? 0, hi = widths.reduce(0, +) + space * CGFloat(widths.count)
        for _ in 0..<16 { let m = (lo + hi) / 2; if deal(m).count <= n { hi = m } else { lo = m } }
        return deal(hi)
    }
}
