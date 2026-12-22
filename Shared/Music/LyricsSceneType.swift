//  LyricsSceneType.swift — what is shared by the moving-type lyrics styles: Drift, Lens, Stack (LyricScene has
//  the rules).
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

enum Settle {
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

extension LyricScene {
    /// Sheets over the whole scene, back to front. (`zPosition` would be ignored by `render(in:)`.)
    func stack(_ sheets: CALayer...) {
        for l in sheets { l.frame = root.bounds; root.addSublayer(l) }
    }
}

/// How far a break has opened (0…1): up once it has begun, back down as the next line comes. Long enough to go
/// somewhere and come back in the shortest one.
struct Pause {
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
final class Halo {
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
final class Ink {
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
