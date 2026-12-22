//  LyricsScenePicture.swift — the lyrics styles whose words draw a picture: Terminal, Branch, Web,
//  Constellation (LyricScene has the rules). `PictureScene` is what they share, and Sky with them
//  (LyricsSceneSky.swift): when each line takes the stage, how warm each word is, and a window of
//  built lines around the cursor.

import AppKit
import QuartzCore
import CoreText

// MARK: - Shared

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
private struct Curve {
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

private extension CALayer {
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

private extension CAShapeLayer {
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

private extension CALayer {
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

// MARK: - Terminal

/// The song as a source file: a statement for every line, typed under a block cursor. The chorus is a function,
/// written out the first time and called after that; a break is waited out on a progress bar.
final class TerminalLyricScene: LyricScene {
    private let body: TerminalPicture
    override init(track: LyricsTrack, context: LyricSceneContext) {
        body = TerminalPicture(track: track, context: context, lead: 0.55)
        super.init(track: track, context: context)
        root.addSublayer(body.root)
    }
    override func render(at t: Double) { body.render(at: t) }
}

private final class TerminalPicture: PictureScene {
    private enum Tone { case mark, keyword, name, number, note }
    private enum Part { case word(Int, bare: Bool), quiet(String, Tone), icon(Int, String), newline(Int) }

    /// A run of characters in one place and one colour.
    private struct Token {
        var chars: [String]
        /// Cells from the token's left to each character, and past the last.
        var cells: [Int]
        /// When each is typed.
        var times: [Double] = []
        var row: Int, col: Int
        var word: Int?, icon: String?
        var tone: Tone
        /// Little words and the code itself are set lighter than the words that carry the line.
        var thin = true, bare = false
        /// The cursor doesn't follow it.
        var silent = false
        /// A held word: the letter whose key stays down, and how many more of it there's room for.
        var stuck = 0, more = 0
    }

    private struct Statement {
        var row: Int, rows: Int, tokens: [Token] = [], rtl = false
        var bar: Bar?
    }

    /// A break's progress bar: a row of cells that fill until the next line.
    private struct Bar { var row: Int, cells: Int, open: Double, from: Double, to: Double, end: Double, hot: RGBA }

    /// A held note: a letter repeats, or (where letters can't) the cursor stretches.
    private struct Held { var from: Double, to: Double, line: Int, word: Int, more: Int, rtl: Bool }

    private final class Typed {
        let token: Token, ink: Tinted?, layer: CALayer
        var pictures: [(index: Int, layer: CALayer)] = []
        var shown = -1
        init(_ t: Token, ink: Tinted?, layer: CALayer) { token = t; self.ink = ink; self.layer = layer }
    }

    private final class Block: PictureLine {
        var rows: [CALayer] = [], typed: [Typed] = [], numbers: [(layer: CALayer, at: Double)] = []
        var bar: (full: CAShapeLayer, empty: CAShapeLayer, left: CAShapeLayer)?, filled = -1, seconds = -1
    }

    private let size: CGFloat, cell: CGFloat, pitch: CGFloat, cols: Int, gutter: Int
    private let font: CTFont, thin: CTFont
    private var left: CGFloat = 0, home: CGFloat = 0
    private var statements: [Statement] = []
    private var rowTimes: [Double] = []
    /// Where the cursor goes, and when.
    private var stops: [(at: Double, row: Int, col: Int)] = []
    private var helds: [Held] = []
    /// Which time round each line's chorus is, from 1, and 0 for a verse; what's written about it goes on its first and last lines.
    private var round: [Int] = []
    /// reduceMotion: the first row of each statement's page, and when the page turns.
    private var pages: [(first: Int, at: Double)] = [], pageOf: [Int] = []
    private var pageRows = 8
    private var glyphs: [String: CGPath] = [:], thins: [String: CGPath] = [:]
    private let file = CALayer(), cursor = CALayer(), band = CALayer(), tildes = CALayer()
    private let status = CAShapeLayer()
    private var statusText = ""
    private var symbols: [String: (image: CGImage, size: CGSize)] = [:]
    private let bloom = CALayer()
    /// Over the desktop the file is a window of its own; elsewhere it's the whole screen.
    private var frame = CGRect.zero, ceiling: CGFloat = 0
    private let smallFont: CTFont
    private var window: LineWindow<Block>!

    private var tint = -1

    private static let scroll = 0.34

    override init(track: LyricsTrack, context: LyricSceneContext, lead: Double) {
        let u = context.unit, safe = context.safe
        // Room for a 26-character word and the gutter; asked to be larger still, a long word wraps.
        size = min(0.083 * u * context.typeScale * (context.overDesktop ? 0.76 : 1), safe.width / (0.62 * max(29 / max(context.typeScale, 1), 21)))
        font = LyricsText.mono(size: size, weight: .bold)
        thin = LyricsText.mono(size: size, weight: .regular)
        smallFont = LyricsText.mono(size: min(0.026 * u * max(min(context.typeScale, 1.25), 0.9), safe.width / 30), weight: .medium)
        let probe = LyricsText.outline("0", font: font)
        cell = max(probe.width, 0.5)
        pitch = size * 1.50
        gutter = 3
        cols = max(min(Int(safe.width / max(probe.width, 0.5)) - (context.overDesktop ? 6 : 4), context.overDesktop ? 38 : 46), 8)
        super.init(track: track, context: context, lead: lead)
        var n = 0
        for i in track.lines.indices { if feel.chorus[i], i == 0 || !feel.chorus[i - 1] { n += 1 }; round.append(feel.chorus[i] ? n : 0) }
        compose()
        build()
    }

    // The file

    /// Letters only, so it can stand as a name; nil when it can't.
    private func name(_ s: String) -> String? {
        let w = s.trimmingCharacters(in: .punctuationCharacters)
        guard !w.isEmpty, w.unicodeScalars.allSatisfy({ $0.value < 0x250 && $0.properties.isAlphabetic }) else { return nil }
        return w
    }

    /// The chorus, written out as a function and then called, its lines coming back as what it prints.
    private static let written = 100, printed = 101

    private func parts(_ line: LyricsTrack.Line, form: Int) -> [Part] {
        let n = line.words.count
        func w(_ k: Int, bare: Bool = false) -> [Part] {
            var p: [Part] = [.word(k, bare: bare)]
            if context.icons, let s = LyricsIcons.symbol(for: line.words[k].text) { p.append(.icon(k, s)) }
            return p
        }
        func q(_ s: String, _ t: Tone = .mark) -> [Part] { [.quiet(s, t)] }
        /// A run of words with spaces between, in quotes.
        func say(_ r: Range<Int>) -> [Part] { q("\"") + r.flatMap { k in (k > r.lowerBound ? q(" ") : []) + w(k) } + q("\"") }
        func names(_ r: Range<Int>) -> [Part] { r.flatMap { k in (k > r.lowerBound ? q(".") : []) + w(k, bare: true) } }
        let half = min(max((n + 1) / 2, 2), n - 1)
        switch form {
        case 0: return q("// ", .note) + (0..<n).flatMap { k in (k > 0 ? q(" ") : []) + w(k) }
        case 1: return q("let ", .keyword) + names(0..<1) + q(" = ") + say(1..<n)
        case 2: return n == 1 ? names(0..<1) + q("()") : names(0..<(n > 3 ? 2 : 1)) + q("(") + say((n > 3 ? 2 : 1)..<n) + q(")")
        case 3: return q("[") + (0..<n).flatMap { k in (k > 0 ? q(", ") : []) + say(k..<(k + 1)) } + q("]")
        case 4: return q("if ", .keyword) + q("(") + names(0..<1) + (half > 1 ? q("(") + say(1..<half) + q(")") : []) + q(") {")
            + [.newline(2)] + q("return ", .keyword) + say(half..<n) + [.newline(0)] + q("}")
        case 5: return q("while ", .keyword) + q("(") + names(0..<2) + q(") {") + [.newline(2)]
            + (n == 3 ? names(2..<3) + q("()") : names(2..<3) + q("(") + say(3..<n) + q(")")) + [.newline(0)] + q("}")
        case 6: return q("sing", .name) + q("(") + say(0..<n) + q(")")
        case Self.written: return say(0..<n)
        case Self.printed: return q("> ", .name) + (0..<n).flatMap { k in (k > 0 ? q(" ") : []) + w(k) }
        default: return q("return ", .keyword) + say(0..<n)
        }
    }

    private func form(_ line: LyricsTrack.Line, _ r: inout LyricsSeed, last: Int) -> Int {
        let n = line.words.count
        let bare = line.words.prefix(3).map { name($0.text) != nil }
        var can = [0, 6]
        if Self.isRTL(line.text) {}
        else if n == 1 { can = bare[0] ? [2, 2, 6] : [0, 6, 7] }
        else {
            if bare[0] { can += [1, 1] }
            if bare[0], n <= 3 || bare[1] { can += [2, 2] }
            if n <= 7 { can += [3] }
            if n >= 4, bare[0] { can += [4, 4] }
            if n >= 3, bare.allSatisfy({ $0 }) { can += [5] }
        }
        // Whole on one row if any form is.
        let fits = can.filter { f in
            var x = 0
            for p in parts(line, form: f) {
                switch p {
                case .newline(let to): x = to
                case .quiet(let s, _): x += s.count
                case .icon: x += 3
                case .word(let k, _): x += line.words[k].text.reduce(0) { $0 + Self.wide($1) }
                }
                if x > cols { return false }
            }
            return true
        }
        // Failing that, one with little about it.
        can = !fits.isEmpty ? fits : can.filter { $0 != 3 && $0 < 4 || $0 == 6 }
        let free = can.filter { $0 != last }
        return (free.isEmpty ? can : free)[Int(r.next() * Double(free.isEmpty ? can.count : free.count))]
    }

    private static func wide(_ c: Character) -> Int {
        guard let v = c.unicodeScalars.first?.value else { return 1 }
        return (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0xFE30...0xFE6F).contains(v) || (0xFF00...0xFF60).contains(v) || (0xFFE0...0xFFE6).contains(v) || v >= 0x1F000 ? 2 : 1
    }

    /// Scripts whose letters can be set one at a time.
    private static func loose(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { ($0.value < 0x530) || ($0.value >= 0x1E00 && $0.value < 0xFB00) || $0.value >= 0xFE30 && $0.value < 0xFE70 || $0.value >= 0xFF00 }
    }

    /// The letter of a held word whose key stays down: its last sung vowel. nil when it has none that can repeat.
    private static func vowel(_ chars: [String]) -> Int? {
        let l = chars.map { LyricsIcons.fold($0) }
        guard let end = l.lastIndex(where: { $0.count == 1 && $0 >= "a" && $0 <= "z" }) else { return nil }
        func sung(_ k: Int) -> Bool { "aeiou".contains(l[k].first ?? " ") || l[k] == "y" && k > 0 }
        var v = (0...end).filter(sung)
        // An e that only closes the word isn't sung.
        if l[end] == "e", let before = v.dropLast().last, before < end - 1 || v.count > 2 { v.removeLast() }
        guard let k = v.last else { return nil }
        // "raaain", "waaay", but "youuu".
        return k > 0 && v.contains(k - 1) && (l[k] == "i" || l[k] == "y") ? k - 1 : k
    }

    private func compose() {
        var row = 0, last = -1
        for (i, line) in track.lines.enumerated() {
            var seed = LyricsSeed(context.seed, 900 + i)
            let f = round[i] == 0 ? form(line, &seed, last: last) : round[i] == 1 ? Self.written : Self.printed
            last = f
            // How far in what wraps goes.
            let hang = f == Self.written ? 1 : 2, heavy = weights(i).map { $0 > 0.9 }
            var st = Statement(row: row, rows: 1), at = 0, indent = 0, r = 0
            var all = parts(line, form: f)
            if round[i] > 0, i == 0 || round[i - 1] == 0 {
                all = (round[i] == 1 ? [.quiet(cols < 19 ? "let " : "function ", .keyword), .quiet("chorus", .name), .quiet(cols < 19 ? " = {" : "() {", .mark), .newline(2)] : [.quiet("chorus", .name), .quiet("()", .mark), .newline(0)]) + all
            } else if round[i] == 1 { at = 2; indent = 2 }
            if round[i] == 1, i + 1 == round.count || round[i + 1] == 0 { all += [.newline(0), .quiet("}", .mark)] }
            func put(_ chars: [String], _ widths: [Int], _ tone: Tone, word: Int? = nil, icon: String? = nil) {
                var cells = [0]
                for w in widths { cells.append(cells.last! + w) }
                st.tokens.append(Token(chars: chars, cells: cells, row: r, col: at, word: word, icon: icon, tone: tone))
                at += cells.last!
            }
            func wrap() { r += 1; at = indent + hang }
            for (pi, p) in all.enumerated() {
                switch p {
                case .newline(let to): r += 1; indent = to; at = to
                case .quiet(let s, let tone):
                    let trailing = s.last == " "
                    if at + s.count - (trailing ? 1 : 0) > cols { wrap() }
                    put(s.map(String.init), s.map { _ in 1 }, tone)
                case .icon(let k, let name):
                    if at + 3 > cols { wrap() }
                    at += 1
                    put([""], [2], .name, word: k, icon: name)
                case .word(let k, let bare):
                    let text = bare ? (name(line.words[k].text) ?? line.words[k].text) : line.words[k].text
                    var chars: [String], widths: [Int]
                    if Self.loose(text) { chars = text.map(String.init); widths = text.map(Self.wide) }
                    else { chars = [text]; widths = [max(1, Int((LyricsText.outline(text, font: font).width / cell).rounded(.up)))] }
                    // What sits against the word's end goes with it, and so does its icon.
                    var tail = 0, after = pi + 1
                    if after < all.count, case .icon = all[after] { tail = 3; after += 1 }
                    for case .quiet(let s, _) in all[after...].prefix(while: { if case .quiet = $0 { return true }; return false }) {
                        let glued = s.prefix { $0 != " " }.count
                        tail += glued
                        if glued < s.count { break }
                    }
                    // A held word has room to be held in.
                    let v = feel.voice(i, k), held = v.held > 0.3, stuck = held && !still ? Self.vowel(chars) : nil
                    let w = widths.reduce(0, +), room = stuck == nil ? 0 : 4
                    let opened: Bool = { if case .quiet(let s, _)? = st.tokens.last.map({ Part.quiet($0.chars.joined(), $0.tone) }) { return s.hasSuffix("\"") }; return false }()
                    if at + w + max(tail, room) > cols, at > indent + hang + 1, w <= cols - indent - hang {
                        // An opening quote comes along.
                        if opened, let q = st.tokens.last, q.word == nil, q.chars == ["\""] {
                            st.tokens.removeLast(); wrap(); put(["\""], [1], .mark)
                        } else { wrap() }
                    }
                    // Longer than a row: it wraps where it must, like any editor.
                    while !chars.isEmpty {
                        var n = 0, x = 0
                        while n < chars.count, n == 0 || at + x + widths[n] <= cols { x += widths[n]; n += 1 }
                        let whole = n == chars.count && x == w
                        put(Array(chars.prefix(n)), Array(widths.prefix(n)), .name, word: k)
                        let q = st.tokens.count - 1
                        st.tokens[q].thin = !heavy[k]; st.tokens[q].bare = bare
                        if held, n == chars.count {
                            if whole, let stuck { st.tokens[q].stuck = stuck; st.tokens[q].more = max(min(cols - at - 1, 9, Int((v.end - v.start) * 5)), 0) }
                            helds.append(Held(from: 0, to: 0, line: i, word: k, more: st.tokens[q].more, rtl: Self.isRTL(line.text)))
                        }
                        chars.removeFirst(n); widths.removeFirst(n)
                        if !chars.isEmpty { wrap() }
                    }
                }
            }
            st.rows = r + 1
            if Self.isRTL(line.text) {
                // Words run right to left, row by row, inside the code that runs left to right.
                st.rtl = true
                for row in 0...r {
                    let mine = st.tokens.indices.filter { st.tokens[$0].row == row }
                    guard let a = mine.first(where: { st.tokens[$0].word != nil }), let b = mine.last(where: { st.tokens[$0].word != nil }) else { continue }
                    let edges = st.tokens[a].col + st.tokens[b].col + st.tokens[b].cells.last!
                    for k in a...b { st.tokens[k].col = edges - st.tokens[k].col - st.tokens[k].cells.last! }
                }
            }
            time(&st, i)
            wait(&st, i)
            statements.append(st)
            row += st.rows
        }
        // When each row opens, and where the cursor stands.
        rowTimes = [Double](repeating: .infinity, count: row)
        for st in statements {
            for tk in st.tokens where !tk.silent {
                let g = st.row + tk.row
                if let a = tk.times.first { rowTimes[g] = min(rowTimes[g], a) }
                for (j, a) in tk.times.enumerated() { stops.append((a, g, st.rtl && tk.word != nil ? max(tk.col - 1, 0) : tk.col + tk.cells[j + 1])) }
            }
            if let b = st.bar { for q in 0...b.cells { stops.append((b.from + (b.to - b.from) * Double(q) / Double(b.cells), st.row + b.row, 1 + q)) } }
        }
        for g in rowTimes.indices.reversed() where rowTimes[g] == .infinity { rowTimes[g] = g + 1 < rowTimes.count ? rowTimes[g + 1] : 0 }
        for g in rowTimes.indices.dropFirst() { rowTimes[g] = max(rowTimes[g], rowTimes[g - 1]) }
        for k in stops.indices.dropFirst() { stops[k].at = max(stops[k].at, stops[k - 1].at) }
    }

    /// A break is a line of code too: it waits, and shows how much of the wait is left.
    private func wait(_ st: inout Statement, _ i: Int) {
        guard let rest = feel.rests.first(where: { $0.next == i + 1 }) else { return }
        let long = max(Int((rest.end - rest.start).rounded()), 1), cells = max(min(cols - 8, 18), 3)
        var at = 0, clock = rest.start + 0.5
        func put(_ s: String, _ tone: Tone, col: Int? = nil) {
            let c = s.map(String.init)
            st.tokens.append(Token(chars: c, cells: Array(0...c.count), times: c.indices.map { _ in clock += still ? 0 : 0.034; return clock }, row: st.rows, col: col ?? at, tone: tone))
            at += c.count
        }
        put("await ", .keyword); put("rest", .name); put("(", .mark); put("\(long)", .number); put(")", .mark)
        st.rows += 1; at = 0; clock += 0.25
        put("[", .mark)
        let open = clock
        put("]", .mark, col: cells + 1)
        st.tokens[st.tokens.count - 1].silent = true
        st.tokens[st.tokens.count - 1].times = [open]
        st.bar = Bar(row: st.rows, cells: cells, open: open, from: open + 0.1, to: max(enter[i + 1] - 0.1, open + 0.5), end: rest.end, hot: hot(i + 1))
        st.rows += 1
    }

    /// Each word's characters over the time it's sung; the code around them in the gaps.
    private func time(_ st: inout Statement, _ i: Int) {
        let words = track.lines[i].words, out = i + 1 < enter.count ? enter[i + 1] : .infinity
        let finish = words.map { w -> Double in
            let d = max(w.end - w.start, 0.05)
            return w.start + min(d * 0.8, 0.07 * Double(w.text.count) + 0.06)
        }
        var run: [Int] = [], from = enter[i], lastWord: Int?
        func flush(_ to: Double, lead: Bool) {
            let n = run.reduce(0) { $0 + st.tokens[$1].chars.count }
            guard n > 0 else { return }
            let step = max(min(0.034, (to - from) / Double(n + 1)), 0)
            var j = 0
            for k in run {
                st.tokens[k].times = st.tokens[k].chars.indices.map { _ in
                    j += 1
                    return lead ? to - step * Double(n - j + 1) : from + step * Double(j)
                }
            }
            run = []
        }
        var k = 0
        while k < st.tokens.count {
            guard let w = st.tokens[k].word, st.tokens[k].icon == nil else { run.append(k); k += 1; continue }
            if lastWord != w {
                flush(words[w].start, lead: lastWord == nil)
                // All of this word's pieces share its time.
                let mine = st.tokens.indices.filter { st.tokens[$0].word == w && st.tokens[$0].icon == nil }
                let n = mine.reduce(0) { $0 + st.tokens[$1].chars.count }
                var j = 0
                for m in mine {
                    st.tokens[m].times = st.tokens[m].chars.indices.map { _ in
                        defer { j += 1 }
                        return still ? words[w].start : words[w].start + (finish[w] - words[w].start) * Double(j) / Double(max(n, 1))
                    }
                }
                lastWord = w
                from = finish[w]
                // What follows a held word waits until it's let go.
                if let h = helds.lastIndex(where: { $0.line == i && $0.word == w }) {
                    let v = feel.voice(i, w), go = max(v.end - min(0.3, 0.2 * (v.end - v.start)), from)
                    helds[h].from = from; helds[h].to = go
                    from = go
                }
            }
            k += 1
        }
        flush(max(out, from), lead: false)
    }

    // The screen

    private func ink(_ t: Tone) -> RGBA {
        let c = colors
        switch t {
        case .mark: return c.secondary.mixed(RGBA(0, 0, 0), 0.12)
        // The cover's other colour, or one across the wheel; quieter than the word being sung, so nothing is mistaken for it.
        case .keyword: return c.secondary.mixed(c.accent ?? Self.turned(c.highlight, 0.52), 0.58)
        case .name: return c.secondary.mixed(c.accent == nil ? Self.turned(c.highlight, 0.36) : c.highlight, 0.50)
        case .number: return c.secondary.mixed(c.text, 0.55)
        case .note: return c.secondary
        }
    }

    /// The colour's hue moved round the wheel, at an even, softened strength.
    private static func turned(_ c: RGBA, _ by: Double) -> RGBA {
        let top = max(c.r, c.g, c.b), d = top - min(c.r, c.g, c.b)
        guard d > 0.02 else { return c }
        var h = top == c.r ? (c.g - c.b) / d : top == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d
        h = (h / 6 + by + 1).truncatingRemainder(dividingBy: 1) * 6
        func part(_ n: Double) -> Double { let k = (n + h).truncatingRemainder(dividingBy: 6); return 0.88 * (1 - 0.48 * max(0, min(k, 4 - k, 1))) }
        return RGBA(part(5), part(3), part(1))
    }

    private func glyph(_ s: String, thin light: Bool) -> CGPath {
        if let p = light ? thins[s] : glyphs[s] { return p }
        let p = LyricsText.outline(s, font: light ? thin : font).path
        if light { thins[s] = p } else { glyphs[s] = p }
        return p
    }

