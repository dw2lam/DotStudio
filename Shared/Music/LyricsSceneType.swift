//  LyricsSceneType.swift — the moving-type lyrics styles: Drift, Lens, Stack (LyricScene has the rules).
//
//  All three set type in cap heights: a word's outline is kept with its capitals 1 high, and placed
//  by the size its capitals should be. Every movement is a closed form of the song's time — the sum
//  of one settling step per word — so any moment can be drawn without the ones before it.

import AppKit
import QuartzCore
import CoreText

// MARK: - Setting type

/// A word's outline, its capitals 1 high, baseline at y 0.
final class TypeShape {
    enum Op: UInt8 { case move, line, quad, cubic, close }
    let path: CGPath
    private(set) var ops: [Op] = []
    private(set) var pts: [CGPoint] = []
    let advance: CGFloat
    /// The ink's box, and each glyph's.
    let ink: CGRect
    let boxes: [CGRect]
    fileprivate var made: (image: CGImage, box: CGRect)?

    init(path: CGPath, advance: CGFloat, boxes: [CGRect]) {
        self.path = path; self.advance = advance; self.boxes = boxes
        ink = boxes.reduce(CGRect.null) { $0.union($1) }
        path.applyWithBlock { e in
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

    /// The outline with every point moved.
    func mapped(_ f: (CGPoint) -> CGPoint) -> CGPath {
        let out = CGMutablePath()
        var i = 0
        for o in ops {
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
}

extension TypeShape {
    /// A soft dark cloud in the word's shape, for type that floats over a desktop, and the box it
    /// covers (in cap heights). Drawn once and then only moved: far cheaper than a live shadow.
    func halo() -> (image: CGImage, box: CGRect)? {
        if let made { return made }
        let unit = min(40, 900 / max(ink.width, 1)), room: CGFloat = 0.75, box = ink.insetBy(dx: -room, dy: -room)
        let w = Int(box.width * unit), h = Int(box.height * unit)
        guard !ink.isEmpty, w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var m = CGAffineTransform(a: unit, b: 0, c: 0, d: unit, tx: -box.minX * unit - CGFloat(w) * 2, ty: -box.minY * unit)
        guard let p = path.copy(using: &m) else { return nil }
        // Only the shadows fall on the bitmap; what casts them is off to its left.
        for (blur, dark) in [(0.60, 0.80), (0.22, 0.75)] as [(CGFloat, CGFloat)] {
            c.setShadow(offset: CGSize(width: w * 2, height: 0), blur: blur * unit, color: CGColor(gray: 0, alpha: dark))
            c.addPath(p); c.fillPath()
        }
        made = c.makeImage().map { ($0, box) }
        return made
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
        let path = CGMutablePath(), k = 1 / cap
        var boxes: [CGRect] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            let f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &pos)
            for i in 0..<n {
                var m = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: pos[i].x * k, ty: pos[i].y * k)
                guard let p = CTFontCreatePathForGlyph(f, glyphs[i], &m), !p.isEmpty else { continue }
                path.addPath(p)
                boxes.append(p.boundingBoxOfPath)
            }
        }
        let t = TypeShape(path: path, advance: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * k, boxes: boxes)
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
    }
    var words: [Word]
    /// The space between words, in cap heights: next to none where the script has none.
    var space: CGFloat
    var start: Double { words[0].start }
    var end: Double
    var rightToLeft: Bool

    static func lines(_ track: LyricsTrack, _ setter: TypeSetter) -> [TypeLine] {
        track.lines.compactMap { l in
            var joined = false
            let ws = l.words.flatMap { w -> [Word] in
                let parts = pieces(w.text)
                if parts.count > 1 { joined = true }
                let total = Double(max(parts.reduce(0) { $0 + $1.count }, 1))
                var t = w.start
                return parts.map { p in
                    let d = (w.end - w.start) * Double(p.count) / total
                    defer { t += d }
                    return Word(text: p, shape: setter.shape(p), start: t, end: t + d)
                }
            }.filter { !$0.shape.boxes.isEmpty }
            guard let last = ws.last else { return nil }
            return TypeLine(words: ws, space: joined ? 0.10 : 0.42, end: max(last.end, min(l.end, last.end + 0.5)), rightToLeft: ws.contains { w in
                w.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) }
            })
        }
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
    private var color: RGBA?
    private var alpha = 1.0
    init(scale: CGFloat) { layer.contentsScale = scale; layer.fillColor = nil }
    func fill(_ c: RGBA) { if c != color { color = c; layer.fillColor = c.cg } }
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
/// turned a little, and the wall always leans away towards what has been sung. The letters stand off
/// the wall, dust hangs in the space around it, and a line's biggest word sends its outline back out.
final class DriftLyricScene: LyricScene {
    private struct Word {
        var shape: TypeShape
        var start: Double, end: Double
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
        /// The word that rings, and how long the camera takes to get here.
        var hero = -1
        var hinge = CGPoint.zero
        var first: Int
    }
    /// Where the camera heads from time `t`.
    private struct Key {
        var t: Double, rate: Double, travel: Double
        var x: Double, y: Double, roll: Double, leanX: Double, leanY: Double, zoom: Double
    }

