//  LyricsSceneTiles.swift — the Repeat style: a corridor of covers, each inside the last (LyricScene has the rules,
//  LyricsSceneCutout what the cut-cover styles share).

import AppKit
import QuartzCore

/// A corridor of covers, each inside the last, bending and slowly twisting as the view glides
/// down it. Every word is a step forward; the words fly up from the far end and stop in front.
/// A held note runs out through the frames one after another; the chorus winds them into a spiral;
/// in a break the corridor has an end — the whole cover — and the view flies to it.
final class TilesLyricScene: LyricScene {
    /// Each copy's side, × the one in front of it; closer together in the chorus.
    private static let ratio = 0.62, wound = 0.70

    private struct Copy { let layer: CALayer, sharp: CALayer, soft: CALayer, mist: CALayer, lit: CALayer }
    private struct Word { let layer: CAShapeLayer, halo: CALayer, at: CGPoint }
    private final class Row {
        let layer = CALayer(), block: CutBlock
        var words: [Word] = []
        init(_ b: CutBlock) { block = b }
    }

    private let lines: CutLines, clock: CutClock
    private let colors: LyricsColors, accent: RGBA
    private let cText: CGColor, cNow: CGColor, cAccent: CGColor
    /// The side of the copy that just fills the view (a card's, over the desktop).
    private let side: CGFloat
    private var copies: [Copy] = []
    private let title: CALayer?
    private let hall = CALayer(), front = CALayer(), light: CALayer?
    private let litNow: CGImage, litChorus: CGImage
    /// The cover's shadow, kept: another display with its own copy of the cover has taken `CutCover.last` by the next line.
    private let shadow: RGBA
    private var rows: [Int: Row] = [:]
    /// Every word's start, in order, with the steps taken before it.
    private var beats: [(at: Double, step: Double, before: Double)] = []
    /// How far the glide alone has come.
    private var road = CutRoad()
    /// For each break, the copy the corridor ends with.
    private var ends: [Int: Int] = [:]
    private let count: LyricsCountIn, countShade: CALayer

    override init(track: LyricsTrack, context: LyricSceneContext) {
        lines = CutLines(track)
        clock = CutClock(lines.track)
        colors = Cut.colors(context.colors)
        accent = colors.accent ?? colors.highlight
        cText = colors.text.cg; cNow = colors.highlight.cg; cAccent = accent.cg
        let u = context.unit, desk = context.overDesktop
        side = desk ? min(0.72 * u, context.safe.height * 0.80) : max(context.size.width, context.size.height) * 1.30
        title = desk ? nil : cutTitle(context, colors)
        let cover = CutCover.of(context)
        litNow = cover.lit(colors.highlight); litChorus = cover.lit(accent)
        shadow = cover.shadow
        light = desk ? nil : Cut.picture(cover.light, CGRect(x: context.safe.midX - 0.30 * u, y: context.safe.midY - 0.30 * u, width: 0.60 * u, height: 0.60 * u))
        count = LyricsCountIn(radius: 0.017 * u, color: colors.text, track: RGBA(1, 1, 1, 0.36), scale: context.scale, still: context.reduceMotion)
        let dots = CGPath(roundedRect: count.layer.bounds, cornerWidth: 0.02 * u, cornerHeight: 0.02 * u, transform: nil)
        countShade = Cut.halo(dots, box: count.layer.bounds, em: 0.09 * u, color: cover.shadow)
        super.init(track: lines.track, context: context)

        var all: [(Double, Double)] = []
        for (i, l) in lines.track.lines.enumerated() {
            let step = min(max(1.0 / Double(l.words.count), 0.10), 0.30) * (feel.chorus[i] ? 1.35 : 1)
            for w in l.words { all.append((w.start, step)) }
        }
        var sum = 0.0
        for (at, step) in all.sorted(by: { $0.0 < $1.0 }) { beats.append((at, step, sum)); sum += step }
        pave()

        let box = CGRect(origin: .zero, size: context.size)
        if !desk { root.addSublayer(Cut.picture(cover.ground, box)) }
        hall.frame = box; front.frame = box
        root.addSublayer(hall)
        let n = Int((log(0.035 * u / side) / log(CGFloat(feel.choruses.isEmpty ? Self.ratio : Self.wound))).rounded(.up)) + 2
        let unitBox = CGRect(x: 0, y: 0, width: 1, height: 1), around = unitBox.insetBy(dx: (1 - CutCover.litSide) / 2, dy: (1 - CutCover.litSide) / 2)
        for _ in 0..<max(n, 4) {
            let l = CALayer()
            l.bounds = unitBox
            let c = Copy(layer: l, sharp: Cut.picture(cover.tile, unitBox), soft: Cut.picture(cover.tileSoft, unitBox),
                         mist: Cut.picture(cover.mist, unitBox), lit: Cut.picture(litNow, around))
            for s in [c.sharp, c.soft, c.mist, c.lit] { s.minificationFilter = .trilinear; l.addSublayer(s) }
            c.lit.opacity = 0; c.lit.isHidden = true
            hall.addSublayer(l)
            copies.append(c)
        }
        if let light { root.addSublayer(light) }
        root.addSublayer(front)
        root.addSublayer(countShade); root.addSublayer(count.layer)
        if let title { root.addSublayer(title) }
    }