    /// The token's first `n` characters, and its held letter `more` times over.
    private func path(_ t: Token, _ n: Int, more: Int = 0) -> CGPath {
        let p = CGMutablePath()
        for q in 0..<n + more where t.chars[q <= t.stuck ? q : max(q - more, t.stuck)] != " " {
            let j = more == 0 ? q : q <= t.stuck ? q : max(q - more, t.stuck), slide = CGFloat(q - j) * cell
            let room = CGFloat(t.cells[j + 1] - t.cells[j]) * cell
            // Wide characters centre in their two cells.
            let g = glyph(t.chars[j], thin: t.thin), b = t.cells[j + 1] - t.cells[j] > 1 && !g.isEmpty ? (room - g.boundingBoxOfPath.width) / 2 - g.boundingBoxOfPath.minX : 0
            p.addPath(g, transform: CGAffineTransform(translationX: CGFloat(t.cells[j]) * cell + b + slide, y: 0))
        }
        return p
    }

    private func make(_ i: Int) -> Block {
        let b = Block(), st = statements[i]
        let hot = hot(i)
        for k in 0..<st.rows {
            let l = CALayer()
            b.layer.addSublayer(l); b.rows.append(l)
            // The chorus is a block of the file, marked right across the screen.
            guard round[i] > 0, st.bar.map({ k < $0.row - 1 }) ?? true else { continue }
            let mark = CALayer(), edge = CALayer()
            mark.backgroundColor = RGBA(hot.r, hot.g, hot.b, 0.13).cg
            mark.frame = CGRect(x: frame.minX - left, y: -CGFloat(k) * pitch + size * 0.28 - pitch / 2, width: frame.width, height: pitch)
            edge.backgroundColor = hot.cg
            edge.frame = CGRect(x: 0, y: 0, width: 0.007 * u, height: pitch)
            mark.addSublayer(edge)
            l.addSublayer(mark)
            b.numbers.append((mark, rowTimes[st.row + k]))
        }
        for tk in st.tokens {
            let at = CGPoint(x: CGFloat(tk.col) * cell, y: -CGFloat(tk.row) * pitch)
            if let name = tk.icon {
                let l = CALayer()
                let h = CTFontGetCapHeight(font), w = 2 * cell
                if let im = symbols[symbol(name, i)] {
                    let r = min(w / max(im.size.width, 1), 1.12 * h / max(im.size.height, 1))
                    l.bounds = CGRect(x: 0, y: 0, width: im.size.width * r, height: im.size.height * r)
                    l.contents = im.image
                }
                l.position = CGPoint(x: at.x + w / 2, y: at.y + h / 2)
                b.rows[tk.row].addSublayer(l)
                b.typed.append(Typed(tk, ink: nil, layer: l))
                continue
            }
            let l = CAShapeLayer()
            l.bounds = CGRect(x: 0, y: -size * 0.3, width: CGFloat(tk.cells.last!) * cell, height: size * 1.3)
            l.anchorPoint = .zero
            l.position = CGPoint(x: at.x, y: at.y - size * 0.3)
            l.contentsScale = context.scale
            let ink = tk.word != nil ? Tinted(l, cold: tk.bare ? colors.text.mixed(self.ink(.keyword), 0.38) : colors.text, hot: hot) : Tinted(l, cold: self.ink(tk.tone), hot: self.ink(tk.tone))
            b.rows[tk.row].addSublayer(l)
            let typed = Typed(tk, ink: ink, layer: l)
            if tk.word != nil {
                for (j, c) in tk.chars.enumerated() {
                    guard let e = Self.emoji(c, font: font, scale: context.scale) else { continue }
                    let room = CGFloat(tk.cells[j + 1] - tk.cells[j]) * cell
                    e.setAffineTransform(CGAffineTransform(scaleX: min(1, room / e.bounds.width), y: min(1, room / e.bounds.width)))
                    e.position.x = CGFloat(tk.cells[j]) * cell + room / 2
                    l.addSublayer(e)
                    typed.pictures.append((j, e))
                }
            }
            b.typed.append(typed)
        }
        for r in 0..<st.rows {
            let o = LyricsText.outline("\(st.row + r + 1)", font: LyricsText.mono(size: size * 0.62, weight: .medium))
            let l = LyricsText.layer(o, color: colors.secondary.mixed(RGBA(0, 0, 0), 0.35), scale: context.scale)
            l.anchorPoint = CGPoint(x: 1, y: 0)
            l.position = CGPoint(x: -0.9 * cell, y: -CGFloat(r) * pitch - o.descent)
            b.rows[r].addSublayer(l)
            b.numbers.append((l, rowTimes[st.row + r]))
        }
        if let bar = st.bar {
            let layers = [bar.hot, ink(.mark).mixed(RGBA(0, 0, 0), 0.35), colors.text].enumerated().map { k, c in
                let l = CAShapeLayer()
                l.position = CGPoint(x: CGFloat(k < 2 ? 1 : bar.cells + 3) * cell, y: -CGFloat(bar.row) * pitch)
                l.fillColor = c.cg
                l.contentsScale = context.scale
                b.rows[bar.row].addSublayer(l)
                return l
            }
            b.bar = (layers[0], layers[1], layers[2])
        }
        return b
    }

    /// An icon in the colour of the line it's in.
    private func symbol(_ name: String, _ i: Int) -> String { round[i] > 0 ? name + "+" : name }

    private static func symbol(_ name: String, height: CGFloat, color: RGBA, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        guard let im = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: max(height, 4), weight: .semibold)) else { return nil }
        let w = Int((im.size.width * scale).rounded(.up)), h = Int((im.size.height * scale).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        im.draw(in: all)
        NSGraphicsContext.restoreGraphicsState()
        c.setBlendMode(.sourceIn)
        c.setFillColor(color.cg)
        c.fill(all)
        return c.makeImage().map { ($0, im.size) }
    }

    private func build() {
        let safe = context.safe, over = context.overDesktop
        for (i, st) in statements.enumerated() {
            for case let name? in st.tokens.map(\.icon) where symbols[symbol(name, i)] == nil {
                symbols[symbol(name, i)] = Self.symbol(name, height: CTFontGetCapHeight(font), color: hot(i), scale: max(context.scale, 1) * 2)
            }
        }
        // The widest row decides where the column sits, so the file is centred as a whole.
        let widest = statements.flatMap { $0.tokens }.map { $0.col + $0.cells.last! }.max() ?? 20
        let w = CGFloat(min(max(widest + 1, min(cols, 34)), cols) + gutter) * cell
        let small = CTFontGetSize(smallFont)
        left = safe.midX - w / 2 + CGFloat(gutter) * cell
        root.addSublayer(file)
        if over {
            let tall = min(pitch * 7.2 + small * 5, safe.height), wide = min(w + 2 * cell, safe.width)
            frame = CGRect(x: safe.midX - wide / 2, y: safe.midY - tall / 2, width: wide, height: tall)
            ceiling = frame.maxY - small * 2.4
            let card = CAShapeLayer(), round = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: 0.022 * u, cornerHeight: 0.022 * u, transform: nil)
            card.frame = frame
            card.path = round
            card.fillColor = RGBA(0.055, 0.055, 0.07, 0.84).cg
            card.strokeColor = RGBA(1, 1, 1, 0.13).cg
            card.lineWidth = max(0.001 * u, 0.5)
            card.contentsScale = context.scale
            file.addSublayer(card)
        } else {
            frame = CGRect(x: 0, y: safe.minY, width: context.size.width, height: safe.height)
            ceiling = safe.maxY
        }
        let foot = frame.minY + small * (over ? 0.9 : 0.4)
        home = over ? foot + small * 1.6 + pitch * 1.1 : safe.minY + safe.height * 0.30
        band.bounds = CGRect(x: 0, y: 0, width: frame.width, height: pitch)
        band.opacity = over ? 0.10 : 0.07
        file.addSublayer(band)
        func slug(_ s: String) -> String {
            let w = s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
            return w.isEmpty ? "untitled" : String(w.prefix(28))
        }
        let nameLayer = LyricsText.layer(LyricsText.outline(slug(context.title) + ".js", font: smallFont), color: colors.secondary, scale: context.scale)
        nameLayer.anchorPoint = .zero
        nameLayer.position = CGPoint(x: left - CGFloat(gutter) * cell + 0.6 * cell, y: over ? frame.maxY - small * 2.0 : foot)
        file.addSublayer(nameLayer)
        status.anchorPoint = CGPoint(x: 1, y: 0)
        status.position = CGPoint(x: left - CGFloat(gutter) * cell + w, y: foot)
        status.fillColor = colors.secondary.cg
        status.contentsScale = context.scale
        file.addSublayer(status)

        // The empty screen under the file, the way vi draws it.
        let tilde = LyricsText.outline("~", font: LyricsText.mono(size: size * 0.62, weight: .medium))
        let p = CGMutablePath()
        for k in 1..<40 where home - CGFloat(k) * pitch - size * 0.2 > foot + small * 1.4 {
            p.addPath(tilde.path, transform: CGAffineTransform(translationX: -0.9 * cell - tilde.width, y: -CGFloat(k) * pitch))
        }
        if !p.isEmpty {
            let l = box(p, pad: 1)
            l.fillColor = colors.secondary.mixed(RGBA(0, 0, 0), 0.55).cg
            tildes.addSublayer(l)
        }
        file.addSublayer(tildes)

        pageRows = max(Int((ceiling - foot - small * 2.4) / pitch), 1)
        for (i, st) in statements.enumerated() {
            if let p = pages.last, st.row + st.rows - p.first <= pageRows {} else { pages.append((st.row, enter[i])) }
            pageOf.append(pages.count - 1)
        }
        window = LineWindow(host: file, count: statements.count) { [unowned self] in self.make($0) }
        cursor.bounds = CGRect(x: 0, y: 0, width: cell * 0.92, height: size * 1.16)
        cursor.anchorPoint = .zero
        bloom.bounds = CGRect(x: 0, y: 0, width: size * 5.2, height: size * 5.2)
        file.addSublayer(bloom)
        file.addSublayer(cursor)
    }

    override func render(at t: Double) {
        guard let first = enter.first, let c = onStage(t) ?? (enter.isEmpty ? nil : 0) else { return }
        let opening = first < 1.5 ? 1 : E.smooth(E.ramp(t, from: first - 0.35, 0.35))
        file.fade(opening)
        guard opening > 0 else { return }

        // Where the file has scrolled to: every row that has opened, the latest easing in.
        var r = rowTimes.partition(after: t), at = Double(max(r - 1, 0))
        let opened = max(r - 1, 0)
        while r > 1, t < rowTimes[r - 1] + Self.scroll { at -= 1 - E.smooth((t - rowTimes[r - 1]) / Self.scroll); r -= 1 }
        let page = pageOf[c], top = ceiling - pitch * 0.9
        // With no motion the file is read a page at a time; a statement longer than one pushes its own top off.
        let head = max(pages[page].first, opened - pageRows + 1)
        func y(_ row: Int) -> CGFloat { still ? top - CGFloat(row - head) * pitch : home + CGFloat(at - Double(row)) * pitch }

        let reach = Int(context.size.height / pitch) + 2
        var lo = c
        while lo > 0, c - lo < 24, statements[lo].row > opened - reach { lo -= 1 }
        window.keep(lo, c + 1)
        let calm = stepBack(t)?.z ?? 0
        for (i, b) in window.live {
            let st = statements[i]
            b.layer.move(CGPoint(x: left, y: y(st.row)))
            let a = age(i, t, over: 0.4)
            var o = between([1, 0.50, 0.36, 0.28, 0.22, 0.18], a)
            // A chorus stays up as a whole while it's sung; with nobody singing, there's time to read back.
            if round[i] > 0, round[i] == round[c] { o = max(o, 0.72) }
            o = max(o, 0.70 * calm)
            if still { o *= pageOf[i] == page ? E.ramp(t, from: pages[page].at, 0.3) : 0 }
            b.layer.fade(i > c ? 0 : o)
            // Row by row, the top of the file fades out of the screen.
            for (r, l) in b.rows.enumerated() { l.fade(still ? (st.row + r >= head ? 1 : 0) : E.clamp(Double((ceiling - y(st.row + r) - size * 0.8) / (pitch * 0.9)))) }
            guard i <= c, o > 0 else { continue }
            for n in b.numbers { n.layer.fade(t >= n.at ? 1 : 0) }
            for k in b.typed {
                let n = k.token.times.partition(after: t) { $0 }, more = k.token.more > 0 && i == c && n == k.token.chars.count ? repeats(helds.first { $0.line == i && $0.word == k.token.word }!, t) : 0
                if n + 1000 * more != k.shown {
                    k.shown = n + 1000 * more
                    if let l = k.layer as? CAShapeLayer { l.path = n > 0 ? path(k.token, n, more: more) : nil }
                    for p in k.pictures { p.layer.fade(n > p.index ? 1 : 0) }
                }
                guard let w = k.token.word else { continue }
                let h = heat(t, i, w)
                k.ink?.heat(h)
                if k.token.icon != nil { k.layer.fade(n > 0 ? (0.62 + 0.38 * h) * E.ramp(t, from: k.token.times[0], 0.12) : 0) }
                else if k.token.chars.count == 1 || still { k.layer.fade(n > 0 ? E.ramp(t, from: k.token.times[0], 0.1) + (still ? 0 : 0.15) : 0) }
            }
            if let bar = st.bar { pose(bar, b, t) }
        }

        // The cursor: it glides to the next cell, and blinks once nothing has been typed for a while.
        let s = stops.partition(after: t)
        var row = statements[0].row, col = 0.0, idle = t - (first - 1)
        if s > 0 {
            let a = stops[s - 1]
            row = a.row; col = Double(a.col); idle = t - a.at
            if !still, s > 1, stops[s - 2].row == a.row {
                let k = E.outCubic((t - a.at) / 0.06)
                col = Double(stops[s - 2].col) + (Double(a.col) - Double(stops[s - 2].col)) * k
            }
        }
        // The page has turned before anything's typed on it.
        if still, row < head { row = head; col = 0 }
        // A key held down: the letters it repeats push the cursor along, or it stretches; it glows for as long as the note.
        var held = 0.0, wide = 1.0
        let hs = helds.partition(after: t) { $0.from }
        if hs > 0, case let h = helds[hs - 1], t < feel.voice(h.line, h.word).end + 0.5 {
            held = hold(h.line, h.word, t)
            if t < h.to {
                idle = 0
                if h.more > 0 { col += Double(repeats(h, t)) }
                else if !still { wide += 2.4 * E.smooth(E.ramp(t, from: h.from, h.to - 0.2 - h.from)) * (1 - E.smooth((t - h.to + 0.2) / 0.2)); if h.rtl { col -= wide - 1 } }
            }
        }
        if let b = statements[c].bar, t > b.open, t < b.to { idle = 0 }
        dye(feel.lift(at: t))
        let w = cell * 0.92 * CGFloat(wide)
        if cursor.bounds.width != w { cursor.bounds.size.width = w }
        cursor.move(CGPoint(x: left + CGFloat(col) * cell + cell * 0.06, y: y(row) - size * 0.30))
        let beat = (idle - 0.5).truncatingRemainder(dividingBy: 1.06)
        cursor.fade(still || idle < 0.5 ? 1 : beat < 0.53 ? 1 - E.smooth((beat) / 0.08) : E.smooth((beat - 0.53) / 0.08))
        // Every key lights the screen around it a little.
        bloom.move(CGPoint(x: cursor.position.x + w / 2, y: cursor.position.y + size * 0.58))
        bloom.fade(still ? 0.18 + 0.3 * held : 0.16 + 0.26 * exp(-max(idle, 0) * 5) + 0.40 * held)
        bloom.size(still || context.overDesktop ? 1 : CGFloat(1 + 0.7 * held))
        band.move(CGPoint(x: frame.midX, y: (still ? y(row) : home) + size * 0.28))
        tildes.move(CGPoint(x: left, y: home))
        tildes.fade(still ? 0 : 1 - (Double(opened) - at) * 3)      // out of a new row's way
        say("Ln \(row + 1), Col \(Int(col.rounded()) + 1)")
    }

    /// How many more times a held letter has come: one after another while the note lasts, taken back as it's let go.
    private func repeats(_ h: Held, _ t: Double) -> Int {
        guard h.more > 0, t > h.from, t < h.to else { return 0 }
        let back = h.to - min(0.22, 0.3 * (h.to - h.from))
        return t < back ? Int(E.ramp(t, from: h.from + 0.1, back - h.from - 0.25) * Double(h.more) + 0.02) : Int((Double(h.more) * (h.to - t) / (h.to - back)).rounded(.up))
    }

    private func pose(_ bar: Bar, _ b: Block, _ t: Double) {
        guard let l = b.bar else { return }
        let on = t >= bar.open, n = on ? min(max(Int((t - bar.from) / (bar.to - bar.from) * Double(bar.cells)), 0), bar.cells) : -1
        let s = on ? max(Int((bar.end - t).rounded(.up)), 0) : -1
        if n != b.filled {
            b.filled = n
            func run(_ c: String, _ r: Range<Int>, thin: Bool) -> CGPath {
                let p = CGMutablePath(), g = glyph(c, thin: thin)
                for q in r { p.addPath(g, transform: CGAffineTransform(translationX: CGFloat(q) * cell, y: 0)) }
                return p
            }
            l.full.path = n > 0 ? run("#", 0..<n, thin: false) : nil
            l.empty.path = n >= 0 && n < bar.cells - 1 ? run("-", n + 1..<bar.cells, thin: true) : nil
        }
        guard s != b.seconds else { return }
        b.seconds = s
        l.left.path = s < 0 ? nil : LyricsText.outline("\(s / 60):\(s % 60 < 10 ? "0" : "")\(s % 60)", font: thin).path
    }

    /// The cursor and the row it's on are in the colour of the song's part.
    private func dye(_ lift: Double) {
        let s = Int((lift * 24).rounded())
        guard s != tint else { return }
        if tint < 0 || (s > 12) != (tint > 12) { bloom.contents = lights[s > 12 ? 1 : 0] }
        tint = s
        let c = colors.highlight(lift: Double(s) / 24).cg
        cursor.backgroundColor = c; band.backgroundColor = c
    }

    private func say(_ s: String) {
        guard s != statusText else { return }
        statusText = s
        let o = LyricsText.outline(s, font: smallFont)
        status.bounds = CGRect(x: 0, y: -o.descent, width: o.width, height: o.height)
        status.path = o.path
    }
}

private extension Array {
    /// How many, in order, have come by `t`.
    func partition(after t: Double, _ at: (Element) -> Double) -> Int {
        var lo = 0, hi = count
        while lo < hi { let m = (lo + hi) / 2; if at(self[m]) <= t { lo = m + 1 } else { hi = m } }
        return lo
    }
}
private extension Array where Element == Double {
    func partition(after t: Double) -> Int { partition(after: t) { $0 } }
}
private extension Array where Element == (at: Double, row: Int, col: Int) {
    func partition(after t: Double) -> Int { partition(after: t) { $0.at } }
}

// MARK: - Branch

/// A hanging vine: every line a branch off the stem, every word a flower that opens on it. In a break the
/// view steps back to the whole plant, whose stem grows on to where the next line will be.
final class BranchLyricScene: LyricScene {
    private let body: BranchPicture
    override init(track: LyricsTrack, context: LyricSceneContext) {
        body = BranchPicture(track: PictureScene.apart(track), context: context, lead: 0.5)
        super.init(track: track, context: context)
        root.addSublayer(body.root)
    }
    override func render(at t: Double) { body.render(at: t) }
}

/// A stem that tapers, thin at the tip while it grows (and after, unless another piece goes on from it).
private final class Limb {
    let curve: Curve, layer = CAShapeLayer()
    private let thick: (from: CGFloat, to: CGFloat), tip: CGFloat, blunt: Bool, casing: CAShapeLayer?
    private var shown = -1

    init(_ c: Curve, from: CGFloat, to: CGFloat, color: RGBA, scale: CGFloat, edge: CGFloat, blunt: Bool = false) {
        self.blunt = blunt; curve = c; thick = (from / 2, to / 2); tip = min(from * 9, c.length * 0.5)
        casing = edge > 0 ? CAShapeLayer() : nil
        let b = c.path.boundingBoxOfPath.insetBy(dx: -from - edge, dy: -from - edge)
        for l in [casing, layer].compactMap({ $0 }) {
            l.bounds = b
            l.position = CGPoint(x: b.midX, y: b.midY)
            l.contentsScale = scale
            l.fillColor = color.cg
        }
        casing?.fillColor = RGBA(0, 0, 0, 0.30).cg
        casing?.strokeColor = RGBA(0, 0, 0, 0.30).cg
        casing?.lineWidth = 2 * edge
    }

    func hang(on l: CALayer) { if let casing { l.addSublayer(casing) }; l.addSublayer(layer) }

    func grow(_ f: Double) {
        let s = Int((E.clamp(f) * 700).rounded())
        guard s != shown else { return }
        shown = s
        let p = s > 0 ? Self.path(curve, to: CGFloat(s) / 700 * curve.length, thick, tip: blunt ? tip * CGFloat(700 - s) / 300 : tip) : nil
        layer.path = p; casing?.path = p
    }

    /// Both sides of the curve up to `end` along it.
    static func path(_ c: Curve, to end: CGFloat, _ thick: (from: CGFloat, to: CGFloat), tip: CGFloat) -> CGPath {
        var a: [CGPoint] = [], b: [CGPoint] = []
        let n = c.points.count
        a.reserveCapacity(n + 1); b.reserveCapacity(n)
        for j in 0..<n where c.along[j] < end || j == 0 {
            let q = c.points[j], e = c.points[min(j + 1, n - 1)], d = c.points[max(j - 1, 0)], l = max(hypot(e.x - d.x, e.y - d.y), 0.001)
            let w = (thick.from + (thick.to - thick.from) * c.along[j] / max(c.length, 0.001)) * (tip > 0 ? min(1, 0.22 + (end - c.along[j]) / tip) : 1), x = -(e.y - d.y) / l * w, y = (e.x - d.x) / l * w
            a.append(CGPoint(x: q.x + x, y: q.y + y)); b.append(CGPoint(x: q.x - x, y: q.y - y))
        }
        let last = c.at(Double(end / max(c.length, 0.001))), w = (thick.from + (thick.to - thick.from) * end / max(c.length, 0.001)) * (tip > 0 ? 0.22 : 1)
        a.append(CGPoint(x: last.point.x - sin(last.angle) * w, y: last.point.y + cos(last.angle) * w))
        b.append(CGPoint(x: last.point.x + sin(last.angle) * w, y: last.point.y - cos(last.angle) * w))
        let p = CGMutablePath()
        p.addLines(between: a + b.reversed())
        p.closeSubpath()
        return p
    }
}

private final class BranchPicture: PictureScene {
    private struct Row {
        var words: Range<Int>
        /// Each word's centre along the row, from the stem.
        var x: [CGFloat]
        var width: CGFloat, drop: CGFloat
    }

