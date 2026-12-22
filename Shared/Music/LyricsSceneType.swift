//  LyricsSceneType.swift — the moving-type lyrics styles: Drift, Lens, Stack (LyricScene has the rules).
//
//  All three set type in cap heights: a word's outline is kept with its capitals 1 high, and placed
//  by the size its capitals should be. Every movement is a closed form of the song's time — the sum
//  of one settling step per word — so any moment can be drawn without the ones before it.

import AppKit
import QuartzCore
import CoreText

// MARK: - Setting type

/// A word's outline, its capitals 1 high, baseline at y 0, letter by letter in the order they're sung.
final class TypeShape {
    enum Op: UInt8 { case move, line, quad, cubic, close }
    let path: CGPath
    private(set) var ops: [Op] = []
    private(set) var pts: [CGPoint] = []
    /// Where each letter starts in `ops` and `pts` (scripts that join up are one letter), and where the last one ends.
    private var marks: [(op: Int, pt: Int)] = []
    var letters: Int { marks.count - 1 }
    /// Which way the outlines run: 1 with the ink on their left, -1 on their right.
    private(set) var turn: CGFloat = 1
    let advance: CGFloat
    /// The ink's box, and each glyph's.
    let ink: CGRect
    let boxes: [CGRect]
    /// The middle of each letter, across.
    private(set) lazy var middles: [CGFloat] = (0..<letters).map { let b = mapped($0..<$0 + 1) { $0 }.boundingBoxOfPath; return b.midX }
    fileprivate var made: (image: CGImage, box: CGRect)?

    convenience init(path: CGPath, advance: CGFloat, boxes: [CGRect]) { self.init([path], advance: advance, boxes: boxes) }

    init(_ parts: [CGPath], advance: CGFloat, boxes: [CGRect]) {
        self.advance = advance; self.boxes = boxes
        ink = boxes.reduce(CGRect.null) { $0.union($1) }
        let all = CGMutablePath()
        for p in parts { all.addPath(p) }
        path = all
        for part in parts {
            marks.append((ops.count, pts.count))
            part.applyWithBlock { e in
                let p = e.pointee.points
                switch e.pointee.type {
                case .moveToPoint: self.ops.append(.move); self.pts.append(p[0])
                case .addLineToPoint: self.ops.append(.line); self.pts.append(p[0])
                case .addQuadCurveToPoint: self.ops.append(.quad); self.pts.append(p[0]); self.pts.append(p[1])
                case .addCurveToPoint: self.ops.append(.cubic); self.pts.append(p[0]); self.pts.append(p[1]); self.pts.append(p[2])
                case .closeSubpath: self.ops.append(.close)
                @unknown default: break
                }
            }
        }
        marks.append((ops.count, pts.count))
        // The ink they enclose, by the shoelace, says which way they run.
        var area: CGFloat = 0, i = 0, from = CGPoint.zero, at = CGPoint.zero
        for o in ops {
            let n = o == .close ? 0 : o == .quad ? 2 : o == .cubic ? 3 : 1
            for k in 0..<n { let p = pts[i + k]; if o == .move { from = p } else { area += at.x * p.y - at.y * p.x }; at = p }
            if o == .close { area += at.x * from.y - at.y * from.x; at = from }
            i += n
        }
        turn = area < 0 ? -1 : 1
    }

    /// The outline (or some of its letters) with every point moved.
    func mapped(_ letters: Range<Int>? = nil, _ f: (CGPoint) -> CGPoint) -> CGPath {
        let out = CGMutablePath(), r = letters ?? 0..<self.letters
        var i = marks[r.lowerBound].pt
        for o in ops[marks[r.lowerBound].op..<marks[r.upperBound].op] {
            switch o {
            case .move: out.move(to: f(pts[i])); i += 1
            case .line: out.addLine(to: f(pts[i])); i += 1
            case .quad: out.addQuadCurve(to: f(pts[i + 1]), control: f(pts[i])); i += 2
            case .cubic: out.addCurve(to: f(pts[i + 2]), control1: f(pts[i]), control2: f(pts[i + 1])); i += 3
            case .close: out.closeSubpath()
            }
        }
        return out
    }

    /// The sides of solid letters whose feet are at `low` and faces at `high`: every edge that's turned towards the
    /// eye, swept from one to the other. `lit` are those that also catch the light, which falls from the top left.
    func sides(from low: (CGPoint) -> CGPoint, to high: (CGPoint) -> CGPoint) -> (all: CGPath, lit: CGPath) {
        let all = CGMutablePath(), lit = CGMutablePath(), turn = turn
        var i = 0, a = CGPoint.zero, from = CGPoint.zero, la = CGPoint.zero, ha = CGPoint.zero
        /// More than 0: the edge that runs along `e` can be seen when the faces are off by `d`.
        @inline(__always) func seen(_ e: CGPoint, _ d: CGPoint) -> CGFloat { turn * (e.x * d.y - e.y * d.x) }
        @inline(__always) func bright(_ e: CGPoint) -> Bool { let n = hypot(e.x, e.y); return turn * (-0.80 * e.y - 0.60 * e.x) > 0.20 * n }
        @inline(__always) func edge(_ b: CGPoint) {
            let lb = low(b), hb = high(b), e = CGPoint(x: lb.x - la.x, y: lb.y - la.y)
            if seen(e, CGPoint(x: ha.x - la.x, y: ha.y - la.y)) > 0 {
                func add(_ p: CGMutablePath) { p.move(to: la); p.addLine(to: lb); p.addLine(to: hb); p.addLine(to: ha); p.closeSubpath() }
                add(all)
                if bright(e) { add(lit) }
            }
            a = b; la = lb; ha = hb
        }
        func curve(_ c1: CGPoint, _ c2: CGPoint, _ b: CGPoint) {
            let l1 = low(c1), l2 = low(c2), lb = low(b), d = CGPoint(x: ha.x - la.x, y: ha.y - la.y)
            func way(_ p: CGPoint, _ q: CGPoint) -> CGPoint { let e = CGPoint(x: q.x - p.x, y: q.y - p.y); return abs(e.x) + abs(e.y) > 1e-4 ? e : CGPoint(x: lb.x - la.x, y: lb.y - la.y) }
            let s = seen(way(la, l1), d) > 0, t = seen(way(l2, lb), d) > 0
            if s == t {
                if s {
                    let h1 = high(c1), h2 = high(c2), hb = high(b)
                    func add(_ p: CGMutablePath) { p.move(to: la); p.addCurve(to: lb, control1: l1, control2: l2); p.addLine(to: hb); p.addCurve(to: ha, control1: h2, control2: h1); p.closeSubpath() }
                    add(all)
                    if bright(CGPoint(x: lb.x - la.x, y: lb.y - la.y)) { add(lit) }
                    a = b; la = lb; ha = hb
                } else { a = b; la = lb; ha = high(b) }
                return
            }
            // It turns away part of the way along.
            let a0 = a
            for k in 1...4 {
                let s = CGFloat(k) / 4, q = 1 - s, w = (q * q * q, 3 * q * q * s, 3 * q * s * s, s * s * s)
                edge(CGPoint(x: w.0 * a0.x + w.1 * c1.x + w.2 * c2.x + w.3 * b.x, y: w.0 * a0.y + w.1 * c1.y + w.2 * c2.y + w.3 * b.y))
            }
        }
        for o in ops {
            switch o {
            case .move: a = pts[i]; from = a; la = low(a); ha = high(a); i += 1
            case .line: edge(pts[i]); i += 1
            case .quad:
                let c = pts[i], b = pts[i + 1], p = a
                curve(CGPoint(x: p.x + (c.x - p.x) * 2 / 3, y: p.y + (c.y - p.y) * 2 / 3), CGPoint(x: b.x + (c.x - b.x) * 2 / 3, y: b.y + (c.y - b.y) * 2 / 3), b); i += 2
            case .cubic: curve(pts[i], pts[i + 1], pts[i + 2]); i += 3
            case .close: if a != from { edge(from) }
            }
        }
        return (all, lit)
    }
}

extension TypeShape {
    /// A soft dark cloud in the word's shape, for type that floats over a desktop, and the box it
    /// covers (in cap heights). Drawn once and then only moved: far cheaper than a live shadow.
    func halo() -> (image: CGImage, box: CGRect)? {
        if made == nil { made = cloud(RGBA(0, 0, 0), [(0.60, 0.80), (0.22, 0.75)], unit: 40, room: 0.75) }
        return made
    }

    /// The word's own light, in colour: what glows behind a held note.
    func glow(_ c: RGBA) -> (image: CGImage, box: CGRect)? { cloud(c, [(1.5, 0.75), (0.55, 0.60)], unit: 16, room: 1.5) }

    /// Blurs of the word's shape, one over another: how far (in cap heights) and how strong.
    private func cloud(_ color: RGBA, _ blurs: [(CGFloat, CGFloat)], unit: CGFloat, room: CGFloat) -> (image: CGImage, box: CGRect)? {
        let unit = min(unit, 900 / max(ink.width, 1)), box = ink.insetBy(dx: -room, dy: -room)
        let w = Int(box.width * unit), h = Int(box.height * unit)
        guard !ink.isEmpty, w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var m = CGAffineTransform(a: unit, b: 0, c: 0, d: unit, tx: -box.minX * unit - CGFloat(w) * 2, ty: -box.minY * unit)
        guard let p = path.copy(using: &m) else { return nil }
        // Only the shadows fall on the bitmap; what casts them is off to its left.
        for (blur, strong) in blurs {
            c.setShadow(offset: CGSize(width: w * 2, height: 0), blur: blur * unit, color: CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: strong))
            c.addPath(p); c.fillPath()
        }
        return c.makeImage().map { ($0, box) }
    }
}

/// One typeface's outlines, each distinct word made once.
final class TypeSetter {
    private let font: CTFont, cap: CGFloat
    private var made: [String: TypeShape] = [:]

    init(_ f: LyricsFont, weight: NSFont.Weight) {
        font = LyricsText.font(f, size: 100, weight: weight)
        cap = max(CTFontGetCapHeight(font), 1)
    }

    func shape(_ s: String) -> TypeShape {
        if let hit = made[s] { return hit }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font as NSFont, .kern: -1.2]))
        let k = 1 / cap, ns = s as NSString
        // Arabic, the scripts of India: their letters run into each other and are one shape.
        let joined = s.unicodeScalars.contains { (0x0600...0x08FF).contains($0.value) || (0xFB50...0xFEFF).contains($0.value) || (0x0900...0x0DFF).contains($0.value) }
        var boxes: [CGRect] = [], letters: [Int: CGMutablePath] = [:]
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            let f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n), from = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &pos)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &from)
            for i in 0..<n {
                var m = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: pos[i].x * k, ty: pos[i].y * k)
                guard let p = CTFontCreatePathForGlyph(f, glyphs[i], &m), !p.isEmpty else { continue }
                let key = joined ? 0 : ns.rangeOfComposedCharacterSequence(at: from[i]).location, letter = letters[key] ?? CGMutablePath()
                letter.addPath(p)
                letters[key] = letter
                boxes.append(p.boundingBoxOfPath)
            }
        }
        let t = TypeShape(letters.keys.sorted().map { letters[$0]! }, advance: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * k, boxes: boxes)
        made[s] = t
        return t
    }
}

/// The lyric ready to set: no word without ink, and scripts without spaces cut into words.
struct TypeLine {
    struct Word {
        var text: String
        var shape: TypeShape
        var start: Double
        var end: Double
        /// How it's sung: until when, and how long it's held for what it is.
        var voice: LyricsFeel.Voice
    }
    var words: [Word]
    /// The space between words, in cap heights: next to none where the script has none.
    var space: CGFloat
    var start: Double { words[0].start }
    var end: Double
    var rightToLeft: Bool
    var chorus: Bool
    /// The break after it: until the next line, or for good.
    var rest: (start: Double, end: Double)?
    /// The same words, whatever their marks and capitals.
    var key: String { words.map { LyricsIcons.fold($0.text) }.joined(separator: " ") }

    static func lines(_ track: LyricsTrack, _ setter: TypeSetter, chorus loud: TypeSetter? = nil, _ feel: LyricsFeel) -> [TypeLine] {
        var out = track.lines.indices.compactMap { n -> TypeLine? in
            let l = track.lines[n], chorus = feel.chorus[n], setter = chorus ? loud ?? setter : setter
            var joined = false
            let ws = l.words.indices.flatMap { i -> [Word] in
                let w = l.words[i], v = feel.voice(n, i)
                let parts = pieces(w.text)
                if parts.count > 1 { joined = true }
                let total = Double(max(parts.reduce(0) { $0 + $1.count }, 1))
                var t = w.start
                return parts.map { p in
                    let d = (w.end - w.start) * Double(p.count) / total
                    defer { t += d }
                    // A whole line that came as one word isn't one long note: its last piece may be.
                    let voice = parts.count == 1 ? v : LyricsFeel.Voice(start: t, end: t + d, held: LyricsEase.smooth((d - 0.67) / 0.9))
                    return Word(text: p, shape: setter.shape(p), start: t, end: t + d, voice: voice)
                }
            }.filter { !$0.shape.boxes.isEmpty }
            guard let last = ws.last else { return nil }
            return TypeLine(words: ws, space: joined ? 0.10 : 0.42, end: max(last.end, min(l.end, last.end + 0.5)), rightToLeft: ws.contains { w in
                w.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) }
            }, chorus: chorus)
        }
        for r in feel.rests {
            guard let i = out.lastIndex(where: { $0.start <= r.start + 0.01 }), out[i].rest == nil else { continue }
            out[i].rest = (r.start, i + 1 < out.count ? out[i + 1].start : .infinity)
        }
        return out
    }

    /// Chinese, Japanese, Thai… come as a whole line with no spaces in it.
    private static func pieces(_ s: String) -> [String] {
        let s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count > 4, s.unicodeScalars.contains(where: {
            (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0x0E00...0x0EFF).contains($0.value)
                || (0x1780...0x17FF).contains($0.value) || (0x20000...0x3FFFF).contains($0.value)
        }) else { return [s] }
        let cf = s as CFString, ns = s as NSString
        let tok = CFStringTokenizerCreate(nil, cf, CFRange(location: 0, length: ns.length), kCFStringTokenizerUnitWordBoundary, nil)
        var out: [String] = []
        while CFStringTokenizerAdvanceToNextToken(tok) != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            let p = ns.substring(with: NSRange(location: r.location, length: r.length)).trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { continue }
            let mark = p.unicodeScalars.allSatisfy { !CharacterSet.alphanumerics.contains($0) }
            if let l = out.last, mark || (l.count + p.count <= 3) { out[out.count - 1] = l + p } else { out.append(p) }
        }
        return out.isEmpty ? [s] : out
    }
}

private enum Settle {
    /// 0→1 from a standstill with no overshoot, `rate` per second (critically damped).
    @inline(__always) static func step(_ t: Double, _ rate: Double) -> Double {
        guard t > 0 else { return 0 }
        let x = rate * t
        return x > 24 ? 1 : 1 - (1 + x) * exp(-x)
    }
    /// A hard arrival: most of the way at once, then eased to a stop.
    @inline(__always) static func land(_ t: Double, _ d: Double) -> Double {
        let k = 1 - LyricsEase.clamp(t / d)
        return 1 - k * k * k * k
    }
}

private extension LyricScene {
    /// Sheets over the whole scene, back to front. (`zPosition` would be ignored by `render(in:)`.)
    func stack(_ sheets: CALayer...) {
        for l in sheets { l.frame = root.bounds; root.addSublayer(l) }
    }
}

/// How far a break has opened (0…1): up once it has begun, back down as the next line comes. Long enough to go
/// somewhere and come back in the shortest one.
private struct Pause {
    let start: Double, end: Double
    let wait: Double, rise: Double, fall: Double, lead: Double
    init(_ r: (start: Double, end: Double), wait: Double, rise: Double, fall: Double, lead: Double) {
        start = r.start; end = r.end; self.wait = wait; self.fall = fall; self.lead = lead
        self.rise = min(rise, max(r.end - r.start - wait - fall - lead - 0.3, 0.6))
    }
    /// All the way open from here on, until here.
    var open: ClosedRange<Double> { let a = start + wait + rise; return a...max(end - lead - fall, a) }
    func callAsFunction(_ t: Double) -> Double {
        guard t > start, t < end else { return 0 }
        let up = LyricsEase.smooth(LyricsEase.ramp(t, from: start + wait, rise))
        return end.isFinite ? up * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: end - lead - fall, fall))) : up
    }
}

