//  LyricsSceneWeb.swift — the Web style: each line a spider's web (LyricScene has the rules,
//  LyricsScenePicture what the picture styles share).

import AppKit
import QuartzCore

private typealias E = LyricsEase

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
        let most = min(safe.width * 0.93, (context.isWide ? 2.9 : 2.3) * u), rtl = PhoneText.isRTL(track.lines[i].text)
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
        let left = over ? -0.41 * size.width : -centre.x - 0.02 * u, right = over ? 0.41 * size.width : size.width - centre.x + 0.02 * u, rtl = PhoneText.isRTL(track.lines[i].text)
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
            s.ink.layer.veil(shown * min(1, hold * 2), keep: true)
        }
        for s in net.threads {
            s.ink.layer.draw(slip, to: still ? 1 : E.smooth((t - s.from) / (s.to - s.from)))
            s.ink.heat(heat(t, i, s.word))
            s.ink.layer.veil(still ? shown : min(1, hold * 1.6), keep: true)
        }
        for s in net.rings {
            s.ink.layer.draw(to: still ? 1 : E.smooth((t - s.from) / (s.to - s.from)))
            s.ink.heat(heat(t, i, s.word) * 0.75)
            s.ink.layer.veil(still ? shown : 1 - slip * 1.6, keep: true)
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
            l.tail.veil(on * 0.85, keep: true)
            if on > 0 { l.layer.move(l.curve.at(f).point) }
        }
        guard let c = h.count, let back = h.track else { return }
        back.fade(z * 0.55); c.fade(z); c.draw(to: z > 0 ? (since - 1.6) / max(end - (t - since) - 1.6, 0.5) : 0)
    }
}