    /// What's needed of every line to know where the others are: no outlines kept.
    private struct Plan {
        var rows: [Row], size: CGFloat, pitch: CGFloat, width: CGFloat, dir: CGFloat, heavy: [CGFloat]
        /// How far the view follows the rows down.
        var follow: CGFloat
        var drop: CGFloat { rows.last!.drop }
        /// How high the first row's words stand.
        var head: CGFloat { size * (rows[0].words.map { heavy[$0] }.max() ?? 1) * 1.25 }
    }

    private final class Bloom {
        let word: Int, label: Sung, flower: Tinted, glow: CALayer, at: CGPoint, home: CGPoint, turn: CGFloat, size: CGFloat
        var shade: CALayer?
        /// Nothing about it changes before, or after.
        var span = 0.0...1.0, posed: Int?
        /// Petals it sheds as it opens: each its own way down.
        var petals: [(layer: CALayer, drift: CGFloat, fall: CGFloat, phase: Double, late: Double)] = []
        /// A held note's: they open under it one after another, and drift off when it's let go.
        var crown: [(layer: CALayer, angle: CGFloat, from: Double, drift: CGFloat, fall: CGFloat, phase: Double)] = []
        init(word: Int, label: Sung, flower: Tinted, glow: CALayer, at: CGPoint, home: CGPoint, turn: CGFloat, size: CGFloat) {
            self.word = word; self.label = label; self.flower = flower; self.glow = glow; self.at = at; self.home = home; self.turn = turn; self.size = size
        }
    }

    private final class Shoot {
        let vine: Limb, twine: CAShapeLayer, sap: CAShapeLayer, tip: CALayer
        var curve: Curve { vine.curve }
        /// (when the tip sets off, when it arrives, how far along it then is)
        var legs: [(from: Double, to: Double, share: Double)] = []
        var twigs: [(layer: CALayer, share: Double)] = []
        /// The chorus's: small flowers all along it.
        var buds: [(layer: CALayer, share: Double, turn: CGFloat)] = []
        var span = 0.0...1.0, posed: Int?
        init(vine: Limb, twine: CAShapeLayer, sap: CAShapeLayer, tip: CALayer) {
            self.vine = vine; self.twine = twine; self.sap = sap; self.tip = tip
        }
        func grown(_ t: Double) -> Double {
            var f = 0.0
            for l in legs {
                guard t > l.from else { break }
                f += (l.share - f) * (t >= l.to ? 1 : E.smooth((t - l.from) / (l.to - l.from)))
            }
            return f
        }
        func time(of share: Double) -> Double {
            var before = 0.0
            for l in legs {
                if share <= l.share { return l.from + (l.to - l.from) * (share - before) / max(l.share - before, 1e-6) }
                before = l.share
            }
            return legs.last?.to ?? 0
        }
    }

    private final class Vine: PictureLine {
        let words = CALayer(), shades = CALayer()
        var shoots: [Shoot] = [], blooms: [Bloom] = [], stems: [(limb: Limb, from: Double, to: Double)] = []
        /// When everything on it has come to rest, and whether it was posed so.
        var rests = 0.0, settled = false
    }

    private var plans: [Plan] = []
    private let view = CALayer()
    private var window: LineWindow<Vine>!
    private let glow: CGImage?, leaf: RGBA
    private let sprout: CGFloat, thick: CGFloat

    private static let turn = 0.75, shrink = 0.80

    override init(track: LyricsTrack, context: LyricSceneContext, lead: Double) {
        glow = Self.glow(context.colors.highlight)
        leaf = context.colors.secondary.mixed(context.colors.highlight, 0.30).mixed(RGBA(0, 0, 0), 0.22)
        sprout = 0.10 * context.unit
        thick = 0.0125 * context.unit
        super.init(track: track, context: context, lead: lead)
        plans = track.lines.indices.map(plan)
        if !context.overDesktop { thicket() }
        if !still, !context.overDesktop { pollen() }
        root.addSublayer(view)
        window = LineWindow(host: view, count: plans.count) { [unowned self] in self.make($0) }
    }

    private func bark(_ i: Int) -> RGBA { colors.secondary.mixed(hot(i), feel.chorus[i] ? 0.45 : 0.22) }

    // Around it

    /// Specks of light rising through the dark behind it.
    private var motes: [(layer: CALayer, x: CGFloat, y: Double, rise: Double, sway: Double, phase: Double, light: Double)] = []
    /// Petals coming down all over the screen while the chorus lasts.
    private var snow: [(layer: CALayer, x: CGFloat, y: Double, fall: Double, sway: Double, phase: Double, light: Double)] = []
    private var drawn = -1.0
    private func pollen() {
        var seed = LyricsSeed(context.seed, 11)
        let wide = max(context.size.width / context.size.height / 1.6, 0.6)
        for _ in 0..<min(Int(20 * wide), 40) {
            let l = sprite(glow, radius: CGFloat(seed.range(0.006, 0.017)) * u)
            root.addSublayer(l)
            motes.append((l, CGFloat(seed.next()) * context.size.width, seed.next(), seed.range(0.006, 0.020), seed.range(0.010, 0.040), seed.range(0, 6.28), seed.range(0.3, 0.95)))
        }
        for _ in 0..<min(Int(16 * wide), 30) {
            let l = shape(Self.petal(CGFloat(seed.range(0.014, 0.030)) * u), colors.highlight(lift: 1).mixed(colors.text, seed.range(0, 0.4)))
            l.isHidden = true; l.opacity = 0
            root.addSublayer(l)
            snow.append((l, CGFloat(seed.next()) * context.size.width, seed.next(), seed.range(0.045, 0.085), seed.range(0.03, 0.08), seed.range(0, 6.28), seed.range(0.35, 0.85)))
        }
    }

    /// Leaves and boughs out of focus at the edges of the screen, on a small picture; and the blossom that comes out on them in the chorus.
    private let far = CALayer(), farBloom = CALayer()
    private func thicket() {
        var seed = LyricsSeed(context.seed, 12)
        let w = context.size.width, h = context.size.height
        /// Boughs come in from the sides and hang, thickest in the corners.
        var boughs: [(curve: Curve, thick: CGFloat, leaves: [(CGPoint, CGFloat, CGFloat)])] = []
        for k in 0..<Int(max(9 * w / h / 1.6, 7)) {
            let left = k % 2 == 0, high = seed.next() < 0.68
            var p = CGPoint(x: left ? -0.04 * w : 1.04 * w, y: h * CGFloat(high ? seed.range(0.62, 1.08) : seed.range(-0.02, 0.26))), a = (left ? 0 : Double.pi) + (left ? 1 : -1) * seed.range(-0.5, 0.35)
            let long = CGFloat(seed.range(0.36, 0.72)) * u, bend = (left ? -1 : 1) * seed.range(0.2, 1.3) * (high ? 1 : -0.7)
            var pts = [p], leaves: [(CGPoint, CGFloat, CGFloat)] = []
            for j in 0..<26 {
                a += bend / 26 + seed.range(-0.05, 0.05)
                p = CGPoint(x: p.x + CGFloat(cos(a)) * long / 26, y: p.y + CGFloat(sin(a)) * long / 26)
                pts.append(p)
                if j > 2 { leaves.append((p, CGFloat(a) + (j % 2 == 0 ? 0.9 : -0.9) + CGFloat(seed.range(-0.3, 0.3)), CGFloat(seed.range(0.045, 0.095)) * u)) }
            }
            boughs.append((Curve(pts), CGFloat(seed.range(0.008, 0.016)) * u, leaves))
        }
        func paint(_ blossom: Bool) -> CGImage? {
            var seed = LyricsSeed(context.seed, 13)
            let sharp = bake(0.08) { g in
                for b in boughs {
                    if !blossom {
                        g.setFillColor(leaf.cg)
                        g.addPath(Limb.path(b.curve, to: b.curve.length, (b.thick / 2, b.thick / 6), tip: b.thick)); g.fillPath()
                    }
                    for (p, a, l) in b.leaves {
                        let on = seed.next(), dim = seed.range(0.45, 1)
                        if blossom, on > 0.62 { continue }
                        g.saveGState()
                        g.translateBy(x: p.x, y: p.y); g.rotate(by: a)
                        g.setAlpha(CGFloat(dim))
                        g.setFillColor((blossom ? colors.highlight(lift: 1).mixed(colors.text, 0.4 * on) : leaf).cg)
                        g.addPath(blossom ? Self.flower(l * 0.42, on) : Self.blade(l)); g.fillPath()
                        g.restoreGState()
                    }
                }
            }
            // Out of focus: the same picture many times, a little to every side.
            return sharp.flatMap { im in bake(0.03) { g in
                g.setAlpha(1 / 22)
                g.setBlendMode(.plusLighter)
                for k in 0..<22 {
                    let a = Double(k) * 2.4, r = 0.028 * u * CGFloat((Double(k) + 0.5) / 22).squareRoot()
                    g.draw(im, in: CGRect(x: CGFloat(cos(a)) * r, y: CGFloat(sin(a)) * r, width: w, height: h))
                }
            } }
        }
        for (l, image) in [(far, paint(false)), (farBloom, paint(true))] {
            l.bounds = CGRect(x: 0, y: 0, width: w * 1.06, height: h * 1.06)
            l.contents = image
        }
        far.opacity = 0.28
        farBloom.position = CGPoint(x: w * 0.53, y: h * 0.53)
        farBloom.opacity = 0; farBloom.isHidden = true
        far.position = CGPoint(x: w / 2, y: h / 2)
        root.addSublayer(far)
        farBloom.position = far.position
        root.addSublayer(farBloom)
    }

    // The branches