/// The dark cloud behind a word over the desktop, following it by the nearest straight transform.
private final class Halo {
    let layer = CALayer()
    private let box: CGRect
    init?(_ shape: TypeShape, on sheet: CALayer) {
        guard let h = shape.halo() else { return nil }
        box = h.box
        layer.bounds = CGRect(origin: .zero, size: box.size)
        layer.contents = h.image
        sheet.addSublayer(layer)
    }
    /// `place` takes the word's cap heights to the screen.
    func pose(_ alpha: Double, _ place: (CGPoint) -> CGPoint) {
        let m = CGPoint(x: box.midX, y: box.midY), o = place(m), x = place(CGPoint(x: m.x + 0.5, y: m.y)), y = place(CGPoint(x: m.x, y: m.y + 0.5))
        layer.position = o
        layer.setAffineTransform(CGAffineTransform(a: (x.x - o.x) * 2, b: (x.y - o.y) * 2, c: (y.x - o.x) * 2, d: (y.y - o.y) * 2, tx: 0, ty: 0))
        layer.opacity = Float(min(alpha * 1.3, 1) * 0.45)      // (the window shades the words too)
    }
}

/// A shape layer that is only told what changed.
private final class Ink {
    let layer = CAShapeLayer()
    private var color: RGBA?, line: RGBA?
    private var alpha = 1.0
    init(scale: CGFloat) { layer.contentsScale = scale; layer.fillColor = nil }
    func fill(_ c: RGBA) { if c != color { color = c; layer.fillColor = c.cg } }
    func stroke(_ c: RGBA) { if c != line { line = c; layer.strokeColor = c.cg } }
    func opacity(_ a: Double) {
        let a = a < 0.004 ? 0 : min(a, 1)
        guard a != alpha else { return }
        if (a == 0) != (alpha == 0) { layer.isHidden = a == 0 }
        alpha = a
        layer.opacity = Float(a)
    }
}

// MARK: - Drift

/// Words land on a wall in space, and a camera follows them over it. Each line is a block of rows
/// set tight, its sizes from how long each word is sung; the blocks run on across the wall, each
/// turned a little, and the wall always leans away towards what has been sung. The letters are solid
/// and light up as they're sung, dust hangs in the space around them, and a line's biggest word sends
/// its outline back out, again and again for as long as it's held. When nobody sings, the camera backs
/// off until every line so far hangs together as one poster, with room left for the next one.
final class DriftLyricScene: LyricScene {
    private struct Word {
        var shape: TypeShape
        var start: Double, end: Double, voice: LyricsFeel.Voice
        /// Baseline start and cap height, in the block's own coordinates (its middle is 0, 0).
        var at: CGPoint, size: CGFloat
        var ink: CGRect
    }
    private struct Block {
        var words: [Word]
        var size: CGSize
        var center = CGPoint.zero
        var angle: CGFloat = 0
        var start: Double, end: Double
        /// When the camera leaves for the next one, and the point of this block nearest to it.
        var left = Double.infinity
        /// The word that rings.
        var hero = -1
        var hinge = CGPoint.zero
        var first: Int
        var chorus = false
        /// How far its letters' faces stand off the wall: all as far, so that a big word never covers a small one.
        var stand: CGFloat { 0.17 * (words.map(\.size).max() ?? 0) }
        /// The break after it.
        var pause: Pause?
        var key = ""
    }
    /// Where the camera heads from time `t`.
    private struct Key {
        var t: Double, rate: Double, travel: Double
        var x: Double, y: Double, roll: Double, leanX: Double, leanY: Double, zoom: Double
    }
    /// Where a block hangs on the wall.
    private struct Place {
        var at: CGPoint, scale: Double, angle: Double
        /// Somewhere on something that hangs here.
        func on(_ p: CGPoint) -> CGPoint {
            let x = Double(p.x) * scale, y = Double(p.y) * scale, c = cos(angle), s = sin(angle)
            return CGPoint(x: Double(at.x) + x * c - y * s, y: Double(at.y) + x * s + y * c)
        }
    }
    /// The song so far as one poster, for the break after a line: 1 across, its middle at 0, 0.
    private struct Poster {
        var pause: Pause
        /// Where each line hangs, and how much it's scaled for a poster 1 across.
        var slots: [Int: (at: CGPoint, scale: Double)]
        var first: Int
        /// Room for the line that ends the break.
        var hole: CGRect?
        /// Where it hangs on the wall: so that the line before the break is where it was sung, and by the end of the
        /// break, while the camera has all of it in view, so that its gap is where the next line will be.
        var from: Place, to: Place
        /// What the camera looks at, and how small that makes a poster 1 across when all of it can be seen.
        var mark = CGPoint.zero, fit = 1.0, roll: Double, lean: CGPoint

        func hung(_ t: Double) -> Place {
            guard hole != nil else { return from }
            let a = pause.start + pause.wait + 0.85 * pause.rise, b = max(pause.end - pause.lead - 0.85 * pause.fall, a + 0.1), k = LyricsEase.smooth(LyricsEase.ramp(t, from: a, b - a))
            return Place(at: CGPoint(x: from.at.x + (to.at.x - from.at.x) * CGFloat(k), y: from.at.y + (to.at.y - from.at.y) * CGFloat(k)), scale: from.scale * pow(to.scale / from.scale, k), angle: from.angle + (to.angle - from.angle) * k)
        }
    }
    /// The camera at one moment: how small the wall looks from there, and how much of the poster has opened.
    private struct Eye { var key: Key, far = 1.0, open = 0.0, veil = 1.0, poster: Poster? = nil, hung = Place(at: .zero, scale: 1, angle: 0) }

