//  LyricsSceneType.swift — the moving-type lyrics styles: Drift, Lens, Stack (LyricScene has the rules).
//
//  All three set type in cap heights: a word's outline is kept with its capitals 1 high, and placed
//  by the size its capitals should be. Every movement is a closed form of the song's time — the sum
//  of one settling step per word — so any moment can be drawn without the ones before it.

import AppKit
import QuartzCore
import CoreText
import simd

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
            let off: Double = log(high[n] / shape)
            var used = 1, row = n
            while from[row] > 0 { used += 1; row = from[row] }
            let score: Double = cost[n] / Double(used) + (off > 0 ? 1.1 : 0.5) * off * off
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

/// The song as one column, set from its reading edge: the line being sung near the top, large and white, the ones to come
/// under it, dimmer and further out of focus the later they are. Light runs through each word as it's sung, and the word
/// rises a little and stays up; the letters of a held one swell in turn, with their light behind them. A new line pulls the
/// column up on a spring, each line a moment after the one above it. The chorus is set a size larger, in the cover's
/// colour. In a break three dots take the line's place, breathe, fill, and go as the words return; when the song is over
/// its last lines come back into focus. Behind it, given a cover: its colours, turning slowly.
///
/// Nothing is drawn twice: every word, and every row in two strengths of blur, is one picture made ahead of its time.
final class StackLyricScene: LyricScene {
    /// Type drawn once, and the box it covers in points, from the baseline at its origin.
    private struct Plate { let image: CGImage, box: CGRect }

    private final class Glyph {
        /// Its middle down the word, and its outline about it.
        let mid: CGFloat, width: CGFloat, path: CGPath
        var face: Plate?, glow: Plate?
        init(_ m: CGFloat, _ w: CGFloat, _ p: CGPath) { mid = m; width = w; path = p }
    }
    private final class Word {
        let start: Double, voice: LyricsFeel.Voice, row: Int
        /// In points from the row's left: the word's own origin, and its icon's.
        let x: CGFloat, width: CGFloat, path: CGPath, icon: (x: CGFloat, size: CGSize, path: CGPath)?
        /// Letter by letter only when it's held.
        let letters: [Glyph]
        var face: Plate?, sign: Plate?
        init(start: Double, voice: LyricsFeel.Voice, row: Int, x: CGFloat, width: CGFloat, path: CGPath, icon: (x: CGFloat, size: CGSize, path: CGPath)?, letters: [Glyph]) {
            self.start = start; self.voice = voice; self.row = row; self.x = x; self.width = width; self.path = path; self.icon = icon; self.letters = letters
        }
    }
    /// A line of the song, or the dots of a break.
    private final class Item {
        let line: TypeLine?, rest: (start: Double, end: Double)?, rightToLeft: Bool
        /// When it takes over.
        let at: Double
        var cap: CGFloat = 0, high: CGFloat = 0, tone = RGBA.white
        var words: [Word] = [], rows: [CGPath] = []
        var soft: [[Plate?]] = [[], []], shade: [Plate?] = []
        init(_ l: TypeLine?, rest r: (start: Double, end: Double)?, rtl: Bool, at t: Double) { line = l; rest = r; rightToLeft = rtl; at = t }
        var isLaid: Bool { cap > 0 }
    }

    /// A picture on the stage: in one piece, or in upright strips where the light's soft edge goes through it.
    private final class Face {
        private final class Strip {
            let layer = CALayer()
            var frame = CGRect.null, part = CGRect(x: 0, y: 0, width: 1, height: 1), alpha = 1.0
        }
        private let plate: Plate, stage: CALayer, scale: CGFloat, under: Bool
        private var strips: [Strip] = [], used = 0
        init(_ p: Plate, on s: CALayer, scale k: CGFloat, under u: Bool = false) { plate = p; stage = s; scale = k; under = u }