    private func widths(_ i: Int, _ size: CGFloat, _ heavy: [CGFloat], _ most: CGFloat) -> [CGFloat] {
        zip(track.lines[i].words, heavy).map { w, k in
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: w.text, attributes: [.font: LyricsText.font(context.font, size: size * k, weight: .semibold) as NSFont]))
            return min(CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)), most)
        }
    }

    private func most() -> CGFloat { min(context.safe.width * 0.90, (context.isWide ? 3.0 : 2.3) * u) - sprout }

    private func plan(_ i: Int) -> Plan {
        let line = track.lines[i], most = most(), heavy = weights(i)
        var size = (context.isWide ? 0.128 : 0.108) * u * context.typeScale, seed = LyricsSeed(context.seed, 2000 + i)
        let extra = line.words.map { _ in CGFloat(seed.range(0, 0.035)) * u }
        // Measured once, then in proportion.
        let full = widths(i, size, heavy, .infinity), first = size
        while true {
            let gap = max(0.034 * u, size * 0.42), w = full.map { min($0 * size / first, most) }
            let total = w.reduce(0, +) + gap * CGFloat(w.count - 1) + extra.reduce(0, +)
            var n = max(Int((total / most).rounded(.up)), 1), deal: [Range<Int>] = []
            let padded = zip(w, extra).map { min($0 + $1, most) }
            repeat {
                deal = Self.rows(padded, space: gap, rows: n)
                n += 1
            } while deal.contains { r in padded[r].reduce(0, +) + gap * CGFloat(r.count - 1) > most + 0.5 } && n <= w.count
            let pitch = size * 1.45 + 0.125 * u, room = context.safe.height * 0.80
            let tall = CGFloat(deal.count - 1) * pitch + size * 1.6 + 0.10 * u
            if tall > room, size > 0.022 * u { size *= 0.92; continue }
            var rows: [Row] = []
            for (r, words) in deal.enumerated() {
                var x = sprout, xs: [CGFloat] = []
                for k in words { xs.append(x + w[k] / 2); x += w[k] + gap + extra[k] }
                rows.append(Row(words: words, x: xs, width: xs.last! + w[words.upperBound - 1] / 2, drop: CGFloat(r) * pitch))
            }
            let over = CGFloat(deal.count - 1) * pitch
            let follow = over > 0 ? min(1, max(context.safe.height * 0.30, 0) / over) : 0
            return Plan(rows: rows, size: size, pitch: pitch, width: rows.map(\.width).max()!, dir: Self.isRTL(line.text) ? -1 : 1, heavy: heavy, follow: follow)
        }
    }

    /// From line i's joint on the stem to the next line's.
    private func step(_ i: Int) -> CGPoint {
        let a = plans[i], b = plans[i + 1]
        let x = { (p: Plan) -> CGFloat in -p.dir * p.width / 2 }
        // Wherever the next line starts, the stem never has far to go across.
        let far = 0.30 * u, dx = a.dir == b.dir ? min(max(x(b) - x(a), -far), far) : x(b) - x(a)
        return CGPoint(x: dx, y: -(a.drop + b.head + 0.17 * u))
    }

    /// Where line i's joint sits on screen while it has the stage.
    private func focus(_ i: Int, _ t: Double) -> CGPoint {
        let p = plans[i], s = context.safe
        var x = s.midX - p.dir * p.width / 2
        var y = s.minY + s.height * 0.41 + p.drop * (1 - p.follow) * 0.5
        guard !still else { return CGPoint(x: x, y: s.midY + p.drop / 2 - p.size * 0.5) }
        // A little after the tip, sideways and down.
        var was = p.width / 2
        for row in p.rows {
            for (k, w) in row.words.enumerated() {
                let a = word(i, w).start
                guard t > a - 0.3 else { break }
                let e = CGFloat(E.smooth((t - a + 0.3) / 1.1))
                x -= p.dir * (row.x[k] - was) * e * 0.07
                was = row.x[k]
                if k == 0, row.drop > 0 { y += p.pitch * p.follow * CGFloat(E.smooth((t - a + 0.3) / 0.8)) }
            }
        }
        return CGPoint(x: x, y: y)
    }

    /// The first line, or the first after a break: its stem comes down from the top of the screen.
    private func leads(_ i: Int) -> Bool { i == 0 || act[i] != act[i - 1] }

    private func make(_ i: Int) -> Vine {
        let v = Vine(), p = plans[i], line = track.lines[i], d = p.dir, loud = feel.chorus[i], hot = hot(i), bark = bark(i)
        let leaf = loud ? leaf.mixed(hot, 0.25) : leaf, edge = context.overDesktop ? 0.0030 * u : 0
        var seed = LyricsSeed(context.seed, 3000 + i)
        let stemLayer = CALayer(), twigLayer = CALayer(), vineLayer = CALayer(), wordLayer = v.words
        let shadeLayer = v.shades
        for l in [shadeLayer, stemLayer, twigLayer, vineLayer, wordLayer] { v.layer.addSublayer(l) }

        func limb(_ c: Curve, _ from: CGFloat, _ to: CGFloat, blunt: Bool = false) -> Limb { Limb(c, from: from, to: to, color: bark, scale: context.scale, edge: edge, blunt: blunt) }
        func stem(_ pts: [CGPoint], from: Double, to: Double) {
            let l = limb(Curve(pts), thick, thick * 0.92, blunt: true)
            l.hang(on: stemLayer)
            v.stems.append((l, from, to))
        }
        let lift = 0.060 * u, lap = 0.006 * u        // each piece runs on under the next
        if leads(i), !still {
            // It comes down from the top of the screen.
            stem(Curve.bezier(CGPoint(x: -0.10 * u * d, y: context.size.height * 0.95), CGPoint(x: 0.10 * u * d, y: context.size.height * 0.62), CGPoint(x: 0, y: 0.35 * u), CGPoint(x: 0, y: lift), steps: 40) + [CGPoint(x: 0, y: lift - lap)],
                 from: enter[i] - 0.5, to: enter[i] + 0.05)
        }
        if i + 1 < plans.count, !leads(i + 1), !still {
            // Across under this branch, then straight down past where the next one's words will stand.
            let s = step(i), from = CGPoint(x: 0, y: -p.drop + lift), clear = CGPoint(x: s.x, y: s.y + plans[i + 1].head + 0.05 * u), end = CGPoint(x: s.x, y: s.y + lift - lap)
            let mid = from.y - clear.y
            stem(Curve.bezier(from, CGPoint(x: from.x, y: from.y - mid * 0.85), CGPoint(x: clear.x, y: clear.y + mid * 0.75), clear, steps: 40) + [end],
                 from: enter[i + 1] - 0.28, to: enter[i + 1] + 0.08)
        }

        for (r, row) in p.rows.enumerated() {
            let y0 = -row.drop, firstAt = word(i, row.words.lowerBound).start
            let before = row.words.lowerBound > 0 ? word(i, row.words.lowerBound - 1).start : enter[i]
            let off = r == 0 ? enter[i] : before + (firstAt - before) * 0.35
            if r > 0, !still {
                let top = -p.rows[r - 1].drop + lift, bow = CGFloat(seed.range(-0.012, 0.012)) * u
                stem(Curve.bezier(CGPoint(x: 0, y: top), CGPoint(x: bow, y: top - p.pitch * 0.33), CGPoint(x: bow, y: top - p.pitch * 0.67), CGPoint(x: 0, y: y0 + lift - lap), steps: 14), from: before, to: max(off, before + 0.1))
            }
            // The branch: off the stem in a curve, then a slow wave to the end and a curl.
            let wave = 0.026 * u, a1 = seed.range(0, 2 * .pi), a2 = seed.range(0, 2 * .pi)
            let l1 = seed.range(0.85, 1.25) * Double(u), l2 = seed.range(0.42, 0.56) * Double(u)
            func height(_ x: CGFloat) -> CGFloat {
                let k = CGFloat(E.smooth(Double((x - sprout * 0.7) / (0.16 * u))))
                return y0 + k * wave * CGFloat(sin(Double(x) / l1 * 2 * .pi + a1) + 0.40 * sin(Double(x) / l2 * 2 * .pi + a2))
            }
            var pts = Curve.bezier(CGPoint(x: 0, y: y0 + lift), CGPoint(x: 0, y: y0 + lift * 0.25), CGPoint(x: sprout * 0.3, y: y0), CGPoint(x: sprout * 0.7, y: y0), steps: 14)
            let end = max(row.width + 0.015 * u, min(0.72 * u, most())), dx = 0.010 * u
            var x = sprout * 0.7 + dx
            while x < end { pts.append(CGPoint(x: x, y: height(x))); x += dx }
            // The curl.
            var at = pts.last!, dir = atan2(height(end) - height(end - dx), dx)
            let way: CGFloat = seed.next() < 0.7 ? -1 : 1, curl = 34
            for k in 0..<curl {
                dir += way * (0.022 + 0.0118 * CGFloat(k))
                let s = 0.0070 * u
                at = CGPoint(x: at.x + cos(dir) * s, y: at.y + sin(dir) * s)
                pts.append(at)
            }
            let vine = limb(Curve(pts.map { CGPoint(x: $0.x * d, y: $0.y) }), thick * 0.92, thick * 0.26), curve = vine.curve
            // A thinner one winding round it.
            let turns = seed.range(0.13, 0.17) * Double(u), phase = seed.range(0, 6)
            let twinePts = stride(from: 0, to: pts.count - curl, by: 1).map { j -> CGPoint in
                let q = pts[j], left = Double(pts.count - curl - 1 - j)
                let fade: CGFloat = CGFloat(E.clamp(Double(j) / 14)) * CGFloat(E.clamp(left / 10))
                let wind: Double = sin(Double(q.x) / turns * 2 * Double.pi + phase)
                return CGPoint(x: q.x * d, y: q.y + fade * 0.0125 * u * CGFloat(wind))
            }
            let twine = stroke(Curve(twinePts).path, 0.0024 * u, bark.mixed(RGBA(0, 0, 0), 0.25))
            let sap = stroke(curve.path, thick * 0.42, hot)
            let tip = sprite(light(i), radius: 0.040 * u)
            let shoot = Shoot(vine: vine, twine: twine, sap: sap, tip: tip)

            // The words stand on it, clear of the highest it gets under them.
            func share(_ x: CGFloat) -> Double {
                let j = pts.firstIndex { $0.x >= x } ?? pts.count - 1
                return Double(curve.along[j] / max(curve.length, 0.001))
            }
            var leaves = off
            for (k, w) in row.words.enumerated() {
                let cx = row.x[k], at = word(i, w).start, s = share(cx), heavy = p.heavy[w], held = feel.voice(i, w).held
                let go = max(leaves, at - 1.1)
                shoot.legs.append((go, max(at, go + (k == 0 ? 0.16 : 0.05)), s))
                leaves = at
                let o = type(line.words[w].text, size: p.size * heavy, width: most())
                let half = o.width / 2
                var top = -CGFloat.infinity
                for q in stride(from: cx - half, through: cx + half, by: max(0.02 * u, o.width / 24)) { top = max(top, height(q)) }
                let label = sung(o, i, w)
                let h = height(cx), home = CGPoint(x: cx * d, y: max(top, h + 0.006 * u) + 0.030 * u + o.height / 2)
                let size = 0.020 + 0.014 * min(heavy, 1.4)
                let petals = blossom(size * u, seed.range(0, 1), colors.text, heart: hot)
                petals.position = CGPoint(x: cx * d, y: h)
                let halo = sprite(light(i), radius: 0.105 * u)
                halo.position = petals.position
                let bloom = Bloom(word: w, label: label, flower: Tinted(petals, cold: colors.text.mixed(bark, 0.15), hot: hot), glow: halo,
                                  at: petals.position, home: home, turn: CGFloat(seed.range(-0.9, 0.9)), size: size * u)
                if context.overDesktop {
                    let s = shade(o)
                    s.position = home
                    shadeLayer.addSublayer(s)
                    bloom.shade = s
                }
                wordLayer.addSublayer(halo)
                if held > 0.05 {
                    // Petals under it, from the middle out to either side, each opening in its turn.
                    let n = 5 + 2 * Int((held * 2).rounded()), v = feel.voice(i, w), long = (0.085 + 0.045 * CGFloat(held)) * u
                    for j in 0..<n {
                        let side: CGFloat = j % 2 == 0 ? 1 : -1, out = CGFloat((j + 1) / 2) / CGFloat((n - 1) / 2)
                        let l = CAShapeLayer(), size = long * (1 - 0.30 * out)
                        l.bounds = CGRect(x: 0, y: -size, width: 2 * size, height: 2 * size)
                        l.anchorPoint = CGPoint(x: 0, y: 0.5)
                        l.path = Self.leafPetal(size)
                        l.fillColor = hot.mixed(colors.text, 0.12 + 0.30 * Double(1 - out)).mixed(RGBA(0, 0, 0), j % 2 == 0 ? 0 : 0.14).cg
                        l.contentsScale = context.scale
                        l.position = petals.position
                        wordLayer.addSublayer(l)
                        bloom.crown.append((l, -.pi / 2 + side * out * 1.42, v.start + 0.10 + (v.end - v.start) * 0.80 * Double(j) / Double(n), CGFloat(seed.range(-0.10, 0.14)) * u + side * 0.03 * u,
                                            CGFloat(seed.range(0.20, 0.34)) * u, seed.range(0, 6.28)))
                    }
                }
                for _ in 0..<(still ? 0 : 4) {
                    let l = shape(Self.petal(CGFloat(seed.range(0.013, 0.021)) * u), hot.mixed(colors.text, seed.range(0, 0.5)))
                    wordLayer.addSublayer(l)
                    bloom.petals.append((l, CGFloat(seed.range(-0.07, 0.07)) * u, CGFloat(seed.range(0.10, 0.20)) * u, seed.range(0, 6.28), seed.range(0, 0.25)))
                }
                wordLayer.addSublayer(petals); wordLayer.addSublayer(label.layer)
                v.blooms.append(bloom)
            }
            let lastAt = word(i, row.words.upperBound - 1).start
            shoot.legs.append((lastAt + 0.08, lastAt + 0.85, 1))

            // Twigs hang under the branch, between the flowers; in the chorus they flower too.
            var tx = sprout * 0.9
            while tx < end - 0.02 * u {
                tx += CGFloat(seed.range(0.060, 0.130)) * u
                guard tx < end, !zip(row.x, row.words).contains(where: { abs($0 - tx) < (feel.voice(i, $1).held > 0.3 ? 0.10 : 0.034) * u }) else { continue }
                let long = CGFloat(seed.range(0.042, r + 1 < p.rows.count ? 0.062 : 0.090)) * u, up = seed.next() < 0.12 ? CGFloat(0.35) : 1, lean = CGFloat(seed.range(-0.25, 0.95)) * d
                let l = shape(Self.twig(long * up, lean: lean, leaves: 1 + Int(seed.next() * 3), &seed), leaf)
                l.position = CGPoint(x: tx * d, y: height(tx))
                if loud {
                    let f = blossom(CGFloat(seed.range(0.014, 0.021)) * u, seed.next(), hot.mixed(colors.text, seed.range(0.05, 0.45)), heart: hot)
                    f.position = CGPoint(x: lean * long * up, y: -long * up)
                    l.addSublayer(f)
                }
                twigLayer.addSublayer(l)
                shoot.twigs.append((l, share(tx)))
            }
            if loud {
                var bx = sprout * 1.1
                while bx < end - 0.01 * u {
                    bx += CGFloat(seed.range(0.040, 0.085)) * u
                    guard bx < end, !row.x.contains(where: { abs($0 - bx) < 0.045 * u }) else { continue }
                    let f = blossom(CGFloat(seed.range(0.013, 0.023)) * u, seed.next(), hot.mixed(colors.text, seed.range(0, 0.55)), heart: hot)
                    f.position = CGPoint(x: bx * d, y: height(bx) + CGFloat(seed.range(-0.012, 0.012)) * u)
                    shoot.buds.append((f, share(bx), CGFloat(seed.range(-1.2, 1.2))))
                }
            }
            vineLayer.hang(twine); vine.hang(on: vineLayer); vineLayer.hang(sap)
            vineLayer.addSublayer(tip)
            for b in shoot.buds { vineLayer.addSublayer(b.layer) }
            v.shoots.append(shoot)
        }
        for s in v.shoots { s.span = s.legs[0].from...(s.legs.last!.to + 2.4) }
        for b in v.blooms { let c = cool[i][b.word]; b.span = word(i, b.word).start...(max(feel.voice(i, b.word).end, word(i, b.word).end, c.at + c.over) + 3.6) }
        v.rests = max(feel.voice(i, line.words.count - 1).end, line.words.last!.end) + 3.6
        if i + 1 < enter.count { v.rests = max(v.rests, enter[i + 1] + 0.2) }
        return v
    }

    /// A flower with its heart, in one layer.
    private func blossom(_ r: CGFloat, _ turn: Double, _ c: RGBA, heart: RGBA) -> CAShapeLayer {
        let l = shape(Self.flower(r, turn), c), h = CAShapeLayer(), p = CGMutablePath()
        p.addEllipse(in: CGRect(x: -r * 0.17, y: -r * 0.17, width: r * 0.34, height: r * 0.34))
        for k in 0..<5 {
            let a = (CGFloat(k) / 5 + CGFloat(turn)) * 2 * .pi, d = r * 0.055
            p.addEllipse(in: CGRect(x: cos(a) * r * 0.40 - d, y: sin(a) * r * 0.40 - d, width: 2 * d, height: 2 * d))
        }
        h.path = p
        h.fillColor = heart.mixed(RGBA(0, 0, 0), 0.42).cg
        h.contentsScale = context.scale
        l.addSublayer(h)
        return l
    }

    private static func petal(_ l: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -l / 2, y: 0))
        p.addCurve(to: CGPoint(x: l / 2, y: 0), control1: CGPoint(x: -l * 0.2, y: l * 0.42), control2: CGPoint(x: l * 0.38, y: l * 0.40))
        p.addCurve(to: CGPoint(x: -l / 2, y: 0), control1: CGPoint(x: l * 0.38, y: -l * 0.22), control2: CGPoint(x: -l * 0.2, y: -l * 0.26))
        return p
    }

    /// A long petal from the origin, broad past its middle.
    private static func leafPetal(_ l: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: l * 0.08, y: 0))
        p.addCurve(to: CGPoint(x: l, y: 0), control1: CGPoint(x: l * 0.30, y: l * 0.16), control2: CGPoint(x: l * 0.80, y: l * 0.36))
        p.addCurve(to: CGPoint(x: l * 0.08, y: 0), control1: CGPoint(x: l * 0.80, y: -l * 0.36), control2: CGPoint(x: l * 0.30, y: -l * 0.16))
        return p
    }

    /// Five petals, each with a nick in its edge.
    private static func flower(_ r: CGFloat, _ turn: Double) -> CGPath {
        let p = CGMutablePath(), petal = CGMutablePath()
        petal.move(to: CGPoint(x: r * 0.10, y: 0))
        petal.addCurve(to: CGPoint(x: r * 0.97, y: r * 0.15), control1: CGPoint(x: r * 0.30, y: r * 0.42), control2: CGPoint(x: r * 0.80, y: r * 0.52))
        petal.addLine(to: CGPoint(x: r * 0.86, y: 0))
        petal.addLine(to: CGPoint(x: r * 0.97, y: -r * 0.15))
        petal.addCurve(to: CGPoint(x: r * 0.10, y: 0), control1: CGPoint(x: r * 0.80, y: -r * 0.52), control2: CGPoint(x: r * 0.30, y: -r * 0.42))
        petal.closeSubpath()
        for k in 0..<5 { p.addPath(petal, transform: CGAffineTransform(rotationAngle: (CGFloat(k) / 5 + CGFloat(turn)) * 2 * .pi)) }
        return p
    }

    /// One leaf, from the origin.
    private static func blade(_ l: CGFloat) -> CGPath {
        let b = CGMutablePath(), h = l * 0.30
        b.move(to: .zero)
        b.addCurve(to: CGPoint(x: l, y: 0), control1: CGPoint(x: l * 0.25, y: h), control2: CGPoint(x: l * 0.65, y: h * 0.9))
        b.addCurve(to: .zero, control1: CGPoint(x: l * 0.65, y: -h * 0.9), control2: CGPoint(x: l * 0.25, y: -h))
        return b
    }

    /// A drooping stalk with leaves down it, from the origin.
    private static func twig(_ long: CGFloat, lean: CGFloat, leaves: Int, _ seed: inout LyricsSeed) -> CGPath {
        let end = CGPoint(x: lean * long, y: -long)
        let c = Curve(Curve.bezier(.zero, CGPoint(x: lean * long * 0.9, y: -long * 0.1), CGPoint(x: end.x, y: -long * 0.55), end, steps: 12))
        let p = CGMutablePath(), w = long * 0.030 + 0.2
        p.addPath(Limb.path(c, to: c.length, (w, w), tip: w))
        for k in 0..<leaves {
            let f = k == 0 ? 1 : 1 - Double(k) * 0.30, q = c.at(f)
            let side: CGFloat = k == 0 ? 0 : k % 2 == 0 ? 0.85 : -0.85
            p.addPath(blade(long * CGFloat(seed.range(0.42, 0.58))), transform: CGAffineTransform(translationX: q.point.x, y: q.point.y).rotated(by: q.angle + side))
        }
        return p
    }

    // The whole plant

    /// Every line so far as a shoot off one long stem that winds across the screen; and the piece of stem still to grow.
    private final class Plant {
        let from: Double, picture = CALayer()
        var joints: [Int: (at: CGPoint, angle: CGFloat, scale: CGFloat)] = [:]
        var ghost: CAShapeLayer?, limb: Limb?, tip: CALayer?
        var buds: [(dim: CALayer, open: CALayer, share: Double)] = []
        init(from: Double) { self.from = from }
    }
    private var plant: Plant?

    private func grow(_ b: StepBack) -> Plant {
        if let p = plant, p.from == b.rest.start { return p }
        plant?.picture.removeFromSuperlayer()
        let a = Plant(from: b.rest.start), s = context.safe, lines = Array(max(b.last - 43, 0)...b.last), n = lines.count
        var seed = LyricsSeed(context.seed, 700)
        // The stem: across and back, as often as the shoots need.
        let passes = n <= 7 ? 1 : n <= 20 ? 2 : 3, w = min(s.width, 3.2 * u), h = min(s.height, 1.7 * u), band = h / CGFloat(passes)
        var knots: [CGPoint] = []
        for p in 0..<passes {
            let y = h / 2 - band * (CGFloat(p) + 0.5), way: CGFloat = p % 2 == 0 ? 1 : -1
            for k in 0...6 {
                let f = CGFloat(k) / 6, swing = band * (passes == 1 ? 0.14 : 0.13) * CGFloat(sin(Double(f) * 2 * .pi + Double(p) * 1.3 + 0.4)) + CGFloat(seed.range(-0.016, 0.016)) * u
                knots.append(CGPoint(x: way * (f - 0.5) * w * (passes > 1 ? 0.78 : 0.86), y: y + swing))
            }
            if p + 1 < passes { knots.append(CGPoint(x: way * w * 0.445, y: y - band * 0.5)) }
        }
        knots.insert(CGPoint(x: -context.size.width * 0.54, y: min(h / 2 + 0.02 * u, knots[0].y + 0.16 * u)), at: 0)
        // A smooth run through them (Catmull–Rom).
        var pts: [CGPoint] = []
        for k in 0..<(knots.count - 1) {
            let p0 = knots[max(k - 1, 0)], p1 = knots[k], p2 = knots[k + 1], p3 = knots[min(k + 2, knots.count - 1)]
            pts += Curve.bezier(p1, CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6), CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6), p2, steps: 18).dropLast()
        }
        pts.append(knots.last!)
        let stem = Curve(pts), ahead = b.rest.next == nil ? 0.02 : min(0.52 * u / stem.length, 0.34), g = min(max((20 / CGFloat(n)).squareRoot(), 0.68), 1.45)
        let start = 0.13 / CGFloat(passes)
        func joint(_ j: Int) -> CGFloat { start + (1 - ahead - 0.035 - start) * (n > 1 ? CGFloat(j) / CGFloat(n - 1) : 0.6) }
        let grown = Curve(Array(pts.prefix { _ in true }.enumerated().filter { stem.along[$0.offset] <= stem.length * (1 - ahead) }.map(\.element)))
        struct Sprig { var line: Int, curve: Curve, side: CGFloat }
        var sprigs: [Sprig] = []
        for (j, i) in lines.enumerated() {
            let q = stem.at(Double(joint(j))), words = track.lines[i].words.count
            let long = min((0.130 + 0.028 * CGFloat(min(words, 9))) * g * u, band * 0.60) * CGFloat(seed.range(0.88, 1.10)), steps = 30
            // The last one leans back, clear of where the stem goes on.
            let back = i == b.last && b.rest.next != nil, lean = CGFloat(back ? 1.75 : seed.range(0.95, 1.35))
            func grow(_ side: CGFloat) -> [CGPoint] {
                var a0 = q.angle + side * lean, p = q.point, run = [p]
                for k in 0..<steps {
                    a0 -= (back ? -side : side) * (0.030 + (k > steps - 8 ? 0.30 : 0))
                    p = CGPoint(x: p.x + cos(a0) * long / CGFloat(steps), y: p.y + sin(a0) * long / CGFloat(steps))
                    run.append(p)
                }
                return run
            }
            // To either side in turn, unless that's off the screen.
            var side: CGFloat = j % 2 == 0 ? 1 : -1, run = grow(side)
            if run.contains(where: { abs($0.x) > w / 2 || abs($0.y) > s.height / 2 }) { side = -side; run = grow(side) }
            sprigs.append(Sprig(line: i, curve: Curve(run), side: side))
            a.joints[i] = (q.point, 0, 0.17 * g)
        }
        // Light about the ones in flower, on a picture of its own: it's all soft, so a tiny one does.
        let lit = context.overDesktop ? [] : sprigs.filter { feel.chorus[$0.line] }, aura = CALayer(), drawn = CALayer()
        if !lit.isEmpty {
            aura.contents = bake(0.03) { c in
                c.translateBy(x: s.midX, y: s.midY)
                c.setAlpha(0.22)
                for sp in lit {
                    guard let i = light(sp.line) else { continue }
                    let q = sp.curve.at(0.6).point, r = 0.20 * g * u
                    c.draw(i, in: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
                }
            }
        }
        drawn.contents = bake(1.6) { c in
            c.translateBy(x: s.midX, y: s.midY)
            func fill(_ p: CGPath, _ color: RGBA, at q: CGPoint = .zero, turn: CGFloat = 0) {
                c.saveGState()
                c.translateBy(x: q.x, y: q.y); c.rotate(by: turn)
                if context.overDesktop { c.setStrokeColor(RGBA(0, 0, 0, 0.35).cg); c.setLineWidth(0.004 * u); c.addPath(p); c.strokePath() }
                c.setFillColor(color.cg); c.addPath(p); c.fillPath()
                c.restoreGState()
            }
            let stout = thick * 0.95
            // Leaves on the stem itself, wherever nothing grows.
            var along = 0.05
            while along < Double(1 - ahead) - 0.02 {
                let q = stem.at(along), side = seed.next() < 0.5 ? 1.0 : -1
                fill(Self.blade(CGFloat(seed.range(0.036, 0.066)) * g * u), leaf.mixed(RGBA(0, 0, 0), seed.range(0, 0.4)), at: q.point, turn: q.angle + CGFloat(side * seed.range(0.5, 1.2)))
                along += seed.range(0.020, 0.050) * Double(u * 1.6 / stem.length)
            }
            for sp in sprigs {
                let color = bark(sp.line), l = sp.curve
                for f in [0.10, 0.22, 0.36, 0.50, 0.64, 0.78] where seed.next() < 0.85 {
                    let q = l.at(f + seed.range(-0.05, 0.05))
                    fill(Self.blade(CGFloat(seed.range(0.030, 0.052)) * g * u), leaf.mixed(hot(sp.line), feel.chorus[sp.line] ? 0.25 : 0), at: q.point, turn: q.angle + (seed.next() < 0.5 ? 0.9 : -0.9))
                }
                fill(Limb.path(l, to: l.length, (stout * 0.30 * g, stout * 0.07), tip: stout), color)
            }
            fill(Limb.path(grown, to: grown.length, (stout * 0.62, stout * 0.36), tip: stout * 6), bark(b.last).mixed(colors.secondary, 0.3))
            for sp in sprigs {
                let heavy = plans[sp.line].heavy, n = heavy.count, hot = hot(sp.line), loud = feel.chorus[sp.line]
                let most = sp.curve.length * 0.64 / CGFloat(max(n <= 10 ? n : (n + 1) / 2, 1)) * 0.60       // hardly over the next
                func bloom(_ q: CGPoint, _ r: CGFloat, _ color: RGBA) {
                    let turn = CGFloat(seed.range(0, 6.28))
                    fill(Self.flower(r, 0), color, at: q, turn: turn)
                    c.setFillColor(hot.mixed(RGBA(0, 0, 0), 0.40).cg); c.fillEllipse(in: CGRect(x: q.x - r * 0.2, y: q.y - r * 0.2, width: r * 0.4, height: r * 0.4))
                }
                if loud {
                    for _ in 0..<(n * 2 + 3) {
                        let q = sp.curve.at(seed.range(0.10, 0.80)).point, d = 0.034 * Double(g * u)
                        bloom(CGPoint(x: q.x + CGFloat(seed.range(-d, d)), y: q.y + CGFloat(seed.range(-d, d))), CGFloat(seed.range(0.007, 0.012)) * g * u, hot.mixed(colors.text, seed.range(0, 0.5)))
                    }
                }
                for k in 0..<n where n <= 10 || k % 2 == 0 {
                    let on = sp.curve.at(0.14 + 0.64 * (Double(k) + 0.5) / Double(n)), off = most * (k % 2 == 0 ? 0.45 : -0.45)
                    bloom(CGPoint(x: on.point.x - sin(on.angle) * off, y: on.point.y + cos(on.angle) * off), min((0.0105 + 0.0085 * min(heavy[k], 1.4)) * g * u, most) * CGFloat(seed.range(0.9, 1.1)), loud ? hot.mixed(colors.text, 0.35) : colors.text.mixed(hot, 0.10))
                }
            }
        }
        a.picture.bounds = CGRect(origin: .zero, size: context.size)
        a.picture.anchorPoint = CGPoint(x: s.midX / context.size.width, y: s.midY / context.size.height)
        for l in [aura, drawn] where l.contents != nil { l.frame = a.picture.bounds; a.picture.addSublayer(l) }
        if let next = b.rest.next {
            // The way on: a trace of it, three buds along it, and the stem that grows down it as the break goes by.
            let way = Curve(Array(pts.enumerated().filter { stem.along[$0.offset] >= stem.length * (1 - ahead) - 0.001 * u }.map { CGPoint(x: $0.element.x + s.midX, y: $0.element.y + s.midY) }))
            let ghost = stroke(way.path, 0.0056 * u, colors.secondary), limb = Limb(way, from: stout0(0.72), to: stout0(0.40), color: hot(next), scale: context.scale, edge: context.overDesktop ? 0.003 * u : 0)
            ghost.lineDashPattern = [0.001, NSNumber(value: Double(0.020 * u))]
            a.picture.hang(ghost)
            limb.hang(on: a.picture)
            let tip = sprite(light(next), radius: 0.05 * u)
            a.picture.addSublayer(tip)
            for k in 0..<3 {
                let f = 0.26 + 0.34 * Double(k), q = way.at(f).point, r = 0.030 * u
                let dim = shape(CGPath(ellipseIn: CGRect(x: -r * 0.36, y: -r * 0.36, width: r * 0.72, height: r * 0.72), transform: nil), colors.secondary)
                let open = blossom(r, seed.next(), hot(next), heart: hot(next))
                for l in [dim, open] { l.position = q; a.picture.addSublayer(l) }
                a.buds.append((dim, open, f))
            }
            a.ghost = ghost; a.limb = limb; a.tip = tip
            a.joints[next] = (pts.last!, 0, 0.20)
        }
        root.insertSublayer(a.picture, above: view)
        plant = a
        return a
    }
    private func stout0(_ k: CGFloat) -> CGFloat { thick * k }

    // A moment

    override func render(at t: Double) {
        guard let first = enter.first else { return }
        let opening = first < 1.5 ? 1 : E.smooth(E.ramp(t, from: first - 0.5, 0.3))
        view.fade(opening)
        let lift = feel.lift(at: t), back = stepBack(t), z = back?.z ?? 0
        if far.contents != nil {
            let sway = still ? 0 : CGFloat(sin(t * 0.16)), w = context.size.width, h = context.size.height
            far.move(CGPoint(x: w / 2 + 0.012 * u * sway, y: h / 2 + (still ? 0 : 0.010 * u * CGFloat(sin(t * 0.11 + 2)))))
            far.fade(0.28 * opening)
            farBloom.move(far.position)
            farBloom.fade(0.30 * max(lift, z * (feel.choruses.first.map { $0.start < t } == true ? 0.5 : 0)))
        }
        // Specks this slow need no more than thirty places a second.
        let slow = (max(t, 0) * 30).rounded() / 30
        for m in motes where slow != drawn || opening <= 0 {
            guard opening > 0 else { m.layer.fade(0); continue }
            let y = (m.y + slow * m.rise).truncatingRemainder(dividingBy: 1)
            m.layer.move(CGPoint(x: m.x + CGFloat(m.sway * sin(slow * 0.35 + m.phase)) * u, y: CGFloat(y) * context.size.height))
            m.layer.fade(m.light * sin(y * .pi) * (0.65 + 0.35 * sin(slow * 0.9 + m.phase * 3)))
        }
        drawn = opening > 0 ? slow : -1
        // Petals in the air: the chorus's, and a few over the finished plant.
        let air = max(lift, back?.rest.isLast == true ? 0.7 * z : 0)
        for p in snow where air > 0 || !p.layer.isHidden {
            guard air > 0 else { p.layer.fade(0); continue }
            let y = 1 - (p.y + max(t, 0) * p.fall).truncatingRemainder(dividingBy: 1)
            p.layer.move(CGPoint(x: p.x + CGFloat(p.sway * sin(t * 0.7 + p.phase)) * u, y: CGFloat(y * 1.08 - 0.04) * context.size.height))
            p.layer.size(1, turn: CGFloat(p.phase + 0.8 * sin(t * 0.9 + p.phase)))
            p.layer.fade(air * p.light * min(1, sin(y * .pi) * 3))
        }
        // (It lies over the title too, and the song may have gone back to its start.)
        if back == nil, plant != nil { plant!.picture.removeFromSuperlayer(); plant = nil }
        guard opening > 0 else { return }
        if let back { whole(back, t); return }
        view.move(.zero); view.size(1)
        climb(t, onStage(t) ?? 0)
    }

    /// The line on stage on its branch, and the ones before it up the stem.
    private func climb(_ t: Double, _ c: Int) {
        var top = c
        while top > 0, act[top - 1] == act[c] { top -= 1 }
        // Where the line on stage is: coming down the stem from the one before.
        var base = c
        while base > top, t < enter[base] + Self.turn { base -= 1 }
        var joint = focus(base, t)
        if !still {
            var j = base + 1
            while j <= c {
                let k = CGFloat(E.smooth((t - enter[j]) / Self.turn)), d = step(j - 1), s = CGFloat(pow(Self.shrink, age(j - 1, t, over: Self.turn)))
                let f = focus(j, t), from = CGPoint(x: joint.x + d.x * s, y: joint.y + d.y * s)
                joint = CGPoint(x: from.x + (f.x - from.x) * k, y: from.y + (f.y - from.y) * k)
                j += 1
            }
        }
        window.keep(max(c - (still ? 1 : 4), top), c + 1)
        for i in stride(from: c, through: max(c - 4, top), by: -1) {
            guard let v = window.live[i] else { break }
            let a = age(i, t, over: still ? Self.clear : Self.turn), s = still ? 1 : CGFloat(pow(Self.shrink, a))
            if still { joint = focus(i, t) } else if i < c { let d = step(i); joint = CGPoint(x: joint.x - d.x * s, y: joint.y - d.y * s) }
            v.layer.move(joint)
            v.layer.size(s)
            let head = joint.y + s * (plans[i].head + 0.05 * u)
            var o = still ? between([1, 0], a) : between([1, 0.42, 0.24, 0.12, 0], a)
            // Words that climb out of the safe area go; the vine runs on.
            v.words.fade(i < c && !still ? E.clamp(Double((context.safe.maxY - head) / (0.05 * u)) + 1) : 1)
            v.shades.fade(Double(v.words.opacity))
            if still { o *= arrive(i, t) }
            v.layer.fade(o)
            if o > 0 { pose(v, i, t) }
        }
        if let v = window.live[c + 1] { v.layer.fade(0) }
    }

    /// Stepping back from the last branch to the whole plant, and in on where the next will be.
    private func whole(_ b: StepBack, _ t: Double) {
        let count = E.clamp(b.count * 1.08)      // done as the view goes in
        let p = grow(b), z = CGFloat(b.z), s = context.safe, coming = b.near != b.last, j = p.joints[b.near]!, seen = E.smooth((b.z - (coming ? 0.02 : 0.10)) / (coming ? 0.30 : 0.55))
        // The joint it's close to goes straight between its place on the plant and its place on the stage.
        let stage = focus(b.near, t), scale = still ? 1 : pow(j.scale, z - 1)
        let spot = CGPoint(x: stage.x + (s.midX + j.at.x - stage.x) * z, y: stage.y + (s.midY + j.at.y - stage.y) * z)
        let sway = still ? 0 : CGFloat(sin(t * 0.21)) * z
        p.picture.move(still ? CGPoint(x: s.midX, y: s.midY) : CGPoint(x: spot.x - j.at.x * scale, y: spot.y - j.at.y * scale + 0.004 * u * sway))
        p.picture.size(scale, turn: 0.0035 * sway)
        p.picture.fade(seen)
        climb(t, b.near)
        if still { view.move(.zero); view.fade(1 - b.z * 2) } else {
            // What's live shrinks into its place, joint on joint.
            let k = pow(j.scale, z)
            view.size(k)
            view.move(CGPoint(x: spot.x - stage.x * k, y: spot.y - stage.y * k))
            view.fade(coming ? 1 - seen : 1 - E.smooth((b.z - 0.25) / 0.5))
        }
        guard let limb = p.limb, let ghost = p.ghost, let tip = p.tip else { return }
        limb.grow(still ? 0 : count)
        ghost.fade(0.9)
        tip.fade(still ? 0 : min(1, count * 12) * 0.9)
        tip.move(limb.curve.at(count).point)
        tip.size(1 + 0.12 * CGFloat(sin(t * 2.4)))
        for q in p.buds {
            let on = (count - q.share) * min(b.rest.end - b.rest.start, 30), k = still ? E.smooth(on / 0.4) : E.spring(on, response: 0.6, damping: 0.62)
            q.dim.fade(on > 0 ? 0 : 0.9)
            q.open.fade(on > 0 ? min(1, on * 8) : 0)
            q.open.size(CGFloat(still ? 1 : max(k, 0.01)), turn: still ? 0 : CGFloat(1 - k) * 0.6)
        }
    }

    private func pose(_ v: Vine, _ i: Int, _ t: Double) {
        // Nothing on a branch moves once it's all grown and let go.
        if t >= v.rests { if v.settled { return }; v.settled = true } else { v.settled = false }
        for s in v.stems { s.limb.grow(E.smooth((t - s.from) / (s.to - s.from))) }
        /// Before its time and after it a thing is posed once, then left.
        func idle(_ span: ClosedRange<Double>, _ posed: inout Int?) -> Bool {
            let now = t < span.lowerBound ? -1 : t > span.upperBound ? 1 : 0
            defer { posed = now }
            return now != 0 && posed == now
        }
        for s in v.shoots where !idle(s.span, &s.posed) {
            let f = still ? 1 : s.grown(t)
            s.vine.grow(f)
            s.twine.draw(to: f * 1.02)
            let live = still ? 0 : 1 - E.smooth((t - s.legs.last!.to + 0.5) / 0.7)
            s.sap.draw(f - 0.07 * live, to: live > 0 ? f : 0)
            s.tip.fade(f > 0 ? live * 0.9 : 0)
            if live > 0 { s.tip.move(s.curve.at(f).point) }
            for w in s.twigs {
                let k = still ? 1 : E.outCubic((t - s.time(of: w.share)) / 0.7)
                w.layer.fade(k > 0 ? 1 : 0)
                w.layer.size(CGFloat(max(k, 0.01)), turn: CGFloat(1 - k) * 0.5)
            }
            for w in s.buds {
                let on = t - s.time(of: w.share) - 0.12, k = still ? 1 : E.spring(on, response: 0.5, damping: 0.6)
                w.layer.fade(still || on > 0 ? 1 : 0)
                w.layer.size(CGFloat(max(k, 0.01)), turn: still ? 0 : w.turn * CGFloat(1 - E.outCubic(on / 0.9)))
            }
        }
        for b in v.blooms where !idle(b.span, &b.posed) {
            let at = word(i, b.word).start, h = heat(t, i, b.word), k = E.ramp(t, from: at, 0.11), long = hold(i, b.word, t)
            b.label.pose(h, t); b.flower.heat(h)
            b.label.layer.fade(k)
            b.label.layer.move(CGPoint(x: b.home.x, y: b.home.y - (still ? 0 : 0.014 * u * CGFloat(1 - E.outCubic((t - at) / 0.3)))))
            b.flower.layer.fade(k)
            let open = still ? 1 : E.spring(t - at, response: 0.42, damping: 0.62)
            b.flower.layer.size(CGFloat(max(open, 0.01) * (0.80 + 0.28 * h + (still ? 0 : 0.35 * long))), turn: still ? 0 : b.turn * CGFloat(1 - E.outCubic((t - at) / 0.8)))
            b.glow.fade(k * h * (0.55 + 0.35 * long))
            b.glow.size(CGFloat(still ? 1 : 1 + 0.9 * long))
            b.shade?.fade(k * Self.pool)
            if !b.crown.isEmpty { crown(b, feel.voice(i, b.word), t) }
            for p in b.petals {
                let f = (t - at - p.late) / 2.2
                p.layer.fade(f > 0 && f < 1 ? min(f * 8, 1) * (1 - f) * 0.9 : 0)
                guard f > 0, f < 1 else { continue }
                let x = p.drift * CGFloat(E.outCubic(f)) + 0.012 * u * CGFloat(sin(f * 7 + p.phase) - sin(p.phase))
                p.layer.move(CGPoint(x: b.at.x + x, y: b.at.y - p.fall * CGFloat(f * (0.35 + 0.65 * f)) + 0.018 * u * CGFloat(sin(min(f * 4, 1) * .pi))))
                p.layer.size(CGFloat(0.9 + 0.1 * sin(f * 11)), turn: CGFloat(p.phase + f * 4.5))
            }
        }
    }

    /// A held note's petals: one more open for every part of it that's sung, and off they drift.
    private func crown(_ b: Bloom, _ v: LyricsFeel.Voice, _ t: Double) {
        for (j, p) in b.crown.enumerated() {
            let since = t - p.from, off = t - v.end - 0.10 - 0.07 * Double(b.crown.count - 1 - j)
            guard since > 0, off < 2.6 else { p.layer.fade(0); continue }
            if still { p.layer.fade(min(E.smooth(since / 0.4), 1 - E.smooth((t - v.end) / 0.5)) * 0.8); p.layer.size(1, turn: p.angle); continue }
            let open = E.spring(since, response: 0.7, damping: 0.72), breath = 1 + 0.03 * CGFloat(sin(t * 2.6 + p.phase)), f = CGFloat(E.clamp(off / 2.6))
            p.layer.fade(min(1, since * 6) * 0.88 * Double(1 - f * f))
            p.layer.move(CGPoint(x: b.at.x + p.drift * f + 0.02 * u * f * CGFloat(sin(Double(f) * 8 + p.phase)), y: b.at.y - p.fall * f * (0.3 + 0.7 * f)))
            p.layer.size(CGFloat(max(open, 0.01)) * breath * (1 - 0.35 * f), turn: p.angle * CGFloat(0.55 + 0.45 * open) - .pi / 2 * CGFloat(0.45 * (1 - open)) + f * CGFloat(p.phase - 3) * 0.7)
        }
    }
}