    private var blocks: [Block] = []
    private var keys: [Key] = []
    private var posters: [Int: Poster] = [:]
    /// A word's face, the sides of its letters (all, and those that catch the light), its echoes, its cloud over a desktop.
    private struct Letters { var face: Ink, side: Ink, edge: Ink, halo: Halo? }
    private var inks: [Int: Letters] = [:]
    /// A line that has been sung, in one piece.
    private var flat: [Int: (shape: TypeShape, size: CGFloat)] = [:]
    private var past: [Int: (face: Ink, side: Ink, halo: Halo?)] = [:]
    private var spare: [Ink] = []
    /// Words on their way over the edge of the screen while the camera goes back or comes in: five strengths of two colours.
    private var passing: [Ink] = []
    /// The letters of the word being sung: those that have been, and the one that is.
    private let lit: Ink, now: Ink
    private var rings: [Ink] = []
    /// Each speck: where it hangs, how far apart its copies are (they fill the space, and its depth), and which of the sizes it is.
    private var dust: [(at: SIMD3<Double>, by: SIMD2<Double>, size: Int)] = []
    private var motes: [Ink] = []
    private var bokeh: [(at: SIMD3<Double>, by: SIMD2<Double>, size: Double, alpha: Double, layer: CALayer)] = []
    private var haze: [CALayer] = []
    private var count: LyricsCountIn?
    private let air = CALayer(), back = CALayer(), clouds = CALayer(), old = CALayer(), sides = CALayer(), faces = CALayer(), ringing = CALayer()
    private let distance: CGFloat
    private let phase: (Double, Double, Double)
    /// The space the dust fills, in camera distances from the wall, and the specks' sizes.
    private static let depth = (far: -1.7, near: 0.62)
    private static let specks: [(size: Double, alpha: Double, z: ClosedRange<Double>, count: Int)] =
        [(0.0020, 0.40, -1.7 ... -0.5, 130), (0.0032, 0.60, -1.2 ... 0.1, 84), (0.0050, 0.72, -0.7 ... 0.4, 40), (0.0085, 0.42, -0.2 ... 0.6, 16)]

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        distance = max(c.unit, min(c.safe.width, 2.4 * c.unit) * 0.72, min(c.safe.height, 2.6 * c.unit) * 0.9)
        lit = Ink(scale: c.scale); now = Ink(scale: c.scale)
        var seed = LyricsSeed(c.seed, 1)
        phase = (seed.range(0, 6.28), seed.range(0, 6.28), seed.range(0, 6.28))
        super.init(track: track, context: c)
        stack(air, back, clouds, old, ringing, sides, faces)
        for i in [lit, now] { i.layer.frame = root.bounds; i.opacity(0); faces.addSublayer(i.layer) }
        compose()
        for i in blocks.indices { if let p = blocks[i].pause { posters[i] = hang(i, p) } }
        direct()
        guard !keys.isEmpty else { return }
        if posters.values.contains(where: { $0.hole != nil }) {
            let n = LyricsCountIn(radius: 0.016 * c.unit, color: c.colors.highlight, track: c.colors.highlight.mixed(RGBA(0.05, 0.05, 0.06), 0.72), scale: c.scale, still: c.reduceMotion)
            faces.addSublayer(n.layer)
            count = n
        }
        guard !c.overDesktop else { return }
        // The air is lit from behind the words, by the cover's own colours.
        for color in [Self.night(c), c.colors.highlight(lift: 1)] {
            guard let image = Self.soft(color, 192) else { continue }
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 192, height: 192)
            l.contents = image; l.opacity = 0
            air.addSublayer(l); haze.append(l)
        }
        let D = Double(distance), tone = c.colors.secondary.mixed(c.colors.highlight, 0.45).mixed(.white, 0.25)
        /// As much of the space as can be seen that deep, leaning and all.
        func room(_ z: Double) -> SIMD2<Double> { let k = (1 - z) * 1.3, w = Double(c.size.width), h = Double(c.size.height); return SIMD2(k * (w + 0.1 * h), k * (h + 0.1 * w)) }
        for (n, s) in Self.specks.enumerated() {
            let by = room(s.z.lowerBound)
            for _ in 0..<s.count { dust.append((SIMD3(seed.next() * by.x, seed.next() * by.y, seed.range(s.z.lowerBound, s.z.upperBound) * D), by, n)) }
            let i = Ink(scale: c.scale)
            i.layer.frame = root.bounds
            i.layer.strokeColor = tone.cg; i.layer.lineCap = .round
            i.layer.lineWidth = CGFloat(s.size) * c.unit
            i.opacity(s.alpha)
            back.addSublayer(i.layer)
            motes.append(i)
        }
        // A few hang right in front of the lens, out of focus.
        guard let blur = Self.soft(tone.mixed(c.colors.highlight, 0.4), 64, edge: 0.55) else { return }
        for _ in 0..<9 {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
            l.contents = blur; l.opacity = 0; l.isHidden = true
            back.addSublayer(l)
            let by = room(0.2)
            bokeh.append((SIMD3(seed.next() * by.x, seed.next() * by.y, seed.range(0.30, 0.60) * D), by, seed.range(0.010, 0.026) * Double(c.unit), seed.range(0.10, 0.22), l))
        }
    }

    /// The deepest of the cover's colours, for the air (the highlight, if the words aren't in the cover's).
    private static func night(_ c: LyricSceneContext) -> RGBA {
        func luma(_ c: RGBA) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        guard LyricsColors.matching(c.palette) == c.colors, let d = c.palette.filter({ max($0.r, $0.g, $0.b) - min($0.r, $0.g, $0.b) > 0.15 }).min(by: { luma($0) < luma($1) }) else { return c.colors.highlight }
        let top = max(d.r, d.g, d.b, 0.01)
        return RGBA(d.r / top, d.g / top, d.b / top)
    }

    /// A round light, solid to `edge` of the way out and fading from there. Baked once, then only moved.
    private static func soft(_ c: RGBA, _ side: Int, edge: Double = 0) -> CGImage? {
        guard let g = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let at = (0...12).map { Double($0) / 12 }
        let colors = at.map { k -> CGColor in let x = max(k - edge, 0) / (1 - edge), a = (1 - x * x) * (1 - x * x) * (1 - 0.35 * x); return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: a) }
        guard let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: at.map { CGFloat($0) }) else { return nil }
        let m = CGPoint(x: side / 2, y: side / 2)
        g.drawRadialGradient(grad, startCenter: m, startRadius: 0, endCenter: m, endRadius: CGFloat(side) / 2, options: [])
        return g.makeImage()
    }

    // MARK: Layout

    private func compose() {
        let c = context, u = c.unit
        let setter = TypeSetter(c.font, weight: .heavy)
        let wide = c.safe.width / c.safe.height
        /// The chorus fills the wall.
        func box(_ chorus: Bool) -> CGSize {
            let fill = chorus ? CGSize(width: min(0.90 * c.typeScale, 0.93) * c.safe.width, height: min(0.78 * c.typeScale, 0.86) * c.safe.height)
                : CGSize(width: min(0.74 * c.typeScale, 0.88) * c.safe.width, height: min(0.58 * c.typeScale, 0.82) * c.safe.height)
            // A very wide screen takes blocks of a readable shape, side by side.
            return CGSize(width: min(fill.width, fill.height * (c.isWide ? 4.2 : 2.6)), height: min(fill.height, fill.width * 1.25))
        }
        let ways: [CGFloat] = wide > 2.4 ? [0, -12, 14, -20, 8] : wide < 0.9 ? [-90, -78, -102, -86] : [-90, -52, -104, -18, -78, -122, -36]
        var seed = LyricsSeed(c.seed, 2), way = Int(seed.next() * Double(ways.count)), count = 0
        for line in TypeLine.lines(track, setter, feel) {
            let (words, size) = Self.block(line, box: box(line.chorus), tallest: (line.chorus ? 0.42 : 0.31) * u * c.typeScale)
            var b = Block(words: words, size: size, start: line.start, end: line.end, first: count, chorus: line.chorus, key: line.key)
            if let r = line.rest { b.pause = Pause(r, wait: 0.55, rise: 2.7, fall: 1.55, lead: 0.05) }
            count += words.count
            /// How long it's really sung for.
            func long(_ w: Word) -> Double { max(w.end, w.voice.end) - w.start }
            if let big = words.indices.max(by: { Double(words[$0].size) * long(words[$0]) < Double(words[$1].size) * long(words[$1]) }), long(words[big]) > 0.24 { b.hero = big }
            if let last = blocks.last {
                let end = last.words[last.words.count - 1]
                blocks[blocks.count - 1].left = max(end.start + 0.14, line.start - 0.85, min(end.end - 0.2, line.start - 0.4))
                // In a break the wall moves on while the poster is up, where nobody can tell.
                if let open = last.pause?.open { blocks[blocks.count - 1].left = open.upperBound - open.lowerBound > 1.8 ? open.lowerBound + 0.1 : (open.lowerBound + open.upperBound) / 2 - 0.45 }
                if !c.reduceMotion {
                    b.angle = CGFloat(seed.range(4, 11) * (blocks.count % 2 == 0 ? 1 : -1) * .pi / 180)
                    way = (way + 1 + Int(seed.next() * Double(ways.count - 1))) % ways.count
                    let a = ways[way] * .pi / 180 + last.angle, d = CGPoint(x: cos(a), y: sin(a))
                    var s: CGFloat = 0.2 * u
                    repeat {
                        s += 0.02 * u
                        b.center = CGPoint(x: last.center.x + d.x * s, y: last.center.y + d.y * s)
                    } while s < 6 * u && blocks.suffix(4).contains { Self.touch($0, b, gap: 0.06 * u) }
                    // The nearest point of the last block, in the wall's coordinates.
                    let co = cos(last.angle), si = sin(last.angle), x = b.center.x - last.center.x, y = b.center.y - last.center.y
                    let hx = min(max(x * co + y * si, -last.size.width / 2), last.size.width / 2)
                    let hy = min(max(y * co - x * si, -last.size.height / 2), last.size.height / 2)
                    blocks[blocks.count - 1].hinge = CGPoint(x: last.center.x + hx * co - hy * si, y: last.center.y + hx * si + hy * co)
                }
            }
            blocks.append(b)
        }
    }

    /// The poster for the break after line `cur`: every line so far once (the newest ones, if there are many), in rows
    /// set edge to edge in the order they were sung, and a gap the shape of the next line where it will land.
    private func hang(_ cur: Int, _ pause: Pause) -> Poster {
        let c = context, next = cur + 1 < blocks.count && pause.end.isFinite ? cur + 1 : nil
        var seen: Set<String> = [], take: [Int] = [], points = 0
        for j in (0...cur).reversed() where seen.insert(blocks[j].key).inserted {
            points += blocks[j].words.reduce(0) { $0 + $1.shape.pts.count }
            if take.count >= (c.overDesktop ? 7 : 22) || (take.count >= 5 && points > 11_000) { break }
            take.append(j)
        }
        let items = take.reversed() + (next.map { [$0] } ?? []), n = items.count
        let shape = items.map { Double(blocks[$0].size.width / blocks[$0].size.height) }
        let want = Double(c.safe.height / c.safe.width) * 0.96, most = want * 0.62, gap = 0.032 + 0.030 * max(want - 0.7, 0)
        func high(_ a: Int, _ b: Int) -> Double { (1 - gap * Double(b - a - 1)) / shape[a..<b].reduce(0, +) }
        var best = Double.infinity, breaks: [Int] = [], tall = want * 0.08
        while tall < want {
            var cost = [Double](repeating: .infinity, count: n + 1), from = [Int](repeating: 0, count: n + 1), sum = [Double](repeating: 0, count: n + 1), rows = [Int](repeating: 0, count: n + 1)
            cost[0] = 0
            for b in 1...n { for a in 0..<b where high(a, b) > 0 {
                let e = log(high(a, b) / tall), k = cost[a] + e * e
                if k < cost[b] { cost[b] = k; from[b] = a; sum[b] = sum[a] + min(high(a, b), most) + (a > 0 ? gap : 0); rows[b] = rows[a] + 1 }
            } }
            let off = log(sum[n] / want), score = cost[n] / Double(max(rows[n], 1)) + 6 * off * off
            if score < best { best = score; breaks = [n]; while from[breaks[0]] > 0 { breaks.insert(from[breaks[0]], at: 0) } }
            tall *= 1.12
        }
        // Across from 0 to 1, down from 0.
        var spots: [CGRect] = [], a = 0, y = 0.0
        for b in breaks {
            let h = min(high(a, b), most), w = shape[a..<b].reduce(0) { $0 + $1 * h } + gap * Double(b - a - 1)
            var x = (1 - w) / 2
            for i in a..<b { spots.append(CGRect(x: x, y: y - h, width: shape[i] * h, height: h)); x += shape[i] * h + gap }
            y -= h + gap; a = b
        }
        let deep = CGFloat(-(y + gap))
        func middle(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX - 0.5, y: r.midY + deep / 2) }
        /// The poster's place when block `j` is on the wall where spot `i` is.
        func hooked(_ j: Int, _ i: Int) -> Place {
            let b = blocks[j], big = Double(b.size.width / spots[i].width), m = middle(spots[i])
            let off = Place(at: .zero, scale: big, angle: Double(b.angle)).on(m)
            return Place(at: CGPoint(x: b.center.x - off.x, y: b.center.y - off.y), scale: big, angle: Double(b.angle))
        }
        var slots: [Int: (at: CGPoint, scale: Double)] = [:]
        for (i, j) in items.enumerated() where j != next { slots[j] = (middle(spots[i]), Double(spots[i].width / blocks[j].size.width)) }
        var seed = LyricsSeed(c.seed, 100 + cur)
        let side = seed.next() < 0.5 ? -1.0 : 1.0, still = c.reduceMotion, from = hooked(cur, take.count - 1)
        var p = Poster(pause: pause, slots: slots, first: take.last ?? cur, hole: next.map { _ in CGRect(origin: middle(spots[n - 1]), size: spots[n - 1].size) }, from: from, to: next.map { hooked($0, n - 1) } ?? from,
                       roll: still ? 0 : -side * 0.035, lean: still ? .zero : CGPoint(x: side * 0.17, y: 0.10))
        // As big as fits, however the camera sways while it's there, and in the middle of the screen (its near side looks bigger).
        // (And clear of the edge, where words fade.)
        let safe = c.safe.insetBy(dx: 0.023 * c.unit, dy: 0.023 * c.unit)
        p.fit = min(0.96 * Double(safe.width), 0.96 * Double(safe.height) / Double(deep))
        let there = pause.open, long = pause.end.isFinite ? there.upperBound - there.lowerBound : 40, flat = Key(t: 0, rate: 0, travel: 0, x: 0, y: 0, roll: p.roll, leanX: Double(p.lean.x), leanY: Double(p.lean.y), zoom: 1)
        var off = CGPoint.zero
        for _ in 0..<3 {
            var all = CGRect.null
            let at = Place(at: .zero, scale: -1, angle: p.roll).on(off)
            for n in still ? 0...0 : 0...16 {
                let k = still ? flat : sway(flat, there.lowerBound + long * Double(n) / 16, 0)
                if let b = view(k, Place(at: at, scale: p.fit, angle: 0), lift: 0).box(CGRect(x: -0.5, y: -deep / 2, width: 1, height: deep)) { all = all.union(b) }
            }
            guard !all.isNull else { break }
            let k = 0.99 * Double(min(safe.width / all.width, safe.height / all.height))
            off = CGPoint(x: (off.x + all.midX - c.safe.midX) * CGFloat(k), y: (off.y + all.midY - c.safe.midY) * CGFloat(k))
            p.fit *= k
        }
        p.mark = Place(at: .zero, scale: 1 / p.fit, angle: p.roll).on(off)
        return p
    }

    private static func corners(_ b: Block, _ grow: CGFloat) -> [CGPoint] {
        let c = cos(b.angle), s = sin(b.angle), w = b.size.width / 2 + grow, h = b.size.height / 2 + grow
        return [(-w, -h), (w, -h), (w, h), (-w, h)].map { CGPoint(x: b.center.x + $0.0 * c - $0.1 * s, y: b.center.y + $0.0 * s + $0.1 * c) }
    }

    /// Two turned boxes closer than `gap`.
    private static func touch(_ a: Block, _ b: Block, gap: CGFloat) -> Bool {
        let p = corners(a, gap / 2), q = corners(b, gap / 2)
        for t in [a.angle, a.angle + .pi / 2, b.angle, b.angle + .pi / 2] {
            let n = CGPoint(x: cos(t), y: sin(t))
            let i = p.map { $0.x * n.x + $0.y * n.y }, j = q.map { $0.x * n.x + $0.y * n.y }
            if i.max()! <= j.min()! || j.max()! <= i.min()! { return false }
        }
        return true
    }

    private static let light: Set<String> = ["a", "an", "the", "i", "of", "to", "in", "on", "and", "or", "is", "it", "at", "by", "for", "my", "your", "me",
                                             "be", "as", "so", "but", "with", "from", "that", "this", "we", "he", "she", "are", "was", "if", "its", "our", "their", "will", "i'm", "it's"]

    /// A line as a block: rows filled edge to edge, so each row's size says how much it weighs;
    /// short light words ride small, two of them one over the other.
    private static func block(_ line: TypeLine, box: CGSize, tallest: CGFloat) -> ([Word], CGSize) {
        let ws = line.words, n = ws.count
        let times = ws.map { min(max($0.end - $0.start, 0.05), 1.4) }, mean = times.reduce(0, +) / Double(n)
        let weight = zip(ws, times).map { w, t -> Double in
            let k = 0.45 + 0.55 * min(max(t / mean, 0.35), 2)
            return light.contains(LyricsIcons.fold(w.text)) ? k * 0.62 : k
        }
        let small = zip(ws, weight).map { n > 2 && $0.text.count <= 4 && $1 < 0.66 }
        let space = line.space * 0.57

        struct Spot { var word: Int, x: CGFloat, y: CGFloat, size: CGFloat }
        /// Words a..<b on one row, 1 high.
        func row(_ a: Int, _ b: Int) -> (spots: [Spot], width: CGFloat) {
            var spots: [Spot] = [], x: CGFloat = 0, i = a
            let alone = (a..<b).allSatisfy { small[$0] }
            while i < b {
                let s = ws[i].shape
                if x > 0 { x += space }
                if small[i], !alone, i + 1 < b, small[i + 1] {
                    let t = ws[i + 1].shape, gap: CGFloat = 0.11
                    let k = min(max((1 - gap) / (s.ink.maxY - min(s.ink.minY, 0) + t.ink.maxY), 0.3), 0.5)
                    let w = max(s.ink.width, t.ink.width) * k
                    // Set against the bigger word they lead into, or follow.
                    func x0(_ t: TypeShape) -> CGFloat { x + (i == a && i + 2 < b ? w - t.ink.width * k : 0) - t.ink.minX * k }
                    spots.append(Spot(word: i, x: x0(s), y: 1 - s.ink.maxY * k, size: k))
                    spots.append(Spot(word: i + 1, x: x0(t), y: 0, size: k))
                    x += w; i += 2
                } else {
                    let k: CGFloat = small[i] && !alone ? 0.6 : 1
                    spots.append(Spot(word: i, x: x - s.ink.minX * k, y: 0, size: k))
                    x += s.ink.width * k; i += 1
                }
            }
            if line.rightToLeft {
                for j in spots.indices {
                    let o = ws[spots[j].word].shape.ink, k = spots[j].size, l = spots[j].x + o.minX * k
                    spots[j].x = x - l - o.width * k - o.minX * k
                }
            }
            return (spots, max(x, 0.05))
        }

        let longest = min(n, 7)
        var rows: [[(spots: [Spot], width: CGFloat)]] = []      // rows[a][count - 1]
        for a in 0..<n { rows.append((1...min(longest, n - a)).map { row(a, a + $0) }) }

        // The block is 1 wide, so a row is 1/width high. Try how big a word of weight 1 should be;
        // keep the breaks whose rows come closest to their words' weights in a block of this shape.
        let shape = Double(box.height / box.width)
        var best = Double.infinity, breaks: [Int] = []
        var want = 0.06
        while want < 1.3 {
            var cost = [Double](repeating: .infinity, count: n + 1), from = [Int](repeating: 0, count: n + 1), high = [Double](repeating: 0, count: n + 1)
            cost[0] = 0
            for b in 1...n {
                for a in max(0, b - longest)..<b {
                    let h = 1 / Double(rows[a][b - a - 1].width), heavy = weight[a..<b].max()!
                    let e = log(h / (want * heavy)), c = cost[a] + e * e
                    if c < cost[b] { cost[b] = c; from[b] = a; high[b] = high[a] + h * 1.22 }
                }
            }
            let off = log(high[n] / shape), rowsUsed = Double(sequence(first: n) { from[$0] > 0 ? from[$0] : nil }.reduce(0) { k, _ in k + 1 })
            let score = cost[n] / rowsUsed + (off > 0 ? 1.1 : 0.5) * off * off
            if score < best {
                best = score
                breaks = []
                var b = n
                while b > 0 { breaks.append(b); b = from[b] }
                breaks.reverse()
            }
            want *= 1.18
        }

        // Down the block, each row dropped until its ink just clears everything above it.
        let bins = 120
        var floor = [CGFloat](repeating: .infinity, count: bins), placed: [(word: Int, x: CGFloat, y: CGFloat, size: CGFloat)] = [], a = 0
        for b in breaks {
            let r = rows[a][b - a - 1]
            let h = min(1 / r.width, 0.62)
            let left = (1 - r.width * h) / 2
            let gap = 0.13 * h + 0.012
            var boxes: [CGRect] = []
            for s in r.spots {
                for g in ws[s.word].shape.boxes {
                    let k = s.size * h
                    boxes.append(CGRect(x: left + s.x * h + g.minX * k, y: s.y * h + g.minY * k, width: g.width * k, height: g.height * k))
                }
            }
            func span(_ g: CGRect) -> ClosedRange<Int> {
                let lo = min(max(Int((g.minX - 0.012) * CGFloat(bins)), 0), bins - 1)
                return lo...min(max(Int((g.maxX + 0.012) * CGFloat(bins)), lo), bins - 1)
            }
            var y: CGFloat = 0
            for g in boxes { for i in span(g) where floor[i] < .infinity { y = min(y, floor[i] - gap - g.maxY) } }
            for g in boxes { for i in span(g) { floor[i] = min(floor[i], y + g.minY) } }
            for s in r.spots { placed.append((s.word, left + s.x * h, y + s.y * h, s.size * h)) }
            a = b
        }
        placed.sort { $0.word < $1.word }
        var ink = CGRect.null
        for p in placed { let o = ws[p.word].shape.ink; ink = ink.union(CGRect(x: p.x + o.minX * p.size, y: p.y + o.minY * p.size, width: o.width * p.size, height: o.height * p.size)) }
        let k = min(box.width / ink.width, box.height / ink.height, tallest / placed.map(\.size).max()!)
        let words = placed.map { p -> Word in
            let o = ws[p.word].shape.ink, s = p.size * k, at = CGPoint(x: (p.x - ink.midX) * k, y: (p.y - ink.midY) * k)
            return Word(shape: ws[p.word].shape, start: ws[p.word].start, end: ws[p.word].end, voice: ws[p.word].voice, at: at, size: s,
                        ink: CGRect(x: at.x + o.minX * s, y: at.y + o.minY * s, width: o.width * s, height: o.height * s))
        }
        return (words, CGSize(width: ink.width * k, height: ink.height * k))
    }

    // MARK: Camera

    /// One heading per word: mostly the block, partly what's landed of it so far.
    private func direct() {
        let still = context.reduceMotion
        var seed = LyricsSeed(context.seed, 3)
        for (k, b) in blocks.enumerated() {
            var dir = CGPoint(x: -0.6, y: 0.8)
            if k > 0, !still {
                let p = blocks[k - 1].center, d = max(hypot(p.x - b.center.x, p.y - b.center.y), 1)
                dir = CGPoint(x: (p.x - b.center.x) / d, y: (p.y - b.center.y) / d)
            }
            let roll = Double(b.angle) * 0.6, turn = atan2(Double(dir.y), Double(dir.x)) - roll + seed.range(-0.5, 0.5)
            let lean = still ? 0 : seed.range(0.40, 0.56)
            let co = cos(b.angle), si = sin(b.angle)
            // Room for where it came from.
            let back = k > 0 && !still ? 0.10 * (abs(dir.x) * context.safe.width * 0.8 + abs(dir.y) * context.safe.height) : 0
            var ink = CGRect.null
            for (i, w) in b.words.enumerated() {
                ink = ink.union(w.ink)
                let part = still ? 0 : 0.60, sx = ink.midX * part, sy = ink.midY * part
                let share = max(ink.width / b.size.width, ink.height / b.size.height)
                // Close on the first words, and back as the line grows.
                let zoom = still ? 1 : 1 + 0.46 * Double(1 - min(share, 1))
                var t = w.start - 0.16, rate = 3.4
                if i == 0, k > 0 {
                    t = blocks[k - 1].left
                    rate = min(max(5 / max(w.start - t + 0.12, 0.1), blocks[k - 1].pause == nil ? 4.2 : 9), 16)
                }
                t = max(t, keys.last?.t ?? -.infinity)
                keys.append(Key(t: t, rate: rate, travel: i == 0 && k > 0 && !still && blocks[k - 1].pause == nil ? (k % 2 == 0 ? 1 : -1) : 0, x: Double(b.center.x + sx * co - sy * si + dir.x * back), y: Double(b.center.y + sx * si + sy * co + dir.y * back), roll: roll,
                                leanX: cos(turn) * lean, leanY: sin(turn) * lean, zoom: zoom))
            }
        }
    }

    private func camera(_ t: Double) -> Key {
        var lo = 0, hi = keys.count
        while lo < hi { let m = (lo + hi) / 2; if keys[m].t < t - 6 { lo = m + 1 } else { hi = m } }
        var i = max(lo - 1, 0), k = keys[i]
        i += 1
        var last = k, back = 1.0
        while i < keys.count, keys[i].t < t {
            let n = keys[i], s = Settle.step(t - n.t, n.rate)
            k.x += (n.x - last.x) * s; k.y += (n.y - last.y) * s; k.roll += (n.roll - last.roll) * s
            k.leanX += (n.leanX - last.leanX) * s; k.leanY += (n.leanY - last.leanY) * s; k.zoom += (n.zoom - last.zoom) * s
            // On the way to a new line the camera draws back and banks.
            if n.travel != 0 { let way = 4 * s * (1 - s); back *= 1 - 0.15 * way; k.roll += 0.055 * way * n.travel }
            last = n; i += 1
        }
        k.zoom *= context.reduceMotion ? 1 : back
        return k
    }

    /// The camera, its drift, and how far back it has gone.
    private func eye(_ t: Double, _ cur: Int?) -> Eye {
        var k = camera(t), e = Eye(key: k)
        if let cur, let p = posters[cur], t > p.pause.start {
            let w = p.pause(t)
            e.poster = p
            // (Reduce Motion: it's there or it isn't, and what changes places does so unseen.)
            if context.reduceMotion { let out = t < (p.pause.start + p.pause.end) / 2; e.veil = max(2 * w - 1, out ? 1 - 2 * w : 0); e.open = out && w < 0.5 ? 0 : 1 } else { e.open = w }
            e.hung = p.hung(t)
            // Straight back into the room, and evenly for the eye: the sideways part goes with the distance.
            let far = min(p.fit / e.hung.scale, 1), at = e.hung.on(p.mark)
            e.far = pow(far, e.open)
            let s = far < 0.98 ? (1 / e.far - 1) / (1 / far - 1) : e.open
            k.x += (Double(at.x) - k.x) * s; k.y += (Double(at.y) - k.y) * s
            k.roll += (e.hung.angle + p.roll - k.roll) * e.open; k.leanX += (Double(p.lean.x) - k.leanX) * e.open; k.leanY += (Double(p.lean.y) - k.leanY) * e.open
            k.zoom += (1 - k.zoom) * e.open
        }
        guard !context.reduceMotion else { e.key = k; return e }
        // A long note draws it in.
        if let cur { k.zoom *= 1 + 0.07 * (blocks[cur].words.map { $0.voice.swell(t) }.max() ?? 0) }
        e.key = sway(k, t, 1 - e.open)
        return e
    }

    /// It never hangs quite still; before the poster it does so less.
    private func sway(_ key: Key, _ t: Double, _ calm: Double) -> Key {
        var k = key
        k.leanX += (0.050 + 0.025 * calm) * sin(t * 0.31 + phase.0); k.leanY += (0.040 + 0.015 * calm) * sin(t * 0.23 + phase.1)
        k.roll += (0.004 + 0.012 * calm) * sin(t * 0.19 + phase.2)
        k.x += Double(context.unit) * 0.012 * sin(t * 0.27 + phase.1); k.y += Double(context.unit) * 0.010 * sin(t * 0.35 + phase.2)
        k.zoom *= 1 + (0.010 + 0.012 * calm) * sin(t * 0.21 + phase.0)
        return k
    }

    /// The plane `lift` above the wall, seen: (x, y) → (a·x + b·y + c)/w …
    private struct View {
        var a = 0.0, b = 0.0, c = 0.0, d = 0.0, e = 0.0, f = 0.0, g = 0.0, h = 0.0, i = 1.0
        @inline(__always) func callAsFunction(_ p: CGPoint) -> CGPoint {
            let x = Double(p.x), y = Double(p.y), w = 1 / (g * x + h * y + i)
            return CGPoint(x: (a * x + b * y + c) * w, y: (d * x + e * y + f) * w)
        }
        func box(_ r: CGRect) -> CGRect? {
            var out = CGRect.null
            for p in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] {
                guard g * Double(p.x) + h * Double(p.y) + i > 0.25 else { return nil }
                out = out.union(CGRect(origin: self(p), size: .zero))
            }
            return out
        }
        /// Between this plane and another: seen from here, every one in between.
        func toward(_ o: View, _ k: Double) -> View {
            View(a: a + (o.a - a) * k, b: b + (o.b - b) * k, c: c + (o.c - c) * k, d: d + (o.d - d) * k, e: e + (o.e - e) * k, f: f + (o.f - f) * k,
                 g: g + (o.g - g) * k, h: h + (o.h - h) * k, i: i + (o.i - i) * k)
        }
        /// Moved and scaled on the screen.
        func fitted(_ k: Double, about m: CGPoint, by s: CGPoint) -> View {
            var v = self
            let tx = Double(m.x) * (1 - k) + Double(s.x), ty = Double(m.y) * (1 - k) + Double(s.y)
            v.a = a * k + g * tx; v.b = b * k + h * tx; v.c = c * k + i * tx
            v.d = d * k + g * ty; v.e = e * k + h * ty; v.f = f * k + i * ty
            return v
        }
        /// Seen from coordinates scaled by `s` with their origin at `o`.
        func placed(_ o: CGPoint, _ s: CGFloat) -> View {
            let x = Double(o.x), y = Double(o.y), s = Double(s)
            return View(a: a * s, b: b * s, c: a * x + b * y + c, d: d * s, e: e * s, f: d * x + e * y + f, g: g * s, h: h * s, i: g * x + h * y + i)
        }
    }

    private func view(_ k: Key, _ place: Place, lift: Double) -> View {
        let D = Double(distance), tilt = hypot(k.leanX, k.leanY)
        let ux = tilt > 1e-6 ? k.leanX / tilt : 1, uy = tilt > 1e-6 ? k.leanY / tilt : 0, ct = cos(tilt), st = sin(tilt)
        // Block → wall → turned to the camera.
        let r = place.angle - k.roll, cr = cos(r) * place.scale, sr = sin(r) * place.scale
        let ox = Double(place.at.x) - k.x, oy = Double(place.at.y) - k.y, c = cos(k.roll), s = sin(k.roll)
        let px = (cr, -sr, ox * c + oy * s), py = (sr, cr, -ox * s + oy * c)
        func row(_ f: (Double, Double, Double) -> Double) -> (Double, Double, Double) {
            let zero = f(0, 0, lift)
            func lin(_ i: KeyPath<(Double, Double, Double), Double>) -> Double { f(px[keyPath: i], py[keyPath: i], lift) - zero }
            return (lin(\.0), lin(\.1), lin(\.2) + zero)
        }
        let X = row { x, y, z in let a = x * ux + y * uy; return x - a * ux + a * ct * ux + z * st * ux }
        let Y = row { x, y, z in let a = x * ux + y * uy; return y - a * uy + a * ct * uy + z * st * uy }
        let Z = row { x, y, z in -(x * ux + y * uy) * st + z * ct }
        // Screen = middle + p · D·zoom / (D − z), all over D.
        let mx = Double(context.safe.midX), my = Double(context.safe.midY), q = k.zoom
        let g = -Z.0 / D, h = -Z.1 / D, i = 1 - Z.2 / D
        return View(a: X.0 * q + mx * g, b: X.1 * q + mx * h, c: X.2 * q + mx * i, d: Y.0 * q + my * g, e: Y.1 * q + my * h, f: Y.2 * q + my * i, g: g, h: h, i: i)
    }

    // MARK: A frame

    override func render(at t: Double) {
        var lo = 0, hi = blocks.count
        while lo < hi { let m = (lo + hi) / 2; if blocks[m].start <= t + 0.05 { lo = m + 1 } else { hi = m } }
        guard !blocks.isEmpty else { return }
        let eye = eye(t, lo > 0 ? lo - 1 : nil), cam = eye.key, lift = feel.lift(at: t)
        if !dust.isEmpty { drift(eye, t, lo > 0 ? lo - 1 : nil) }
        light(eye, t, lo > 0 ? lo - 1 : nil, lift)
        guard lo > 0 else {
            count?.pose(nil, at: t)
            for i in [lit, now] + passing + rings { i.opacity(0) }
            return keep([], [])
        }
        let current = lo - 1, c = context, u = c.unit, still = c.reduceMotion, open = eye.open
        let hot = c.colors.highlight(lift: lift), dark = RGBA(0.03, 0.02, 0.05)
        // The lines find their places on the poster while the camera is still near, and it backs off from a wall that hangs still.
        let hung = LyricsEase.smooth(open / 0.45)

        struct Shown { var word: Word, id: Int, block: Int, view: View, root: View, landed: Bool, hold: Double, stay: Double, alpha: Double, unlit: RGBA, color: RGBA, side: RGBA, sung: Double }
        struct Line { var block: Int, view: View, root: View?, alpha: Double, color: RGBA, side: RGBA }
        struct Echo { var word: Word, view: View, alpha: Double, near: Bool }
        var shown: [Shown] = [], lines: [Line] = [], echoes: [Echo] = []
        var over = (l: 0.0, r: 0.0, b: 0.0, t: 0.0)
        /// Hung on the wall, as it looks from as far back as the camera is.
        func seen(_ p: Place) -> Place {
            guard eye.far < 1 else { return p }
            return Place(at: CGPoint(x: cam.x + (Double(p.at.x) - cam.x) * eye.far, y: cam.y + (Double(p.at.y) - cam.y) * eye.far), scale: p.scale * eye.far, angle: p.angle)
        }
        // Each line shrinks into the point where it meets the one after it, and takes all before it along:
        // they recede for good and never run into each other.
        var pull = CGAffineTransform.identity, age = 0.0
        let dim = c.overDesktop ? 0.78 : 0.48          // a quiet line still has to read over a desktop
        for j in (min(max(0, current - 4), open > 0 ? eye.poster?.first ?? current : current)...min(current + 1, blocks.count - 1)).reversed() {
            let b = blocks[j]
            // How far into the past the line is: 1 for each line since.
            if j <= current, j + 1 < blocks.count { age += LyricsEase.smooth(LyricsEase.ramp(t, from: still ? blocks[j + 1].start - 0.2 : b.left, still ? 0.2 : 0.9)) }
            let stay = 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: b.left + 0.05, 0.55)), held = stay * (1 - open)
            var fade = still ? 1 - min(age, 1) : age < 1 ? 1 - (1 - dim) * age : dim * pow(max(0, 1 - (age - 1) / 2.6), 1.6)
            if j < current + 1, !still, b.left < .infinity {
                // Small enough for what's left of the screen beside the next line.
                let small = min(0.54, 0.25 * c.safe.height / b.size.height, 0.32 * c.safe.width / b.size.width)
                let s = 1 - (1 - small) * CGFloat(min(age, 1)), h = b.hinge
                pull = CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: h.x * (1 - s), ty: h.y * (1 - s)).concatenating(pull)
            }
            // A long wait: it stays, quietly.
            let next = j + 1 < blocks.count ? blocks[j + 1].start : .infinity
            if b.pause == nil, next - b.end > 3 { fade *= 1 - 0.55 * LyricsEase.smooth(LyricsEase.ramp(t, from: b.end + 1.6, 2.4)) }
            var place = Place(at: b.center.applying(pull), scale: Double(pull.a), angle: Double(b.angle))
            var body = 1 - LyricsEase.clamp(age)            // how solid its letters are
            // In a break every line finds its place on the poster.
            if open > 0 {
                if let s = eye.poster?.slots[j] {
                    let slot = Place(at: eye.hung.on(s.at), scale: s.scale * eye.hung.scale, angle: eye.hung.angle)
                    let from = max(place.scale, 0.12 * slot.scale), way = Double(hypot(slot.at.x - place.at.x, slot.at.y - place.at.y)) * eye.far
                    place = Place(at: CGPoint(x: place.at.x + (slot.at.x - place.at.x) * CGFloat(hung), y: place.at.y + (slot.at.y - place.at.y) * CGFloat(hung)), scale: from * pow(slot.scale / from, hung), angle: place.angle + (slot.angle - place.angle) * hung)
                    fade += (0.94 - fade) * hung
                    // (One that has far to go does it out of sight, and never crosses another.)
                    fade *= 1 - min(way / (0.12 * Double(u)), 1) * 4 * hung * (1 - hung)
                    body = max(body, hung)
                } else { fade *= max(0, 1 - 3 * open) }
            }
            fade *= eye.veil
            guard fade > 0.01 else { continue }
            place = seen(place)
            let wall = view(cam, place, lift: 0), cool = b.chorus ? c.colors.text.mixed(c.colors.highlight(lift: 1), 0.85 * hung) : c.colors.text
            if age >= 1, j < current || b.words[b.words.count - 1].voice.end + 0.32 < t {
                let deep = still ? 0 : Double(b.stand) * place.scale * body * 0.6
                lines.append(Line(block: j, view: deep > 0.5 ? view(cam, place, lift: deep) : wall, root: deep > 0.5 ? wall : nil, alpha: fade, color: cool, side: cool.mixed(c.colors.highlight, 0.5).mixed(dark, 0.66)))
                continue
            }
            let scale = place.scale, D = Double(distance)
            for (i, w) in b.words.enumerated() {
                // The camera makes room for a word just before it lands.
                let hold = held * LyricsEase.smooth(LyricsEase.ramp(t, from: w.start - 0.30, 0.26)), since = t - w.start + 0.03
                guard hold > 0 || since > 0 else { break }
                if hold > 0, let box = wall.box(w.ink) {
                    let hold = LyricsEase.smooth(hold / 0.55)       // let go only once the line is fading
                    over.l = max(over.l, Double(c.safe.minX - box.minX) * hold); over.r = max(over.r, Double(box.maxX - c.safe.maxX) * hold)
                    over.b = max(over.b, Double(c.safe.minY - box.minY) * hold); over.t = max(over.t, Double(box.maxY - c.safe.maxY) * hold)
                }
                guard since > 0 else { continue }
                let down = still ? 1 : Settle.land(since, 0.27), swell = still ? 0 : w.voice.swell(t)
                let after = LyricsEase.smooth(LyricsEase.ramp(t, from: max(w.voice.end, w.start + 0.16), 0.32))
                // A long note grows out of the wall while it's held; the chorus stands further off it.
                // (Its face stays by the others': the depth it gains goes back into the wall.)
                let lift = (0.24 * (1 - down) + 0.022 * swell) * eye.far, solid = still ? 0 : Double(w.size) * scale * body
                let thick = still ? 0 : Double(b.stand) * scale * body, deep = ((b.chorus ? 0.32 : 0.24) + 0.55 * swell) * solid
                let v = view(cam, place, lift: lift * D + thick)
                if !still, i == b.hero || w.voice.held > 0.3 {
                    // Its outline leaves it: twice as it lands, and then wave after wave until it's let go.
                    var n = 0, at = w.start + 0.03
                    while at < t, n < 40 {
                        let first = n < 2, life = first ? 0.95 : 2.0, s = (t - at) / life
                        if s < 1, first || at < w.voice.end - 0.1 {
                            let a = (first ? 0.95 - 0.30 * Double(n) : min(w.voice.held + 0.3, 1)) * (1 - s) * (first ? 1 - s : 1) * LyricsEase.ramp(s, from: 0, 0.06) * fade * stay
                            if a > 0.01 { echoes.append(Echo(word: w, view: view(cam, place, lift: first ? lift * D + thick + D * 0.34 * LyricsEase.outCubic(s) : lift * D + thick - deep - D * 0.75 * s), alpha: a, near: first)) }
                        }
                        n += 1
                        at += n == 1 ? 0.10 : n == 2 ? 0.25 : 0.42
                        if w.voice.held <= 0.3, n == 2 { break }
                    }
                }
                let lamp = b.chorus ? hot : c.colors.highlight, color = lamp.mixed(cool, after), sung = w.voice.sung(t)
                // It lands bright; then the letters to come fall into the shade, less so in a quick word, and its sides light up as it's sung.
                let shade = (0.22 + 0.34 * LyricsEase.smooth((w.voice.end - w.start - 0.20) / 0.45)) * (still ? 1 : LyricsEase.smooth((since - 0.05) / 0.26)), flank = (b.chorus ? c.colors.highlight.mixed(dark, 0.30 + 0.36 * hung) : color.mixed(c.colors.highlight, 0.5).mixed(dark, 0.68)).mixed(dark, (b.chorus ? 0.90 : 0.60) * shade * (1 - sung))
                shown.append(Shown(word: w, id: b.first + i, block: j, view: v, root: deep > 0.5 ? view(cam, place, lift: lift * D + thick - deep) : v, landed: since > 0.27 || still, hold: hold, stay: stay, alpha: fade * LyricsEase.clamp(since / (still ? 0.25 : 0.08)),
                                   unlit: c.colors.text.mixed(lamp, 0.42).mixed(dark, shade), color: color, side: flank, sung: sung))
            }
        }
        // The line being sung stays on the screen whatever the camera does.
        let k = min(1, Double(c.safe.width) / (Double(c.safe.width) + over.l + over.r), Double(c.safe.height) / (Double(c.safe.height) + over.b + over.t))
        func past(_ o: Double, _ size: CGFloat) -> Double { max((Double(size) / 2 + o) * k - Double(size) / 2, 0) }
        let shift = CGPoint(x: past(over.l, c.safe.width) - past(over.r, c.safe.width), y: past(over.b, c.safe.height) - past(over.t, c.safe.height))
        let mid = CGPoint(x: c.safe.midX, y: c.safe.midY)
        if k < 1 || shift != .zero {
            for n in shown.indices { shown[n].view = shown[n].view.fitted(k, about: mid, by: shift); shown[n].root = shown[n].root.fitted(k, about: mid, by: shift) }
            for n in lines.indices { lines[n].view = lines[n].view.fitted(k, about: mid, by: shift); lines[n].root = lines[n].root?.fitted(k, about: mid, by: shift) }
            for n in echoes.indices { echoes[n].view = echoes[n].view.fitted(k, about: mid, by: shift) }
        }

        // A line on its way out is gone by the time it reaches the edge, and goes as one.
        func room(_ box: CGRect) -> CGFloat { min(box.minX - c.safe.minX, c.safe.maxX - box.maxX, box.minY - c.safe.minY, c.safe.maxY - box.maxY) }
        var rooms: [Int: CGFloat] = [:]
        for s in shown where s.hold < 1 && s.landed {
            let box = (s.view.box(s.word.ink) ?? .infinite).union(s.root.box(s.word.ink) ?? .infinite)
            rooms[s.block] = min(rooms[s.block] ?? .infinity, room(box))
        }

        // (While the camera goes to the poster and back, word by word.)
        let moving = hung > 0.95 && open < 0.98 && !still, steps = 5
        var ids: Set<Int> = [], gone: Set<Int> = [], crossing: [CGMutablePath?] = Array(repeating: nil, count: moving ? 2 * steps : 0)
        for l in lines {
            let b = blocks[l.block], size = b.size
            guard let box = l.view.box(CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)) else { continue }
            let clear = LyricsEase.smooth(Double(room(box)) / (0.018 * Double(u)))
            guard l.alpha * clear > 0.01 || moving && box.intersects(c.safe) && l.alpha > 0.5, box.height > 1 else { continue }
            var inside: CGMutablePath?
            if moving, clear < 1 {
                let path = CGMutablePath()
                for w in b.words {
                    guard let box = l.view.box(w.ink) else { continue }
                    let k = Int((LyricsEase.smooth((Double(room(box) / u) + 0.030) / 0.045) * Double(steps + 1)).rounded(.down)), place = l.view.placed(w.at, w.size)
                    if k > steps { path.addPath(w.shape.mapped { place($0) }) } else if k > 0 {
                        let n = (b.chorus ? steps : 0) + k - 1, p = crossing[n] ?? CGMutablePath()
                        p.addPath(w.shape.mapped { place($0) })
                        crossing[n] = p
                    }
                }
                inside = path
            }
            let alpha = l.alpha * (inside == nil ? clear : 1)
            gone.insert(l.block)
            let f = piece(l.block), all = self.past[l.block] ?? (spareInk(old), spareInk(old, at: 0), c.overDesktop ? Halo(f.shape, on: clouds) : nil), place = l.view.placed(.zero, f.size)
            self.past[l.block] = all
            all.face.layer.path = inside ?? f.shape.mapped { place($0) }
            all.face.fill(l.color)
            all.face.opacity(alpha)
            if clear > 0, let low = l.root?.placed(.zero, f.size) {
                all.side.layer.path = f.shape.sides(from: { low($0) }, to: { place($0) }).all
                all.side.fill(l.side)
                all.side.opacity(l.alpha * clear)
            } else { all.side.opacity(0) }
            all.halo?.pose(l.alpha * clear) { place($0) }
        }
        for (n, p) in crossing.enumerated() where p != nil && n >= passing.count { while passing.count <= n { passing.append(spareInk(old)) } }
        for (n, i) in passing.enumerated() {
            guard n < crossing.count, let p = crossing[n] else { i.opacity(0); continue }
            i.layer.path = p
            i.fill(n < steps ? c.colors.text : c.colors.text.mixed(c.colors.highlight(lift: 1), 0.85))
            i.opacity(0.94 * Double(n % steps + 1) / Double(steps + 1))
        }
        // (Words said faster than they can light up are simply lit; only the last one is on its way.)
        let voiced = shown.last { $0.sung > 0 && $0.sung < 1 }?.id
        var singing = false
        for s in shown {
            var v = s.view, foot = s.root, alpha = s.alpha
            if s.hold < 1, s.landed, let room = rooms[s.block] {
                alpha *= max(LyricsEase.smooth(Double(room / (0.025 * u))), LyricsEase.smooth((s.stay - 0.55) / 0.35))
            }
            let firm = s.landed ? LyricsEase.smooth(s.hold / 0.55) : 1 - open
            guard let b = v.box(s.word.ink)?.union(foot.box(s.word.ink) ?? .null) else { continue }     // behind the camera
            if firm > 0 {
                // Off the wall it's nearer, and bigger: keep that on the screen too.
                let k = min(1, Double(c.safe.width / b.width), Double(c.safe.height / b.height))
                func inward(_ lo: CGFloat, _ hi: CGFloat, _ from: CGFloat, _ to: CGFloat) -> Double {
                    let m = (lo + hi) / 2, h = (hi - lo) / 2 * k
                    return Double(max(from - (m - h), 0) - max(m + h - to, 0)) * firm
                }
                let by = CGPoint(x: inward(b.minX, b.maxX, c.safe.minX, c.safe.maxX), y: inward(b.minY, b.maxY, c.safe.minY, c.safe.maxY))
                if k < 1 || by != .zero {
                    let k = 1 - (1 - k) * firm, m = CGPoint(x: b.midX, y: b.midY)
                    v = v.fitted(k, about: m, by: by); foot = foot.fitted(k, about: m, by: by)
                }
            }
            guard alpha > 0.01 else { continue }
            ids.insert(s.id)
            let all = inks[s.id] ?? take(s.id, shape: s.word.shape)
            inks[s.id] = all
            let place = v.placed(s.word.at, s.word.size), shape = s.word.shape
            // Lit letter by letter, as they're sung.
            let n = shape.letters, k = still || s.id != voiced && s.sung > 0 ? n : min(Int(s.sung * Double(n)), n)
            if k < n {
                singing = true
                all.face.layer.path = shape.mapped(k..<n) { place($0) }
                all.face.fill(s.unlit)
                lit.opacity(k > 0 ? alpha : 0)
                if k > 0 { lit.layer.path = shape.mapped(0..<k) { place($0) }; lit.fill(s.color) }
                now.layer.path = shape.mapped(k..<k + 1) { place($0) }
                now.fill(s.color)
                now.opacity(alpha * LyricsEase.smooth(s.sung * Double(n) - Double(k)))
            } else {
                all.face.layer.path = shape.mapped { place($0) }
                all.face.fill(still ? s.unlit.mixed(s.color, LyricsEase.smooth(s.sung)) : s.color)
            }
            all.face.opacity(alpha)
            all.halo?.pose(alpha) { place($0) }

            // The letters' sides, from the wall to the face.
            let low = foot.placed(s.word.at, s.word.size), ink = shape.ink
            func off(_ p: CGPoint) -> CGFloat { let a = place(p), b = low(p); return hypot(a.x - b.x, a.y - b.y) }
            if max(off(CGPoint(x: ink.minX, y: 0.4)), off(CGPoint(x: ink.maxX, y: 1))) * c.scale > 0.8 {
                let (sides, edge) = shape.sides(from: { low($0) }, to: { place($0) })
                all.side.layer.path = sides
                all.side.fill(s.side)
                all.side.opacity(alpha)
                all.edge.layer.path = edge
                all.edge.fill(s.side.mixed(c.colors.text, 0.20))
                all.edge.opacity(alpha)
            } else { all.side.opacity(0); all.edge.opacity(0) }
        }
        if !singing { lit.opacity(0); now.opacity(0) }

        // Lines are made into one piece ahead of the break, one a frame.
        if let j = (max(0, current - 24)...current).first(where: { flat[$0] == nil }) { _ = piece(j) }

        // Echoes: the second colour's, in the chorus.
        var used = 0
        let echo = hot.mixed(.white, 0.22 * lift)
        for e in echoes {
            guard let b = e.view.box(e.word.ink) else { continue }
            let alpha = e.alpha * LyricsEase.smooth(Double(room(b) / ((e.near ? 0.04 : 0.008) * u)))
            guard alpha > 0.01 else { continue }
            if used == rings.count {
                let r = Ink(scale: c.scale)
                r.layer.frame = root.bounds
                r.layer.lineWidth = max(0.0040 * u, 1 / c.scale)
                ringing.addSublayer(r.layer)
                rings.append(r)
            }
            let out = e.view.placed(e.word.at, e.word.size), r = rings[used]
            r.stroke(echo)
            r.opacity(alpha)
            r.layer.path = e.word.shape.mapped { out($0) }
            used += 1
        }
        for r in rings.dropFirst(used) { r.opacity(0) }

        if let count {
            let p = eye.poster
            var clear = 1.0
            if still, open == 0 { clear = 0 } else if let hole = p?.hole, let p {
                // It fills the gap it stands in, comes nearer with it, and ends up where the first word lands.
                let next = blocks[current + 1], word = next.words[0].ink, land = Place(at: next.center, scale: 1, angle: Double(next.angle)).on(CGPoint(x: word.midX, y: word.midY)), at = eye.hung.on(hole.origin)
                let near = t > (p.pause.start + p.pause.end) / 2 ? CGFloat(1 - LyricsEase.smooth(open / 0.9)) : 0
                let v = view(cam, seen(Place(at: CGPoint(x: at.x + (land.x - at.x) * near, y: at.y + (land.y - at.y) * near), scale: 1, angle: 0)), lift: 0), r = 0.016 * Double(u)
                let s = min(min(Double(hole.width) * p.fit * 0.62 / (9.2 * r), Double(hole.height) * p.fit * 0.50 / (2.8 * r), 1.8) * min(eye.far * eye.hung.scale / p.fit, 3), 2)
                count.layer.position = v(.zero)
                count.layer.setAffineTransform(CGAffineTransform(scaleX: CGFloat(s), y: CGFloat(s)))
                clear = LyricsEase.smooth(Double(room(count.layer.frame)) / (0.05 * Double(u)))
            }
            count.pose(p.flatMap { $0.hole == nil ? nil : LyricsFeel.Rest(start: $0.pause.start, end: $0.pause.end, next: 0) }, at: t, after: still ? 1.6 : 2.0, presence: (still && t > (p.map { ($0.pause.start + $0.pause.end) / 2 } ?? .infinity) ? 1 : eye.veil) * clear)
        }
        keep(ids, gone)
    }

    /// A line in one piece, its biggest capitals 1 high, about its middle.
    private func piece(_ j: Int) -> (shape: TypeShape, size: CGFloat) {
        if let f = flat[j] { return f }
        let b = blocks[j], size = b.words.map(\.size).max() ?? 1, p = CGMutablePath()
        for w in b.words { let k = w.size / size; p.addPath(w.shape.path, transform: CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: w.at.x / size, ty: w.at.y / size)) }
        let f = (shape: TypeShape(path: p, advance: 0, boxes: [CGRect(x: -b.size.width / 2 / size, y: -b.size.height / 2 / size, width: b.size.width / size, height: b.size.height / size)]), size: size)
        flat[j] = f
        return f
    }

    private func spareInk(_ sheet: CALayer, at i: Int? = nil) -> Ink {
        let k = spare.popLast() ?? Ink(scale: context.scale)
        k.layer.frame = root.bounds
        if let i { sheet.insertSublayer(k.layer, at: UInt32(i)) } else { sheet.addSublayer(k.layer) }
        return k
    }

    /// The air behind the words glows, more in the chorus and under a long note.
    private func light(_ eye: Eye, _ t: Double, _ cur: Int?, _ lift: Double) {
        guard haze.count == 2 else { return }
        let c = context, u = c.unit, on = LyricsEase.smooth(LyricsEase.ramp(t, from: (blocks.first?.start ?? 0) - 1.2, 2.5))
        let swell = cur.map { blocks[$0].words.map { $0.voice.swell(t) }.max() ?? 0 } ?? 0
        // It hangs far behind the wall, so it moves less than the words do.
        let m = CGPoint(x: c.safe.midX - CGFloat(eye.key.leanX) * 0.55 * u, y: c.safe.midY - CGFloat(eye.key.leanY) * 0.55 * u)
        for (i, l) in haze.enumerated() {
            let a = (0.24 + 0.07 * swell + 0.04 * eye.open) * on * (i == 0 ? 1 - lift : lift), side = c.reduceMotion ? 0 : CGFloat(sin(t * 0.11 + phase.0 + Double(i) * 2)) * 0.12 * u
            l.opacity = Float(a)
            guard a > 0.002 else { continue }
            l.position = CGPoint(x: m.x + side, y: m.y)
            let w = max(c.size.width, 1.2 * c.size.height) * CGFloat(1.35 + 0.10 * lift + 0.05 * swell) / 192, h = c.size.height * CGFloat(1.55 + 0.10 * lift) / 192
            l.setAffineTransform(CGAffineTransform(scaleX: w, y: h))
        }
    }

    private func take(_ id: Int, shape: TypeShape) -> Letters {
        // Later words over earlier ones, whichever way the song was sought.
        let under = inks.keys.reduce(0) { $0 + ($1 < id ? 1 : 0) }
        return Letters(face: spareInk(faces, at: under), side: spareInk(sides, at: 2 * under), edge: spareInk(sides, at: 2 * under + 1), halo: context.overDesktop ? Halo(shape, on: clouds) : nil)
    }

    /// The dust around the camera: a block of space that repeats as it's crossed. What's quick enough leaves a streak.
    private func drift(_ eye: Eye, _ t: Double, _ cur: Int?) {
        let D = Double(distance), here = Place(at: .zero, scale: 1, angle: 0), safe = context.safe, u = Double(context.unit), edge = 0.06 * u
        let was = context.reduceMotion ? eye : self.eye(t - 0.022, cur)
        func planes(_ e: Eye) -> (low: View, high: View, back: Double) { (view(e.key, here, lift: 0), view(e.key, here, lift: D), min(1 / e.far - 1, 3.5) * D * 0.8) }
        let a = planes(eye), b = planes(was), cam = eye.key, long = (Self.depth.near - Self.depth.far) * D
        func wrapped(_ p: Double, _ c: Double, _ by: Double) -> Double { let d = (p - c) / by; return c + (d - d.rounded()) * by }
        let paths = motes.map { _ in CGMutablePath() }, middle = (Self.depth.near + Self.depth.far) / 2 * D
        /// Where a speck is now, how near, and how clear of both ends of the space.
        func at(_ m: SIMD3<Double>, _ by: SIMD2<Double>) -> (p: CGPoint, z: Double, q: CGPoint, near: Double, clear: Double)? {
            let p = CGPoint(x: wrapped(m.x, cam.x, by.x), y: wrapped(m.y, cam.y, by.y)), z = wrapped(m.z - a.back, middle, long), v = a.low.toward(a.high, z / D)
            let w = v.g * Double(p.x) + v.h * Double(p.y) + v.i
            guard w > 0.25 else { return nil }
            let q = v(p), room = Double(min(q.x - safe.minX, safe.maxX - q.x, q.y - safe.minY, safe.maxY - q.y))
            guard room > 0 else { return nil }
            let ends = min(LyricsEase.clamp((z / D - Self.depth.far) / 0.35), LyricsEase.clamp((Self.depth.near - z / D) / 0.12))
            return (p, z, q, 1 / w, LyricsEase.clamp(room / edge) * ends)
        }
        for m in dust {
            guard let s = at(m.at, m.by), s.clear > 0.35 else { continue }
            // (the same speck a moment ago)
            let v = b.low.toward(b.high, (s.z + a.back - b.back) / D), w = v.g * Double(s.p.x) + v.h * Double(s.p.y) + v.i
            var e = w > 0.2 ? v(s.p) : s.q
            let d = hypot(Double(e.x - s.q.x), Double(e.y - s.q.y)), most = 0.05 * u
            if d > most { e = CGPoint(x: Double(s.q.x) + Double(e.x - s.q.x) * most / d, y: Double(s.q.y) + Double(e.y - s.q.y) * most / d) }
            if !safe.contains(e) { e = s.q }
            paths[m.size].move(to: s.q)
            paths[m.size].addLine(to: d < 0.4 ? CGPoint(x: s.q.x + 0.01, y: s.q.y) : e)
        }
        for (i, p) in zip(motes, paths) { i.layer.path = p }
        for m in bokeh {
            let s = at(m.at, m.by), a = (s?.clear ?? 0) * m.alpha
            if m.layer.isHidden != (a < 0.004) { m.layer.isHidden = a < 0.004 }
            guard let s, a >= 0.004 else { continue }
            let k = CGFloat(m.size * min(s.near, 2.4) / 32)
            m.layer.opacity = Float(a); m.layer.position = s.q; m.layer.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        }
    }

    private func keep(_ ids: Set<Int>, _ lines: Set<Int>) {
        for (id, l) in inks where !ids.contains(id) {
            for i in [l.face, l.side, l.edge] { i.layer.removeFromSuperlayer() }
            l.halo?.layer.removeFromSuperlayer()
            inks[id] = nil
            spare += [l.face, l.side, l.edge]
        }
        for (j, l) in past where !lines.contains(j) {
            l.face.layer.removeFromSuperlayer(); l.side.layer.removeFromSuperlayer(); l.halo?.layer.removeFromSuperlayer()
            past[j] = nil
            spare += [l.face, l.side]
        }
    }
}