    private var blocks: [Block] = []
    private var keys: [Key] = []
    /// A word's face, the sides of its letters, its ring if it has one, its cloud over a desktop.
    private struct Letters { var face: Ink, side: Ink, rings: [Ink], halo: Halo? }
    private var inks: [Int: Letters] = [:]
    private var spare: [Ink] = []
    /// Each speck: where it hangs (x and y repeat every `reach`), its size; near, middle and far.
    private var dust: [(at: SIMD3<Double>, size: Double, depth: Int)] = []
    private var motes: [Ink] = []
    private let back = CALayer(), clouds = CALayer(), sides = CALayer(), faces = CALayer(), ringing = CALayer()
    private let reach: Double
    private let distance: CGFloat
    private let phase: (Double, Double, Double)

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        distance = max(c.unit, min(c.safe.width, 2.4 * c.unit) * 0.72, min(c.safe.height, 2.6 * c.unit) * 0.9)
        reach = Double(max(c.size.width, c.size.height)) * 2.6
        var seed = LyricsSeed(c.seed, 1)
        phase = (seed.range(0, 6.28), seed.range(0, 6.28), seed.range(0, 6.28))
        super.init(track: track, context: c)
        stack(back, clouds, ringing, sides, faces)
        compose()
        direct()
        guard !c.overDesktop, !keys.isEmpty else { return }
        for _ in 0..<210 {
            let z = seed.range(-1.5, 0.42)
            dust.append((SIMD3(seed.next() * reach, seed.next() * reach, z * Double(distance)), seed.range(0.0014, 0.0034) * Double(c.unit), z > 0.05 ? 0 : z > -0.7 ? 1 : 2))
        }
        for a in [0.40, 0.75, 0.45] {
            let i = Ink(scale: c.scale)
            i.layer.frame = root.bounds
            i.fill(c.colors.secondary.mixed(c.colors.highlight, 0.35))
            i.opacity(a)
            back.addSublayer(i.layer)
            motes.append(i)
        }
    }

    // MARK: Layout

