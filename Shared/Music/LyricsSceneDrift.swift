//  LyricsSceneDrift.swift — the Drift style: words on a wall in space, and a camera that follows them (LyricScene
//  has the rules, LyricsSceneType what the moving-type styles share).

import AppKit
import QuartzCore
import simd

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