// MARK: - Lens

/// A reel of words seen through a lens: the one being sung swells in the middle on a solid bar, the
/// one before and the one to come squeezed over and under it, their colours coming apart towards
/// the rim as they would in real glass. The reel rolls on with every word, its dotted ground too; every
/// word sends a ripple out through the dots, a held one swells the glass itself, and when nobody sings
/// the reel rolls on empty and three of its own dots count the next word in.
final class LensLyricScene: LyricScene {
    /// What goes through the lens together: a word, or a few sung too fast to read one at a time.
    private final class Row {
        struct Part {
            var text: String
            var start: Double, end: Double, voice: LyricsFeel.Voice
            var fine: LensShape?
        }
        var parts: [Part]
        var start: Double
        var end: Double
        var chorus = false
        /// The break after it.
        var pause: Pause?
        /// Laid out when first needed; `size` is the capitals' height before the lens.
        var size: CGFloat = 0
        var width: CGFloat = 0
        /// What sits on the bar's middle, above the baseline in cap heights.
        var middle: CGFloat = 0.46
        init(_ p: Part) { parts = [p]; start = p.start; end = p.end }
    }

    /// An outline in pieces small enough to bend, 1 high and set in its row, and the same as short
    /// straight lines for cutting at the bar's edge.
    private final class LensShape {
        let curves: TypeShape
        private(set) var loops: [[CGPoint]] = []
        /// Where each letter's loops start, and where the last one's end.
        private(set) var marks: [Int] = []
        let ink: CGRect
        /// `letters` in the order they light up.
        init(_ letters: [CGPath], piece: CGFloat) {
            var all: [CGPath] = [], loops: [[CGPoint]] = [], marks = [0]
            for l in letters { let (path, more) = Self.fine(l, piece); all.append(path); loops += more; marks.append(loops.count) }
            self.loops = loops; self.marks = marks
            ink = all.reduce(CGRect.null) { $0.union($1.isEmpty ? .null : $1.boundingBoxOfPath) }
            curves = TypeShape(all, advance: 0, boxes: [ink])
        }
        private static func fine(_ path: CGPath, _ piece: CGFloat) -> (CGPath, [[CGPoint]]) {
            let p = CGMutablePath()
            var loops: [[CGPoint]] = [], loop: [CGPoint] = [], at = CGPoint.zero, from = CGPoint.zero
            func mix(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k) }
            func cubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
                let n = max(1, Int((max(hypot(b.x - a.x, b.y - a.y) + hypot(c.x - b.x, c.y - b.y) + hypot(d.x - c.x, d.y - c.y), 0) / piece).rounded(.up)))
                var a = a, b = b, c = c
                for i in 0..<n {
                    let k = 1 / CGFloat(n - i)
                    let ab = mix(a, b, k), bc = mix(b, c, k), cd = mix(c, d, k), abc = mix(ab, bc, k), bcd = mix(bc, cd, k), m = mix(abc, bcd, k)
                    p.addCurve(to: m, control1: ab, control2: abc)
                    for s in [0.25, 0.5, 0.75, 1] as [CGFloat] {
                        let q = 1 - s, w = (q * q * q, 3 * q * q * s, 3 * q * s * s, s * s * s)
                        loop.append(CGPoint(x: w.0 * a.x + w.1 * ab.x + w.2 * abc.x + w.3 * m.x, y: w.0 * a.y + w.1 * ab.y + w.2 * abc.y + w.3 * m.y))
                    }
                    a = m; b = bcd; c = cd
                }
            }
            func line(_ a: CGPoint, _ b: CGPoint) {
                let n = max(1, Int((hypot(b.x - a.x, b.y - a.y) / piece).rounded(.up)))
                for i in 1...n { let q = mix(a, b, CGFloat(i) / CGFloat(n)); p.addLine(to: q); loop.append(q) }
            }
            path.applyWithBlock { e in
                let q = e.pointee.points
                switch e.pointee.type {
                case .moveToPoint: if loop.count > 2 { loops.append(loop) }; p.move(to: q[0]); at = q[0]; from = at; loop = [at]
                case .addLineToPoint: line(at, q[0]); at = q[0]
                case .addQuadCurveToPoint: cubic(at, mix(at, q[0], 2 / 3), mix(q[1], q[0], 2 / 3), q[1]); at = q[1]
                case .addCurveToPoint: cubic(at, q[0], q[1], q[2]); at = q[2]
                case .closeSubpath: if at != from { line(at, from) }; p.closeSubpath(); at = from
                @unknown default: break
                }
            }
            if loop.count > 2 { loops.append(loop) }
            return (p, loops)
        }
    }

    /// A barrel lens over the middle of the screen: biggest at its centre, squeezed towards its rim,
    /// and nothing in front of it ever lands outside the rim by more than a hair.
    private struct Barrel {
        var x: Double, y: Double, rx: Double, ry: Double, k: Double
        /// Nothing is ever drawn beyond these: what rolls off the rim is flattened against them.
        var mx: Double, my: Double
        @inline(__always) func callAsFunction(_ px: CGFloat, _ py: CGFloat) -> CGPoint {
            let u = Double(px) / rx, v = Double(py) / ry, g = ((1 + k) / (1 + k * (u * u + v * v))).squareRoot()
            return CGPoint(x: x + min(max(rx * u * g, -mx), mx), y: y + min(max(ry * v * g, -my), my))
        }
        /// Another colour through the same glass: no different in the middle, off towards the rim.
        func bent(_ by: Double) -> Barrel {
            var b = self
            b.k = k * by
            let same = ((1 + k) / (1 + b.k)).squareRoot()
            b.rx *= same; b.ry *= same
            return b
        }
    }

    private var rows: [Row] = []
    private let setter: TypeSetter
    private let rx: CGFloat, ry: CGFloat
    private let bar = Ink(scale: 1)
    private var under: [Int: [Ink]] = [:], over: [Int: [Ink]] = [:]
    /// The two colours that come apart, under each word off the bar.
    private var fringe: [Int: [(Ink, Ink)]] = [:]
    private let ground = Ink(scale: 1)
    /// The dots a ripple is passing through, and those that count in.
    private let sparks = Ink(scale: 1)
    /// The letters of the word on the bar: those that have been sung, and the one that is.
    private let lit = Ink(scale: 1), now = Ink(scale: 1)
    private let back = CALayer(), fringes = CALayer(), words = CALayer(), middle = CALayer(), onto = CALayer()
    private let cool: RGBA
    private var spare: [Ink] = []
    /// Before the lens, in half heights: from row to row, the bar's half height, the capitals.
    private let pitch: CGFloat, half: CGFloat, caps: CGFloat

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        setter = TypeSetter(c.font, weight: .heavy)
        let k = min(0.92 * c.typeScale, 1) * 0.94
        ry = min(c.safe.height / 2, c.safe.width * 0.46) * k
        rx = min(c.safe.width / 2 * min(k * 1.12, 0.98), ry * (c.isWide ? 3.1 : 2.1))
        pitch = 0.60 * ry; half = 0.285 * ry; caps = 0.365 * ry
        let h = c.colors.highlight
        // The cover's other colour, or the highlight's opposite, as bright.
        let top = max(h.r, h.g, h.b)
        cool = c.colors.accent ?? RGBA(top - h.r * 0.75, top - h.g * 0.35, min(top - h.b * 0.2, 1)).mixed(.white, 0.12)
        super.init(track: track, context: c)
        stack(back, fringes, words, middle, onto)
        for (i, sheet) in [(ground, back), (sparks, back), (lit, onto), (now, onto)] {
            i.layer.contentsScale = c.scale
            i.layer.frame = root.bounds
            i.opacity(0)
            sheet.addSublayer(i.layer)
        }
        ground.fill(c.colors.secondary)
        bar.layer.contentsScale = c.scale
        bar.layer.frame = root.bounds
        bar.fill(h)
        bar.opacity(0)
        middle.addSublayer(bar.layer)
        for line in TypeLine.lines(track, setter, feel) {
            let first = rows.count
            for w in line.words {
                let p = Row.Part(text: w.text, start: w.start, end: w.end, voice: w.voice)
                if rows.count > first, let last = rows.last, w.start - last.start < 0.24,
                   last.parts.reduce(w.text.count, { $0 + $1.text.count + 1 }) <= (w.start - last.start < 0.12 ? 26 : 16) {
                    last.parts.append(p); last.end = w.end
                } else { rows.append(Row(p)) }
            }
            // A last scrap that would be gone before it's read joins the row before it.
            if rows.count > first + 1, let l = rows.last, l.end - l.start < 0.12, l.start - rows[rows.count - 2].start < 0.24 {
                rows.removeLast(); rows[rows.count - 1].parts += l.parts; rows[rows.count - 1].end = l.end
            }
            for r in rows[first...] { r.chorus = line.chorus }
            if let r = line.rest, let last = rows.last { last.pause = Pause(r, wait: 0.35, rise: 1.3, fall: 0.9, lead: 0.30) }
        }
        if c.icons { _ = LyricsIcons.glyph("star.fill") }       // the first symbol loads them all
        for _ in 0..<3 where !rows.isEmpty { prepare(from: 0) }
    }

    /// Ready the next row that isn't, one a frame, so that no frame has to make several.
    private func prepare(from i: Int) {
        if let r = rows[min(max(i, 0), rows.count)..<min(max(i, 0) + 12, rows.count)].first(where: { $0.size == 0 }) { lay(r) }
    }

    private func lay(_ r: Row) {
        guard r.size == 0 else { return }
        let rtl = r.parts.contains { $0.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) } }
        var x: CGFloat = 0
        for i in rtl ? Array(r.parts.indices.reversed()) : Array(r.parts.indices) {
            if x > 0 { x += 0.30 }
            let s = setter.shape(r.parts[i].text)
            var letters: [CGPath] = []
            if context.icons, let name = LyricsIcons.symbol(for: r.parts[i].text), let g = LyricsIcons.glyph(name) {
                var m = CGAffineTransform(a: 0.98, b: 0, c: 0, d: 0.98, tx: x, ty: 0.5 - 0.49 * g.size.height)
                letters.append(g.path.copy(using: &m) ?? g.path)
                x += g.size.width * 0.98 + 0.30
            }
            for k in 0..<s.letters { letters.append(s.mapped(k..<k + 1) { CGPoint(x: x - s.ink.minX + $0.x, y: $0.y) }) }
            x += s.ink.width
            r.parts[i].fine = LensShape(letters, piece: 0.16)
        }
        r.width = x
        r.size = min(caps, rx * 1.42 / x)
        // Marks far above or below the letters: the row sits by its ink, small enough for the bar.
        let ink = r.parts.reduce(CGRect.null) { $0.union($1.fine?.ink ?? .null) }, most = half * 0.92
        if max(ink.maxY - r.middle, r.middle - ink.minY) * r.size > most {
            r.middle = min(max(r.middle, ink.maxY - most / r.size), max(ink.minY + most / r.size, ink.midY))
            if ink.height * r.size > 2 * most { r.middle = ink.midY; r.size = 2 * most / ink.height }
        }
    }

    /// How far row `i` has rolled in, 0…1. Rows in quick succession roll in less time, never less than 0.16 s.
    private func rolled(_ i: Int, _ t: Double) -> Double {
        let gap = i > 0 ? rows[i].start - rows[i - 1].start : 1
        let d = min(max(gap * 0.95, 0.16), 0.34)
        return LyricsEase.smooth(LyricsEase.outCubic(LyricsEase.ramp(t, from: rows[i].start - d * 0.35, d)) * 0.55 + LyricsEase.ramp(t, from: rows[i].start - d * 0.35, d) * 0.45)
    }

    /// Where the reel is, in rows: those rolled so far, less what's left of the ones on their way.
    private func reel(_ t: Double, _ current: Int) -> Double {
        if context.reduceMotion { return Double(max(current, 0)) }
        var at = Double(current)
        for i in max(0, current - 4)...max(current, 0) where i <= current { at -= 1 - rolled(i, t) }
        let next = current + 1 < rows.count ? rolled(current + 1, t) : 0
        at += next
        // It never quite stops: a held word creeps on.
        if current >= 0 { at += 0.05 * LyricsEase.ramp(t, from: rows[current].start, max(rows[current].end - rows[current].start, 1.2)) * (1 - next) }
        return current >= 0 && current + 1 < rows.count ? min(at, Double(current + 1)) : at
    }

    /// A ring going out from the bar: how far it has come, and how strong it still is.
    private struct Wave { var at: Double, force: Double }

    /// The ground the reel is printed on: a lattice of dots, rolling with it through the lens. `lit` are the dots the
    /// waves are passing through, and the three in the middle that count in, `count` of them full.
    private func dots(_ at: Double, _ lens: Barrel, _ bar: CGSize, open: Double, _ waves: [Wave], big: Double, breath: Double, calm: Double, count: (full: Double, size: Double)?) -> (all: CGPath, lit: CGPath?, empty: CGPath) {
        let p = CGMutablePath(), empty = CGMutablePath(), step = Double(ry) * 0.15, r0 = Double(ry) * 0.0078 * big, light = waves.isEmpty && count == nil ? nil : CGMutablePath()
        let shift = (at * Double(pitch)).truncatingRemainder(dividingBy: step), wide = 1 / (Double(ry) * 0.24)
        let nx = Int(Double(rx) * 1.25 / step), ny = Int(Double(ry) * 1.35 / step)
        for j in context.overDesktop ? 0...0 : -ny...ny {
            for i in context.overDesktop ? -2...2 : -nx...nx {
                let x = Double(i) * step, y = Double(j) * step + shift, u = x / lens.rx, v = y / lens.ry, d = u * u + v * v
                guard d < 1.7 else { continue }
                let near = ((1 + lens.k) / (1 + lens.k * d)).squareRoot(), q = lens(CGFloat(x), CGFloat(y))
                var r = r0 * near * (1 - LyricsEase.smooth((d - 0.5) / 1.2)), glow = 0.0
                if calm > 0 { r *= 1 + 0.55 * calm * sin(breath - 4.2 * d.squareRoot()) }
                let ox = max(abs(x) - Double(bar.width), 0)
                if open > 0 {
                    // None peeps out from behind the bar.
                    let oy = max(abs(y) - Double(bar.height) * open, 0)
                    r *= 1 - open * (1 - LyricsEase.smooth((ox * ox + oy * oy).squareRoot() / (0.5 * step)))
                }
                if !waves.isEmpty {
                    let oy = max(abs(y) - Double(bar.height), 0), out = (ox * ox + oy * oy).squareRoot()
                    for w in waves { let k = 1 - (out - w.at) * (out - w.at) * wide * wide; if k > 0 { glow = max(glow, k * k * w.force) } }
                    glow *= near * r0 * 3.0 * (1 - LyricsEase.smooth((d - 0.7) / 0.9))
                }
                // Every other one of the middle row: large, and larger as it fills.
                if let count, j == 0, i == -2 || i == 0 || i == 2 {
                    let full = LyricsEase.smooth(count.full - Double(i / 2 + 1)), size = step * near * count.size
                    if !context.reduceMotion { r = max(r, size * 0.24) } else if full < 1 { empty.addEllipse(in: CGRect(x: Double(q.x) - size * 0.24, y: Double(q.y) - size * 0.24, width: size * 0.48, height: size * 0.48)) }
                    glow = max(glow, size * 0.40 * full)
                }
                guard abs(Double(q.x) - lens.x) + max(r, glow) < lens.mx, abs(Double(q.y) - lens.y) + max(r, glow) < lens.my else { continue }
                if r > 0.12 { p.addEllipse(in: CGRect(x: Double(q.x) - r, y: Double(q.y) - r, width: 2 * r, height: 2 * r)) }
                if glow > 0.2 { light?.addEllipse(in: CGRect(x: Double(q.x) - glow, y: Double(q.y) - glow, width: 2 * glow, height: 2 * glow)) }
            }
        }
        return (p, light, empty)
    }

    /// Ink that reads on `bar`.
    private static func on(_ bar: RGBA) -> RGBA { 0.2126 * bar.r + 0.7152 * bar.g + 0.0722 * bar.b > 0.32 ? RGBA(bar.r * 0.08, bar.g * 0.08, bar.b * 0.08) : .white }

    override func render(at t: Double) {
        guard let first = rows.first else { return }
        let c = context, still = c.reduceMotion
        var lo = 0, hi = rows.count             // rows that have started
        while lo < hi { let m = (lo + hi) / 2; if rows[m].start <= t { lo = m + 1 } else { hi = m } }
        let current = lo - 1
        prepare(from: current)
        guard t > first.start - 0.4 else { return clear() }

        // A break rolls the last word out over the top and leaves the glass empty; the next word waits below.
        var calm = 0.0, gone = -1, up = 0.0
        for i in max(current - 3, 0)...max(current, 0) { if let p = rows[i].pause, t > p.start { gone = i; up = LyricsEase.smooth(LyricsEase.ramp(t, from: p.start + p.wait, p.rise)); calm = i == current ? p(t) : 0 } }
        let at = reel(t, current), speed = still ? 0 : min(abs(at - reel(t - 0.02, current >= 0 && rows[current].start > t - 0.02 ? current - 1 : current)) / 0.02 / 6, 1)

        // The bar opens on a word and closes when the singing stops for a while.
        var open = 0.0
        for i in max(current - 1, 0)...min(max(current, 0) + 1, rows.count - 1) {
            let next = i + 1 < rows.count ? rows[i + 1].start : .infinity, end = max(rows[i].end, rows[i].parts[rows[i].parts.count - 1].voice.end), quiet = next - end > 1.6
            if i < current, t > rows[current].start + 0.2 { continue }
            let up = LyricsEase.smooth(LyricsEase.ramp(t, from: rows[i].start - 0.10, 0.22))
            open = max(open, up * (quiet ? 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: end + (rows[i].pause == nil ? 0.5 : 0.25), 0.5)) : 1))
        }
        let rest = 1 - open, lift = feel.lift(at: t)
        // Each word pushes the glass out a little; one that's held swells it for as long as it lasts.
        var push = 0.0, held = 0.0, waves: [Wave] = []
        if !still, current >= 0 {
            let s = t - rows[current].start + 0.05
            push = 0.22 * exp(-s * 5) * LyricsEase.smooth(s / 0.1)
            for i in max(current - 5, 0)...current {
                for v in rows[i].parts.map(\.voice) {
                    if i >= current - 1 { held = max(held, v.swell(t)) }
                    // Ripples in the dots: one for the word, and more while it's held.
                    var from = v.start, n = 0
                    while from < t, n < 30 {
                        let k = (t - from) / 1.5
                        if k < 1, n > 0 || !c.overDesktop { waves.append(Wave(at: Double(ry) * 1.5 * k, force: (1 - k) * (1 - k) * LyricsEase.ramp(k, from: 0, 0.08) * (n > 0 ? v.held : 0.42 + 0.58 * (rows[i].chorus ? 1 : 0)))) }
                        n += 1; from += 0.62
                        if v.held < 0.3 || from > v.end - 0.2 { break }
                    }
                }
            }
        }
        let breath = t * 2 * .pi / 5.4
        let lens = Barrel(x: Double(c.safe.midX), y: Double(c.safe.midY), rx: Double(rx), ry: Double(ry), k: 1.55 + push + 2.1 * held + 0.40 * lift + (still ? 0 : 0.42 * calm * sin(breath)),
                          mx: Double(c.safe.width) / 2, my: Double(c.safe.height) / 2)

        let band = half * CGFloat(open) * CGFloat(1 + 0.07 * held), hot = c.colors.highlight(lift: lift), onBar = Self.on(c.colors.highlight).mixed(Self.on(c.colors.highlight(lift: 1)), lift)
        let shown = max(0, Int(at.rounded(.down)) - 2)...max(0, min(rows.count - 1, Int(at.rounded(.up)) + 2))
        var live: Set<Int> = [], wide = 0.0, weight = 0.0
        for i in shown {
            lay(rows[i])
            let near = max(0, 1 - abs(Double(i) - at))
            wide += Double(rows[i].width * rows[i].size) * near; weight += near
        }
        let reach = min(CGFloat(wide / max(weight, 0.001)) / 2 + half * 0.74, rx * 1.02)        // half the bar

        // How many of the three dots are full (nil: nothing to count).
        var count: (full: Double, size: Double)?
        if calm > 0, gone >= 0, let p = rows[gone].pause, p.end.isFinite {
            // They stay until the word is all but there.
            let from = p.start + p.wait + p.rise, k = (t - from) / max(p.end - 0.45 - from, 0.5) * 3
            count = (still ? k.rounded(.down) + (k > 0 ? 1 : 0) : k, still ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: from - 0.5 * p.rise, 0.7)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: p.end - 0.20, 0.18))))
        }
        var waiting: CGPath?        // (Reduce Motion: the three dots fade in.)
        if c.overDesktop, count == nil { ground.opacity(0); sparks.opacity(0) } else {
            let on = LyricsEase.smooth(LyricsEase.ramp(t, from: first.start - 0.4, 0.5))
            let (all, some, empty) = dots(at + (gone >= 0 && !still ? 2 * up : 0), lens, CGSize(width: reach, height: half), open: open, waves, big: 1 + 0.45 * lift, breath: breath, calm: still ? (count == nil ? 0 : 1) : calm, count: count)
            ground.layer.path = all
            if still, count != nil { waiting = empty }
            ground.opacity(c.overDesktop ? calm : (0.70 + 0.25 * lift + 0.15 * calm) * on * (1 - 0.35 * rest * (1 - calm)))
            if let some { sparks.layer.path = some; sparks.fill(hot); sparks.opacity(still ? calm : 1) } else { sparks.opacity(0) }
        }

        let voiced = current < 0 ? nil : rows[max(current - 1, 0)...current].flatMap(\.parts).last { t > $0.start - 0.03 && $0.voice.sung(t) < 1 }?.start
        var singing = false
        for i in shown {
            // (Around the empty glass: what's been sung goes on over the top, what's to come is still a way off.)
            let off = Double(i) - at - (still || i > gone ? 0 : 2 * up) + (still || i <= gone ? 0 : 1.2 * calm), y = -CGFloat(off) * pitch
            let near = max(0, 1 - abs(off))
            let r = rows[i]
            // In from the rim and out over it; a word far ahead waits out of sight.
            let gap = i > 0 ? r.start - rows[i - 1].start : 0
            var alpha = 1 - LyricsEase.smooth((abs(off) - 1.02) / 0.62)
            if gap > 1.8 || i == 0 { alpha *= LyricsEase.smooth(LyricsEase.ramp(t, from: r.start - min(gap > 0 ? gap : 0.4, 1.3), 0.4)) }
            // A short rest: the last word stays, quietly, and the rest of the reel goes.
            if r.start <= t, gone != current { alpha *= 1 - rest * (near > 0.5 ? 0.45 : 0.9) }
            if still, current >= 0, i != current { alpha *= LyricsEase.ramp(t, from: rows[current].start, 0.25) }
            if still, i <= gone { alpha *= 1 - up }
            guard alpha > 0.01 else { continue }
            live.insert(i)
            pose(r, i, y: y, lens: lens, band: band, reach: reach, alpha: alpha, split: (0.045 + 0.24 * speed + 0.05 * held) * (1 - 0.6 * rest), t: t, onBar: onBar, voiced: voiced, singing: &singing)
        }
        if !singing { lit.opacity(0); now.opacity(0) }
        if let waiting { now.layer.path = waiting; now.fill(c.colors.secondary); now.opacity(0.85 * calm) }
        if band > 0.5 {
            bar.layer.path = slab(reach, band, lens)
            bar.fill(hot)
            bar.opacity(min(open * 4, 1))
        } else { bar.opacity(0) }
        for i in under.keys where !live.contains(i) { drop(i) }
    }

    private func pose(_ r: Row, _ i: Int, y: CGFloat, lens: Barrel, band: CGFloat, reach: CGFloat, alpha: Double, split: Double, t: Double, onBar: RGBA, voiced: Double?, singing: inout Bool) {
        let c = context, k = r.size
        if under[i] == nil {
            func take(_ sheet: CALayer) -> Ink {
                let n = spare.popLast() ?? Ink(scale: c.scale)
                n.layer.frame = root.bounds
                sheet.addSublayer(n.layer)
                return n
            }
            under[i] = r.parts.map { _ in take(words) }
            over[i] = r.parts.map { _ in take(onto) }
            fringe[i] = c.reduceMotion ? [] : r.parts.map { _ in (take(fringes), take(fringes)) }
        }
        let x0 = -r.width * k / 2, y0 = y - r.middle * k
        for (n, p) in r.parts.enumerated() {
            guard let s = p.fine, let low = under[i]?[n], let high = over[i]?[n] else { continue }
            let top = y0 + s.ink.maxY * k, bottom = y0 + s.ink.minY * k
            let inside = top <= band && bottom >= -band && r.width * k / 2 < reach, outside = bottom >= band || top <= -band
            let sung = LyricsEase.smooth(LyricsEase.ramp(t, from: p.start - 0.04, 0.12))
            let apart = fringe[i].flatMap { $0.isEmpty ? nil : $0[n] }
            if inside { low.opacity(0); apart?.0.opacity(0); apart?.1.opacity(0) } else {
                low.layer.path = s.curves.mapped { lens(x0 + $0.x * k, y0 + $0.y * k) }
                low.fill(c.colors.secondary.mixed(c.colors.text, c.overDesktop ? 0.45 + 0.55 * sung : sung))
                low.opacity(alpha)
                if c.overDesktop { cast(low, k) }
                if let apart {
                    // (Only just: enough to see that it's glass.)
                    for (ink, color, way) in [(apart.0, c.colors.highlight, 1.0), (apart.1, cool, -1.0)] {
                        let glass = lens.bent(1 + way * split)
                        ink.layer.path = s.curves.mapped { glass(x0 + $0.x * k, y0 + $0.y * k) }
                        ink.fill(color)
                        ink.opacity(alpha * (0.35 + 0.35 * sung))
                    }
                }
            }
            if outside || band < 0.5 { high.opacity(0) } else {
                // Letter by letter as it's sung; before that a shade of the bar.
                let letters = s.curves.letters, done = p.start == voiced && !c.reduceMotion ? p.voice.sung(t) * Double(letters) : t > p.start - 0.03 ? Double(letters) : 0, n = min(Int(done), letters)
                func path(_ some: Range<Int>) -> CGPath { inside ? s.curves.mapped(some) { lens(x0 + $0.x * k, y0 + $0.y * k) } : cut(s, some, x0, y0, k, band, reach, lens) }
                let faint = 0.48 * alpha
                if p.start == voiced, n < letters, !c.reduceMotion {
                    singing = true
                    if n > 0 { lit.layer.path = path(0..<n); lit.fill(onBar) }
                    lit.opacity(n > 0 ? alpha : 0)
                    now.layer.path = path(n..<n + 1); now.fill(onBar); now.opacity(faint + (alpha - faint) * LyricsEase.smooth(done - Double(n)))
                    if n + 1 < letters { high.layer.path = path(n + 1..<letters) }
                    high.opacity(n + 1 < letters ? faint : 0)
                } else {
                    high.layer.path = path(0..<letters)
                    high.opacity(faint + (alpha - faint) * (n == letters ? c.reduceMotion ? sung : 1 : 0))
                }
                high.fill(onBar)
            }
        }
    }

    /// Over a desktop: a dark cloud cast by the word's own outline.
    private func cast(_ ink: Ink, _ size: CGFloat) {
        ink.layer.shadowPath = ink.layer.path
        ink.layer.shadowColor = CGColor(gray: 0, alpha: 1)
        ink.layer.shadowOpacity = 0.85
        ink.layer.shadowRadius = size * 0.16
        ink.layer.shadowOffset = .zero
    }

    /// The part of the word on the bar: whatever is beyond its edges is pressed flat onto them.
    private func cut(_ s: LensShape, _ some: Range<Int>, _ x0: CGFloat, _ y0: CGFloat, _ k: CGFloat, _ band: CGFloat, _ reach: CGFloat, _ lens: Barrel) -> CGPath {
        let out = CGMutablePath()
        for loop in s.loops[s.marks[some.lowerBound]..<s.marks[some.upperBound]] {
            guard var a = loop.last.map({ CGPoint(x: x0 + $0.x * k, y: y0 + $0.y * k) }) else { continue }
            var begun = false
            func add(_ p: CGPoint) {
                let q = lens(min(max(p.x, -reach), reach), min(max(p.y, -band), band))
                if begun { out.addLine(to: q) } else { out.move(to: q); begun = true }
            }
            for p in loop {
                let b = CGPoint(x: x0 + p.x * k, y: y0 + p.y * k)
                for edge in b.y > a.y ? [-band, band] : [band, -band] where (a.y - edge) * (b.y - edge) < 0 {
                    add(CGPoint(x: a.x + (b.x - a.x) * (edge - a.y) / (b.y - a.y), y: edge))
                }
                add(b)
                a = b
            }
            if begun { out.closeSubpath() }
        }
        return out
    }

    /// The bar, its corners rounded, through the lens.
    private func slab(_ w: CGFloat, _ h: CGFloat, _ lens: Barrel) -> CGPath {
        let p = CGMutablePath(), r = min(h * 0.34, w), n = 24
        var pts: [CGPoint] = []
        for (cx, cy, a0) in [(w - r, h - r, 0.0), (-w + r, h - r, 0.5), (-w + r, -h + r, 1.0), (w - r, -h + r, 1.5)] as [(CGFloat, CGFloat, Double)] {
            for i in 0...10 { let a = (a0 + Double(i) / 20) * .pi; pts.append(CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))) }
            if cy > 0, a0 == 0 { for i in 1..<n { pts.append(CGPoint(x: (w - r) * (1 - 2 * CGFloat(i) / CGFloat(n)), y: h)) } }
            if a0 == 1 { for i in 1..<n { pts.append(CGPoint(x: (w - r) * (-1 + 2 * CGFloat(i) / CGFloat(n)), y: -h)) } }
        }
        p.addLines(between: pts.map { lens($0.x, $0.y) })
        p.closeSubpath()
        return p
    }

    private func drop(_ i: Int) {
        for n in (under[i] ?? []) + (over[i] ?? []) + (fringe[i] ?? []).flatMap({ [$0.0, $0.1] }) { n.layer.shadowPath = nil; n.layer.shadowOpacity = 0; n.layer.removeFromSuperlayer(); spare.append(n) }
        under[i] = nil; over[i] = nil; fringe[i] = nil
    }

    private func clear() {
        for i in [bar, ground, sparks, lit, now] { i.opacity(0) }
        for i in under.keys { drop(i) }
    }
}