// MARK: - Web

/// Each line a spider's web: a strand for every word, and the rings between them spun as it's sung. The words
/// hang in rows on threads of it, read like any text, a light running along the thread to the next one.
final class WebLyricScene: LyricScene {
    private let body: WebPicture
    override init(track: LyricsTrack, context: LyricSceneContext) {
        body = WebPicture(track: PictureScene.apart(track), context: context, lead: 0.4)
        super.init(track: track, context: context)
        root.addSublayer(body.root)
    }
    override func render(at t: Double) { body.render(at: t) }
}

private final class WebPicture: PictureScene {
    private final class Caught {
        let label: Sung, home: CGPoint, tilt: CGFloat
        var shade: CALayer?
        /// A held word's strand, humming either side of it.
        var hum: [(layer: CALayer, angle: Double)] = []
        init(label: Sung, home: CGPoint, tilt: CGFloat) { self.label = label; self.home = home; self.tilt = tilt }
    }

    private final class Net: PictureLine {
        var words: [Caught] = []
        var strands: [(ink: Tinted, word: Int, from: Double, to: Double)] = []
        /// The thread a word hangs on, spun from the word before it; and the rings about it.
        var threads: [(ink: Tinted, word: Int, from: Double, to: Double)] = []
        var rings: [(ink: Tinted, word: Int, from: Double, to: Double)] = []
        var dew: [(layer: CALayer, at: Double, phase: Double, pace: Double)] = []
        /// The chorus's: beads along every thread, word by word.
        var beads: [(layer: CALayer, at: Double)] = []
        var runs: [(curve: Curve, from: Double, to: Double)] = []
        /// The words that weigh something, which the whole web feels.
        var heavy: [Bool] = []
        let hub = CAShapeLayer(), light: CALayer, runner: CALayer, ripple: CALayer
        var hubInk: Tinted!
        var hold: Hold?
        init(light: CALayer, runner: CALayer, ripple: CALayer) { self.light = light; self.runner = runner; self.ripple = ripple }
    }

    /// What a web has when a break comes after it: the threads where its words were, dew, lights that go along it, and the count at the hub.
    private final class Hold {
        let mend: CALayer, dew: CALayer
        var lights: [(curve: Curve, layer: CALayer, tail: CAShapeLayer, phase: Double, pace: Double)] = []
        var track: CAShapeLayer?, count: CAShapeLayer?
        init(mend: CALayer, dew: CALayer) { self.mend = mend; self.dew = dew }
    }

    private let view = CALayer(), far = CALayer()
    private var window: LineWindow<Net>!
    private let dewLight: CGImage?, rings: [CGImage?]

    private static let letGo = 0.6

    override init(track: LyricsTrack, context: LyricSceneContext, lead: Double) {
        dewLight = Self.glow(context.colors.text)
        rings = [Self.glow(context.colors.highlight, ring: true), Self.glow(context.colors.highlight(lift: 1), ring: true)]
        super.init(track: track, context: context, lead: lead)
        if !context.overDesktop { behind() }
        // Swaying about the middle of the screen.
        view.position = CGPoint(x: context.safe.midX, y: context.safe.midY)
        root.addSublayer(view)
        window = LineWindow(host: view, count: track.lines.count) { [unowned self] in self.make($0) }
    }

    /// Another web a long way behind, out of focus, on a small picture.
    private func behind() {
        var seed = LyricsSeed(context.seed, 31)
        let w = context.size.width, h = context.size.height, m = CGPoint(x: w * CGFloat(seed.range(0.16, 0.30)), y: h * CGFloat(seed.range(0.10, 0.24)))
        var spokes: [(CGFloat, CGFloat)] = []
        for k in 0..<17 { spokes.append(((CGFloat(k) + CGFloat(seed.range(-0.22, 0.22))) / 17 * 2 * .pi, CGFloat(seed.range(0.9, 1.1)))) }
        let sharp = bake(0.14) { g in
            g.setStrokeColor(colors.secondary.cg); g.setLineCap(.round)
            g.setLineWidth(0.0055 * u)
            for (a, _) in spokes { g.move(to: m); g.addLine(to: CGPoint(x: m.x + cos(a) * 2.4 * u, y: m.y + sin(a) * 2.4 * u)) }
            g.strokePath()
            g.setLineWidth(0.0045 * u)
            for r in 1..<13 {
                let d = (0.03 + 0.085 * CGFloat(r)) * u * (1 + 0.04 * CGFloat(r))
                for k in spokes.indices {
                    let (a, p) = spokes[k], (b, q) = spokes[(k + 1) % spokes.count], end = k + 1 == spokes.count ? b + 2 * .pi : b, mid = (a + end) / 2
                    if k == 0 { g.move(to: CGPoint(x: m.x + cos(a) * d * p, y: m.y + sin(a) * d * p)) }
                    g.addQuadCurve(to: CGPoint(x: m.x + cos(b) * d * q, y: m.y + sin(b) * d * q), control: CGPoint(x: m.x + cos(mid) * d * 0.84, y: m.y + sin(mid) * d * 0.84))
                }
            }
            g.strokePath()
        }
        guard let sharp else { return }
        far.contents = bake(0.03) { g in
            g.setAlpha(1 / 18); g.setBlendMode(.plusLighter)
            for k in 0..<18 {
                let a = Double(k) * 2.4, r = 0.018 * u * CGFloat((Double(k) + 0.5) / 18).squareRoot()
                g.draw(sharp, in: CGRect(x: CGFloat(cos(a)) * r, y: CGFloat(sin(a)) * r, width: w, height: h))
            }
        }
        far.bounds = CGRect(x: 0, y: 0, width: w * 1.08, height: h * 1.08)
        far.position = CGPoint(x: w / 2, y: h / 2)
        far.opacity = 0.26
        root.addSublayer(far)
    }

    /// The words in rows, read like any text, each row on a thread that hangs a little under the hub above it.
    private struct Layout {
        var type: [Lettering] = [], centres: [CGPoint] = [], tilts: [CGFloat] = [], rows: [Range<Int>] = [], hub = CGPoint.zero
        /// How far under the hub each row's thread is, there.
        var depths: [CGFloat] = [], sag: CGFloat = 0, across: CGFloat = 1
        /// A thread's height at `x`, `d` under the hub.
        func thread(_ d: CGFloat, _ x: CGFloat) -> CGFloat { let k = (x - hub.x) / across; return hub.y - d + sag * k * k }
    }

    private func layout(_ i: Int, _ seed: inout LyricsSeed) -> Layout {
        let words = track.lines[i].words, n = words.count, safe = context.safe, heavy = weights(i)
        let most = min(safe.width * 0.93, (context.isWide ? 2.9 : 2.3) * u), rtl = Self.isRTL(track.lines[i].text)
        var size = (context.isWide ? 0.128 : 0.112) * u * context.typeScale
        var l = Layout()
        l.sag = 0.050 * u; l.across = 0.78 * u
        while true {
            let os = words.indices.map { type(words[$0].text, size: size * heavy[$0], width: most) }, ws = os.map(\.width)
            let gap = max(0.050 * u, size * 0.48), sum = ws.reduce(0, +) + gap * CGFloat(n - 1)
            var rows = max(Int((sum / most).rounded(.up)), n > 4 ? 2 : 1), deal: [Range<Int>]
            repeat { deal = Self.rows(ws, space: gap, rows: rows); rows += 1 }
            while deal.contains { r in ws[r].reduce(0, +) + gap * CGFloat(r.count - 1) > most + 0.5 } && rows <= n + 1
            let count = CGFloat(deal.count), top = heavy[deal[0]].max()! * size
            // Room for the hub over the first row, and thread between the rows.
            let air = min(max((safe.height * 0.97 - 0.27 * u - count * size * 1.15) / count, 0.050 * u), 0.125 * u), pitch = size * 1.15 + air
            let tall = pitch * (count - 1) + top + 0.24 * u
            if tall > safe.height * 0.98, size > 0.022 * u { size *= 0.93; continue }
            let first = min(pitch * (count - 1) / 2 - 0.10 * u, safe.height / 2 - 0.20 * u - top * 0.8), last = first - pitch * (count - 1)
            let down = max(0, -safe.height / 2 + size * 0.45 - last)
            l.hub = CGPoint(x: CGFloat(seed.range(0.10, 0.34)) * (seed.next() < 0.5 ? -1 : 1) * min(u, safe.width * 0.7), y: min(first + down + top * 0.8 + 0.25 * u, safe.height / 2 - 0.075 * u))
            l.type = os; l.rows = deal
            l.centres = [CGPoint](repeating: .zero, count: n); l.tilts = [CGFloat](repeating: 0, count: n)
            for (r, range) in deal.enumerated() {
                let base = first + down - pitch * CGFloat(r), d = l.hub.y - base - size * 0.26
                l.depths.append(d)
                let sum = ws[range].reduce(0, +), width = sum + gap * CGFloat(range.count - 1), slack = max((most - width) / 2, 0)
                var x = -width / 2 + min(max(CGFloat(seed.range(-0.07, 0.07)) * u, -slack), slack)
                for k in range {
                    let at = (x + ws[k] / 2) * (rtl ? -1 : 1), o = os[k].outline
                    l.centres[k] = CGPoint(x: at, y: l.thread(d, at) - size * 0.26 + o.height / 2 - o.descent)
                    l.tilts[k] = max(min(2 * l.sag * (at - l.hub.x) / (l.across * l.across) * 0.8, 0.09), -0.09) * min(1, 0.5 * u / max(ws[k], 1))
                    x += ws[k] + gap
                }
            }
            return l
        }
    }

