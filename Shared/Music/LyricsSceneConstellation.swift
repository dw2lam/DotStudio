//  LyricsSceneConstellation.swift — the Constellation style: each line drawn in the stars (LyricScene has the rules,
//  LyricsScenePicture what the picture styles share).

import AppKit
import QuartzCore

private typealias E = LyricsEase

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
        let rtl = PhoneText.isRTL(track.lines[i].text)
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
            if still { l.ink.layer.draw(to: 1); l.ink.layer.fade(E.ramp(t, from: l.to, 0.25)) } else { l.ink.layer.draw(to: E.smooth((t - l.from) / (l.to - l.from))); l.ink.layer.veil(1, keep: true) }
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