    /// The glide: faster in a chorus, a slow flight in a break that arrives at a whole copy.
    private func pave() {
        let f = feel
        road = CutRoad(until: (lines.track.lines.last?.end ?? 0) + 8) { 0.12 + 0.46 * f.lift(at: $0) + 0.26 * f.calm(at: $0, after: 0.3, rise: 2, fall: 1.4, lead: 0) }
        for (r, rest) in feel.rests.enumerated() where rest.end.isFinite {
            let from = Int(rest.start * 10), to = min(Int(rest.end * 10), road.far.count - 1), there = travelled(rest.end)
            guard to > from else { continue }
            let end = (there + 0.62).rounded(.up), more = end - 0.24 - there
            for k in from..<road.far.count { road.far[k] += more * LyricsEase.smooth(Double(k - from) / Double(to - from)) }
            ends[r] = Int(end)
        }
    }

    /// How many copies the view has passed.
    private func travelled(_ t: Double) -> Double {
        guard !context.reduceMotion else { return 0.4 }
        var lo = 0, hi = beats.count
        while lo < hi { let m = (lo + hi) / 2; if beats[m].at <= t { lo = m + 1 } else { hi = m } }
        var p = road.at(t)
        if lo > 0 {
            p += beats[lo - 1].before + beats[lo - 1].step
            var i = lo - 1
            while i >= 0, t - beats[i].at < 0.7 {
                p -= beats[i].step * (1 - LyricsEase.outCubic((t - beats[i].at) / 0.7))
                i -= 1
            }
        }
        return p
    }