        private func piece(_ n: Int, _ frame: CGRect, _ part: CGRect, _ alpha: Double) {
            if n == strips.count {
                let s = Strip()
                s.layer.contents = plate.image
                s.layer.edgeAntialiasingMask = []           // (strips meet on whole pixels)
                if under { stage.insertSublayer(s.layer, at: 0) } else { stage.addSublayer(s.layer) }
                strips.append(s)
            }
            let s = strips[n]
            if s.frame != frame { s.frame = frame; s.layer.frame = frame }
            if s.part != part { s.part = part; s.layer.contentsRect = part }
            let a = alpha < 0.004 ? 0 : min(alpha, 1)
            if s.alpha != a { if (a == 0) != (s.alpha == 0) { s.layer.isHidden = a == 0 }; s.alpha = a; s.layer.opacity = Float(a) }
        }
        private func done(_ n: Int) {
            for i in n..<max(used, n) where strips[i].alpha != 0 { strips[i].alpha = 0; strips[i].layer.isHidden = true; strips[i].layer.opacity = 0 }
            used = n
        }
        /// All of it, its origin at `x`, `y`.
        func pose(_ x: CGFloat, _ y: CGFloat, _ grow: CGFloat = 1, _ alpha: Double) {
            let b = plate.box
            piece(0, CGRect(x: x + b.minX * grow, y: y + b.minY * grow, width: b.width * grow, height: b.height * grow), CGRect(x: 0, y: 0, width: 1, height: 1), alpha)
            done(1)
        }
        /// Lit up to `light` (points past its origin, the way it's read), over a soft edge of `edge`.
        func pose(_ x: CGFloat, _ y: CGFloat, _ grow: CGFloat, light: CGFloat, edge: CGFloat, rtl: Bool, lit: Double, faint: Double) {
            let b = plate.box, way: CGFloat = rtl ? -1 : 1
            if light <= (rtl ? -b.maxX : b.minX) { return pose(x, y, grow, faint) }
            if light - edge >= (rtl ? -b.minX : b.maxX) { return pose(x, y, grow, lit) }
            let left = x + b.minX * grow, right = x + b.maxX * grow, w = right - left, foot = y + b.minY * grow, high = b.height * grow
            let ends = [x + way * (light - edge) * grow, x + way * light * grow], hi = max(ends[0], ends[1])
            let step = max((abs(ends[1] - ends[0]) * scale / 20).rounded(.up), 1) / scale
            var a = (min(ends[0], ends[1]) * scale).rounded() / scale, n = 0
            func add(_ from: CGFloat, _ to: CGFloat, _ alpha: Double) {
                let f = max(from, left), e = min(to, right)
                guard e - f > 0.001 else { return }
                piece(n, CGRect(x: f, y: foot, width: e - f, height: high), CGRect(x: (f - left) / w, y: 0, width: (e - f) / w, height: 1), alpha)
                n += 1
            }
            add(left, a, rtl ? faint : lit)
            while a < min(hi, right) {
                let on = LyricsEase.smooth(Double((light - way * (a + step / 2 - x) / grow) / edge))
                add(a, a + step, faint + (lit - faint) * on)
                a += step
            }
            add(a, right, rtl ? lit : faint)
            done(n)
        }
        func leave() { for s in strips { s.layer.removeFromSuperlayer() } }
    }
    /// An item on the stage.
    private final class Cast {
        let stage = CALayer()
        var faces: [[Face]] = [], signs: [Face?] = [], glows: [[Face]] = [], soft: [[Face?]] = [[], []], shade: [Face?] = []
        var at = CGPoint.zero, size: CGFloat = 1
        func clear() { for f in faces.joined() { f.leave() }; for f in signs { f?.leave() }; for f in glows.joined() { f.leave() }; faces = []; signs = []; glows = [] }
    }

    private var items: [Item] = []
    private var casts: [Int: Cast] = [:]
    private let sheet = CALayer(), dots: [CAShapeLayer], row = CALayer()
    private let ground: Ground?, title: LyricsTitle?
    private let font: CTFont, em: CGFloat = 100, unitCap: CGFloat, space: CGFloat
    /// The capitals of a verse, the column's edge, and how wide it may be.
    private let cap: CGFloat, inset: CGFloat, most: CGFloat
    private let faint: Double
    private var dotsAlpha = -1.0, tidied = -2

    /// In cap heights: from row to row, from line to line besides, how far a sung word rises, the light's soft edge.
    private static let pitch: CGFloat = 1.71, gap: CGFloat = 1.03, rise: CGFloat = 0.08, edge: CGFloat = 1.0
    private static let iconSize: CGFloat = 0.92, iconGap: CGFloat = 0.26
    /// How much the letters blur: the next line, and all the later ones.
    private static let blurs: [CGFloat] = [0.045, 0.095]

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        font = LyricsText.font(c.font, size: em, weight: .bold)
        unitCap = max(CTFontGetCapHeight(font), 1)
        space = LyricsText.outline(" ", font: font).width / unitCap
        cap = (c.isWide ? 0.130 : 0.079) * c.unit * c.typeScale
        inset = (c.isWide ? 0.025 : 0.055) * c.safe.width
        most = c.safe.width - inset - 0.02 * c.safe.width
        ground = c.overDesktop ? nil : c.artwork.flatMap { Ground($0, c) }
        faint = c.overDesktop ? 0.62 : ground != nil ? 0.5 : 0.42
        // (its ground would hide the card the others open with)
        title = ground == nil ? nil : LyricsTitle(c, first: track.lines.first?.start)
        dots = (0..<3).map { _ in CAShapeLayer() }
        super.init(track: track, context: c)
        if let g = ground { root.addSublayer(g.layer) }
        if let t = title { root.addSublayer(t.layer) }
        stack(sheet)
        let d = 0.42 * cap
        for (i, l) in dots.enumerated() {
            l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            l.path = CGPath(ellipseIn: l.bounds, transform: nil)
            l.fillColor = c.colors.text.cg
            l.contentsScale = c.scale
            l.position = CGPoint(x: CGFloat(i - 1) * 1.62 * d, y: 0)
            row.addSublayer(l)
        }
        if c.overDesktop, let p = plate({ let p = CGMutablePath(); for l in dots { p.addEllipse(in: l.frame) }; return p }(), RGBA(0, 0, 0), [(0.30 * cap, 0.85), (0.10 * cap, 0.85)]) {
            let l = CALayer()
            l.contents = p.image; l.frame = p.box; l.opacity = 0.62
            row.insertSublayer(l, at: 0)
        }
        row.isHidden = true
        sheet.addSublayer(row)