    /// The pieces of a run of points outside every box, or inside them (and up to the pieces outside).
    private func cut(_ pts: [CGPoint], _ boxes: [CGRect], inside: Bool = false) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], run: [CGPoint] = [], last: CGPoint?
        // No stubs left over: they'd look like dashes.
        func end() { if run.count > 1, inside || hypot(run.last!.x - run[0].x, run.last!.y - run[0].y) > 0.026 * u { out.append(run) }; run = [] }
        for p in pts {
            if boxes.contains(where: { $0.contains(p) }) != inside { if inside, !run.isEmpty { run.append(p) }; end() } else { if inside, run.isEmpty, let last { run = [last] }; run.append(p) }
            last = p
        }
        end()
        return out
    }

    /// The narrow gaps between a row's words.
    private func between(_ row: Range<Int>, _ l: Layout) -> [CGRect] {
        zip(row, row.dropFirst()).compactMap { a, b in
            let (p, q) = l.centres[a].x < l.centres[b].x ? (a, b) : (b, a), x = l.centres[p].x + l.type[p].width / 2, w = l.centres[q].x - l.type[q].width / 2 - x
            return w > 0 && w < 0.16 * u ? CGRect(x: x, y: min(l.centres[p].y, l.centres[q].y) - 0.1 * u, width: w, height: 0.2 * u + abs(l.centres[p].y - l.centres[q].y)) : nil
        }
    }

    private func make(_ i: Int) -> Net {
        var seed = LyricsSeed(context.seed, 5000 + i)
        let words = track.lines[i].words, plan = layout(i, &seed), hub = plan.hub, loud = feel.chorus[i], lit = hot(i), over = context.overDesktop
        let net = Net(light: sprite(light(i), radius: 0.13 * u), runner: sprite(light(i), radius: 0.030 * u), ripple: sprite(rings[loud ? 1 : 0], radius: 0.60 * u))
        let boxes = zip(plan.type, plan.centres).map { o, c in
            CGRect(x: c.x - o.width / 2, y: c.y - o.height / 2, width: o.width, height: o.height).insetBy(dx: -0.018 * u, dy: o.height * 0.05)
        }
        // Nothing crosses a row between two words: it would read as a letter.
        let clear = boxes + plan.rows.flatMap { between($0, plan) }
        let size = context.size, centre = CGPoint(x: context.safe.midX, y: context.safe.midY)
        func angle(_ p: CGPoint) -> Double { Double(atan2(p.y - hub.y, p.x - hub.x)) }
        func apart(_ a: Double, _ b: Double) -> Double { abs(atan2(sin(a - b), cos(a - b))) }

        // Strands: one through every word, and others where the gaps between them are wide.
        let own = words.indices.map { angle(plan.centres[$0]) }
        var all = own.enumerated().map { (angle: $1, word: $0, own: true) }.sorted { $0.angle < $1.angle }
        for j in all.indices {
            let a = all[j], b = all[(j + 1) % words.count]
            var d = b.angle - a.angle
            if d <= 0 { d += 2 * .pi }
            let n = max(Int((d / 0.36).rounded()), 1)
            for s in stride(from: 1, to: n, by: 1) {
                let at = (Double(s) + seed.range(-0.13, 0.13)) / Double(n)
                all.append((a.angle + d * at, at < 0.5 ? a.word : b.word, false))
            }
        }
        all = all.map { (atan2(sin($0.angle), cos($0.angle)), $0.word, $0.own) }.sorted { $0.angle < $1.angle }
        // Two words the same way out share a strand.
        var kept: [(angle: Double, word: Int, own: Bool)] = []
        for s in all { if let l = kept.last, s.angle - l.angle < 0.13 { kept[kept.count - 1].word = min(l.word, s.word); kept[kept.count - 1].own = l.own || s.own } else { kept.append(s) } }

        func time(_ k: Int) -> (from: Double, to: Double) {
            let at = words[k].start, before = k > 0 ? words[k - 1].start : enter[i]
            return (max(at - 0.22, before), at + 0.30)
        }
        /// How far out the web goes that way: off the screen, or a loose oval over a desktop.
        func edge(_ a: Double) -> CGFloat {
            let c = CGFloat(cos(a)), s = CGFloat(sin(a)), from = CGPoint(x: centre.x + hub.x, y: centre.y + hub.y), inset = over ? 0.09 * min(size.width, size.height) : -0.02 * u
            let x = c > 0 ? (size.width - inset - from.x) / c : c < 0 ? (inset - from.x) / c : .infinity
            let y = s > 0 ? (size.height - inset - from.y) / s : s < 0 ? (inset - from.y) / s : .infinity
            return max(min(x, y), 0.02 * u)
        }
        let edges = kept.map { edge($0.angle) * (over ? CGFloat(seed.range(0.80, 1.0)) : 1) }
        /// A ring's distance out along a strand: round near the hub, flat as the rows further down.
        func ring(_ d: CGFloat, _ a: Double) -> CGFloat {
            let down = CGFloat(-sin(a)), side = CGFloat(cos(a)), round = 1 / hypot(side / (1.45 * d), down / d)
            let k = plan.sag * side * side / (plan.across * plan.across), flat = k > 1e-9 ? (-down + (down * down + 4 * k * d).squareRoot()) / (2 * k) : down > 0 ? d / down : 1e6
            let w = CGFloat(E.smooth(Double((d - 0.10 * u) / max(plan.depths[0] - 0.10 * u, 0.02 * u))))
            return round * pow(min(flat, 9 * u) / round, w)
        }
        func on(_ j: Int, _ r: CGFloat) -> CGPoint { CGPoint(x: hub.x + CGFloat(cos(kept[j].angle)) * r, y: hub.y + CGFloat(sin(kept[j].angle)) * r) }
        func line(_ a: CGPoint, _ b: CGPoint, sag: CGFloat) -> [CGPoint] {
            let n = max(Int(hypot(b.x - a.x, b.y - a.y) / (0.010 * u)), 3)
            let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), c = CGPoint(x: m.x + (hub.x - m.x) * sag * 2, y: m.y + (hub.y - m.y) * sag * 2)
            return (0...n).map { k in
                let t = CGFloat(k) / CGFloat(n), s = 1 - t
                return CGPoint(x: s * s * a.x + 2 * s * t * c.x + t * t * b.x, y: s * s * a.y + 2 * s * t * c.y + t * t * b.y)
            }
        }
        func joined(_ runs: [[CGPoint]]) -> CGPath {
            let p = CGMutablePath()
            for r in runs { p.addLines(between: r) }
            return p
        }
        let silk = loud ? colors.secondary.mixed(lit, 0.42) : colors.secondary, dim = silk.mixed(RGBA(0, 0, 0), loud ? 0.22 : 0.36)
        let ringLayer = CALayer(), strandLayer = CALayer(), dewLayer = CALayer(), wordLayer = CALayer()
        for l in [net.ripple, net.light, ringLayer, strandLayer, dewLayer, net.hub, net.runner, wordLayer] { net.layer.addSublayer(l) }
        var under: [[CGPoint]] = []         // the threads behind the words

        for (j, s) in kept.enumerated() {
            let pts = line(on(j, 0.018 * u), on(j, edges[j]), sag: 0), runs = cut(pts, clear)
            under += cut(pts, clear, inside: true)
            guard !runs.isEmpty else { continue }
            let l = stroke(joined(runs), (s.own ? 0.0027 : 0.0019) * u, silk)
            strandLayer.hang(l)
            let w = time(s.word)
            net.strands.append((Tinted(l, cold: s.own ? silk : silk.mixed(dim, 0.5), hot: lit, stroke: true), s.word, w.from + (s.own ? 0 : 0.08), w.to + (s.own ? 0 : 0.1)))
        }
        // Rings from the hub out: a few to the first row, some between the rows, and on to the edge. Each piece is the nearest word's.
        var depths: [(d: CGFloat, row: Int, hangs: Bool)] = []
        let near = plan.depths[0], inner = max(Int((near - 0.055 * u) / (0.050 * u)), 2)
        for k in 0..<inner { depths.append((0.055 * u + (near - 0.055 * u) * pow(CGFloat(k) / CGFloat(inner), 1.12), 0, false)) }
        for (r, d) in plan.depths.enumerated() {
            depths.append((d, r, true))
            if r + 1 < plan.depths.count { let to = plan.depths[r + 1]; for f in [0.36, 0.66] as [CGFloat] { depths.append((d + (to - d) * f, f < 0.5 ? r : r + 1, false)) } }
        }
        var low = plan.depths.last!, gap = 0.080 * u
        while low < hub.y + size.height / 2 + 0.1 * u, depths.count < 22 { low += gap; gap *= 1.10; depths.append((low, plan.rows.count - 1, false)) }
        var pieces = [[[CGPoint]]](repeating: [], count: words.count), drops = [CGMutablePath](), whole = CGMutablePath()
        drops = words.map { _ in CGMutablePath() }
        for j in kept.indices {
            let b = (j + 1) % kept.count, d = kept[b].angle - kept[j].angle + (b == 0 ? 2 * .pi : 0)
            guard d < 2.2 else { continue }
            let mid = kept[j].angle + d / 2
            for (n, q) in depths.enumerated() where !q.hangs {
                if n > 5, seed.next() < 0.05 { continue }
                let bend = CGFloat(seed.range(0.988, 1.012)), ra = ring(q.d, kept[j].angle), rb = ring(q.d, kept[b].angle) * bend
                guard ra < edges[j] || rb < edges[b], ra < edges[j] * 1.6, rb < edges[b] * 1.6 else { continue }
                if over, ra > edges[j] || rb > edges[b] { continue }
                let a = on(j, ra), z = on(b, rb), k = plan.rows[q.row].min { apart(own[$0], mid) < apart(own[$1], mid) }!
                let seg = line(a, z, sag: CGFloat(0.05 + 0.07 * min(d, 1))), runs = cut(seg, clear)
                pieces[k] += runs
                under += cut(seg, clear, inside: true)
                // Dew sits where threads cross; in the chorus, and when nobody sings, all along them.
                for run in runs {
                    var next = Double(seed.range(0, 0.05))
                    for (p, o) in zip(run, run.dropFirst()) {
                        next -= Double(hypot(o.x - p.x, o.y - p.y) / u)
                        guard next < 0 else { continue }
                        next = seed.range(0.018, 0.058)
                        let r = CGFloat(0.0013 + 0.0030 * pow(seed.next(), 2)) * u, drop = CGRect(x: p.x - r, y: p.y - r * 1.5, width: 2 * r, height: 2 * r)
                        if loud { drops[k].addEllipse(in: drop) } else { whole.addEllipse(in: drop) }
                    }
                }
                if n > 0, seed.next() < (loud ? 0.20 : 0.10), ra < edges[j], !boxes.contains(where: { $0.insetBy(dx: -0.01 * u, dy: -0.01 * u).contains(a) }) {
                    let drop = sprite(loud ? light(i) : dewLight, radius: CGFloat(seed.range(0.009, loud ? 0.024 : 0.016)) * u)
                    drop.position = a
                    dewLayer.addSublayer(drop)
                    net.dew.append((drop, time(k).to + 0.05 * Double(n), seed.range(0, 2 * .pi), seed.range(0.5, 1.3)))
                }
            }
        }
        // The thread a row hangs on: from the edge to its first word, from word to word, and on to the other edge.
        let left = over ? -0.41 * size.width : -centre.x - 0.02 * u, right = over ? 0.41 * size.width : size.width - centre.x + 0.02 * u, rtl = Self.isRTL(track.lines[i].text)
        func along(_ d: CGFloat, _ a: CGFloat, _ b: CGFloat) -> [CGPoint] {
            let n = max(Int(abs(b - a) / (0.014 * u)), 2)
            return (0...n).map { let x = a + (b - a) * CGFloat($0) / CGFloat(n); return CGPoint(x: x, y: plan.thread(d, x)) }
        }
        var loops: [Curve] = []
        for (r, range) in plan.rows.enumerated() {
            let d = plan.depths[r], from = rtl ? right : left, to = rtl ? left : right
            loops.append(Curve(along(d, from, to)))
            for k in range {
                let c = plan.centres[k].x, start = k == range.lowerBound ? from : plan.centres[k - 1].x, pts = along(d, start, c), runs = cut(pts, clear)
                under += cut(pts, clear, inside: true)
                let before = k > 0 ? words[k - 1].start : enter[i], at = words[k].start
                if !runs.isEmpty {
                    let l = stroke(joined(runs), 0.0030 * u, silk)
                    strandLayer.hang(l)
                    net.threads.append((Tinted(l, cold: silk.mixed(colors.text, 0.22), hot: lit, stroke: true), k, max(before, at - 0.45), max(at, before + 0.05)))
                }
                // The light that leads the eye: along the thread to the next word, down from the hub to the first of a row.
                let path = k == range.lowerBound ? [hub, plan.centres[k]] : along(d, plan.centres[k - 1].x + (rtl ? -1 : 1) * plan.type[k - 1].width / 2, c - (rtl ? -1 : 1) * plan.type[k].width / 2)
                net.runs.append((Curve(path), max(at - (k == range.lowerBound ? 0.30 : 0.42), before), at + 0.03))
            }
            let tail = along(d, plan.centres[range.upperBound - 1].x, to)
            pieces[range.upperBound - 1] += cut(tail, clear)
            under += cut(tail, clear, inside: true)
        }
        for k in words.indices where !pieces[k].isEmpty {
            let l = stroke(joined(pieces[k]), (loud ? 0.0019 : 0.0015) * u, dim), at = words[k].start
            ringLayer.hang(l)
            net.rings.append((Tinted(l, cold: dim, hot: lit.mixed(dim, 0.25), stroke: true), k, at, at + min(max(words[k].end - at, 0.45), 0.9)))
            if loud, !drops[k].isEmpty {
                let b = box(drops[k], pad: 1)
                b.fillColor = lit.mixed(colors.text, 0.45).cg
                dewLayer.addSublayer(b)
                net.beads.append((b, at + 0.25))
            }
        }

        for k in words.indices {
            let o = plan.type[k], l = sung(o, i, k), v = feel.voice(i, k)
            let caught = Caught(label: l, home: plan.centres[k], tilt: plan.tilts[k])
            if v.held > 0.05, !still {
                // Its strand, both sides of it: every place a plucked string is in at once.
                let c = plan.centres[k], a = own[k], out = hypot(c.x - hub.x, c.y - hub.y), half = min(o.height * 0.42 / max(abs(CGFloat(sin(a))), 0.05), (o.width / 2 + 0.01 * u) / max(abs(CGFloat(cos(a))), 0.05))
                // From the hub, or from under the last word it goes behind.
                let steps = Array(stride(from: 0.02 * u, to: out - half, by: 0.008 * u)), hidden = steps.last { s in boxes.indices.contains { $0 != k && boxes[$0].contains(CGPoint(x: hub.x + CGFloat(cos(a)) * s, y: hub.y + CGFloat(sin(a)) * s)) } }
                let top = hidden.map { $0 + 0.02 * u } ?? 0.02 * u
                for (from, to, lobes) in [(top, out - half, out - half - top > 0.30 * u ? 2 : 1), (out + half, min(edge(a), out + half + 1.0 * u), 2)] where to - from > 0.10 * u {
                    let l = string(to - from, lobes, wide: (0.014 + 0.012 * CGFloat(v.held)) * u, lit)
                    l.position = CGPoint(x: hub.x + CGFloat(cos(a)) * from, y: hub.y + CGFloat(sin(a)) * from)
                    net.layer.insertSublayer(l, below: wordLayer)
                    caught.hum.append((l, a))
                }
            }
            if over {
                let s = shade(o)
                s.position = plan.centres[k]
                net.layer.insertSublayer(s, at: 0)
                caught.shade = s
            }
            wordLayer.addSublayer(l.layer)
            net.words.append(caught)
        }
        net.heavy = weights(i).map { $0 > 0.9 }
        // The hub: a tight spiral.
        spiral(net.hub, from: 0.003 * u, to: 0.020 * u, turns: 2.6, width: 0.0022 * u)
        for l in [net.hub, net.light, net.ripple] { l.position = hub }
        net.hubInk = Tinted(net.hub, cold: silk, hot: lit, stroke: true)

        if let rest = feel.rests.first(where: { $0.next == i + 1 || $0.next == nil && i == track.lines.count - 1 }) {
            let mend = CALayer(), beads = box(whole.isEmpty ? CGMutablePath() : whole, pad: 1)
            mend.hang(stroke(joined(under), 0.0019 * u, silk))
            beads.fillColor = colors.text.mixed(silk, 0.25).cg
            let h = Hold(mend: mend, dew: beads)
            net.layer.insertSublayer(mend, below: dewLayer); net.layer.insertSublayer(beads, above: dewLayer)
            let next = rest.next.map { hot($0) } ?? lit, glow = rest.next.map { light($0) } ?? light(i)
            // One of the lights goes down a strand.
            let way = Double.pi * (hub.x > 0 ? -0.68 : -0.32)
            if let j = kept.indices.min(by: { apart(kept[$0].angle, way) < apart(kept[$1].angle, way) }) { loops.append(Curve([hub, on(j, edges[j])])) }
            for (k, c) in loops.prefix(4).enumerated() where !still {
                let l = sprite(glow, radius: 0.030 * u), tail = stroke(c.path, 0.0036 * u, next)
                net.layer.insertSublayer(tail, below: wordLayer); net.layer.insertSublayer(l, below: wordLayer)
                h.lights.append((c, l, tail, 0.07 + 0.41 * Double(k), 0.075 + 0.018 * Double(k % 3)))
            }
            if rest.next != nil {
                let back = CAShapeLayer(), count = CAShapeLayer()
                for (l, c) in [(back, silk), (count, next)] {
                    spiral(l, from: 0.005 * u, to: 0.068 * u, turns: 4, width: 0.0058 * u)
                    l.strokeColor = c.cg
                    l.position = hub
                    net.layer.addSublayer(l)
                }
                h.track = back; h.count = count
            }
            net.hold = h
        }
        return net
    }

    private func spiral(_ l: CAShapeLayer, from: CGFloat, to: CGFloat, turns: CGFloat, width: CGFloat) {
        let p = CGMutablePath(), n = Int(turns * 26), r = to + 2 * width
        p.addLines(between: (0...n).map { q in
            let f = CGFloat(q) / CGFloat(n), a = f * turns * 2 * .pi + .pi / 2, r = from + (to - from) * f
            return CGPoint(x: cos(a) * r, y: sin(a) * r)
        })
        l.bounds = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        l.path = p
        l.fillColor = nil
        l.lineCap = .round
        l.lineWidth = max(width, 0.6)
        l.contentsScale = context.scale
    }

    /// A string humming: its outermost curves, two inside them, and the blur between; flattened as it falls quiet.
    private func string(_ long: CGFloat, _ lobes: Int, wide: CGFloat, _ c: RGBA) -> CALayer {
        let host = CALayer(), n = 24 * lobes
        host.bounds = CGRect(x: 0, y: -wide, width: long, height: 2 * wide)
        host.anchorPoint = CGPoint(x: 0, y: 0.5)
        func curve(_ k: CGFloat) -> [CGPoint] { (0...n).map { CGPoint(x: long * CGFloat($0) / CGFloat(n), y: wide * k * CGFloat(sin(Double($0) / Double(n) * Double(lobes) * .pi))) } }
        let blur = CGMutablePath()
        blur.addLines(between: curve(1) + curve(-1).reversed()); blur.closeSubpath()
        let fill = CAShapeLayer(), lines = CAShapeLayer(), p = CGMutablePath()
        for k in [1, -1, 0.55, -0.55] as [CGFloat] { p.addLines(between: curve(k)) }
        for l in [fill, lines] { l.frame = host.bounds; l.bounds = host.bounds; l.contentsScale = context.scale; host.addSublayer(l) }
        fill.path = blur; fill.fillColor = RGBA(c.r, c.g, c.b, 0.20).cg
        lines.path = p; lines.fillColor = nil; lines.strokeColor = c.cg; lines.lineWidth = max(0.0020 * u, 0.6)
        return host
    }

    override func render(at t: Double) {
        guard !enter.isEmpty else { return }
        if !still {
            far.move(CGPoint(x: context.size.width / 2 + 0.020 * u * CGFloat(sin(t * 0.19)), y: context.size.height / 2 + 0.014 * u * CGFloat(sin(t * 0.23 + 1))))
        }
        guard let c = onStage(t) else { view.fade(0); window.keep(0, 0); return }
        view.fade(1)
        let back = stepBack(t)
        if !still {
            view.move(CGPoint(x: context.safe.midX + 0.0035 * u * CGFloat(sin(t * 0.61)), y: context.safe.midY + 0.0030 * u * CGFloat(sin(t * 0.83 + 1))))
            view.size(1, turn: 0.0028 * CGFloat(sin(t * 0.47 + 2)))
        }
        window.keep(c - 2, c + 1)
        for (i, net) in window.live {
            let gone = i + 1 < enter.count ? E.ramp(t, from: enter[i + 1], still ? Self.clear : Self.letGo) : 0
            net.layer.fade(i > c || gone >= 1 ? 0 : 1)
            if i <= c, gone < 1 { pose(net, i, t, gone, back?.last == i ? back : nil) }
        }
    }

    private func pose(_ net: Net, _ i: Int, _ t: Double, _ gone: Double, _ rest: StepBack?) {
        let words = track.lines[i].words, hold = 1 - gone, slip = E.smooth(gone)
        // Once the words have gone they stay gone, until the next web is spun.
        let z = rest.map { $0.near == i ? $0.z : 1 } ?? 0
        let shown = still ? arrive(i, t) * hold : 1
        for s in net.strands {
            // Let go, a strand springs back to the hub.
            s.ink.layer.draw(to: still ? 1 : E.outCubic((t - s.from) / (s.to - s.from)) * (1 - slip))
            s.ink.heat(heat(t, i, s.word) * (still ? 0.6 : 1))
            s.ink.layer.fade(shown * min(1, hold * 2), keep: true)
        }
        for s in net.threads {
            s.ink.layer.draw(slip, to: still ? 1 : E.smooth((t - s.from) / (s.to - s.from)))
            s.ink.heat(heat(t, i, s.word))
            s.ink.layer.fade(still ? shown : min(1, hold * 1.6), keep: true)
        }
        for s in net.rings {
            s.ink.layer.draw(to: still ? 1 : E.smooth((t - s.from) / (s.to - s.from)))
            s.ink.heat(heat(t, i, s.word) * 0.75)
            s.ink.layer.fade(still ? shown : 1 - slip * 1.6, keep: true)
        }
        for b in net.beads { b.layer.fade(E.smooth((t - b.at) / 0.6) * max(1 - slip * 2, 0) * (still ? shown : 1)) }
        for d in net.dew {
            let on = E.ramp(t, from: d.at, 0.4) * max(1 - slip * 2, 0)
            d.layer.fade(on * (still ? 0.5 : 0.22 + 0.78 * pow(0.5 + 0.5 * sin(t * d.pace + d.phase), 6)))
        }
        var beat = 0.0, warm = 0.0
        for (k, w) in net.words.enumerated() {
            let v = feel.voice(i, k), at = words[k].start, h = heat(t, i, k), since = t - at, quiet = E.clamp(1 - gone * 3.2) * (1 - E.smooth(z * 2))
            // The next word is there before it's sung, faintly, so the eye knows where to go.
            let before = k > 0 ? words[k - 1].start : enter[i], lit = E.ramp(t, from: at, 0.10), soon = E.smooth((t - max(before, at - 0.9)) / 0.3)
            w.label.pose(h, t)
            w.label.layer.fade(max(lit, soon * (w.label.lettered ? 1 : Sung.unsung)) * quiet * (still ? shown : 1))
            w.shade?.fade(Double(w.label.layer.opacity) * Self.pool)
            if since >= 0 { beat = exp(-since * 5); warm = h }
            // Caught: the strand gives a little and comes back.
            let bob = still || since < 0 ? 0 : 0.016 * exp(-since * 5.5) * cos(since * 17)
            w.label.layer.move(CGPoint(x: w.home.x, y: w.home.y - CGFloat(bob) * u - (still ? 0 : CGFloat(gone * gone) * 0.16 * u)))
            w.label.layer.size(still ? 1 : CGFloat(1 + 0.05 * h * exp(-max(since, 0) * 3)), turn: w.tilt)
            guard !w.hum.isEmpty else { continue }
            // Held, its strand hums; let go, it rings on a moment.
            let ring = since < 0 ? 0 : t < v.end ? self.hold(i, k, t) / max(v.held, 0.2) : exp(-(t - v.end) * 2.6), amp = ring < 0.02 ? 0 : ring * hold
            for (j, l) in w.hum.enumerated() {
                l.layer.fade(min(1, amp * 2.2) * 0.9)
                guard amp > 0 else { continue }
                let sway: Double = 0.86 + 0.14 * sin(t * 2 * Double.pi * 2.6 + Double(j)), tall = CGFloat(amp * sway) + 0.001
                let m = CATransform3DMakeAffineTransform(CGAffineTransform(rotationAngle: CGFloat(l.angle)).scaledBy(x: 1, y: tall))
                if !CATransform3DEqualToTransform(l.layer.transform, m) { l.layer.transform = m }
            }
        }
        net.hubInk.heat(warm)
        net.hub.size(still ? 1 : CGFloat(1 + 0.30 * beat))
        let count = net.hold?.count == nil ? 0 : z
        net.hub.fade((still ? shown : E.ramp(t, from: enter[i], 0.15)) * (1 - slip) * (1 - count))
        net.light.fade(max((0.16 + 0.34 * beat) * warm, 0.40 * count) * hold)
        // And the whole web feels the words that weigh something: a fine ring of light going out from the hub.
        let big = net.words.indices.last { words[$0].start <= t && net.heavy[$0] }, wave = still ? 1 : big.map { (t - words[$0].start) / 1.1 } ?? 1
        net.ripple.fade(wave < 1 ? 0.30 * (1 - wave) * (1 - wave) * hold : 0)
        if wave < 1 { net.ripple.size(CGFloat(0.06 + 0.94 * E.outCubic(wave))) }
        // A light runs along the thread to the word.
        var run = 0.0
        if !still, let k = net.runs.lastIndex(where: { $0.from <= t }) {
            let r = net.runs[k], f = (t - r.from) / max(r.to - r.from, 0.05)
            if f < 1.25 { run = min(1, (1.25 - f) * 4) * min(1, f * 6) * hold; net.runner.move(r.curve.at(E.smooth(f)).point) }
        }
        net.runner.fade(run)
        if let h = net.hold { alone(h, rest, t, z * hold, until: i + 1 < enter.count ? enter[i + 1] : .infinity) }
    }

    /// Nobody sings: the web alone, mended where its words were, dew on it and lights going slowly along; the hub winds up to the next word.
    private func alone(_ h: Hold, _ rest: StepBack?, _ t: Double, _ z: Double, until end: Double) {
        let since = max(t - (rest?.rest.start ?? t), 0)
        h.mend.fade(z); h.dew.fade(z * 0.85)
        for l in h.lights {
            let f = z > 0 ? (l.phase + since * l.pace).truncatingRemainder(dividingBy: 1) : 0, on = z * min(1, sin(f * .pi) * 4)
            l.layer.fade(on)
            l.tail.draw(f - 0.10, to: z > 0 ? f : 0)
            l.tail.fade(on * 0.85, keep: true)
            if on > 0 { l.layer.move(l.curve.at(f).point) }
        }
        guard let c = h.count, let back = h.track else { return }
        back.fade(z * 0.55); c.fade(z); c.draw(to: z > 0 ? (since - 1.6) / max(end - (t - since) - 1.6, 0.5) : 0)
    }
}