    override func render(at t: Double) {
        let u = context.unit, desk = context.overDesktop, still = context.reduceMotion, here = clock.presence(t)
        let intro = clock.title(t), lift = feel.lift(at: t), rest = feel.rest(at: t), now = clock.current(t)
        if let title { Cut.set(title, intro) }
        Cut.set(hall, desk ? 1 - intro : 1)

        // The corridor's end, while there is one: shut soon after the last word, open again with the next.
        var end: Int?, shut = 0.0
        if !still, let i = feel.rests.lastIndex(where: { $0.start <= t }), let e = ends[i], t < feel.rests[i].end + 1.6 {
            let r = feel.rests[i]
            end = e
            shut = LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + 0.4, 1.4)) * (t < r.end - 0.2 ? 1 : 1 - LyricsEase.ramp(t, from: r.end - 0.2, 1.7))
        }

        // The corridor
        let p = travelled(t), base = Int(p.rounded(.down)) - (desk ? 1 : 0), ratio = Self.ratio + (still ? 0 : (Self.wound - Self.ratio) * lift)
        func path(_ z: Double) -> (x: Double, y: Double, turn: Double) {
            (0.19 * sin(0.47 * z) + 0.03 * sin(1.13 * z + 2), 0.13 * sin(0.38 * z + 1.3), 0.40 * sin(0.24 * z + 0.6))
        }
        let eye = path(p), mid = CGPoint(x: context.safe.midX, y: context.safe.midY), held = now.flatMap { note(at: t, line: $0) }
        let lit = lift > 0.02 ? litChorus : litNow
        var last: (x: CGFloat, foot: CGFloat)?
        for (j, c) in copies.enumerated() {
            let i = Double(base + j), d = i - p, at = path(i)
            var s = side * CGFloat(pow(ratio, d)), su = Double(s / u)
            var a = LyricsEase.smooth((su - 0.028) / 0.03)
            // Beyond the end there's nothing yet; it opens from the inside out.
            if let end, base + j > end {
                let o = LyricsEase.smooth((1 - shut) * 2.2 - 0.22 * Double(base + j - end))
                s *= CGFloat(o); a *= LyricsEase.smooth(o * 4)
            }
            guard a > 0.004 else { Cut.set(c.layer, 0); continue }
            // The held note, running out through the frames from the far end like the skin of a drum.
            var ring = 0.0
            if let held {
                let deep = LyricsEase.clamp((su - 0.10) / 1.5), late = t - 0.55 * deep, e = held.voice.swell(late)
                let wave = still ? 0 : cos((late - held.voice.start) * 2 * .pi / 1.05 + .pi)
                ring = e * (still ? 0.7 : 0.30 + 0.70 * LyricsEase.smooth(0.5 + 0.5 * wave))
                s *= 1 + CGFloat(0.045 * e * wave)
            }
            let turn = CGFloat(at.turn - eye.turn + (still ? 0 : 0.20 * lift * d)), k = desk ? 0.5 : 1
            su = Double(s / u)
            c.layer.position = CGPoint(x: mid.x + s * CGFloat((at.x - eye.x) * k), y: mid.y + s * CGFloat((at.y - eye.y) * k))
            c.layer.setAffineTransform(CGAffineTransform(rotationAngle: turn).scaledBy(x: s, y: s))
            // Focus rests on the frames around the words; far ones and the one we're passing go soft.
            let far = 1 - LyricsEase.smooth((su - 0.30) / 0.4), near = desk ? 0 : LyricsEase.smooth((su - 2.2) / 1.2), isEnd = base + j == end
            let soft = max(far * (isEnd ? 1 - min(shut * 1.4, 1) : 1), near)
            Cut.set(c.soft, soft)
            if c.sharp.isHidden != (soft >= 1) { c.sharp.isHidden = soft >= 1 }
            // And the farther, the more of the light at the end is in them.
            Cut.set(c.mist, isEnd ? 0 : 0.80 * pow(1 - LyricsEase.clamp((su - 0.03) / 0.62), 1.7) * (1 - 0.85 * shut))
            if c.lit.contents as! CGImage? !== lit { c.lit.contents = lit }
            Cut.set(c.lit, max(ring, 0.80 * lift, isEnd ? 0.85 * shut * (1 - LyricsEase.smooth((su - 1.1) / 0.5)) : 0))
            if desk, d < 0 { a *= LyricsEase.smooth(1 + d * 2.4) }
            Cut.set(c.layer, a)
            if isEnd { last = (c.layer.position.x, c.layer.position.y - s / 2 * (abs(cos(turn)) + abs(sin(turn)))) }
        }
        if let light { Cut.set(light, (1 - 0.25 * here) * (1 - shut)) }

        // The count-in hangs under the end of the corridor, and stops at the foot of the screen.
        count.pose(rest, at: t, after: rest.map { clock.quiet($0, 1.2) } ?? 1.2)
        if Double(count.layer.opacity) > 0.002 {
            let foot = context.safe.minY + 0.05 * u, y = last.map { $0.foot - 0.05 * u } ?? foot, x = last?.x ?? mid.x
            let low = LyricsEase.smooth(Double((y - foot) / (0.12 * u)))
            count.layer.position = CGPoint(x: mid.x + (x - mid.x) * CGFloat(low), y: max(y, foot))
            countShade.position = count.layer.position
        }
        Cut.set(countShade, 0.8 * Double(count.layer.opacity))

        // The words
        guard let now else { for (_, r) in rows { r.layer.removeFromSuperlayer() }; rows = [:]; return }
        for i in rows.keys where i > now || i < now - 1 { rows.removeValue(forKey: i)!.layer.removeFromSuperlayer() }
        for i in max(now - 1, 0)...now {
            let gone = LyricsEase.ramp(t, from: clock.leave[i], 0.34)
            if gone >= 1 { rows.removeValue(forKey: i)?.layer.removeFromSuperlayer(); continue }
            pose(row(i), i, t, gone: gone, held: held?.line == i ? held : nil)
        }
    }

    private func row(_ i: Int) -> Row {
        if let r = rows[i] { return r }
        let u = context.unit, safe = context.safe, desk = context.overDesktop
        let b = CutBlock(lines, i, context, base: (desk ? 0.115 : 0.158) * (inChorus(i) ? 1.14 : 1) * u, weight: .bold,
                         box: CGSize(width: desk ? min(0.84 * u, safe.width) : safe.width * 0.88, height: desk ? min(0.56 * u, safe.height) : safe.height * 0.70))
        let r = Row(b), mid = CGPoint(x: safe.midX, y: safe.midY)
        r.layer.bounds = CGRect(origin: .zero, size: context.size)
        r.layer.anchorPoint = CGPoint(x: mid.x / max(context.size.width, 1), y: mid.y / max(context.size.height, 1))
        r.layer.position = mid
        let shades = Cut.halos(b.words.map { ($0.path, $0.box) }, em: CutBlock.ref, color: shadow), k = b.size / CutBlock.ref
        for ((o, at), h) in zip(zip(b.words, b.origins), shades) {
            let l = LyricsText.layer(o, color: colors.highlight, scale: context.scale)
            for x in [l, h] { x.opacity = 0; x.isHidden = true }
            // Every word's shade is under every word.
            r.layer.insertSublayer(h, at: 0); r.layer.addSublayer(l)
            r.words.append(Word(layer: l, halo: h, at: CGPoint(x: at.x + o.width * k / 2, y: at.y + (o.ascent - o.descent) * k / 2)))
        }
        // Under newer lines' words, over older ones.
        front.insertSublayer(r.layer, at: UInt32(rows.keys.filter { $0 < i }.count))
        rows[i] = r
        return r
    }

    private func pose(_ r: Row, _ i: Int, _ t: Double, gone: Double, held: CutNote?) {
        let still = context.reduceMotion, line = track.lines[i], mid = CGPoint(x: context.safe.midX, y: context.safe.midY), k = r.block.size / CutBlock.ref
        let bright = inChorus(i) ? accent : colors.highlight, cBright = inChorus(i) ? cAccent : cNow
        Cut.set(r.layer, 1 - LyricsEase.smooth(gone))
        // On past the viewer.
        let pass = still ? 1 : 1 + 0.13 * CGFloat(gone * gone)
        r.layer.setAffineTransform(CGAffineTransform(scaleX: pass, y: pass))
        // A held word comes closer for as long as it lasts, and its row makes way.
        var grow: CGFloat = 1
        if let held, !still { grow = min(1 + 0.30 * CGFloat(held.voice.swell(t)), r.block.room(held.word)) }
        for (j, w) in r.words.enumerated() {
            let since = t - line.words[j].start, a = LyricsEase.smooth(since / (still ? 0.25 : 0.16))
            Cut.set(w.layer, a); Cut.set(w.halo, a)
            guard since > 0 else { continue }
            var at = w.at, s = still ? 1 : CGFloat(LyricsEase.spring(since, response: 0.42, damping: 0.74))
            if let held, grow > 1, r.block.row[j] == r.block.row[held.word], j != held.word {
                at.x += (w.at.x < r.words[held.word].at.x ? -0.5 : 0.5) * (grow - 1) * r.block.width(held.word)
            }
            s = 0.55 + 0.45 * s
            w.layer.position = CGPoint(x: mid.x + (at.x - mid.x) * (0.30 + 0.70 * s), y: mid.y + (at.y - mid.y) * (0.30 + 0.70 * s))
            if j == held?.word { s *= grow }
            w.layer.setAffineTransform(CGAffineTransform(scaleX: k * s, y: k * s))
            w.halo.position = w.layer.position
            w.halo.setAffineTransform(CGAffineTransform(scaleX: k * s, y: k * s))
            let done = j + 1 < line.words.count ? LyricsEase.ramp(t, from: line.words[j + 1].start, 0.28) : LyricsEase.ramp(t, from: feel.voice(i, j).end + 0.25, 0.5)
            Cut.fill(w.layer, done <= 0 ? cBright : done >= 1 ? cText : bright.mixed(colors.text, done).cg)
        }
    }
}