        let lines = TypeLine.lines(track, TypeSetter(c.font, weight: .bold), feel)
        for (i, l) in lines.enumerated() {
            // It takes over a little before its first word, in the breath after the last one.
            let before = i > 0 ? max(lines[i - 1].words.last?.voice.end ?? 0, lines[i - 1].end - 0.5) : 0, last = items.last?.at ?? -1
            let at = max(l.start - min(max(l.start - before, 0.14), 0.42), last + 0.001)
            items.append(Item(l, rest: nil, rtl: l.rightToLeft, at: at))
            if let r = l.rest, r.end.isFinite, i + 1 < lines.count { items.append(Item(nil, rest: r, rtl: lines[i + 1].rightToLeft, at: max(r.start + 0.5, at + 0.001))) }
        }
        if c.icons { _ = LyricsIcons.glyph("star.fill") }       // the first symbol loads them all
        for i in items.indices.prefix(2) { lay(items[i]) }
    }

    // MARK: Setting it

    private func lay(_ item: Item) {
        guard !item.isLaid else { return }
        let c = context, tall = c.safe.height
        guard let line = item.line else { item.cap = cap; item.high = (Self.pitch + Self.gap) * cap; return }
        struct Set { var letters: [LyricsText.Letter], width: CGFloat, icon: LyricsIcons.Glyph? }
        let k0 = 1 / unitCap
        let sets = line.words.map { w -> Set in
            let o = LyricsText.outline(w.text, font: font)
            return Set(letters: LyricsText.letters(w.text, font: font), width: max(o.width * k0, 0.1), icon: c.icons ? LyricsIcons.symbol(for: w.text).flatMap { LyricsIcons.glyph($0) } : nil)
        }
        let space = line.space < 0.2 ? line.space : space
        let widths = sets.map { $0.width + ($0.icon.map { $0.size.width * Self.iconSize + Self.iconGap } ?? 0) }
        // The type keeps its size, and the line wraps; only what still doesn't fit is set smaller.
        var cap = cap * (line.chorus ? 1.32 : 1), set = LyricsText.wrap(widths, space: space, width: 1)
        for _ in 0..<60 {
            let measure = min(c.isWide ? most : 14.5 * self.cap * (line.chorus ? 1.15 : 1), most)
            set = LyricsText.wrap(widths, space: space, width: max(measure / cap, min(widths.max() ?? 1, most / cap)))
            if (CGFloat(set.lines.count - 1) * Self.pitch + 1.4) * cap <= 0.90 * tall, (set.lines.max() ?? 0) * cap <= most { break }
            cap *= 0.95
        }
        item.cap = cap
        item.high = (CGFloat(set.lines.count) * Self.pitch + Self.gap) * cap
        // The chorus is in the cover's colour: as much of it as still reads over the ground.
        item.tone = line.chorus ? c.colors.text.mixed(c.colors.highlight, ground != nil ? 0.40 : 0.60) : c.colors.text
        let k = cap * k0, paths = set.lines.map { _ in CGMutablePath() }
        for (i, s) in sets.enumerated() {
            let p = set.place[i], sign = s.icon.map { $0.size.width * Self.iconSize + Self.iconGap } ?? 0, rtl = item.rightToLeft
            let x = snap((rtl ? -(p.x + widths[i]) : p.x + sign) * cap), whole = CGMutablePath(), up = CGAffineTransform(scaleX: k, y: k)
            for l in s.letters { whole.addPath(l.path, transform: up) }
            let icon = s.icon.map { g -> (x: CGFloat, size: CGSize, path: CGPath) in
                let h = Self.iconSize * cap, size = CGSize(width: g.size.width * h, height: g.size.height * h)
                // About its middle, for it to grow from there.
                let path = CGMutablePath()
                path.addPath(g.path, transform: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2).scaledBy(x: h, y: h))
                return (rtl ? x + s.width * cap + Self.iconGap * cap + size.width / 2 : p.x * cap + size.width / 2, size, path)
            }
            let letters = line.words[i].voice.held <= 0.15 ? [] : s.letters.map { l -> Glyph in
                let b = l.path.boundingBoxOfPath, mid = b.midX * k, path = CGMutablePath()
                path.addPath(l.path, transform: CGAffineTransform(translationX: -mid, y: 0).scaledBy(x: k, y: k))
                return Glyph(mid, l.width * k, path)
            }
            item.words.append(Word(start: line.words[i].start, voice: line.words[i].voice, row: p.line, x: x, width: s.width * cap, path: whole, icon: icon, letters: letters))
            paths[p.line].addPath(whole, transform: CGAffineTransform(translationX: x, y: 0))
            if let g = icon { paths[p.line].addPath(g.path, transform: CGAffineTransform(translationX: g.x, y: 0.5 * cap)) }
        }
        item.rows = paths
        item.soft = [paths.map { _ in nil }, paths.map { _ in nil }]
        item.shade = paths.map { _ in nil }
    }

    private func snap(_ x: CGFloat) -> CGFloat { (x * context.scale).rounded() / context.scale }

    /// `path` filled with `color`; or only its blurs, one over another (points, strength), which take fewer pixels.
    private func plate(_ path: CGPath, _ color: RGBA, _ blurs: [(CGFloat, CGFloat)] = []) -> Plate? {
        let ink = path.boundingBoxOfPath
        guard !ink.isNull, ink.width > 0, ink.height > 0 else { return nil }
        let wide = blurs.map(\.0).max() ?? 0, fine = blurs.map(\.0).min() ?? 0
        let unit = blurs.isEmpty ? context.scale : min(context.scale, 2.4 / fine), room = blurs.isEmpty ? 1.5 / unit : 3 * wide
        let x0 = ((ink.minX - room) * unit).rounded(.down), y0 = ((ink.minY - room) * unit).rounded(.down)
        let w = Int(((ink.maxX + room) * unit).rounded(.up) - x0), h = Int(((ink.maxY + room) * unit).rounded(.up) - y0)
        guard w > 0, h > 0, w < 16000, h < 16000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // (what casts the blurs is off to the left of the picture)
        let off = blurs.isEmpty ? 0 : CGFloat(w) * 2
        c.translateBy(x: -x0 - off, y: -y0)
        c.scaleBy(x: unit, y: unit)
        c.setFillColor(color.cg)
        if blurs.isEmpty { c.addPath(path); c.fillPath() }
        for (blur, strong) in blurs {
            c.setShadow(offset: CGSize(width: off, height: 0), blur: 2 * blur * unit, color: RGBA(color.r, color.g, color.b, Double(strong)).cg)
            c.addPath(path); c.fillPath()
        }
        return c.makeImage().map { Plate(image: $0, box: CGRect(x: x0 / unit, y: y0 / unit, width: CGFloat(w) / unit, height: CGFloat(h) / unit)) }
    }
    private func soft(_ i: Item, _ level: Int, _ r: Int) -> Plate? {
        if i.soft[level][r] == nil { i.soft[level][r] = plate(i.rows[r], i.tone, [(Self.blurs[level] * i.cap, 1)]) }
        return i.soft[level][r]
    }
    private func face(_ i: Item, _ w: Word) -> Plate? { if w.face == nil { w.face = plate(w.path, i.tone) }; return w.face }
    private func sign(_ i: Item, _ w: Word) -> Plate? { if w.sign == nil { w.sign = w.icon.flatMap { plate($0.path, i.tone) } }; return w.sign }
    private func face(_ i: Item, _ g: Glyph) -> Plate? { if g.face == nil { g.face = plate(g.path, i.tone) }; return g.face }
    private func glow(_ i: Item, _ g: Glyph) -> Plate? {
        if g.glow == nil { g.glow = plate(g.path, context.colors.highlight(lift: i.line?.chorus == true ? 1 : 0).mixed(.white, ground != nil ? 0.80 : 0.45), [(0.34 * i.cap, 0.85), (0.14 * i.cap, 0.55)]) }
        return g.glow
    }

    /// One picture a frame is made ahead (two before the first words), so that no line has to make all of its own as it comes.
    private func ahead(_ c: Int) {
        for _ in 0..<(c < 0 ? 2 : 1) where !makeOne(c) { return }
    }
    /// The next picture there will be a need for; false when there's nothing left to make.
    private func makeOne(_ c: Int) -> Bool {
        var y = -context.safe.height
        for k in max(c, 0)..<min(max(c, 0) + 9, items.count) where y < 0 {
            let i = items[k]
            if !i.isLaid {
                if context.icons, let l = i.line, let n = l.words.lazy.compactMap({ LyricsIcons.symbol(for: $0.text) }).first(where: { !LyricsIcons.isReady($0) }) { _ = LyricsIcons.glyph(n) } else { lay(i) }
                return true
            }
            if k > c { y += i.high }
            if k > c, !context.overDesktop {
                for level in k > c + 1 ? [1, 0] : [0] where level == 1 || k < c + 4 { if let r = i.rows.indices.first(where: { i.soft[level][$0] == nil }) { _ = soft(i, level, r); return true } }
            }
            guard k <= c + 1 else { continue }
            for w in i.words {
                if w.letters.isEmpty, w.face == nil { _ = face(i, w); return true }
                if w.icon != nil, w.sign == nil { _ = sign(i, w); return true }
                for g in w.letters {
                    if g.face == nil { _ = face(i, g); return true }
                    if g.glow == nil, !context.overDesktop { _ = glow(i, g); return true }
                }
            }
        }
        return false
    }

    // MARK: The column

    /// Down from the top of the safe area to item `k`'s capitals while `c` is being sung (-1: before the first).
    private func place(_ k: Int, _ c: Int) -> CGFloat {
        guard c >= 0 else { return place(k, 0) + 0.30 * context.safe.height }
        let now = items[c], tall = context.safe.height
        lay(now)
        let inked = now.high - (Self.pitch + Self.gap - 1.35) * now.cap
        var y = max(min(0.30 * tall, 0.97 * tall - inked), 0.28 * now.cap)
        // The dots take a line's room only while they're there.
        if k >= c { for i in c..<k where items[i].line != nil || i == c { lay(items[i]); y += items[i].high } } else { for i in k..<c where items[i].line != nil { lay(items[i]); y -= items[i].high } }
        return snap(y)
    }
    /// How many lines `k` is from the one being sung.
    private func rank(_ k: Int, _ c: Int) -> Double {
        guard c >= 0 else { return rank(k, 0) + 1 }
        var n = 0
        if k >= c { for i in c..<k where items[i].line != nil || i == c { n += 1 } } else { for i in k..<c where items[i].line != nil { n -= 1 } }
        return Double(n)
    }

    private static func along(_ v: [Double], _ x: Double) -> Double {
        let i = Int(x), f = x - Double(i)
        return i + 1 < v.count ? v[i] + (v[i + 1] - v[i]) * f : v[v.count - 1]
    }

    override func render(at t: Double) {
        let c = context, still = c.reduceMotion, u = c.unit
        title?.pose(at: t)
        ground?.pose(t, lift: feel.lift(at: t))
        var lo = 0, hi = items.count
        while lo < hi { let m = (lo + hi) / 2; if items[m].at <= t { lo = m + 1 } else { hi = m } }
        let cur = lo - 1
        ahead(cur)
        guard cur >= 0 else { pose(dots: nil, t, .zero, 0); return keep([], cur) }

        // The changes that are still settling: where each line was, and a spring for every one since.
        var base = cur
        // (Nobody sings ten lines a second: a file that says so doesn't get to move them all at once.)
        while base >= 0, cur - base < 24, t - items[base].at < 2.4 { base -= 1 }
        var now = cur, veil = 1.0
        if still {
            // Nothing travels: the column goes out where it was and comes back where it is.
            let s = (t - items[cur].at) / 0.36
            if s < 0.5 { now = cur - 1; veil = LyricsEase.smooth(1 - 2 * s) } else { veil = LyricsEase.smooth(2 * s - 1) }
            base = now
        }
        // Over: the last lines come back into focus, in the middle.
        var close = 0.0, last: [Int: (y: CGFloat, size: CGFloat, alpha: Double)] = [:]
        if cur == items.count - 1, let r = items[cur].line?.rest, !r.end.isFinite {
            close = LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + 1.6, still ? 1.2 : 1.9))
            if still { veil *= abs(2 * close - 1); close = close < 0.5 ? 0 : 1 }
        }
        if close > 0 {
            // As many as fit at one size, no smaller than two thirds of a verse's.
            var tall: CGFloat = 0, k = cur, size = cap
            while k >= 0, last.count < 4 {
                let i = items[k]
                if i.line != nil {
                    lay(i)
                    // (one with a word as wide as the screen can't be set larger than it was)
                    let more = tall + i.high / i.cap, fit = min(size, i.cap, 0.90 * c.safe.height / (more - Self.gap))
                    if !last.isEmpty, fit < 0.66 * cap { break }
                    last[k] = (more, 1, [1, 0.72, 0.52, 0.36][last.count]); tall = more; size = fit
                }
                k -= 1
            }
            let top = (c.safe.height - (tall - Self.gap - Self.pitch + 1) * size) / 2
            for (k, v) in last { last[k] = (top + (tall - v.y) * size, size / items[k].cap, v.alpha) }
        }

        var ids: Set<Int> = [], dotted = false
        let first = max(0, min(now, base) - (close > 0 ? 7 : 3))
        for k in first..<min(max(now, 0) + 8, items.count) {
            let item = items[k]
            var y = place(k, base), a = rank(k, base)
            if now > base {
                for j in (base + 1)...now {
                    let s = t - items[j].at, wait = 0.045 * Double(min(max(k - j + 1, 0), 7))
                    y += (place(k, j) - place(k, j - 1)) * CGFloat(LyricsEase.spring(s - wait, response: 0.62, damping: 0.84))
                    a += (rank(k, j) - rank(k, j - 1)) * Settle.step(s - 0.5 * wait, 9)
                }
            }
            if k > cur, y > c.safe.height { break }
            lay(item)
            guard item.line != nil else {
                if k == now || k == cur { dotted = true; pose(dots: item, t, CGPoint(x: item.rightToLeft ? c.safe.maxX - inset : c.safe.minX + inset, y: c.safe.maxY - y - 0.5 * item.cap), veil) }
                continue
            }
            // Out of focus with every line it is away, sooner once it's been sung.
            var blur = min(a >= 0 ? a : -1.7 * a, 2), alpha = 1.0, size: CGFloat = 1
            let soften = c.overDesktop ? [faint, 0.60, 0.42, 0.20, 0] : [faint, 0.38, 0.31, 0.25, 0.19, 0.13, 0.07, 0], past = c.overDesktop ? [1, 0.42, 0] : [1, 0.20, 0.09, 0]
            var quiet = a >= 0 ? Self.along(soften, a) : Self.along(past, -a)
            if c.overDesktop { blur = 0 }          // nothing blurred reads over a desktop
            if close > 0 {
                let l = last[k]
                y += ((l?.y ?? y) - y) * CGFloat(close); blur *= 1 - close; size += ((l?.size ?? 1) - 1) * CGFloat(close)
                alpha = 1 + ((l?.alpha ?? 0) - 1) * close
                quiet += ((l == nil ? 0 : 1) - quiet) * close
            }
            guard quiet * alpha * veil > 0.004 else { continue }
            // Up from under the edge when the first words come, or come back.
            let enter = now == 0 || base < 0 ? LyricsEase.smooth(LyricsEase.ramp(t, from: items[0].at, 0.5)) : 1
            ids.insert(k)
            pose(k, top: c.safe.maxY - y, size: size, away: a, blur: blur, sharp: alpha * veil * enter, soft: quiet * alpha * veil * enter, u, t)
        }
        if !dotted { pose(dots: nil, t, .zero, 0) }
        keep(ids, cur)
    }

    private func pose(_ k: Int, top: CGFloat, size: CGFloat, away: Double, blur: Double, sharp: Double, soft quiet: Double, _ u: CGFloat, _ t: Double) {
        let c = context, item = items[k], still = c.reduceMotion, rtl = item.rightToLeft, cap = item.cap
        let cast = casts[k] ?? Cast()
        if casts[k] == nil { casts[k] = cast; cast.soft = item.soft.map { $0.map { _ in nil } }; cast.shade = item.rows.map { _ in nil }; sheet.addSublayer(cast.stage) }
        let at = CGPoint(x: snap(rtl ? c.safe.maxX - inset : c.safe.minX + inset), y: top - cap * size)
        if cast.at != at { cast.at = at; cast.stage.position = at }
        if cast.size != size { cast.size = size; cast.stage.setAffineTransform(CGAffineTransform(scaleX: size, y: size)) }
        let up = snap(Self.rise * cap)
        /// Whole inside the safe area, or not there: rows go out as they near its edges.
        func room(_ r: Int) -> Double {
            let cap = cap * size, y = at.y - CGFloat(r) * Self.pitch * cap
            return LyricsEase.smooth(Double(min(c.safe.maxY - y - 1.12 * cap, y - 0.34 * cap - c.safe.minY) / (0.05 * u)) + max(1 - 4 * away.magnitude, 0))
        }
        // In focus: word by word.
        let clear = max(1 - blur, 0)
        if clear > 0.004 {
            if cast.faces.isEmpty {
                for w in item.words {
                    cast.faces.append(w.letters.isEmpty ? [face(item, w)].compactMap { $0.map { Face($0, on: cast.stage, scale: c.scale) } } : w.letters.compactMap { face(item, $0).map { Face($0, on: cast.stage, scale: c.scale) } })
                    cast.signs.append(sign(item, w).map { Face($0, on: cast.stage, scale: c.scale) })
                    cast.glows.append([])
                }
            }
            // A line that's yet to come fades between its two weights; one that's over has all its light.
            let lit = sharp * clear * (away < 0 ? 1 - (1 - quiet / max(sharp, 0.001)) * min(-1.7 * away, 1) : 1), dim = away > 0 ? quiet * clear : lit * faint
            for (i, w) in item.words.enumerated() { sing(cast, item, w, i, lit * room(w.row), dim * room(w.row), up, t) }
        } else if !cast.faces.isEmpty { cast.clear() }
        // Out of focus: row by row, one strength of blur melting into the next.
        let weight = [blur <= 1 ? blur : 2 - blur, max(blur - 1, 0)]
        for r in item.rows.indices {
            let y = -CGFloat(r) * Self.pitch * cap + (away < 0 && !still ? up : 0), out = room(r)
            for l in 0..<2 {
                let a = quiet * weight[l] * out
                if a > 0.004, cast.soft[l][r] == nil { cast.soft[l][r] = soft(item, l, r).map { Face($0, on: cast.stage, scale: c.scale) } }
                cast.soft[l][r]?.pose(0, y, 1, a)
            }
            if c.overDesktop {
                if item.shade[r] == nil { item.shade[r] = plate(item.rows[r], RGBA(0, 0, 0), [(0.30 * cap, 0.85), (0.10 * cap, 0.85)]) }
                if cast.shade[r] == nil { cast.shade[r] = item.shade[r].map { Face($0, on: cast.stage, scale: c.scale, under: true) } }
                cast.shade[r]?.pose(0, y, 1, (away.magnitude < 1 ? 1 - 0.4 * away.magnitude : max(quiet / 0.7, 0)) * min(sharp, 1) * 0.62 * out)
            }
        }
    }

    /// A word of the line in focus: the light goes through it, and it rises.
    private func sing(_ cast: Cast, _ item: Item, _ w: Word, _ i: Int, _ lit: Double, _ dim: Double, _ up: CGFloat, _ t: Double) {
        let still = context.reduceMotion, rtl = item.rightToLeft, y = -CGFloat(w.row) * Self.pitch * item.cap, edge = Self.edge * item.cap, v = w.voice
        let since = t - w.start, sung = v.sung(t), light = CGFloat(sung) * (w.width + edge)
        if let s = cast.signs[i], let g = w.icon {
            // The icon comes on with the word's first letter, with a small bounce.
            let on = LyricsEase.smooth(LyricsEase.ramp(since, from: -0.05, 0.25)), rises = still ? 0 : up * CGFloat(Settle.step(since, 8))
            let hop = still || since <= 0 ? 0 : exp(-5.5 * since) * sin(11 * since)
            s.pose(g.x, y + 0.5 * item.cap + rises, CGFloat(1 + 0.22 * hop), dim + (lit - dim) * on)
        }
        guard !w.letters.isEmpty else {
            if still { for f in cast.faces[i] { f.pose(w.x, y, 1, dim + (lit - dim) * LyricsEase.smooth(LyricsEase.ramp(since, from: -0.05, 0.3))) }; return }
            for f in cast.faces[i] { f.pose(w.x, y + up * CGFloat(Settle.step(since, 8)), 1, light: rtl ? light - w.width : light, edge: edge, rtl: rtl, lit: lit, faint: dim) }
            return
        }
        // Held: its letters swell one after another as the light reaches them, and settle. (Without motion they only light up.)
        let d = max(v.end - v.start, 0.1), n = Double(w.letters.count), hum = v.swell(t)
        let waves = w.letters.indices.map { q -> Double in
            let mid = v.start + 0.92 * d * (Double(q) + 0.5) / n, from = max(v.start, mid - max(0.30 * d, 0.25)), rise = max(mid - from, 0.18)
            return v.held * LyricsEase.smooth(LyricsEase.ramp(t, from: from, rise)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: from + rise + 0.05 * d, max(0.45 * d, 0.5))))
        }
        let size = w.letters.count == 1 ? 0.07 : 0.15, grows = waves.map { CGFloat(still ? 1 : 1 + size * $0 + 0.02 * hum) }
        // They make room for each other, about the word's middle and never past the edge.
        let extra = zip(grows, w.letters).map { ($0 - 1) * $1.width }, total = extra.reduce(0, +)
        let give = max(min(total / 2, 0.10 * item.cap), total - (most - (rtl ? -w.x : w.x + w.width))), x = w.x - (rtl ? total - give : give)
        var before: CGFloat = 0
        if hum > 0.004, !context.overDesktop, cast.glows[i].isEmpty { cast.glows[i] = w.letters.compactMap { glow(item, $0).map { Face($0, on: cast.stage, scale: context.scale, under: true) } } }
        for (q, g) in w.letters.enumerated() where q < cast.faces[i].count {
            let far = rtl ? w.width - g.mid : g.mid, on = LyricsEase.smooth(Double((light - far) / edge) + 0.5)
            let at = still ? CGPoint(x: x + g.mid, y: y) : CGPoint(x: x + (rtl ? total - before - extra[q] / 2 : before + extra[q] / 2) + g.mid, y: y + up * CGFloat(Settle.step(t - v.start - 0.92 * d * Double(q) / n, 8)) - (grows[q] - 1) * 0.36 * item.cap + CGFloat(0.05 * waves[q]) * item.cap)
            before += extra[q]
            if still { cast.faces[i][q].pose(at.x, at.y, 1, dim + (lit - dim) * on) } else { cast.faces[i][q].pose(at.x, at.y, grows[q], light: light - far, edge: edge, rtl: rtl, lit: lit, faint: dim) }
            if q < cast.glows[i].count { cast.glows[i][q].pose(at.x, at.y, grows[q], lit * min(0.62 * waves[q] + 0.34 * hum * on, 1)) }
        }
    }

    /// Three dots where the next line will be: they breathe together, fill one after another, swell and are gone.
    private func pose(dots item: Item?, _ t: Double, _ at: CGPoint, _ veil: Double) {
        var a = 0.0
        if let i = item, let r = i.rest { a = veil * LyricsEase.smooth(LyricsEase.ramp(t, from: i.at + 0.1, 0.6)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.48, 0.26))) }
        if a != dotsAlpha { dotsAlpha = a; row.isHidden = a <= 0.004 }
        guard a > 0.004, let i = item, let r = i.rest else { return }
        let still = context.reduceMotion, from = i.at + 0.7, k = (t - from) / max(r.end - 1.05 - from, 0.5) * 3, d = dots[0].bounds.width
        let swell = LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 1.05, 0.5)), go = LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.52, 0.32))
        let s = CGFloat(still ? 1 : (0.7 + 0.3 * LyricsEase.spring(t - i.at - 0.1, response: 0.5, damping: 0.8)) * (1 + 0.07 * sin((t - i.at) * 2 * .pi / 3.6) * (1 - swell) + 0.30 * swell) * (1 - 0.75 * go))
        row.position = CGPoint(x: at.x + (i.rightToLeft ? -1 : 1) * 2.12 * d, y: at.y)
        row.setAffineTransform(CGAffineTransform(scaleX: i.rightToLeft ? -s : s, y: s))
        if let l = row.sublayers?.first, l !== dots[0] { l.opacity = Float(0.62 * a) }
        for (n, l) in dots.enumerated() { l.opacity = Float(a * (0.28 + 0.72 * LyricsEase.smooth(k - Double(n)))) }
    }

    private func keep(_ ids: Set<Int>, _ cur: Int) {
        for (k, c) in casts where !ids.contains(k) {
            c.stage.removeFromSuperlayer()
            casts[k] = nil
        }
        // The pictures of lines long gone, or far ahead after a jump back, go too.
        guard cur != tidied else { return }
        tidied = cur
        for (k, i) in items.enumerated() where i.isLaid && !ids.contains(k) && (k < cur - 1 || k > cur + 8) {
            for w in i.words { w.face = nil; w.sign = nil; for g in w.letters { g.face = nil; g.glow = nil } }
            i.soft = i.soft.map { $0.map { _ in nil } }; i.shade = i.shade.map { _ in nil }
        }
    }

    // MARK: Behind it

    /// The cover's colours: a picture of 64 points a side with all its shapes blurred out of it, drawn once, laid over itself
    /// three times and turned slowly. It has its shade in it, more where it's bright, so the words always read.
    private final class Ground {
        let layer = CALayer()
        private let sheets: [CALayer], size: CGSize, still: Bool
        private var at = -1.0, light = -1.0

        init?(_ art: CGImage, _ c: LyricSceneContext) {
            size = c.size; still = c.reduceMotion
            guard let (whole, spot) = Self.melted(art) else { return nil }
            sheets = [whole, spot, spot].map { let l = CALayer(); l.contents = $0; return l }
            layer.frame = CGRect(origin: .zero, size: c.size)
            layer.backgroundColor = CGColor(gray: 0, alpha: 1)
            layer.masksToBounds = true
            let far = hypot(size.width, size.height)
            for (l, s) in zip(sheets, [1.16 * far, 1.30 * far, 1.05 * far]) { l.bounds = CGRect(x: 0, y: 0, width: s, height: s); layer.addSublayer(l) }
        }

        func pose(_ t: Double, lift: Double) {
            // Twenty steps a second are plenty for something with no edges, and the screen rests in between.
            let t = still ? 0 : (max(t, 0) * 20).rounded(.down) / 20, light = 0.80 + 0.20 * lift
            if abs(light - self.light) > 0.002 { self.light = light; for l in sheets { l.opacity = Float(light) } }
            guard t != at else { return }
            at = t
            let far = Double(hypot(size.width, size.height)), m = CGPoint(x: size.width / 2, y: size.height / 2)
            func turn(_ l: CALayer, _ a: Double, _ r: Double, _ b: Double) {
                l.position = CGPoint(x: m.x + CGFloat(cos(b) * r * far), y: m.y + CGFloat(sin(b) * r * far))
                l.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(a)))
            }
            turn(sheets[0], 0.35 + t * 2 * .pi / 150, 0.05, t * 2 * .pi / 90)
            turn(sheets[1], 2.4 - t * 2 * .pi / 110, 0.34, 0.6 + t * 2 * .pi / 130)
            turn(sheets[2], 4.3 + t * 2 * .pi / 80, 0.38, 3.6 - t * 2 * .pi / 100)
        }

        /// The cover without its shapes, and the same as a round spot that fades out at its edge.
        private static func melted(_ art: CGImage) -> (CGImage, CGImage)? {
            let n = 64, info = CGImageAlphaInfo.premultipliedLast.rawValue, space = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: info) else { return nil }
            c.interpolationQuality = .high
            c.draw(art, in: CGRect(x: 0, y: 0, width: n, height: n))
            guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var px = (0..<n * n).map { SIMD3<Float>(Float(p[$0 * 4]), Float(p[$0 * 4 + 1]), Float(p[$0 * 4 + 2])) / 255 }
            let sigma: Float = 5, reach = 14, w = (-reach...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }, sum = w.reduce(0, +)
            for stride in [(1, n), (n, 1)] {
                let from = px
                for i in 0..<n { for j in 0..<n {
                    var v = SIMD3<Float>()
                    for k in -reach...reach {
                        let near = min(max(j + k, 0), n - 1) * stride.0 + i * stride.1, part: SIMD3<Float> = from[near] * w[k + reach]
                        v += part
                    }
                    px[j * stride.0 + i * stride.1] = v / sum
                } }
            }
            let weigh = SIMD3<Float>(0.2126, 0.7152, 0.0722)
            func image(_ fade: (Int, Int) -> Float) -> CGImage? {
                for y in 0..<n { for x in 0..<n {
                    var v = px[y * n + x]
                    let l = (v * weigh).sum()
                    // Blurring greys it: its colour back, then the shade.
                    v = simd_clamp(SIMD3(repeating: l) + (v - SIMD3(repeating: l)) * 1.5, SIMD3(repeating: 0), SIMD3(repeating: 1)) * (0.90 - 0.44 * l)
                    let a = fade(x, y), i = (y * n + x) * 4
                    for k in 0..<3 { p[i + k] = UInt8(v[k] * a * 255 + 0.5) }
                    p[i + 3] = UInt8(a * 255 + 0.5)
                } }
                return c.makeImage()
            }
            let half = Float(n - 1) / 2
            guard let whole = image({ _, _ in 1 }), let spot = image({ x, y in
                let r = min(hypotf(Float(x) - half, Float(y) - half) / half, 1), k = 1 - r
                return k * k * (3 - 2 * k)
            }) else { return nil }
            return (whole, spot)
        }
    }
}