// MARK: - Constellation

/// Each line traced across a slowly turning sky, a star for every word. In a break the view steps back
/// to every constellation the song has drawn, and goes in again on the next as its stars come out.
final class ConstellationLyricScene: LyricScene {
    private let body: ConstellationPicture
    override init(track: LyricsTrack, context: LyricSceneContext) {
        body = ConstellationPicture(track: PictureScene.apart(track), context: context, lead: 0.5)
        super.init(track: track, context: context)
        root.addSublayer(body.root)
    }
    override func render(at t: Double) { body.render(at: t) }
}

private final class ConstellationPicture: PictureScene {
    private final class Star {
        let core: Tinted, halo: CALayer, glint: CAShapeLayer, label: Sung, home: CGPoint, away: CGPoint
        var shade: CALayer?, flare: CALayer?
        init(core: Tinted, halo: CALayer, glint: CAShapeLayer, label: Sung, home: CGPoint, away: CGPoint) {
            self.core = core; self.halo = halo; self.glint = glint; self.label = label; self.home = home; self.away = away
        }
    }

    private final class Figure: PictureLine {
        let names = CALayer()
        var stars: [Star] = []
        var links: [(ink: Tinted, word: Int, from: Double, to: Double)] = []
        var small: [(line: Strand, star: CALayer, at: Double)] = []
        var recede = CGPoint.zero, turn: CGFloat = 0
        /// How much of the middle it needs to itself: 0 a single string of stars … 1 the whole height.
        var tall = 0.0
    }

    /// A line's constellation, worked out once: the same words are always the same stars.
    private struct Drawn {
        struct Limb { var a: CGPoint, b: CGPoint, word: Int, late: Double, dot: Bool, gap: CGFloat }
        var type: [Lettering], stars: [CGPoint], labels: [CGRect], radii: [CGFloat], limbs: [Limb], recede: CGPoint, turn: CGFloat, tall: Double
        /// What it covers, without its words.
        var box: CGRect
    }

    private let sky = CALayer(), river = CALayer(), view = CALayer()
    private var tiles: [(layer: CALayer, depth: CGFloat)] = []
    private var twinkles: [(layers: [CALayer], base: Double, phase: Double, pace: Double)] = []
    private var window: LineWindow<Figure>!
    private let pale: CGImage?
    private var drawn: [Int: Drawn] = [:]
    /// The first line with the same words as each.
    private var same: [Int] = []
    private static let turn = 0.9, unsung = 0.45

    /// Outlines of real-looking figures, left to right, in a unit box: handles and bowls, hooks,
    /// crowns and rivers. Stars are strung along them.
    private static let figures: [[(CGFloat, CGFloat)]] = [
        [(0, 0.30), (0.20, 0.48), (0.38, 0.30), (0.54, 0.12), (0.63, -0.42), (0.92, -0.46), (1, 0.10)],
        [(0, 0.34), (0.24, -0.36), (0.50, 0.14), (0.74, -0.46), (1, 0.42)],
        [(0, 0.50), (0.14, 0.24), (0.34, 0.04), (0.55, -0.26), (0.74, -0.50), (0.92, -0.36), (1, 0.02)],
        [(0, 0.44), (0.17, -0.08), (0.36, -0.40), (0.60, -0.46), (0.82, -0.18), (1, 0.40)],
        [(0, -0.44), (0.28, -0.16), (0.48, 0.04), (0.70, 0.14), (1, 0.50)],
        [(0, 0.04), (0.20, 0.44), (0.42, 0.24), (0.60, -0.28), (0.80, -0.46), (1, -0.10)],
        [(0, -0.28), (0.30, -0.44), (0.52, -0.10), (0.62, 0.34), (0.82, 0.50), (1, 0.20)],
    ]

    override init(track: LyricsTrack, context: LyricSceneContext, lead: Double) {
        pale = Self.glow(context.colors.text)
        super.init(track: track, context: context, lead: lead)
        var first: [String: Int] = [:]
        same = track.lines.enumerated().map { i, l in
            let key = l.words.map(\.text).joined(separator: " ")
            if let j = first[key] { return j }
            first[key] = i
            return i
        }
        // Scaled about the middle of the screen, as the view steps back.
        sky.bounds = CGRect(origin: .zero, size: context.size)
        sky.position = CGPoint(x: context.size.width / 2, y: context.size.height / 2)
        root.addSublayer(sky)
        if !context.overDesktop { clouds(); stars() }
        view.position = CGPoint(x: context.safe.midX, y: context.safe.midY)
        root.addSublayer(view)
        window = LineWindow(host: view, count: track.lines.count) { [unowned self] in self.make($0) }
    }

    // The sky