    private func compose() {
        let c = context, u = c.unit
        let setter = TypeSetter(c.font, weight: .heavy)
        let fill = CGSize(width: min(0.70 * c.typeScale, 0.86) * c.safe.width, height: min(0.55 * c.typeScale, 0.80) * c.safe.height)
        // A very wide screen takes blocks of a readable shape, side by side.
        let box = CGSize(width: min(fill.width, fill.height * (c.isWide ? 4.2 : 2.6)), height: min(fill.height, fill.width * 1.25))
        let wide = c.safe.width / c.safe.height
        let ways: [CGFloat] = wide > 2.4 ? [0, -12, 14, -20, 8] : wide < 0.9 ? [-90, -78, -102, -86] : [-90, -52, -104, -18, -78, -122, -36]
        var seed = LyricsSeed(c.seed, 2), way = Int(seed.next() * Double(ways.count)), count = 0
        for line in TypeLine.lines(track, setter) {
            let (words, size) = Self.block(line, box: box, tallest: 0.30 * u * c.typeScale)
            var b = Block(words: words, size: size, start: line.start, end: line.end, first: count)
            count += words.count
            if let big = words.indices.max(by: { Double(words[$0].size) * (words[$0].end - words[$0].start) < Double(words[$1].size) * (words[$1].end - words[$1].start) }), words[big].end - words[big].start > 0.24 { b.hero = big }
            if let last = blocks.last {
                blocks[blocks.count - 1].left = max(last.words[last.words.count - 1].start + 0.14, line.start - 0.85)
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
            return Word(shape: ws[p.word].shape, start: ws[p.word].start, end: ws[p.word].end, at: at, size: s,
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
                let part = still ? 0 : 0.42, sx = ink.midX * part, sy = ink.midY * part
                let share = max(ink.width / b.size.width, ink.height / b.size.height)
                let zoom = still ? 1 : 1 + 0.24 * Double(1 - min(share, 1))
                var t = w.start - 0.16, rate = 3.4
                if i == 0, k > 0 {
                    t = blocks[k - 1].left
                    rate = min(max(5 / max(w.start - t + 0.12, 0.1), 4.2), 16)
                }
                t = max(t, keys.last?.t ?? -.infinity)
                keys.append(Key(t: t, rate: rate, travel: i == 0 && k > 0 && !still ? (k % 2 == 0 ? 1 : -1) : 0, x: Double(b.center.x + sx * co - sy * si + dir.x * back), y: Double(b.center.y + sx * si + sy * co + dir.y * back), roll: roll,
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
        guard !context.reduceMotion else { return k }
        k.zoom *= back
        k.leanX += 0.075 * sin(t * 0.31 + phase.0); k.leanY += 0.055 * sin(t * 0.23 + phase.1)
        k.roll += 0.016 * sin(t * 0.19 + phase.2)
        k.x += Double(context.unit) * 0.012 * sin(t * 0.27 + phase.1); k.y += Double(context.unit) * 0.010 * sin(t * 0.35 + phase.2)
        k.zoom *= 1 + 0.022 * sin(t * 0.21 + phase.0)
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

    private func view(_ k: Key, _ b: Block, scale: Double, center: CGPoint, lift: Double) -> View {
        let D = Double(distance), tilt = hypot(k.leanX, k.leanY)
        let ux = tilt > 1e-6 ? k.leanX / tilt : 1, uy = tilt > 1e-6 ? k.leanY / tilt : 0, ct = cos(tilt), st = sin(tilt)
        // Block → wall → turned to the camera.
        let r = Double(b.angle) - k.roll, cr = cos(r) * scale, sr = sin(r) * scale
        let ox = Double(center.x) - k.x, oy = Double(center.y) - k.y, c = cos(k.roll), s = sin(k.roll)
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
        let cam = camera(t)
        if !dust.isEmpty { drift(cam, t) }
        guard lo > 0 else { return keep([]) }
        let current = lo - 1, c = context, u = c.unit, still = c.reduceMotion

        struct Shown { var word: Word, id: Int, block: Int, view: View, root: View, ring: [(view: View, alpha: Double)], landed: Bool, hold: Double, alpha: Double, color: RGBA }
        var shown: [Shown] = []
        var over = (l: 0.0, r: 0.0, b: 0.0, t: 0.0)
        // Each line shrinks into the point where it meets the one after it, and takes all before it along:
        // they recede for good and never run into each other.
        var pull = CGAffineTransform.identity
        let dim = c.overDesktop ? 0.78 : 0.48          // a quiet line still has to read over a desktop
        for j in (max(0, current - 4)...min(current + 1, blocks.count - 1)).reversed() {
            let b = blocks[j]
            // How far into the past the line is: 1 for each line since.
            var age = 0.0
            for n in (j + 1)..<max(j + 1, current + 2) where n < blocks.count { age += LyricsEase.smooth(LyricsEase.ramp(t, from: still ? blocks[n].start - 0.2 : blocks[n - 1].left, still ? 0.2 : 0.9)) }
            let held = 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: b.left + 0.05, 0.55))
            var fade = still ? 1 - min(age, 1) : age < 1 ? 1 - (1 - dim) * age : dim * pow(max(0, 1 - (age - 1) / 2.6), 1.6)
            if j < current + 1, !still, b.left < .infinity {
                // Small enough for what's left of the screen beside the next line.
                let small = min(0.54, 0.25 * c.safe.height / b.size.height, 0.32 * c.safe.width / b.size.width)
                let s = 1 - (1 - small) * CGFloat(min(age, 1)), h = b.hinge
                pull = CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: h.x * (1 - s), ty: h.y * (1 - s)).concatenating(pull)
            }
            // A long wait: it stays, quietly.
            let next = j + 1 < blocks.count ? blocks[j + 1].start : .infinity
            if next - b.end > 3 { fade *= 1 - 0.55 * LyricsEase.smooth(LyricsEase.ramp(t, from: b.end + 1.6, 2.4)) }
            guard fade > 0.01 else { continue }
            let wall = view(cam, b, scale: Double(pull.a), center: b.center.applying(pull), lift: 0)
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
                let down = still ? 1 : Settle.land(since, 0.27)
                let sung = LyricsEase.smooth(LyricsEase.ramp(t, from: max(w.end, w.start + 0.16), 0.32))
                let D = Double(distance), center = b.center.applying(pull), scale = Double(pull.a)
                // A long note leans out of the wall while it's held.
                let long = w.end - w.start, swell = !still && long > 0.5 ? pow(sin(.pi * LyricsEase.ramp(t, from: w.start + 0.1, long + 0.5)), 2) * min(long, 2) * 0.024 * held : 0
                let lift = 0.24 * (1 - down) + swell, thick = still ? 0 : 0.24 * Double(w.size) * scale * (1 - LyricsEase.clamp(age))
                let v = view(cam, b, scale: scale, center: center, lift: lift * D + thick)
                var rings: [(view: View, alpha: Double)] = []
                if i == b.hero, !still {
                    for n in 0..<2 {
                        let s = LyricsEase.ramp(since, from: 0.06 + 0.10 * Double(n), 0.85)
                        let a = s > 0 && s < 1 ? (1 - s) * (1 - s) * (0.95 - 0.35 * Double(n)) * fade : 0
                        rings.append((a > 0 ? view(cam, b, scale: scale, center: center, lift: thick + D * 0.34 * LyricsEase.outCubic(s)) : v, a))
                    }
                }
                shown.append(Shown(word: w, id: b.first + i, block: j, view: v, root: thick > 0.5 ? view(cam, b, scale: scale, center: center, lift: lift * D) : v, ring: rings, landed: since > 0.27 || still, hold: hold, alpha: fade * LyricsEase.clamp(since / (still ? 0.25 : 0.08)),
                                   color: c.colors.highlight.mixed(c.colors.text, sung)))
            }
        }
        // The line being sung stays on the screen whatever the camera does.
        let k = min(1, Double(c.safe.width) / (Double(c.safe.width) + over.l + over.r), Double(c.safe.height) / (Double(c.safe.height) + over.b + over.t))
        func past(_ o: Double, _ size: CGFloat) -> Double { max((Double(size) / 2 + o) * k - Double(size) / 2, 0) }
        let shift = CGPoint(x: past(over.l, c.safe.width) - past(over.r, c.safe.width), y: past(over.b, c.safe.height) - past(over.t, c.safe.height))
        let mid = CGPoint(x: c.safe.midX, y: c.safe.midY)
        if k < 1 || shift != .zero { for n in shown.indices {
            shown[n].view = shown[n].view.fitted(k, about: mid, by: shift)
            shown[n].root = shown[n].root.fitted(k, about: mid, by: shift)
            for m in shown[n].ring.indices { shown[n].ring[m].view = shown[n].ring[m].view.fitted(k, about: mid, by: shift) }
        } }

        // A line on its way out is gone by the time it reaches the edge, and goes as one.
        var rooms: [Int: CGFloat] = [:]
        for s in shown where s.hold < 1 && s.landed {
            let box = (s.view.box(s.word.ink) ?? .infinite).union(s.root.box(s.word.ink) ?? .infinite)
            let room = min(box.minX - c.safe.minX, c.safe.maxX - box.maxX, box.minY - c.safe.minY, c.safe.maxY - box.maxY)
            rooms[s.block] = min(rooms[s.block] ?? .infinity, room)
        }

        var ids: Set<Int> = []
        for s in shown {
            var v = s.view, foot = s.root, alpha = s.alpha
            if s.hold < 1, s.landed, let room = rooms[s.block] {
                alpha *= max(LyricsEase.smooth(Double(room / (0.025 * u))), LyricsEase.smooth((s.hold - 0.55) / 0.35))
            }
            let firm = s.landed ? LyricsEase.smooth(s.hold / 0.55) : 1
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
            let all = inks[s.id] ?? take(s.id, rings: s.ring.count, shape: s.word.shape)
            inks[s.id] = all
            let place = v.placed(s.word.at, s.word.size)
            all.face.layer.path = s.word.shape.mapped { place($0) }
            all.face.fill(s.color)
            all.face.opacity(alpha)
            all.halo?.pose(alpha) { place($0) }

            // The letters' sides: the outline again and again from the wall to just behind the face.
            let a = place(CGPoint(x: s.word.shape.ink.midX, y: 0.4)), low = foot.placed(s.word.at, s.word.size), z = low(CGPoint(x: s.word.shape.ink.midX, y: 0.4))
            let deep = max(hypot(a.x - z.x, a.y - z.y), abs(v.placed(s.word.at, s.word.size)(CGPoint(x: s.word.shape.ink.maxX, y: 1)).x - low(CGPoint(x: s.word.shape.ink.maxX, y: 1)).x))
            if deep * c.scale > 0.8 {
                let n = min(max(Int(deep * c.scale / 1.6), 2), 12), sides = CGMutablePath()
                for i in 0..<n {
                    let layer = low.toward(place, Double(i) / Double(n))
                    sides.addPath(s.word.shape.mapped { layer($0) })
                }
                all.side.layer.path = sides
                all.side.fill(s.color.mixed(c.colors.highlight, 0.6).mixed(RGBA(0.03, 0.02, 0.05), 0.70))
                all.side.opacity(alpha)
            } else { all.side.opacity(0) }

            for (ink, ring) in zip(all.rings, s.ring) {
                guard ring.alpha > 0.01, let b = ring.view.box(s.word.ink) else { ink.opacity(0); continue }
                let room = min(b.minX - c.safe.minX, c.safe.maxX - b.maxX, b.minY - c.safe.minY, c.safe.maxY - b.maxY)
                let out = ring.view.placed(s.word.at, s.word.size)
                ink.opacity(ring.alpha * LyricsEase.smooth(Double(room / (0.04 * u))))
                ink.layer.path = s.word.shape.mapped { out($0) }
            }
        }
        keep(ids)
    }

    private func take(_ id: Int, rings: Int, shape: TypeShape) -> Letters {
        // Later words over earlier ones, whichever way the song was sought.
        let under = inks.keys.reduce(0) { $0 + ($1 < id ? 1 : 0) }
        func ink(_ sheet: CALayer) -> Ink {
            let i = spare.popLast() ?? Ink(scale: context.scale)
            i.layer.frame = root.bounds
            sheet.insertSublayer(i.layer, at: UInt32(under))
            return i
        }
        return Letters(face: ink(faces), side: ink(sides), rings: (0..<rings).map { _ in
            let r = Ink(scale: context.scale)
            r.layer.frame = root.bounds
            r.layer.strokeColor = context.colors.highlight.cg
            r.layer.lineWidth = max(0.0030 * context.unit, 1 / context.scale)
            ringing.addSublayer(r.layer)
            return r
        }, halo: context.overDesktop ? Halo(shape, on: clouds) : nil)
    }

    /// The dust around the camera: a block of space that repeats as it's crossed.
    private func drift(_ cam: Key, _ t: Double) {
        var wall = Block(words: [], size: .zero, start: 0, end: 0, first: 0)
        wall.center = .zero
        let D = Double(distance), low = view(cam, wall, scale: 1, center: .zero, lift: 0), high = view(cam, wall, scale: 1, center: .zero, lift: D)
        let paths = motes.map { _ in CGMutablePath() }, safe = context.safe, edge = 0.06 * Double(context.unit)
        func wrapped(_ p: Double, _ c: Double) -> Double { let d = (p - c) / reach; return c + (d - d.rounded()) * reach }
        for m in dust {
            let p = CGPoint(x: wrapped(m.at.x, cam.x), y: wrapped(m.at.y, cam.y)), v = low.toward(high, m.at.z / D)
            let w = v.g * Double(p.x) + v.h * Double(p.y) + v.i
            guard w > 0.3 else { continue }
            let q = v(p), room = Double(min(q.x - safe.minX, safe.maxX - q.x, q.y - safe.minY, safe.maxY - q.y))
            let r = m.size / w * LyricsEase.clamp(room / edge)
            if r > 0.15, room > r { paths[m.depth].addEllipse(in: CGRect(x: Double(q.x) - r, y: Double(q.y) - r, width: 2 * r, height: 2 * r)) }
        }
        for (i, p) in zip(motes, paths) { i.layer.path = p }
    }

    private func keep(_ ids: Set<Int>) {
        for (id, l) in inks where !ids.contains(id) {
            for i in [l.face, l.side] + l.rings { i.layer.removeFromSuperlayer() }
            l.halo?.layer.removeFromSuperlayer()
            inks[id] = nil
            spare += [l.face, l.side]
        }
    }
}

// MARK: - Lens

/// A reel of words seen through a lens: the one being sung swells in the middle on a solid bar, the
/// one before and the one to come squeezed over and under it, their colours coming apart towards
/// the rim as they would in real glass. The reel rolls on with every word, its dotted ground too.
final class LensLyricScene: LyricScene {
    /// What goes through the lens together: a word, or a few sung too fast to read one at a time.
    private final class Row {
        struct Part {
            var text: String
            var start: Double, end: Double
            var fine: LensShape?
        }
        var parts: [Part]
        var start: Double
        var end: Double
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
        let loops: [[CGPoint]]
        let ink: CGRect
        init(_ path: CGPath, piece: CGFloat) {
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
            self.loops = loops
            ink = p.isEmpty ? .zero : p.boundingBoxOfPath
            curves = TypeShape(path: p, advance: 0, boxes: [ink])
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
    private let onBar: RGBA
    private let bar = Ink(scale: 1)
    private var under: [Int: [Ink]] = [:], over: [Int: [Ink]] = [:]
    /// The two colours that come apart, under each word off the bar.
    private var fringe: [Int: [(Ink, Ink)]] = [:]
    private let ground = Ink(scale: 1)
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
        onBar = 0.2126 * h.r + 0.7152 * h.g + 0.0722 * h.b > 0.32 ? RGBA(h.r * 0.08, h.g * 0.08, h.b * 0.08) : .white
        // The highlight's opposite, as bright.
        let top = max(h.r, h.g, h.b)
        cool = RGBA(top - h.r * 0.75, top - h.g * 0.35, min(top - h.b * 0.2, 1)).mixed(.white, 0.12)
        super.init(track: track, context: c)
        ground.layer.contentsScale = c.scale
        ground.layer.frame = root.bounds
        stack(back, fringes, words, middle, onto)
        ground.fill(c.colors.secondary)
        back.addSublayer(ground.layer)
        bar.layer.contentsScale = c.scale
        bar.layer.frame = root.bounds
        bar.fill(h)
        bar.opacity(0)
        middle.addSublayer(bar.layer)
        for line in TypeLine.lines(track, setter) {
            let first = rows.count
            for w in line.words {
                let p = Row.Part(text: w.text, start: w.start, end: w.end)
                if rows.count > first, let last = rows.last, w.start - last.start < 0.24,
                   last.parts.reduce(w.text.count, { $0 + $1.text.count + 1 }) <= (w.start - last.start < 0.12 ? 26 : 16) {
                    last.parts.append(p); last.end = w.end
                } else { rows.append(Row(p)) }
            }
            // A last scrap that would be gone before it's read joins the row before it.
            if rows.count > first + 1, let l = rows.last, l.end - l.start < 0.12, l.start - rows[rows.count - 2].start < 0.24 {
                rows.removeLast(); rows[rows.count - 1].parts += l.parts; rows[rows.count - 1].end = l.end
            }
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
            let s = setter.shape(r.parts[i].text), p = CGMutablePath()
            if context.icons, let name = LyricsIcons.symbol(for: r.parts[i].text), let g = LyricsIcons.glyph(name) {
                p.addPath(g.path, transform: CGAffineTransform(a: 1.08, b: 0, c: 0, d: 1.08, tx: x, ty: 0.5 - 0.54 * g.size.height))
                x += g.size.width * 1.08 + 0.26
            }
            p.addPath(s.path, transform: CGAffineTransform(translationX: x - s.ink.minX, y: 0))
            x += s.ink.width
            r.parts[i].fine = LensShape(p, piece: 0.16)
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

    /// The ground the reel is printed on: a lattice of dots, rolling with it through the lens.
    private func dots(_ at: Double, _ lens: Barrel) -> CGPath {
        let p = CGMutablePath(), step = Double(ry) * 0.15, r0 = Double(ry) * 0.0078
        let shift = (at * Double(pitch)).truncatingRemainder(dividingBy: step)
        let nx = Int(Double(rx) * 1.25 / step), ny = Int(Double(ry) * 1.35 / step)
        for j in -ny...ny {
            for i in -nx...nx {
                let x = Double(i) * step, y = Double(j) * step + shift, u = x / lens.rx, v = y / lens.ry, d = u * u + v * v
                guard d < 1.7 else { continue }
                let q = lens(CGFloat(x), CGFloat(y)), r = r0 * ((1 + lens.k) / (1 + lens.k * d)).squareRoot() * (1 - LyricsEase.smooth((d - 0.5) / 1.2))
                guard abs(Double(q.x) - lens.x) + r < lens.mx, abs(Double(q.y) - lens.y) + r < lens.my else { continue }
                if r > 0.12 { p.addEllipse(in: CGRect(x: Double(q.x) - r, y: Double(q.y) - r, width: 2 * r, height: 2 * r)) }
            }
        }
        return p
    }

    override func render(at t: Double) {
        guard let first = rows.first else { return }
        let c = context, still = c.reduceMotion
        var lo = 0, hi = rows.count             // rows that have started
        while lo < hi { let m = (lo + hi) / 2; if rows[m].start <= t { lo = m + 1 } else { hi = m } }
        let current = lo - 1
        prepare(from: current)
        guard t > first.start - 0.4 else { return clear() }

        let at = reel(t, current), speed = still ? 0 : min(abs(at - reel(t - 0.02, current >= 0 && rows[current].start > t - 0.02 ? current - 1 : current)) / 0.02 / 6, 1)

        // The bar opens on a word and closes when the singing stops for a while.
        var open = 0.0
        for i in max(current - 1, 0)...min(max(current, 0) + 1, rows.count - 1) {
            let next = i + 1 < rows.count ? rows[i + 1].start : .infinity, quiet = next - rows[i].end > 1.6
            if i < current, t > rows[current].start + 0.2 { continue }
            let up = LyricsEase.smooth(LyricsEase.ramp(t, from: rows[i].start - 0.10, 0.22))
            open = max(open, up * (quiet ? 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: rows[i].end + 0.5, 0.5)) : 1))
        }
        let rest = 1 - open
        // Each word pushes the glass out a little.
        var swell = 0.0
        if !still, current >= 0 { let s = t - rows[current].start + 0.05; swell = 0.22 * exp(-s * 5) * LyricsEase.smooth(s / 0.1) }
        let lens = Barrel(x: Double(c.safe.midX), y: Double(c.safe.midY), rx: Double(rx), ry: Double(ry), k: 1.55 + swell,
                          mx: Double(c.safe.width) / 2, my: Double(c.safe.height) / 2)

        if c.overDesktop { ground.opacity(0) } else {
            let on = LyricsEase.smooth(LyricsEase.ramp(t, from: first.start - 0.4, 0.5))
            ground.layer.path = dots(at, lens)
            ground.opacity(0.70 * on * (1 - 0.5 * rest))
        }

        let band = half * CGFloat(open)
        let shown = max(0, Int(at.rounded(.down)) - 2)...max(0, min(rows.count - 1, Int(at.rounded(.up)) + 2))
        var live: Set<Int> = [], wide = 0.0, weight = 0.0
        for i in shown {
            lay(rows[i])
            let near = max(0, 1 - abs(Double(i) - at))
            wide += Double(rows[i].width * rows[i].size) * near; weight += near
        }
        let reach = min(CGFloat(wide / max(weight, 0.001)) / 2 + half * 0.72, rx * 1.02)        // half the bar
        for i in shown {
            let off = Double(i) - at, y = -CGFloat(off) * pitch
            let near = max(0, 1 - abs(off))
            let r = rows[i]
            // In from the rim and out over it; a word far ahead waits out of sight.
            let gap = i > 0 ? r.start - rows[i - 1].start : 0
            var alpha = 1 - LyricsEase.smooth((abs(off) - 1.02) / 0.62)
            if gap > 1.8 || i == 0 { alpha *= LyricsEase.smooth(LyricsEase.ramp(t, from: r.start - min(gap > 0 ? gap : 0.4, 1.3), 0.4)) }
            // Rest: the last word stays, quietly, and the rest of the reel goes.
            if r.start <= t { alpha *= 1 - rest * (near > 0.5 ? 0.45 : 0.9) }
            if still, current >= 0, i != current { alpha *= LyricsEase.ramp(t, from: rows[current].start, 0.25) }
            guard alpha > 0.01 else { continue }
            live.insert(i)
            pose(r, i, y: y, lens: lens, band: band, reach: reach, alpha: alpha, split: (0.10 + 0.55 * speed) * (1 - 0.6 * rest), t: t)
        }
        if band > 0.5 {
            bar.layer.path = slab(reach, band, lens)
            bar.opacity(min(open * 4, 1))
        } else { bar.opacity(0) }
        for i in under.keys where !live.contains(i) { drop(i) }
    }

    private func pose(_ r: Row, _ i: Int, y: CGFloat, lens: Barrel, band: CGFloat, reach: CGFloat, alpha: Double, split: Double, t: Double) {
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
                    for (ink, color, way) in [(apart.0, c.colors.highlight, 1.0), (apart.1, cool, -1.0)] {
                        let glass = lens.bent(1 + way * split)
                        ink.layer.path = s.curves.mapped { glass(x0 + $0.x * k, y0 + $0.y * k) }
                        ink.fill(color)
                        ink.opacity(alpha * (0.45 + 0.4 * sung))
                    }
                }
            }
            if outside || band < 0.5 { high.opacity(0) } else {
                high.layer.path = inside ? s.curves.mapped { lens(x0 + $0.x * k, y0 + $0.y * k) } : cut(s, x0, y0, k, band, reach, lens)
                high.fill(onBar)
                high.opacity(alpha * (r.parts.count > 1 ? 0.42 + 0.58 * sung : 1))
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
    private func cut(_ s: LensShape, _ x0: CGFloat, _ y0: CGFloat, _ k: CGFloat, _ band: CGFloat, _ reach: CGFloat, _ lens: Barrel) -> CGPath {
        let out = CGMutablePath()
        for loop in s.loops {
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
        bar.opacity(0); ground.opacity(0)
        for i in under.keys { drop(i) }
    }
}

// MARK: - Stack

/// A centred stack: the line being sung is built word by word, large, and the lines before it step
/// up, smaller and quieter each time.
final class StackLyricScene: LyricScene {
    private struct Word {
        var shape: TypeShape
        var start: Double, end: Double
        /// From the row's start, in cap heights; `icon` is drawn first.
        var x: CGFloat, width: CGFloat
        var row: Int
        var icon: LyricsIcons.Glyph?
    }
    private final class Block {
        let line: TypeLine
        var words: [Word] = []
        var rows: [(start: Double, width: CGFloat)] = []
        /// The capitals' height while it's being sung.
        var size: CGFloat = 0
        init(_ l: TypeLine) { line = l }
    }

    private var blocks: [Block] = []
    private var inks: [Int: [(word: Ink, icon: Ink?, halos: [Halo])]] = [:]
    private let box: CGSize
    private let clouds = CALayer(), faces = CALayer()
    /// Row to row, and above a line, in cap heights.
    private static let leading: CGFloat = 1.52, iconGap: CGFloat = 0.26

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        box = CGSize(width: c.safe.width * 0.94, height: c.safe.height * min(0.55 * c.typeScale, 0.66))
        super.init(track: track, context: c)
        stack(clouds, faces)
        blocks = TypeLine.lines(track, TypeSetter(c.font, weight: .bold)).map { Block($0) }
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
        let icons = b.line.words.map { w in context.icons ? LyricsIcons.symbol(for: w.text).flatMap { LyricsIcons.glyph($0) } : nil }
        let widths = zip(b.line.words, icons).map { w, i in max(w.shape.ink.maxX, 0.1) + (i.map { $0.size.width + Self.iconGap } ?? 0) }
        // The biggest type that fits, in as few rows as it takes.
        var size = min((context.isWide ? 0.27 : 0.20) * context.unit * context.typeScale, box.height / Self.leading)
        var set = LyricsText.wrap(widths, space: b.line.space, width: box.width / size)
        for _ in 0..<60 {
            if CGFloat(set.lines.count) * Self.leading * size <= box.height, (set.lines.max() ?? 0) * size <= box.width { break }
            size *= 0.94
            set = LyricsText.wrap(widths, space: b.line.space, width: box.width / size)
        }
        set = Self.even(widths, space: b.line.space, rows: set.lines.count) ?? set
        size = min(size, box.width / max(set.lines.max() ?? 1, 0.1))
        for (i, w) in b.line.words.enumerated() {
            let p = set.place[i], total = set.lines[p.line]
            b.words.append(Word(shape: w.shape, start: w.start, end: w.end, x: b.line.rightToLeft ? total - p.x - widths[i] : p.x, width: widths[i], row: p.line, icon: icons[i]))
            if b.rows.count <= p.line { b.rows.append((w.start, total)) }
        }
        b.size = size
    }

    override func render(at t: Double) {
        let c = context, u = c.unit, still = c.reduceMotion
        var lo = 0, hi = blocks.count
        while lo < hi { let m = (lo + hi) / 2; if blocks[m].line.start <= t + 0.20 { lo = m + 1 } else { hi = m } }
        // One icon a frame is drawn ahead, so that no line has to draw all of its own.
        if c.icons, let b = blocks[min(lo, blocks.count)..<min(lo + 2, blocks.count)].first(where: { $0.size == 0 }) {
            let names = b.line.words.compactMap { LyricsIcons.symbol(for: $0.text) }
            if let n = names.first(where: { !LyricsIcons.isReady($0) }) { _ = LyricsIcons.glyph(n) } else { lay(b) }
        }
        guard lo > 0 else { return keep([]) }
        let current = lo - 1
        /// How far line `j` has taken the stage.
        func taken(_ j: Int) -> Double {
            let s = t - blocks[j].line.start + 0.20
            return still ? LyricsEase.smooth(s / 0.2) : Settle.step(s, 12)
        }

        // From the newest line up: each line's size, and where its middle is above the newest's foot.
        var ids: Set<Int> = [], foot: CGFloat = 0, age = 0.0, quiet = 1.0, focus: CGFloat = 0, left = 1.0
        struct Pose { var j: Int, size: CGFloat, foot: CGFloat, high: CGFloat, alpha: Double }
        var poses: [Pose] = []
        for j in (max(0, current - 4)...current).reversed() {
            let b = blocks[j]
            lay(b)
            let next = j + 1 < blocks.count ? blocks[j + 1].line.start : .infinity
            let wait = next - b.line.end > 2.6 ? LyricsEase.smooth(LyricsEase.ramp(t, from: b.line.end + 1.0, 1.4)) : 0
            // Sizes the line steps through as it ages.
            let own = b.size * CGFloat(1 - (still ? 0 : 0.18) * wait)
            let steps = [own, min(0.046 * u * c.typeScale, b.size * 0.62), min(0.033 * u * c.typeScale, b.size * 0.5), min(0.024 * u * c.typeScale, b.size * 0.4)]
            let n = min(Int(age), 2), f = CGFloat(min(age - Double(n), 1))
            let size = still && age < 1 ? own : steps[n] * pow(steps[n + 1] / steps[n], f)
            let tones = [1 - (c.overDesktop ? 0.2 : 0.5) * wait, c.overDesktop ? 0.82 : 0.56, c.overDesktop ? 0.6 : 0.30, 0.13, 0, 0], m = min(Int(age), 4)
            let alpha = (tones[m] + (tones[m + 1] - tones[m]) * (age - Double(m))) * quiet
            let rows = b.rows.reduce(0.0) { $0 + (still ? 1 : $1.start == b.line.start ? 1 : Settle.step(t - $1.start + 0.14, 12)) }
            let high = (CGFloat(rows) * Self.leading - (Self.leading - 1)) * size
            poses.append(Pose(j: j, size: size, foot: foot, high: high, alpha: alpha))
            let k = taken(j)
            // The eye moves from line to line as each takes over.
            focus += CGFloat(left * k) * (foot + high / 2)
            left *= 1 - k
            if left > 0, j == max(0, current - 4) || j == 0 { focus += CGFloat(left) * (foot + high / 2) }
            foot += (high + (Self.leading - 0.55) * size * 0.9 + 0.028 * u) * CGFloat(k)
            age += k
            quiet *= 1 - wait
        }
        let middle = c.safe.midY - 0.08 * c.safe.height * CGFloat(min(Double(current), 1) * quiet)
        for p in poses where p.alpha > 0.01 {
            let y = middle + p.foot - focus
            let room = p.j == current ? 1 : LyricsEase.smooth(Double((c.safe.maxY - y - p.high - 0.35 * p.size) / (0.04 * u)))
            guard room > 0 else { continue }
            ids.insert(p.j)
            pose(p.j, size: p.size, foot: y, high: p.high, alpha: p.alpha * room, t: t)
        }
        keep(ids)
    }

    private func pose(_ j: Int, size: CGFloat, foot: CGFloat, high: CGFloat, alpha: Double, t: Double) {
        let c = context, b = blocks[j], still = c.reduceMotion
        if inks[j] == nil {
            func make(_ p: CGPath) -> Ink {
                let i = Ink(scale: c.scale)
                var m = CGAffineTransform(scaleX: b.size, y: b.size)
                i.layer.path = p.copy(using: &m)
                faces.addSublayer(i.layer)
                return i
            }
            inks[j] = b.words.map { w in
                // Over a desktop, each word's cloud (and its icon's) lies under all the words.
                let dark = !c.overDesktop ? [] : [w.shape] + (w.icon.map { [TypeShape(path: $0.path, advance: 0, boxes: [CGRect(origin: .zero, size: $0.size)])] } ?? [])
                return (make(w.shape.path), w.icon.map { make($0.path) }, dark.compactMap { Halo($0, on: clouds) })
            }
        }
        guard let made = inks[j] else { return }
        let k = size / b.size
        for r in b.rows.indices {
            let total = b.rows[r].width
            // The row is centred on what has landed of it, so it slides over for each new word.
            var have: CGFloat = 0, reach: CGFloat = 0, soon: CGFloat = 0
            for w in b.words where w.row == r {
                let s = still ? 1 : Settle.step(t - w.start + 0.10, 15)
                let edge = b.line.rightToLeft ? total - w.x : w.x + w.width
                have += (edge - reach) * CGFloat(s)
                soon += (edge - reach) * CGFloat(still ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: w.start - 0.16, 0.14)))
                reach = edge
            }
            // … but never past the edge, when the new word is a long one.
            let lean = max((soon - have / 2) * size - box.width / 2, 0)
            let x0 = b.line.rightToLeft ? c.safe.midX + (have / 2 - total) * size + lean : c.safe.midX - have / 2 * size - lean
            let y0 = foot + high - size - CGFloat(r) * Self.leading * size
            for (i, w) in b.words.enumerated() where w.row == r {
                let since = t - w.start + 0.03
                let come = LyricsEase.ramp(since, from: 0, still ? 0.25 : 0.10)
                let ink = made[i].word
                ink.opacity(alpha * come)
                made[i].icon?.opacity(alpha * LyricsEase.ramp(since, from: 0, still ? 0.25 : 0.10))
                if come <= 0 { made[i].halos.forEach { $0.layer.opacity = 0 } }
                guard come > 0 else { continue }
                let sung = LyricsEase.smooth(LyricsEase.ramp(t, from: max(w.end, w.start + 0.16), 0.28))
                let tint = c.colors.highlight.mixed(c.colors.text, sung)
                ink.fill(tint)
                let grow = still ? 1 : CGFloat(0.80 + 0.20 * LyricsEase.spring(since, response: 0.30, damping: 0.72))
                let rise = still ? 0 : -0.34 * size * CGFloat(1 - Settle.land(since, 0.26))
                func put(_ ink: Ink, _ x: CGFloat, _ mid: CGPoint, _ s: CGFloat) {
                    let s = s * k
                    ink.layer.setAffineTransform(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: 0, ty: 0))
                    ink.layer.position = CGPoint(x: x + mid.x * size - mid.x * b.size * s, y: y0 + mid.y * size - mid.y * b.size * s + rise)
                }
                var x = x0 + w.x * size
                if let g = w.icon, let l = made[i].icon {
                    l.fill(tint)
                    put(l, x + 0, CGPoint(x: g.size.width / 2, y: g.size.height / 2), still ? 1 : CGFloat(max(0, LyricsEase.spring(since + 0.03, response: 0.30, damping: 0.55))))
                    l.layer.position.y += (1 - g.size.height) / 2 * size
                    x += (g.size.width + Self.iconGap) * size
                }
                put(ink, x, CGPoint(x: w.shape.ink.midX, y: 0.4), grow)
                for (h, l) in zip(made[i].halos, [ink.layer, made[i].icon?.layer].compactMap { $0 }) {
                    let o = l.position, s = l.affineTransform().a * b.size
                    h.pose(alpha * come) { CGPoint(x: o.x + $0.x * s, y: o.y + $0.y * s) }
                }
            }
        }
    }

    private func keep(_ ids: Set<Int>) {
        for (j, all) in inks where !ids.contains(j) {
            for i in all { i.word.layer.removeFromSuperlayer(); i.icon?.layer.removeFromSuperlayer(); i.halos.forEach { $0.layer.removeFromSuperlayer() } }
            inks[j] = nil
        }
    }
}