// MARK: - Stack

/// A centred stack: the line being sung is built word by word, large, and the lines before it step
/// up, smaller and quieter each time. Each word lights up letter by letter; a held one swells in a slow
/// wave with its light behind it. The chorus fills the screen and stays lit. In a break the line leaves
/// and three dots count the next one in; when the song is over its last lines close up into one stack.
final class StackLyricScene: LyricScene {
    private struct Word {
        var shape: TypeShape
        var start: Double, voice: LyricsFeel.Voice
        /// From where its row starts to be read, in cap heights; `icon` is drawn first, `lead` before it.
        var x: CGFloat, width: CGFloat, lead: CGFloat
        var row: Int
        var icon: LyricsIcons.Glyph?
    }
    private final class Block {
        let line: TypeLine, leading: CGFloat
        var words: [Word] = []
        var rows: [(start: Double, width: CGFloat)] = []
        /// The capitals' height while it's being sung, and how far below the middle it then sits.
        var size: CGFloat = 0, drop: CGFloat = 0
        /// The colour behind its held words.
        var glows: [Int: (image: CGImage, box: CGRect)?] = [:]
        init(_ l: TypeLine) { line = l; leading = l.chorus ? 1.46 : 1.52 }
    }
    /// A word on the stage: in one piece, or letter by letter while it's being sung.
    private final class Cast {
        let word: Ink, icon: Ink?, halos: [Halo]
        var letters: [Ink] = [], glow: CALayer?
        init(_ w: Ink, _ i: Ink?, _ h: [Halo]) { word = w; icon = i; halos = h }
    }