    /// Two faint clouds of colour a long way off.
    private var nebulae: [(layer: CALayer, at: CGPoint, phase: Double)] = []
    /// A shooting star: one for some of the lines.
    private let meteor = CALayer()
    private func clouds() {
        var seed = LyricsSeed(context.seed, 5)
        let w = context.size.width, h = context.size.height, flip = seed.next() < 0.5
        for (k, c) in [(0, colors.highlight), (1, colors.highlight(lift: 0.7))] {
            let l = sprite(Self.glow(c), radius: CGFloat(seed.range(0.62, 0.85)) * u)
            l.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(seed.range(-0.5, 0.5))).scaledBy(x: 1.5, y: 0.8))
            l.opacity = k == 0 ? 0.11 : 0.12
            sky.addSublayer(l)
            nebulae.append((l, CGPoint(x: w * CGFloat((k == 0) == flip ? seed.range(0.12, 0.30) : seed.range(0.70, 0.90)), y: h * CGFloat((k == 0) == flip ? seed.range(0.62, 0.82) : seed.range(0.16, 0.36))), seed.range(0, 6.28)))
        }
        let long = 0.30 * u, thin = 0.0016 * u, tail = CGMutablePath()
        tail.move(to: CGPoint(x: -long, y: 0))
        tail.addLine(to: CGPoint(x: 0, y: thin))
        tail.addQuadCurve(to: CGPoint(x: 0, y: -thin), control: CGPoint(x: thin * 2, y: 0))
        tail.closeSubpath()
        let head = sprite(pale, radius: 0.012 * u)
        head.position = .zero
        meteor.addSublayer(shape(tail, context.colors.text.mixed(context.colors.highlight, 0.25)))
        meteor.addSublayer(head)
        meteor.isHidden = true
        meteor.opacity = 0
    }

    private func shoot(_ c: Int?, _ t: Double) {
        guard let c, !still else { meteor.fade(0); return }
        var seed = LyricsSeed(context.seed, 400 + c)
        let comes = seed.next() < 0.55, f = (t - enter[c] - seed.range(0.15, 1.2)) / 0.75
        guard comes, f > 0, f < 1 else { meteor.fade(0); return }
        let side: CGFloat = seed.next() < 0.5 ? 1 : -1, a = CGFloat(seed.range(0.35, 0.65)), far = CGFloat(seed.range(0.55, 0.85)) * u * CGFloat(f)
        let from = CGPoint(x: context.size.width * (0.5 - side * CGFloat(seed.range(0.05, 0.42))), y: context.size.height * CGFloat(seed.range(0.78, 0.98)))
        meteor.move(CGPoint(x: from.x + side * cos(a) * far, y: from.y - sin(a) * far))
        meteor.size(1, turn: side > 0 ? -a : .pi + a)
        meteor.fade(0.85 * sin(f * .pi))
    }

    /// The milky way's middle at `x`: a slow bend that meets itself where the sky repeats.
    private func bend(_ x: CGFloat, _ phase: Double) -> CGFloat {
        context.size.height * (0.52 + 0.24 * CGFloat(sin(Double(x / context.size.width) * 2 * .pi + phase)))
    }

    /// The haze of the milky way, once, on a tiny picture: it's all soft. It thins out where the sky repeats.
    /// `rich` is the one that comes up over it in the chorus, in the second colour.
    private func haze(rich: Bool, phase: Double) -> CGImage? {
        var seed = LyricsSeed(context.seed, rich ? 73 : 72)
        func bell() -> CGFloat { CGFloat(seed.next() + seed.next() + seed.next() + seed.next() - 2) }
        let w = context.size.width, h = context.size.height, wide = max(Double(w / h) / 1.6, 0.5), c = colors
        let mists = (rich ? [c.highlight(lift: 1), c.highlight(lift: 1), c.highlight(lift: 0.4)]
            : [c.secondary, c.secondary.mixed(c.highlight, 0.4), c.secondary.mixed(c.highlight(lift: 1), 0.5)]).map { Self.glow($0) }
        return bake(0.09) { g in
            func blob(_ i: CGImage?, _ off: CGFloat, _ r: CGFloat, _ tall: CGFloat, _ a: Double) {
                let x = CGFloat(seed.next()) * w, y = bend(x, phase) + off * h
                guard let i else { return }
                g.setAlpha(CGFloat(a * E.smooth(Double(min(x, w - x) / (0.24 * w)))))
                g.draw(i, in: CGRect(x: x - r, y: y - r * tall, width: 2 * r, height: 2 * r * tall))
            }
            for _ in 0..<Int((rich ? 110 : 120) * wide) { blob(mists[min(Int(seed.next() * 3), 2)], bell() * 0.10, CGFloat(seed.range(0.08, 0.24)) * u, 0.8, seed.range(0.03, rich ? 0.10 : 0.085)) }
            g.setBlendMode(.destinationOut)      // lanes of dust down the middle of it
            for _ in 0..<Int(26 * wide) { blob(dark, bell() * 0.05, CGFloat(seed.range(0.08, 0.20)) * u, 0.4, seed.range(0.15, 0.42)) }
        }
    }

    /// Far more stars than there could be layers, most of them along the milky way.
    private func dust(rich: Bool, phase: Double) -> CGImage? {
        var seed = LyricsSeed(context.seed, rich ? 71 : 70)
        func bell() -> CGFloat { CGFloat(seed.next() + seed.next() + seed.next() + seed.next() - 2) }
        let w = context.size.width, h = context.size.height, wide = max(Double(w / h) / 1.6, 0.5), c = colors
        let tints = (rich ? [c.text, c.highlight(lift: 1).mixed(c.text, 0.45), c.highlight(lift: 1)]
            : [c.text, c.text, c.text, RGBA(0.72, 0.82, 1), c.highlight.mixed(c.text, 0.45), c.highlight(lift: 1).mixed(c.text, 0.5)]).map(\.cg)
        return bake(rich ? 1.0 : 1.7) { g in
            for n in 0..<Int((rich ? 800 : 1400) * wide) {
                // Most of them faint, a few not.
                let p = seed.next(), q = p * p * p * p, near = rich || n % 3 > 0, x = CGFloat(seed.next()) * w
                let y = near ? bend(x, phase) + bell() * (rich ? 0.10 : 0.15) * h : CGFloat(seed.next()) * h, r = max(CGFloat(0.00055 + 0.0013 * q) * u, 0.35)
                g.setAlpha(CGFloat(seed.range(0.12, 0.34) + 0.6 * q))
                g.setFillColor(tints[min(Int(seed.next() * Double(tints.count)), tints.count - 1)])
                g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
        }
    }

    /// The far sky, and two depths of nearer stars before it: each a tile that repeats sideways.
    private func stars() {
        var seed = LyricsSeed(context.seed, 7)
        let w = context.size.width, h = context.size.height, wide = max(Double(w / h), 1), phase = seed.range(0, 6.28)
        let far = CALayer()
        for (host, rich) in [(far, false), (river, true)] where !rich || colors.accent != nil {
            for i in [haze(rich: rich, phase: phase), dust(rich: rich, phase: phase)] {
                for dx in [0, w] {
                    let l = CALayer()
                    l.frame = CGRect(x: dx, y: 0, width: w, height: h)
                    l.contents = i
                    host.addSublayer(l)
                }
            }
        }
        far.addSublayer(river)
        sky.addSublayer(far)
        tiles.append((far, 0.30))
        let c = colors, lights = [c.text, RGBA(0.72, 0.82, 1), c.highlight.mixed(c.text, 0.35), c.highlight(lift: 1).mixed(c.text, 0.45)].map { Self.glow($0) }
        for (count, size, light, depth) in [(30.0, 0.0056, 0.80, 0.6), (13, 0.0100, 1.0, 1)] {
            let tile = CALayer()
            for _ in 0..<min(Int(count * wide / 1.6), 60) {
                let at = CGPoint(x: CGFloat(seed.next()) * w, y: CGFloat(seed.next()) * h), r = max(CGFloat(size * seed.range(0.7, 1.45)) * u, 0.7)
                let pick = seed.next(), image = lights[pick < 0.45 ? 0 : pick < 0.68 ? 1 : pick < 0.86 ? 2 : 3]
                let o = light * seed.range(0.5, 1), both = [CGFloat(0), w].map { dx -> CALayer in
                    let l = sprite(image, radius: r)
                    l.position = CGPoint(x: at.x + dx, y: at.y)
                    l.fade(o)
                    tile.addSublayer(l)
                    return l
                }
                if seed.next() < 0.28 { twinkles.append((both, o, seed.range(0, 6.28), seed.range(0.6, 1.8))) }
            }
            sky.addSublayer(tile)
            tiles.append((tile, CGFloat(depth)))
        }
        sky.addSublayer(meteor)
    }

    // A line's figure

    private struct Chart {
        var stars: [CGPoint] = [], labels: [CGRect] = [], cost = Double.infinity, clashes = 0, knots = 0
    }

    private static func hits(_ r: CGRect, _ a: CGPoint, _ b: CGPoint) -> Bool {
        // Liang–Barsky.
        var t0: CGFloat = 0, t1: CGFloat = 1
        let dx = b.x - a.x, dy = b.y - a.y
        for (p, q) in [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)] {
            if p == 0 { if q < 0 { return false } } else {
                let k = q / p
                if p < 0 { if k > t1 { return false }; t0 = max(t0, k) } else { if k < t0 { return false }; t1 = min(t1, k) }
            }
        }
        return t0 <= t1
    }

    /// One try at the figure: stars strung left to right with room for their words, then every
    /// word set where it's clear of the lines and of the others.
    private func chart(_ os: [Lettering], rows: [Range<Int>], area: CGRect, gap: CGFloat, _ seed: inout LyricsSeed, rtl: Bool) -> Chart {
        var c = Chart()
        let high = area.height, n = CGFloat(rows.count)
        for (r, range) in rows.enumerated() {
            let ws = range.map { os[$0].width }
            var xs: [CGFloat] = [0]
            for k in 1..<max(ws.count, 1) { xs.append(xs[k - 1] + ((ws[k - 1] + ws[k]) * 0.40 + gap) * CGFloat(seed.range(0.86, 1.22))) }
            let room = area.width - (ws.first! + ws.last!) / 2
            let span = min(max(xs.last!, ws.count > 1 ? min(0.20 * u * CGFloat(ws.count), room) : 0), room)
            let k = xs.last! > 0 ? span / xs.last! : 0
            let figure = Self.figures[Int(seed.next() * Double(Self.figures.count))], flip: CGFloat = seed.next() < 0.35 ? -1 : 1
            let tall = min(high / n * (n > 1 ? 0.50 : 0.62), 0.16 * u + span * 0.36)
            let mid = area.midY + high * ((n - 1) / 2 - CGFloat(r)) / n
            for x in xs {
                let f = span > 0 ? x * k / span : 0.5
                let j = max(figure.firstIndex { $0.0 >= f } ?? figure.count - 1, 1), a = figure[j - 1], b = figure[j]
                let y = a.1 + (b.1 - a.1) * (f - a.0) / max(b.0 - a.0, 0.001)
                c.stars.append(CGPoint(x: (area.midX - span / 2 + x * k) * (rtl ? -1 : 1),
                                       y: mid + (span > 0 ? flip * y * tall : 0) + CGFloat(seed.range(-0.016, 0.016)) * u))
            }
        }
        var cost = 0.0
        let off = 0.032 * u, pad = 0.008 * u
        for (i, s) in c.stars.enumerated() {
            let o = os[i], cap = o.height * 0.80
            // Away from the lines that meet here.
            var out = CGPoint.zero
            for j in [i - 1, i + 1] where c.stars.indices.contains(j) {
                let d = CGPoint(x: s.x - c.stars[j].x, y: s.y - c.stars[j].y), l = max(hypot(d.x, d.y), 1)
                out.x += d.x / l; out.y += d.y / l
            }
            var best = CGRect.zero, least = Double.infinity
            for (dx, dy, own) in [(0.0, 1.0, 0.0), (0, -1, 0.02), (1, 0.75, 0.10), (-1, 0.75, 0.12), (1, -0.75, 0.12), (-1, -0.75, 0.14), (1, 0, 0.25), (-1, 0, 0.35)] as [(CGFloat, CGFloat, Double)] {
                let centre = CGPoint(x: s.x + dx * (off + o.width / 2) * (dy == 0 ? 1 : 0.72), y: s.y + dy * (off + cap / 2))
                let box = CGRect(x: centre.x - o.width / 2, y: centre.y - cap / 2, width: o.width, height: cap), loose = box.insetBy(dx: -pad * 1.6, dy: -pad)
                var p = own - 0.22 * Double(out.x * dx * 0.5 + out.y * dy)
                for j in 1..<max(c.stars.count, 1) where Self.hits(loose, c.stars[j - 1], c.stars[j]) { p += 4 }
                for (j, q) in c.stars.enumerated() where j != i && loose.insetBy(dx: -pad, dy: -pad).contains(q) { p += 4 }
                for l in c.labels where l.insetBy(dx: -pad * 1.6, dy: -pad).intersects(loose) { p += 8 }
                if !area.insetBy(dx: -1, dy: -1).contains(box) { p += 6 }
                if p < least { least = p; best = box }
            }
            cost += least
            if least > 3 { c.clashes += 1 }
            c.labels.append(best)
        }
        // Lines that double back on themselves, or brush past a star that isn't theirs.
        let q = c.stars
        for i in q.indices {
            if i > 0, i + 1 < q.count {
                let a = CGPoint(x: q[i - 1].x - q[i].x, y: q[i - 1].y - q[i].y), b = CGPoint(x: q[i + 1].x - q[i].x, y: q[i + 1].y - q[i].y)
                if (a.x * b.x + a.y * b.y) / max(hypot(a.x, a.y) * hypot(b.x, b.y), 1) > 0.93 { c.knots += 1 }
            }
            let near = CGRect(x: q[i].x, y: q[i].y, width: 0, height: 0).insetBy(dx: -0.024 * u, dy: -0.024 * u)
            for j in 1..<max(q.count, 1) where j != i && j - 1 != i && Self.hits(near, q[j - 1], q[j]) { c.knots += 1 }
            for j in stride(from: i + 3, to: q.count, by: 1) where Self.near(q[i], q[i + 1], q[j - 1], q[j]) { c.knots += 1 }
        }
        c.cost = cost + Double(c.knots) * 3
        return c
    }

    private func draw(_ line: Int) -> Drawn {
        let i = same[line]
        if let d = drawn[i] { return d }
        let words = track.lines[i].words, n = words.count, safe = context.safe, heavy = weights(i)
        let across = min(safe.width, (context.isWide ? 3.2 : 2.5) * u)
        let area = CGRect(x: -across / 2, y: -min(safe.height * 0.98, 1.5 * u) / 2, width: across, height: min(safe.height * 0.98, 1.5 * u))
        let rtl = Self.isRTL(track.lines[i].text)
        var size = (context.isWide ? 0.118 : 0.100) * u * context.typeScale, best = Chart(), os: [Lettering] = [], seed = LyricsSeed(context.seed, 8000 + i)
        for pass in 0..<7 {
            os = words.indices.map { type(words[$0].text, size: size * heavy[$0], width: area.width * 0.96) }
            let ws = os.map(\.width), gap = 0.045 * u
            let long = zip(ws, ws.dropFirst()).reduce(0) { $0 + ($1.0 + $1.1) * 0.40 + gap } + (ws.first! + ws.last!) / 2
            // More rows before smaller type, while there's height for them.
            let least = min(max(Int((long / (area.width * 1.02)).rounded(.up)), 1), n), most = max(Int(area.height / (size + 0.19 * u)), 1)
            let rows = min(least + pass, max(most, least), n)
            let deal = Self.rows(ws.map { $0 * 0.8 }, space: gap, rows: rows)
            best = Chart()
            // (Fewer tries at a line far longer than anybody sings: each takes longer, and none has room.)
            let tries = n == 1 ? 1 : n <= 40 ? 60 : max(96_000 / (n * n), 1)
            for _ in 0..<tries {
                let c = chart(os, rows: deal, area: area, gap: gap, &seed, rtl: rtl)
                if c.cost < best.cost { best = c }
                if best.clashes == 0, best.knots == 0 { break }
            }
            if best.clashes == 0, best.knots == 0 || pass > 2 { break }
            if rows >= min(most, n) { size *= 0.90 }
        }
        // The heavier the word, the brighter its star.
        let radii = heavy.map { (0.0036 + 0.0056 * min($0, 1.4)) * u * CGFloat(seed.range(0.90, 1.12)) }

        // The small stars that make it a figure: limbs off some of the words' stars, clear of everything.
        var limbs: [Drawn.Limb] = [], placed = best.stars
        let want = n == 1 ? 4 : min(2 + n / 3, 5), clear0 = 0.018 * u
        func clear(_ a: CGPoint, _ b: CGPoint) -> Bool {
            let end = CGRect(x: b.x, y: b.y, width: 0, height: 0).insetBy(dx: -0.034 * u, dy: -0.034 * u)
            return !limbs.contains { Self.near(a, b, $0.a, $0.b) } && (best.stars.contains(b) || !zip(best.stars, best.stars.dropFirst()).contains { Self.hits(end, $0.0, $0.1) }) &&
            !best.labels.contains { Self.hits($0.insetBy(dx: -0.014 * u, dy: -0.014 * u), a, b) }
                && !zip(best.stars, best.stars.dropFirst()).contains { Self.near(a, b, $0.0, $0.1) }
        }
        // A bowl, like the Dipper's: two small stars closing a box on one of the links.
        for _ in 0..<(n > 1 ? 14 : 0) where limbs.isEmpty {
            let k = min(Int(seed.next() * Double(n - 1)), n - 2), a = best.stars[k], b = best.stars[k + 1]
            let d = CGPoint(x: b.x - a.x, y: b.y - a.y), long = max(hypot(d.x, d.y), 1)
            guard long < 0.36 * u else { continue }
            let side: CGFloat = seed.next() < 0.5 ? 1 : -1, deep = long * CGFloat(seed.range(0.50, 0.80)), v = CGPoint(x: -d.y / long * side * deep, y: d.x / long * side * deep)
            let p = CGPoint(x: b.x + v.x - d.x * 0.10, y: b.y + v.y - d.y * 0.10), q = CGPoint(x: a.x + v.x * 0.86 + d.x * 0.16, y: a.y + v.y * 0.86 + d.y * 0.16)
            guard area.contains(p), area.contains(q), clear(b, p), clear(p, q), clear(a, q) else { continue }
            limbs.append(.init(a: b, b: p, word: k + 1, late: 0.20, dot: true, gap: clear0))
            limbs.append(.init(a: p, b: q, word: k + 1, late: 0.45, dot: true, gap: 0.010 * u))
            limbs.append(.init(a: q, b: a, word: k + 1, late: 0.70, dot: false, gap: 0.010 * u))
            placed += [p, q]
        }
        for q in 0..<(want * 5) where limbs.count < want {
            let k = n == 1 ? 0 : Int(seed.next() * Double(n)), from = n == 1 && q > 1 && !limbs.isEmpty && seed.next() < 0.5 ? placed.last! : best.stars[k]
            let a = seed.range(0, 2 * .pi), long = CGFloat(seed.range(0.085, n == 1 ? 0.21 : 0.16)) * u
            let to = CGPoint(x: from.x + cos(a) * long, y: from.y + sin(a) * long)
            guard area.contains(to), !placed.contains(where: { $0 != from && hypot($0.x - to.x, $0.y - to.y) < 0.07 * u }),
                  clear(from, to) else { continue }
            placed.append(to)
            limbs.append(.init(a: from, b: to, word: k, late: 0.25 + 0.12 * Double(limbs.count), dot: true, gap: clear0))
        }
        let up: CGFloat = i % 2 == 0 ? 1 : -1, xs = placed.map(\.x), ys = placed.map(\.y), tops = best.stars.map(\.y)
        // Up or down out of the next one's way, and off to the left as the sky goes.
        let d = Drawn(type: os, stars: best.stars, labels: best.labels, radii: radii, limbs: limbs,
                      recede: CGPoint(x: -CGFloat(seed.range(0.24, 0.44)) * u, y: up * (min(context.size.height, 1.5 * u) * 0.5 - 0.12 * u)), turn: up * CGFloat(seed.range(0.10, 0.18)),
                      tall: E.clamp(Double((tops.max()! - tops.min()!) / u) * 2.2 - 0.6),
                      box: CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!))
        drawn[i] = d
        return d
    }

    /// The part of a line between two stars that stays clear of both.
    private static func link(_ a: CGPoint, _ b: CGPoint, _ ca: CGFloat, _ cb: CGFloat) -> CGPath {
        let d = max(hypot(b.x - a.x, b.y - a.y), 1), k = CGPoint(x: (b.x - a.x) / d, y: (b.y - a.y) / d)
        let p = CGMutablePath(), from = min(ca, d * 0.3), to = min(cb, d * 0.3)
        p.move(to: CGPoint(x: a.x + k.x * from, y: a.y + k.y * from))
        p.addLine(to: CGPoint(x: b.x - k.x * to, y: b.y - k.y * to))
        return p
    }

    /// The colour of the lines between the stars: brighter, and of the second colour, in the chorus.
    private func thread(_ i: Int) -> RGBA { feel.chorus[i] ? hot(i).mixed(colors.text, 0.25) : colors.secondary.mixed(colors.text, 0.15) }

    private func make(_ i: Int) -> Figure {
        let words = track.lines[i].words, d = draw(i), f = Figure(), hot = hot(i), loud = feel.chorus[i]
        let lines = CALayer(), dots = CALayer(), thread = thread(i), clear0 = 0.018 * u
        for l in context.overDesktop ? [f.names, lines, dots] : [lines, dots, f.names] { f.layer.addSublayer(l) }
        for k in words.indices {
            let s = d.stars[k], at = words[k].start, r = d.radii[k]
            if k > 0 {
                let l = stroke(Self.link(d.stars[k - 1], s, clear0, clear0), (loud ? 0.0040 : 0.0028) * u, thread)
                lines.hang(l)
                f.links.append((Tinted(l, cold: thread, hot: hot, stroke: true), k, max(words[k - 1].start, at - 0.45), max(at, words[k - 1].start + 0.04)))
            }
            let core = shape(CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil), colors.text)
            let halo = sprite(light(i), radius: 0.105 * u), glint = shape(Self.glint(0.046 * u), hot)
            for l in [halo, glint, core] { l.position = s; dots.addSublayer(l) }
            let o = d.type[k], box = d.labels[k], label = sung(o, i, k)
            f.names.addSublayer(label.layer)
            let home = CGPoint(x: box.midX, y: box.minY + o.height * (0.18 + 0.5) - o.outline.descent)
            let to = CGPoint(x: box.midX - s.x, y: box.midY - s.y), l = max(hypot(to.x, to.y), 1)
            let star = Star(core: Tinted(core, cold: colors.text, hot: hot), halo: halo, glint: glint, label: label, home: home, away: CGPoint(x: -to.x / l, y: -to.y / l))
            if feel.voice(i, k).held > 0.05, !still {
                let rays = shape(Self.rays(0.30 * u), hot.mixed(colors.text, 0.25))
                rays.position = s
                dots.insertSublayer(rays, below: core)
                star.flare = rays
            }
            if context.overDesktop {
                let dim = shade(o)
                dim.position = home
                f.names.insertSublayer(dim, at: 0)
                star.shade = dim
            }
            f.stars.append(star)
        }
        for m in d.limbs {
            let l = stroke(Self.link(m.a, m.b, m.gap, 0.010 * u), (loud ? 0.0024 : 0.0018) * u, thread), s = sprite(pale, radius: 0.014 * u)
            s.position = m.b
            lines.hang(l)
            if m.dot { dots.addSublayer(s) }
            f.small.append((l, s, words[min(m.word, words.count - 1)].start + m.late))
        }
        f.recede = d.recede; f.turn = d.turn; f.tall = d.tall
        return f
    }

    /// A held star's rays: four long, four short between them, thin as a hair at the ends.
    private static func rays(_ r: CGFloat) -> CGPath {
        let p = CGMutablePath(), w = r * 0.012
        for k in 0..<8 {
            let a = CGFloat(k) * .pi / 4, far = k % 2 == 0 ? (k % 4 == 0 ? r : r * 0.78) : r * 0.30, m = a + .pi / 8
            let tip = CGPoint(x: cos(a) * far, y: sin(a) * far), waist = CGPoint(x: cos(m) * w * 1.7, y: sin(m) * w * 1.7)
            if k == 0 { p.move(to: tip) } else { p.addLine(to: tip) }
            p.addLine(to: waist)
        }
        p.closeSubpath()
        return p
    }

    /// Too close in direction to a line from the same star, or across it.
    private static func near(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        if a == c || a == d || b == c || b == d {
            let (a, b) = a == c || a == d ? (a, b) : (b, a), o = a == c ? d : c, v = CGPoint(x: b.x - a.x, y: b.y - a.y), w = CGPoint(x: o.x - a.x, y: o.y - a.y)
            return (v.x * w.x + v.y * w.y) / max(hypot(v.x, v.y) * hypot(w.x, w.y), 1) > 0.80
        }
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0
    }

    // The whole sky

    /// Where each constellation hangs when the view steps back, about the middle of the screen.
    private struct Atlas {
        struct Place { var line: Int, at: CGPoint, scale: CGFloat, turn: CGFloat }
        var from: Double, places: [Place]
        let picture = CALayer()
        func place(_ i: Int) -> Place { places.first { $0.line == i }! }
    }
    private var atlas: Atlas?

    private func chart(_ b: StepBack) -> Atlas {
        if let a = atlas, a.from == b.rest.start { return a }
        atlas?.picture.removeFromSuperlayer()
        // Every line so far, once however often it's sung; the last 28 of them.
        var seen: Set<Int> = [], own: [Int] = []
        for i in (0...(b.rest.next ?? b.last)).reversed() where seen.insert(same[i]).inserted && own.count < 28 { own.append(same[i]) }
        own.sort()
        let s = context.safe, w = min(s.width, 3.4 * u), h = s.height, n = own.count
        var best = (scale: CGFloat(0), cols: 1)
        for c in 1...max(n, 1) { let k = min(w / CGFloat(c) / (1.5 * u), h / CGFloat((n + c - 1) / c) / (0.82 * u)); if k > best.scale { best = (k, c) } }
        let rows = (n + best.cols - 1) / best.cols, ch = h / CGFloat(rows)
        var seed = LyricsSeed(context.seed, 600 + n), cells: [CGRect] = []
        for r in 0..<rows {
            let c = r < rows - 1 ? best.cols : n - best.cols * (rows - 1), cw = w / CGFloat(max(c, best.cols - 1, 1)), left = -cw * CGFloat(c) / 2
            for k in 0..<c { cells.append(CGRect(x: left + CGFloat(r % 2 == 0 ? k : c - 1 - k) * cw, y: h / 2 - CGFloat(r + 1) * ch, width: cw, height: ch)) }
        }
        // The one to come is in the middle, where the view goes in.
        if let next = b.rest.next, let j = own.firstIndex(of: same[next]) {
            let m = cells.indices.min { hypot(cells[$0].midX, cells[$0].midY) < hypot(cells[$1].midX, cells[$1].midY) }!
            cells.swapAt(j, m)
        }
        var a = Atlas(from: b.rest.start, places: [])
        for (i, c) in zip(own, cells) {
            let d = draw(i), k = min(c.width * 0.80 / max(d.box.width, 0.2 * u), c.height * 0.72 / max(d.box.height, 0.2 * u), 0.52) * (b.rest.next.map { same[$0] == i } == true ? 1.12 : 1)
            let slackX = max(c.width - d.box.width * k, 0), slackY = max(c.height - d.box.height * k, 0)
            let at = CGPoint(x: c.midX - d.box.midX * k + slackX * CGFloat(seed.range(-0.16, 0.16)), y: c.midY - d.box.midY * k + slackY * CGFloat(seed.range(-0.22, 0.22)))
            a.places.append(.init(line: i, at: at, scale: k, turn: 0))
        }
        let live = still ? [b.rest.next.map { same[$0] }] : [same[b.last], b.rest.next.map { same[$0] }]
        a.picture.contents = bake(3.0) { g in
            g.translateBy(x: s.midX, y: s.midY)
            g.setLineCap(.round)
            for p in a.places where !live.contains(p.line) { self.paint(p, g) }
        }
        a.picture.bounds = CGRect(origin: .zero, size: context.size)
        a.picture.anchorPoint = CGPoint(x: s.midX / context.size.width, y: s.midY / context.size.height)
        view.insertSublayer(a.picture, at: 0)
        atlas = a
        return a
    }

    /// How much bigger the stars and lines of a constellation are for their distance, so it still reads.
    private static let bold: CGFloat = 1.9

    private func paint(_ p: Atlas.Place, _ g: CGContext) {
        let d = draw(p.line), loud = feel.chorus[p.line], c = thread(p.line), b = Self.bold * p.scale.squareRoot() * 0.72
        func at(_ q: CGPoint) -> CGPoint { CGPoint(x: p.at.x + q.x * p.scale, y: p.at.y + q.y * p.scale) }
        func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ o: CGFloat) {
            if context.overDesktop { g.setAlpha(0.35 * o); g.setStrokeColor(RGBA(0, 0, 0).cg); g.setLineWidth(max(w, 0.7) + 2); g.addPath(Self.link(at(a), at(b), 0, 0)); g.strokePath() }
            g.setAlpha(o); g.setStrokeColor(c.cg); g.setLineWidth(max(w, 0.7))
            g.addPath(Self.link(at(a), at(b), 0.008 * u, 0.008 * u)); g.strokePath()
        }
        func light(_ i: CGImage?, _ q: CGPoint, _ r: CGFloat, _ o: CGFloat) {
            guard let i else { return }
            g.setAlpha(o); g.draw(i, in: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
        }
        for m in d.limbs { line(m.a, m.b, 0.0018 * u * b, loud ? 0.55 : 0.42); if m.dot { light(pale, at(m.b), 0.010 * u, 0.7) } }
        for (a, z) in zip(d.stars, d.stars.dropFirst()) { line(a, z, 0.0030 * u * b, loud ? 0.95 : 0.80) }
        for (q, r) in zip(d.stars, d.radii) {
            let r = r * b * 0.75, q = at(q)
            light(self.light(p.line), q, r * 7, loud ? 0.55 : 0.30)
            g.setAlpha(1); g.setFillColor(colors.text.cg)
            g.fillEllipse(in: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
        }
    }

    // A moment

    override func render(at t: Double) {
        guard !enter.isEmpty else { return }
        let c = onStage(t), w = context.size.width, back = stepBack(t), z = CGFloat(back?.z ?? 0), lift = feel.lift(at: t)
        let turned = c.map { CGFloat(Double($0) + E.smooth((t - enter[$0]) / 1.4)) } ?? 0
        if !tiles.isEmpty {
            for s in tiles {
                let x = still ? 0 : (CGFloat(max(t, 0)) * 0.005 * u + turned * 0.17 * u) * s.depth
                s.layer.move(CGPoint(x: -x.truncatingRemainder(dividingBy: w), y: 0))
            }
            if !still {
                for s in twinkles { let o = s.base * (0.6 + 0.4 * sin(t * s.pace + s.phase)); for l in s.layers { l.fade(o) } }
                sky.size(1.12 - 0.12 * z)
            }
            river.fade(max(lift, 0.45 * Double(z)))
            for n in nebulae {
                n.layer.move(CGPoint(x: n.at.x + (still ? 0 : 0.10 * u * CGFloat(sin(Double(turned) * 0.7 + n.phase))), y: n.at.y + (still ? 0 : 0.05 * u * CGFloat(sin(t * 0.05 + n.phase)))))
            }
            shoot(c, t)
        }
        // Hung in the air a little, once the whole of it is in view.
        view.move(CGPoint(x: context.safe.midX + (still ? 0 : z * 0.010 * u * CGFloat(sin(t * 0.13))), y: context.safe.midY + (still ? 0 : z * 0.007 * u * CGFloat(sin(t * 0.17 + 1)))))
        if let back { whole(back, t); return }
        if atlas != nil { atlas!.picture.removeFromSuperlayer(); atlas = nil }
        guard let c else { window.keep(0, 0); window.live[0]?.layer.fade(0); return }
        window.keep(c - 3, c + 1)
        for (i, f) in window.live { hang(f, i, t, c, 1) }
    }

    /// A line where it was drawn, or off among the stars since.
    private func hang(_ f: Figure, _ i: Int, _ t: Double, _ c: Int, _ seen: Double) {
        guard i <= c, act[i] == act[c] else { f.layer.fade(0); return }
        let a = age(i, t, over: still ? Self.clear : Self.turn), room = window.live[c]?.tall ?? 0
        let o = seen * (still ? between([1, 0], a) * arrive(i, t) : between([1, 0.30 - 0.2 * room, 0.12, 0], a))
        f.layer.fade(o)
        guard o > 0 else { return }
        f.names.fade(1 - a * 1.6)
        if !still {
            let k = CGFloat(a), far = CGFloat(pow(0.50, a))
            f.layer.move(CGPoint(x: f.recede.x * k * (1 + 0.35 * k), y: f.recede.y * k * (1 + 0.2 * k)))
            f.layer.size(far, turn: f.turn * k)
        } else { f.layer.move(.zero); f.layer.size(1) }       // (it may be coming from among the others, small)
        pose(f, i, t)
    }

    /// Stepping back from the last constellation to all of them, and in on the next: one move of one camera.
    private func whole(_ b: StepBack, _ t: Double) {
        let a = chart(b), z = CGFloat(b.z), near = a.place(same[b.near])
        window.keep(b.last - 2, b.rest.next ?? b.last)
        // The place it's close to goes straight to the middle as it grows to its full size.
        let s = still ? 1 : pow(near.scale, z - 1), pan = still ? .zero : CGPoint(x: near.at.x * (z - s), y: near.at.y * (z - s)), seen = E.smooth((b.z - 0.12) / 0.6)
        a.picture.move(pan)
        a.picture.size(s)
        a.picture.fade(seen)
        for (i, f) in window.live {
            let next = i == b.rest.next
            guard next || i == b.last && !still else { hang(f, i, t, b.last, b.near != b.last ? 0 : still ? 1 - b.z * 2 : 1 - seen); continue }
            let p = a.place(same[i]), k = s * p.scale
            f.layer.move(CGPoint(x: pan.x + p.at.x * s, y: pan.y + p.at.y * s))
            f.layer.size(k)
            f.layer.fade(still ? b.z : i == b.near ? 1 : same[i] == same[b.near] ? 0 : seen)
            f.names.fade(next ? 0 : 1 - b.z * 3)
            if next { comeOut(f, i, b, k) } else { pose(f, i, t); far(f, i, b.z, k) }
        }
    }

    /// Stars grow with the distance, as they do on the picture.
    private func far(_ f: Figure, _ i: Int, _ z: Double, _ k: CGFloat) {
        let b = 1 / max(k, 0.05).squareRoot(), glow = feel.chorus[i] ? 0.55 : 0.30
        for s in f.stars { s.core.layer.size(b * 0.98); s.halo.fade(0.12 + (glow - 0.12) * z); s.halo.size(b * CGFloat(0.55 - 0.15 * z)) }
    }

    /// The next constellation is traced star by star over the break: the last as it's about to be sung.
    private func comeOut(_ f: Figure, _ i: Int, _ b: StepBack, _ k: CGFloat) {
        let n = Double(f.stars.count), q = b.count * n, far = 1 / max(k, 0.05).squareRoot(), z = E.smooth(b.z * 5)
        for l in f.links {
            let on = E.smooth((q - Double(l.word) + 0.6) / 0.8)
            l.ink.layer.draw(to: on)
            l.ink.heat(1)
            l.ink.layer.fade(z)
        }
        for s in f.small { s.line.draw(to: 0); s.star.fade(0) }
        for (j, s) in f.stars.enumerated() {
            let lit = E.smooth(q - Double(j)) * z
            s.core.heat(lit)
            s.core.layer.fade(Self.unsung + 0.40 * z + 0.15 * lit)
            s.core.layer.size(far * CGFloat(0.55 + 0.35 * z + 0.45 * lit))
            s.halo.fade(0.12 * z + 0.7 * lit)
            s.halo.size(far * CGFloat(0.30 + 0.30 * lit))
            s.glint.fade(0.9 * lit)
            s.glint.size(far * CGFloat(0.3 + 0.4 * lit))
            s.flare?.fade(0)
        }
    }

    private func pose(_ f: Figure, _ i: Int, _ t: Double) {
        for l in f.links {
            if still { l.ink.layer.draw(to: 1); l.ink.layer.fade(E.ramp(t, from: l.to, 0.25)) } else { l.ink.layer.draw(to: E.smooth((t - l.from) / (l.to - l.from))); l.ink.layer.fade(1, keep: true) }
            l.ink.heat(max(heat(t, i, l.word), t < l.to && t > l.from ? 1 : 0) * 0.9)
        }
        for s in f.small {
            if still { s.line.draw(to: 1); s.line.fade(0.7 * E.ramp(t, from: s.at, 0.3)) } else { s.line.draw(to: E.smooth((t - s.at) / 0.4)); s.line.fade(0.7) }
            s.star.fade(E.ramp(t, from: s.at + 0.2, 0.3))
        }
        let waiting = E.ramp(t, from: enter[i], 0.35)
        for (k, s) in f.stars.enumerated() {
            let at = word(i, k).start, h = heat(t, i, k), since = t - at, lit = E.ramp(t, from: at, 0.10)
            let flare = since > 0 && !still ? exp(-since * 4) : 0, long = still ? 0 : hold(i, k, t)
            s.core.heat(h); s.label.pose(h, t)
            // A star yet to be sung is there, faintly.
            s.core.layer.fade(lit > 0 ? max(lit, Self.unsung) : Self.unsung * waiting)
            s.core.layer.size(CGFloat(0.55 + 0.45 * lit + 0.35 * h + 0.5 * flare + 0.5 * long))
            s.halo.fade(lit * (0.12 + 0.62 * h + 0.26 * flare))
            s.halo.size(CGFloat(0.55 + 0.45 * h + 0.25 * flare + 1.1 * long))
            s.glint.fade(lit * (0.85 * h + 0.15 * flare))
            s.glint.size(CGFloat(still ? 1 : 0.5 + 0.5 * E.spring(since, response: 0.4, damping: 0.6)), turn: 0)
            if let r = s.flare { r.fade(min(long * 3, 1) * 0.9); r.size(CGFloat(0.12 + 0.88 * long)) }
            s.label.layer.fade(lit)
            s.shade?.fade(lit * Self.pool)
            let near = still ? 0 : 0.018 * u * CGFloat(1 - E.outCubic(since / 0.3))
            s.label.layer.move(CGPoint(x: s.home.x + s.away.x * near, y: s.home.y + s.away.y * near))
        }
    }
}
