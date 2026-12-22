//  LyricsSceneBranch.swift — the Branch style: the song as a hanging vine (LyricScene has the rules,
//  LyricsScenePicture what the picture styles share).

import AppKit
import QuartzCore
import CoreText

private typealias E = LyricsEase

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
            return Plan(rows: rows, size: size, pitch: pitch, width: rows.map(\.width).max()!, dir: PhoneText.isRTL(line.text) ? -1 : 1, heavy: heavy, follow: follow)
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