    private var blocks: [Block] = []
    private var casts: [Int: [Cast]] = [:]
    private var spare: [Ink] = []
    private let box: CGSize, loud: CGSize
    private let clouds = CALayer(), faces = CALayer()
    private let count: LyricsCountIn
    /// An icon beside its word: a little smaller than the capitals, so it weighs no more than a letter.
    private static let iconSize: CGFloat = 0.88, iconGap: CGFloat = 0.30, iconLead: CGFloat = 0.10

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        box = CGSize(width: c.safe.width * 0.94, height: c.safe.height * min(0.55 * c.typeScale, 0.66))
        loud = CGSize(width: c.safe.width * 0.97, height: c.safe.height * min(0.82 * c.typeScale, 0.84))
        count = LyricsCountIn(radius: 0.036 * c.unit, color: c.colors.highlight, track: RGBA(c.colors.highlight.r, c.colors.highlight.g, c.colors.highlight.b, 0.28), scale: c.scale, still: c.reduceMotion)
        super.init(track: track, context: c)
        stack(clouds, faces)
        count.layer.position = CGPoint(x: c.safe.midX, y: c.safe.midY)
        root.addSublayer(count.layer)
        blocks = TypeLine.lines(track, TypeSetter(c.font, weight: .bold), chorus: TypeSetter(c.font, weight: .black), feel).map { Block($0) }
        if c.icons { _ = LyricsIcons.glyph("star.fill") }       // the first symbol loads them all
        if let b = blocks.first { lay(b) }
    }

    /// The words over exactly `rows` rows, as even as they go: no word left over on its own.
    private static func even(_ widths: [CGFloat], space: CGFloat, rows: Int) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat])? {
        let n = widths.count
        guard rows > 1, n >= rows else { return nil }
        var sums: [CGFloat] = [0]
        for w in widths { sums.append(sums[sums.count - 1] + w + space) }
        // cost[r][i]: the first i words on r rows, the sum of the rows' squares.
        var cost = [[CGFloat]](repeating: [CGFloat](repeating: .infinity, count: n + 1), count: rows + 1), from = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: rows + 1)
        cost[0][0] = 0
        for r in 1...rows {
            for i in r...n {
                for k in (r - 1)..<i where cost[r - 1][k] < .infinity {
                    let w = sums[i] - sums[k] - space, c = cost[r - 1][k] + w * w
                    if c < cost[r][i] { cost[r][i] = c; from[r][i] = k }
                }
            }
        }
        var ends = [n]
        for r in stride(from: rows, to: 0, by: -1) { ends.insert(from[r][ends[0]], at: 0) }
        var place: [(line: Int, x: CGFloat)] = [], lines: [CGFloat] = []
        for r in 0..<rows {
            for i in ends[r]..<ends[r + 1] { place.append((r, sums[i] - sums[ends[r]])) }
            lines.append(sums[ends[r + 1]] - sums[ends[r]] - space)
        }
        return (place, lines)
    }

    private func lay(_ b: Block) {
        guard b.size == 0 else { return }
        let c = context, box = b.line.chorus ? loud : box, leading = b.leading, space = b.line.space
        let icons = b.line.words.map { w in c.icons ? LyricsIcons.symbol(for: w.text).flatMap { LyricsIcons.glyph($0) } : nil }
        let leads = icons.indices.map { $0 > 0 && icons[$0] != nil ? Self.iconLead : 0 }
        let widths = b.line.words.indices.map { i in leads[i] + max(b.line.words[i].shape.ink.maxX, 0.1) + (icons[i].map { $0.size.width * Self.iconSize + Self.iconGap } ?? 0) }
        // The biggest type that fits, in as few rows as it takes. The chorus fills what there is.
        func tall(_ rows: Int) -> CGFloat { b.line.chorus ? CGFloat(rows) * leading - leading + 1.36 : CGFloat(rows) * leading }
        let most = min((b.line.chorus ? 0.44 : c.isWide ? 0.27 : 0.20) * c.unit * c.typeScale, box.height / tall(1))
        var size = most, set = LyricsText.wrap(widths, space: space, width: box.width / size)
        for _ in 0..<60 {
            if tall(set.lines.count) * size <= box.height, (set.lines.max() ?? 0) * size <= box.width { break }
            size *= 0.94
            set = LyricsText.wrap(widths, space: space, width: box.width / size)
        }
        set = Self.even(widths, space: space, rows: set.lines.count) ?? set
        size = min(b.line.chorus ? min(most, box.height / tall(max(set.lines.count, 1))) : size, box.width / max(set.lines.max() ?? 1, 0.1))
        for (i, w) in b.line.words.enumerated() {
            let p = set.place[i]
            b.words.append(Word(shape: w.shape, start: w.start, voice: w.voice, x: p.x, width: widths[i], lead: leads[i], row: p.line, icon: icons[i]))
            if b.rows.count <= p.line { b.rows.append((w.start, set.lines[p.line])) }
        }
        b.size = size
        // Below the middle, to leave room for the line before it if there's any.
        let high = (CGFloat(b.rows.count) * leading - (leading - 1)) * size
        b.drop = 0.08 * c.safe.height * CGFloat(LyricsEase.smooth(Double((c.safe.height - high - 0.36 * size) / c.safe.height - 0.20) / 0.10))
    }

    /// How far the last word is behind us: a line with a while to wait gets out of the way.
    private func wait(_ j: Int, _ t: Double) -> Double {
        let l = blocks[j].line
        if let r = l.rest { return r.end.isFinite ? LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + 0.6, context.reduceMotion ? 0.6 : 1.1)) : 0 }
        let next = j + 1 < blocks.count ? blocks[j + 1].line.start : .infinity
        // (The chorus stays lit.)
        return next - l.end > 2.6 && !l.chorus ? 0.5 * LyricsEase.smooth(LyricsEase.ramp(t, from: l.end + 1.0, 1.4)) : 0
    }

    override func render(at t: Double) {
        let c = context, u = c.unit, still = c.reduceMotion
        var lo = 0, hi = blocks.count
        while lo < hi { let m = (lo + hi) / 2; if blocks[m].line.start <= t + 0.20 { lo = m + 1 } else { hi = m } }
        ahead(lo)
        guard lo > 0 else { count.pose(nil, at: t); return keep([]) }
        let current = lo - 1
        /// How far line `j` has taken the stage.
        func taken(_ j: Int) -> Double {
            let s = t - blocks[j].line.start + 0.20
            return still ? LyricsEase.smooth(s / 0.2) : Settle.step(s, 12)
        }
        // Over: the last lines, one size, as one stack.
        var close = 0.0, veil = 1.0
        if let r = blocks[current].line.rest, !r.end.isFinite {
            close = LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + 1.6, still ? 1.4 : 2.0))
            if still { veil = abs(2 * close - 1); close = close < 0.5 ? 0 : 1 }
        }
        func small(_ b: Block) -> CGFloat { min(0.050 * u * c.typeScale, b.size * 0.8) }
        var fit: CGFloat = 1
        if close > 0 {
            var tall: CGFloat = 0
            for b in blocks[max(0, current - 3)...current] { lay(b); tall += (CGFloat(b.rows.count) * b.leading + 0.4) * small(b) + 0.028 * u }
            fit = min(1, 0.92 * c.safe.height / tall)
        }

        // From the newest line up: each line's size, and where its middle is above the newest's foot.
        var ids: Set<Int> = [], foot: CGFloat = 0, age = 0.0, quiet = 1.0, focus: CGFloat = 0, left = 1.0, drop: CGFloat = 0, top: CGFloat = 0
        struct Pose { var j: Int, size: CGFloat, foot: CGFloat, high: CGFloat, alpha: Double, age: Double }
        var poses: [Pose] = []
        for j in (max(0, current - 4)...current).reversed() {
            let b = blocks[j]
            lay(b)
            let wait = wait(j, t), gone = b.line.rest != nil
            // Sizes the line steps through as it ages.
            let own = b.size * CGFloat(1 - (still ? 0 : gone ? 0.30 : 0.36) * wait)
            let steps = [own, min(0.046 * u * c.typeScale, b.size * 0.62), min(0.033 * u * c.typeScale, b.size * 0.5), min(0.024 * u * c.typeScale, b.size * 0.4)]
            let n = min(Int(age), 2), f = CGFloat(min(age - Double(n), 1))
            var size = still && age < 1 ? own : steps[n] * pow(steps[n + 1] / steps[n], f)
            let tones = [1 - (gone ? 0 : c.overDesktop ? 0.4 : 1) * wait, c.overDesktop ? 0.82 : 0.56, c.overDesktop ? 0.6 : 0.30, 0.13, 0, 0], m = min(Int(age), 4)
            var alpha = (tones[m] + (tones[m + 1] - tones[m]) * (age - Double(m))) * quiet * (gone ? 1 - wait : 1)      // (what left in a break stays away)
            if close > 0 {
                size *= pow(small(b) * fit / size, CGFloat(close))
                alpha += ([0.95, 0.72, 0.52, 0.34, 0][min(current - j, 4)] - alpha) * close
            }
            let rows = b.rows.reduce(0.0) { $0 + (still ? 1 : $1.start == b.line.start ? 1 : Settle.step(t - $1.start + 0.14, 12)) }
            let high = (CGFloat(rows) * b.leading - (b.leading - 1)) * size
            poses.append(Pose(j: j, size: size, foot: foot, high: high, alpha: alpha * veil, age: age))
            if alpha > 0.05 { top = foot + high }
            let k = taken(j)
            // The eye moves from line to line as each takes over.
            focus += CGFloat(left * k) * (foot + high / 2)
            drop += CGFloat(left * k) * b.drop * CGFloat(j > 0 ? 1 - min(self.wait(j - 1, t) * 2, 1) : 0) * CGFloat(1 - min(wait * 2, 1))
            left *= 1 - k
            if left > 0, j == max(0, current - 4) || j == 0 { focus += CGFloat(left) * (foot + high / 2) }
            foot += (high + (b.leading - 0.55) * size * 0.9 + 0.028 * u) * CGFloat(k)
            age += k
            quiet *= 1 - min(wait * 2, 1)
        }
        let middle = c.safe.midY - drop * CGFloat(1 - close)
        focus += (top / 2 - focus) * CGFloat(close)
        for p in poses where p.alpha > 0.01 {
            let b = blocks[p.j], y = middle + p.foot - focus + (still || b.line.rest == nil ? 0 : 0.10 * c.safe.height * CGFloat(self.wait(p.j, t)))
            let room = p.j == current ? 1 : LyricsEase.smooth(Double((c.safe.maxY - y - p.high - 0.35 * p.size) / (0.04 * u)))
            guard room > 0 else { continue }
            ids.insert(p.j)
            // The chorus stays lit until it's over.
            let tone = b.line.chorus ? c.colors.highlight.mixed(c.colors.text, min(p.age, 1) * (1 - close)) : c.colors.text
            pose(p.j, size: p.size, foot: y, high: p.high, alpha: p.alpha * room, tone: tone, t: t)
        }
        keep(ids)
        count.pose(blocks[current].line.rest.map { LyricsFeel.Rest(start: $0.start, end: $0.end, next: 0) }, at: t, after: 1.5)
    }

    /// One icon or one glow a frame is drawn ahead, so that no line has to draw all of its own.
    private func ahead(_ next: Int) {
        let c = context
        if c.icons, let b = blocks[min(next, blocks.count)..<min(next + 2, blocks.count)].first(where: { $0.size == 0 }) {
            let names = b.line.words.compactMap { LyricsIcons.symbol(for: $0.text) }
            if let n = names.first(where: { !LyricsIcons.isReady($0) }) { _ = LyricsIcons.glyph(n) } else { lay(b) }
        } else if !c.overDesktop, !c.reduceMotion {
            for b in blocks[min(next, blocks.count)..<min(next + 1, blocks.count)] where b.size > 0 {
                if let i = b.words.indices.first(where: { b.words[$0].voice.held > 0.15 && b.glows[$0] == nil }) { _ = glow(b, i); return }
            }
        }
    }

    private func lamp(_ b: Block) -> RGBA { context.colors.highlight(lift: b.line.chorus ? 1 : 0) }

    private func glow(_ b: Block, _ i: Int) -> (image: CGImage, box: CGRect)? {
        if let g = b.glows[i] { return g }
        let g = b.words[i].shape.glow(lamp(b))
        b.glows[i] = .some(g)
        return g
    }

    private func spareInk() -> Ink {
        let i = spare.popLast() ?? Ink(scale: context.scale)
        faces.addSublayer(i.layer)
        return i
    }

    private func pose(_ j: Int, size: CGFloat, foot: CGFloat, high: CGFloat, alpha: Double, tone: RGBA, t: Double) {
        let c = context, b = blocks[j], still = c.reduceMotion, lamp = lamp(b), rtl = b.line.rightToLeft
        if casts[j] == nil {
            func make(_ p: CGPath) -> Ink {
                let i = Ink(scale: c.scale)
                var m = CGAffineTransform(scaleX: b.size, y: b.size)
                i.layer.path = p.copy(using: &m)
                faces.addSublayer(i.layer)
                return i
            }
            casts[j] = b.words.map { w in
                // Over a desktop, each word's cloud (and its icon's) lies under all the words.
                let dark = !c.overDesktop ? [] : [w.shape] + (w.icon.map { [TypeShape(path: $0.path, advance: 0, boxes: [CGRect(origin: .zero, size: $0.size)])] } ?? [])
                return Cast(make(w.shape.path), w.icon.map { make($0.path) }, dark.compactMap { Halo($0, on: clouds) })
            }
        }
        guard let made = casts[j] else { return }
        let k = size / b.size, wide = (b.line.chorus ? loud : box).width
        for r in b.rows.indices {
            // A held word swells, and the others make room for it.
            let slack = max(wide / size - b.rows[r].width, 0)
            func swollen(_ w: Word) -> CGFloat { still ? 0 : min(0.12 * CGFloat(w.voice.swell(t)), slack / w.width) }
            // The row is centred on what has landed of it, so it slides over for each new word.
            var have: CGFloat = 0, reach: CGFloat = 0, soon: CGFloat = 0, more: CGFloat = 0
            for w in b.words where w.row == r {
                let s = still ? 1 : Settle.step(t - w.start + 0.10, 15)
                more += w.width * swollen(w)
                let edge = w.x + w.width + more
                have += (edge - reach) * CGFloat(s)
                soon += (edge - reach) * CGFloat(still ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: w.start - 0.16, 0.14)))
                reach = edge
            }
            // … but never past the edge, when the new word is a long one.
            let lean = max((soon - have / 2) * size - wide / 2, 0)
            let from = rtl ? c.safe.midX + have / 2 * size + lean : c.safe.midX - have / 2 * size - lean
            let y0 = foot + high - size - CGFloat(r) * b.leading * size
            more = 0
            for (i, w) in b.words.enumerated() where w.row == r {
                let grown = 1 + swollen(w), at = w.x + more, since = t - w.start + 0.03
                more += w.width * (grown - 1)
                let cast = made[i], come = LyricsEase.ramp(since, from: 0, still ? 0.25 : 0.10), swell = still ? 0 : w.voice.swell(t)
                // Letter by letter while it's being sung; after that it's one piece.
                let singing = !still && since > 0 && (t < w.voice.end || since < 0.55 || swell > 0.002)
                if come <= 0 { cast.halos.forEach { $0.layer.opacity = 0 } }
                if !singing { rest(cast) }
                cast.word.opacity(singing ? 0 : alpha * come)
                guard come > 0 else { cast.icon?.opacity(0); continue }
                let sung = LyricsEase.smooth(LyricsEase.ramp(t, from: w.voice.end, 0.30)), tint = lamp.mixed(tone, sung)
                // Down the row to where the word's own ink begins, all of it scaled about its middle.
                let mid = from + (rtl ? -1 : 1) * (at + w.width * grown / 2) * size
                func on(_ x: CGFloat) -> CGFloat { mid + (x - w.width / 2) * size * grown }
                func put(_ ink: Ink, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
                    ink.layer.setAffineTransform(CGAffineTransform(scaleX: s, y: s))
                    ink.layer.position = CGPoint(x: x, y: y)
                }
                var x = rtl ? 0 : w.lead
                if let g = w.icon, let l = cast.icon {
                    // Bright while its word is sung, then a shade quieter than it.
                    let pop = still ? 1 : CGFloat(max(0, LyricsEase.spring(since + 0.03, response: 0.34, damping: 0.58))), s = Self.iconSize * pop * grown
                    l.fill(tint)
                    l.opacity(alpha * come * (1 - 0.28 * sung))
                    put(l, on(x + g.size.width * Self.iconSize / 2) - g.size.width / 2 * s * size, y0 + (0.5 - g.size.height / 2 * s + 0.10 * CGFloat(swell)) * size, s * k)
                    x += g.size.width * Self.iconSize + Self.iconGap
                }
                let left = on(x), up = size * grown, y0 = y0 - (grown - 1) * 0.5 * size      // the word's own origin, and its capitals now
                if singing { sing(cast, w, b, x: left, y: y0, size: up, alpha: alpha, tone: tone, lamp: lamp, swell: swell, i, t) } else {
                    cast.word.fill(tint)
                    put(cast.word, left, y0, k * grown)
                }
                for (n, h) in cast.halos.enumerated() {
                    let o = n == 0 ? CGPoint(x: left, y: y0) : cast.icon!.layer.position, s = n == 0 ? up : cast.icon!.layer.affineTransform().a * b.size
                    h.pose(alpha * come) { CGPoint(x: o.x + $0.x * s, y: o.y + $0.y * s) }
                }
            }
        }
    }

    /// A word on its way: its letters come up one after another, and light up one after another as they're sung.
    private func sing(_ cast: Cast, _ w: Word, _ b: Block, x: CGFloat, y: CGFloat, size: CGFloat, alpha: Double, tone: RGBA, lamp: RGBA, swell: Double, _ i: Int, _ t: Double) {
        let c = context, n = w.shape.letters, since = t - w.start + 0.03, lit = w.voice.sung(t) * Double(n), faint = c.overDesktop ? 0.55 : 0.36
        if cast.letters.isEmpty {
            for q in 0..<n {
                let l = spareInk(), m = w.shape.middles[q]
                l.layer.path = w.shape.mapped(q..<q + 1) { CGPoint(x: ($0.x - m) * b.size, y: ($0.y - 0.4) * b.size) }
                cast.letters.append(l)
            }
        }
        let apart = min(0.026, 0.16 / Double(n), 0.5 * (w.voice.end - w.start) / Double(n))
        for (q, l) in cast.letters.enumerated() {
            let s = since - Double(q) * apart, on = LyricsEase.smooth(lit - Double(q))
            // Where the light is just now it's nearly white.
            let spark = on * (1 - LyricsEase.ramp(lit, from: Double(q) + 1, 1.2)), after = LyricsEase.smooth(LyricsEase.ramp(t, from: w.voice.end, 0.30))
            l.fill(c.colors.text.mixed(lamp.mixed(.white, 0.45 * spark), on).mixed(tone, after))
            l.opacity(alpha * LyricsEase.ramp(s, from: 0, 0.09) * (faint + (1 - faint) * on))
            // Held: a slow swell that runs through the letters.
            let wave = swell * sin(t * 2 * .pi * 0.46 - Double(q) * 0.85)
            let grow = CGFloat((0.78 + 0.22 * LyricsEase.spring(max(s, 0), response: 0.30, damping: 0.66)) * (1 + 0.04 * wave)), rise = CGFloat(0.10 * wave - 0.46 * (1 - Settle.land(max(s, 0), 0.30)))
            l.layer.setAffineTransform(CGAffineTransform(scaleX: grow * size / b.size, y: grow * size / b.size))
            l.layer.position = CGPoint(x: x + w.shape.middles[q] * size, y: y + (0.4 + rise) * size)
        }
        // Its light behind it: one small picture, drawn once.
        guard w.voice.held > 0.15, !c.overDesktop, let g = glow(b, i) else { return }
        let light = cast.glow ?? CALayer()
        if cast.glow == nil {
            light.bounds = CGRect(origin: .zero, size: g.box.size)
            light.contents = g.image
            clouds.addSublayer(light)
            cast.glow = light
        }
        let s = size * CGFloat(1 + 0.06 * swell)
        light.opacity = Float(alpha * 0.78 * swell * (0.88 + 0.12 * sin(t * 2 * .pi * 0.46)))
        light.position = CGPoint(x: x + g.box.midX * size, y: y + (g.box.midY + 0.08) * size)
        light.setAffineTransform(CGAffineTransform(scaleX: s, y: s))
    }

    /// The word is in one piece again.
    private func rest(_ cast: Cast) {
        guard !cast.letters.isEmpty else { return }
        for l in cast.letters { l.layer.removeFromSuperlayer() }
        spare += cast.letters
        cast.letters = []
        cast.glow?.removeFromSuperlayer()
        cast.glow = nil
    }

    private func keep(_ ids: Set<Int>) {
        for (j, all) in casts where !ids.contains(j) {
            for i in all { rest(i); i.word.layer.removeFromSuperlayer(); i.icon?.layer.removeFromSuperlayer(); i.halos.forEach { $0.layer.removeFromSuperlayer() } }
            casts[j] = nil
        }
    }
}
