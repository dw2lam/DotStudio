//  LyricsSceneSlices.swift — the Slices style: the cover cut into strips (LyricScene has the rules,
//  LyricsSceneCutout what the cut-cover styles share).

import AppKit
import QuartzCore

/// The cover cut into strips. A new line knocks them out of true; every word sung brings them a
/// step closer, in a wave from where it lands, so picture and line come together at once — and
/// while the picture is whole, the cuts change direction for the next line.
///
/// The words have strips of their own: under each word the strips it's on turn to the cover's dark side, from the
/// foot of the screen up to the word, or from its edge out to it, and the rest of the picture is left alone. Each word
/// is cut once and closes as it lands; a held one stays whole and swells while its strips pull out round it. The chorus has more and narrower
/// strips that beat with the words. In a break the cover is whole, and a blade crosses it, cutting it open for the next line.
final class SlicesLyricScene: LyricScene {
    /// One line's way of cutting the picture.
    private final class Cuts {
        let vertical: Bool
        /// Strip edges across the picture, on whole pixels.
        let edges: [CGFloat]
        /// How far (and which way) each strip is thrown: −1…1, neighbours opposed.
        let throwing: [CGFloat]
        /// Where the blade that opens this line goes.
        let blade: CGFloat
        init(vertical: Bool, edges: [CGFloat], throwing: [CGFloat], blade: CGFloat) { self.vertical = vertical; self.edges = edges; self.throwing = throwing; self.blade = blade }
        func mid(_ s: Int) -> CGFloat { (edges[s] + edges[s + 1]) / 2 }
        var strips: Range<Int> { 0..<edges.count - 1 }
    }
    private struct Strip { let layer: CALayer, shade: CALayer }
    /// A strip's dark side under a line: how far it reaches with each word on it, in the order they come.
    private struct Bar { let layer: CALayer, edge: CALayer, strip: Int, reach: [(at: Double, to: CGFloat)], jag: CGFloat, words: [Int] }
    private final class Row {
        let layer = CALayer(), block: CutBlock, cuts: Cuts
        var bars: [Bar] = []
        /// Each word's two halves (or its one piece), and which way each goes.
        var pieces: [[(layer: CAShapeLayer, way: CGFloat)]] = []
        /// Over the desktop: each word's own shade.
        var halos: [CALayer] = []
        init(_ b: CutBlock, _ c: Cuts) { block = b; cuts = c }
    }

    private let lines: CutLines, clock: CutClock
    private let colors: LyricsColors, accent: RGBA
    private let cText: CGColor, cNow: CGColor, cAccent: CGColor
    /// Where the picture is, the side of the (square) picture it's a window on, how far strips move.
    private let area: CGRect, side: CGFloat, reach: CGFloat
    private let cover: CutCover
    private let title: CALayer?, whole = CALayer(), front = CALayer()
    private let blade = CALayer(), bladeLine = CALayer(), bladeShade = CALayer(), glint: CALayer
    private let sideShade = Cut.cutShade(vertical: true), topShade = Cut.cutShade(vertical: false)
    private var strips: [Strip] = []
    /// The cuts the strips are laid out for.
    private var laid: Cuts?
    private var rows: [Int: Row] = [:]

    override init(track: LyricsTrack, context: LyricSceneContext) {
        lines = CutLines(track)
        clock = CutClock(lines.track)
        colors = Cut.colors(context.colors)
        accent = colors.accent ?? colors.highlight
        cText = colors.text.cg; cNow = colors.highlight.cg; cAccent = accent.cg
        let u = context.unit, size = context.size, desk = context.overDesktop
        if desk {
            let s = max(min(0.66 * u, context.safe.width * 0.8, context.safe.height * 0.8), 1)
            area = CGRect(x: (context.safe.midX - s / 2).rounded(), y: (context.safe.midY - s / 2).rounded(), width: s.rounded(), height: s.rounded())
            side = area.width
            reach = min(0.12 * u, max((context.safe.height - s) / 2, 0))
        } else {
            area = CGRect(origin: .zero, size: size)
            side = max(size.width, size.height) * 1.17
            reach = min(0.16 * u, max(size.width, size.height) * 0.078)
        }
        title = desk ? nil : cutTitle(context, colors)
        cover = CutCover.of(context)
        glint = Cut.picture(cover.light, CGRect(x: 0, y: 0, width: 0.11 * u, height: 0.11 * u))
        super.init(track: lines.track, context: context)
        if !desk { _ = cover.dim(false); if feel.chorus.contains(true) { _ = cover.dim(true) } }
        whole.frame = CGRect(origin: .zero, size: size); front.frame = whole.frame; blade.frame = whole.frame
        root.addSublayer(whole)
        bladeLine.backgroundColor = cover.rim.mixed(.white, 0.5).cg
        bladeShade.backgroundColor = cover.shadow.cg.copy(alpha: 0.55)
        for l in context.reduceMotion ? [bladeShade, bladeLine] : [bladeShade, bladeLine, glint] { blade.addSublayer(l) }
        blade.isHidden = true; blade.opacity = 0
        root.addSublayer(blade)
        root.addSublayer(front)
        if let title { root.addSublayer(title) }
    }

    /// Which way the cuts run for a line.
    private func isVertical(_ line: Int) -> Bool { line % 2 == 0 }

    private func cuts(_ i: Int, _ block: CutBlock) -> Cuts {
        let v = isVertical(i), more = inChorus(i), u = context.unit, px = context.scale
        // The same cuts for every verse, and for every chorus — but the rows of a line set in strips have their own.
        var r = LyricsSeed(context.seed, (v ? 1 : 2) + (more ? 2 : 0))
        func snap(_ x: CGFloat) -> CGFloat { (x * px).rounded() / px }
        /// `a` to `b` in uneven strips, without the edge at `b`.
        func split(_ a: CGFloat, _ b: CGFloat) -> [CGFloat] {
            guard b - a > 1 else { return [] }
            let n = min(max(Int(((b - a) / ((v ? 0.150 : 0.105) * (more ? 0.62 : 1) * u)).rounded()), 1), 40)
            let w = (0..<n).map { _ in r.range(0.62, 1.38) }, total = w.reduce(0, +)
            var x = a
            return [a] + w.dropLast().map { x += (b - a) * CGFloat($0 / total); return snap(x) }
        }
        let lo = v ? area.minX : area.minY, hi = v ? area.maxX : area.maxY
        var edges: [CGFloat], blade: CGFloat
        if v || context.overDesktop {
            edges = split(lo, hi) + [hi]
            if edges.count < 2 { edges = [lo, hi] }     // (a picture a point wide)
            let aim = v ? block.origins[0].x + block.width(0) / 2 : block.rows[0].base + 0.34 * block.size
            blade = edges.dropFirst().dropLast().min { abs($0 - aim) < abs($1 - aim) } ?? aim
        } else {
            // A strip and its neighbour for every row, meeting in the middle of its letters.
            let f = block.size, foot = snap(max(block.rows.last!.base - 0.27 * f, lo)), top = snap(min(block.rows[0].base + 0.79 * f, hi))
            edges = split(lo, foot)
            for q in block.rows.reversed() { edges += [max(snap(q.base - 0.27 * f), lo), snap(q.base + 0.26 * f)] }
            edges += split(top, hi) + [hi]
            blade = snap(block.rows[0].base + 0.26 * f)
        }
        let throwing = (0..<edges.count - 1).map { CGFloat(($0 % 2 == 0 ? 1 : -1) * r.range(0.35, 1)) }
        return Cuts(vertical: v, edges: edges, throwing: throwing, blade: blade)
    }

    /// Strip `s` of the picture: its frame on the screen.
    private func frame(_ c: Cuts, _ s: Int) -> CGRect {
        c.vertical ? CGRect(x: c.edges[s], y: area.minY, width: c.edges[s + 1] - c.edges[s], height: area.height)
                   : CGRect(x: area.minX, y: c.edges[s], width: area.width, height: c.edges[s + 1] - c.edges[s])
    }

    /// The picture's strips, laid out the way `c` cuts.
    private func lay(_ c: Cuts) {
        guard laid !== c else { return }
        laid = c
        while strips.count < c.edges.count - 1 {
            let l = Cut.picture(cover.square, .zero, scale: context.scale), d = CALayer()
            d.contentsGravity = .resize
            l.addSublayer(d); whole.addSublayer(l)
            strips.append(Strip(layer: l, shade: d))
        }
        for (s, p) in strips.enumerated() {
            guard c.strips.contains(s) else { p.layer.isHidden = true; continue }
            let f = frame(c, s), w = min(0.034 * context.unit, (c.vertical ? f.width : f.height) * 0.6)
            p.layer.isHidden = false
            p.layer.frame = f
            // The shadow its neighbour (to the left, or above) casts on it.
            p.shade.contents = c.vertical ? sideShade : topShade
            p.shade.frame = c.vertical ? CGRect(x: 0, y: 0, width: w, height: f.height) : CGRect(x: 0, y: f.height - w, width: f.width, height: w)
        }
    }

    /// 1, falling to 0 as the next line comes: everything is whole by then, even if the words ran
    /// right up to it, so the cuts can change direction unseen.
    private func open(_ i: Int, _ t: Double) -> Double {
        guard i + 1 < clock.appear.count else { return 1 }
        let end = clock.appear[i + 1], close = max(min(0.24, (end - clock.appear[i]) * 0.4), 0.01)
        return 1 - LyricsEase.smooth((t - (end - close)) / close)
    }

    /// How far a held note has pulled its strips apart: slowly for as long as it lasts, shut with a snap.
    private func pull(_ v: LyricsFeel.Voice, _ t: Double) -> Double {
        let end = v.end - 0.06
        return t < end ? v.swell(t) : v.swell(end) * (1 - LyricsEase.spring(t - end, response: 0.26, damping: 0.62))
    }

    /// How far out of true strip `s` is at `t`, in line `i`: −1…1 (and past it in the chorus).
    private func shift(_ c: Cuts, _ s: Int, _ t: Double, line i: Int, _ block: CutBlock, held: CutNote?, pull: Double) -> CGFloat {
        let words = track.lines[i].words, n = Double(words.count), end = i + 1 < clock.appear.count ? clock.appear[i + 1] : .infinity
        let room = end - clock.appear[i], more = inChorus(i)
        var apart = LyricsEase.smooth((t - clock.appear[i]) / min(0.30, max(room * 0.4, 0.01))), wave = 0.0
        for (k, w) in words.enumerated() where t > w.start {
            let from = c.vertical ? block.origins[k].x + block.width(k) / 2 : block.origins[k].y + block.size * 0.36
            let far = Double(abs(c.mid(s) - from) / context.unit)
            let x = (t - w.start - far * 0.28) / 0.62
            guard x > 0 else { continue }
            apart -= LyricsEase.outCubic(x) / n
            if x < 1 { wave += sin(.pi * x) * (1 - x) * exp((more ? -0.5 : -1.6) * far) }
        }
        var off = max(apart, 0) + (more ? 0.75 : 0.45) * min(wave, 1)
        if let held, held.line == i {
            let at = c.vertical ? block.origins[held.word].x + block.width(held.word) / 2 : block.origins[held.word].y + block.size * 0.30
            off += 0.55 * pull * exp(-3 * Double(abs(c.mid(s) - at) / context.unit))
        }
        return c.throwing[s] * CGFloat(off * open(i, t)) * (more ? 1.35 : 1)
    }

    override func render(at t: Double) {
        let still = context.reduceMotion, desk = context.overDesktop, intro = clock.title(t)
        if let title { Cut.set(title, intro) }
        Cut.set(whole, desk ? 1 - intro : 1)
        let now = clock.current(t)
        let line = now ?? 0
        for i in rows.keys where i > line || i < line - 1 { rows.removeValue(forKey: i)!.layer.removeFromSuperlayer() }
        let held = now.flatMap { note(at: t, line: $0) }, pull = held.map { still ? 0 : self.pull($0.voice, t) } ?? 0

        // The picture
        let r = row(line), c = r.cuts, v = c.vertical
        lay(c)
        let p = side * (still || desk ? 1 : 1 + 0.018 * CGFloat(sin(t * 2 * .pi / 47)))
        /// The part of the picture behind `f`, slid `off` along its strip.
        func part(_ f: CGRect, _ off: CGFloat) -> CGRect {
            let x = f.minX - (area.midX - p / 2) - (v ? 0 : off), y = f.minY - (area.midY - p / 2) - (v ? off : 0)
            return CGRect(x: min(max(x / p, 0), 1 - f.width / p), y: min(max(y / p, 0), 1 - f.height / p), width: f.width / p, height: f.height / p)
        }
        var offs = [CGFloat](repeating: 0, count: c.edges.count - 1)
        if !still, now != nil { for s in c.strips { offs[s] = shift(c, s, t, line: line, r.block, held: held, pull: pull) } }
        for s in c.strips {
            let q = strips[s], f = frame(c, s), move = offs[s] * reach
            if desk {
                let at = CGPoint(x: f.midX + (v ? 0 : move), y: f.midY + (v ? move : 0))
                if q.layer.position != at { q.layer.position = at }
            }
            // Over the whole screen the strips stay put and the picture slides inside them.
            let k = part(f, desk ? 0 : move)
            if q.layer.contentsRect != k { q.layer.contentsRect = k }
            // The strip to the left is before it, the one above after it.
            let beside = v ? (s > 0 ? offs[s - 1] : offs[s]) : (s + 1 < offs.count ? offs[s + 1] : offs[s])
            Cut.set(q.shade, Double(min(abs(offs[s] - beside) * 1.4, 1)))
        }
        cutOpen(t, now)

        // The words
        guard let now else { r.layer.removeFromSuperlayer(); return }
        for i in max(now - 1, 0)...now {
            let gone = LyricsEase.ramp(t, from: clock.leave[i], 0.28)
            if gone >= 1 { if i < now { rows.removeValue(forKey: i)?.layer.removeFromSuperlayer() } else { rows[i]?.layer.removeFromSuperlayer() }; continue }
            let r = row(i)
            if r.layer.superlayer == nil { front.insertSublayer(r.layer, at: 0) }
            pose(r, i, t, gone: gone, held: held?.line == i ? held : nil, pull: pull, offs: i == now ? offs : nil)
            for b in r.bars where !b.layer.isHidden {
                let k = part(b.layer.frame, i == now ? offs[b.strip] * reach : 0)
                if b.layer.contentsRect != k { b.layer.contentsRect = k }
            }
        }
    }

    /// The count-in: over a break a blade crosses the whole cover where the next line will open it, and is through as it does.
    private func cutOpen(_ t: Double, _ now: Int?) {
        guard let rest = feel.rest(at: t) ?? feel.rests.last(where: { $0.end <= t && t < $0.end + 0.1 }), let next = rest.next else { Cut.set(blade, 0); return }
        let from = rest.start + clock.quiet(rest, 1.2), to = clock.appear[next], part = LyricsEase.clamp((t - from) / max(to - from, 0.1)), still = context.reduceMotion
        // (With Reduce Motion the cut lies there from the start, and only brightens.)
        let x = still ? 1 : part
        let a = LyricsEase.smooth(LyricsEase.ramp(t, from: from, 0.5)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: to, 0.25)))
        Cut.set(blade, a * (still ? 0.15 + 0.85 * part : 1))
        guard a > 0.004 else { return }
        let c = coming(next), u = context.unit, w = 0.006 * u, done = area.width * CGFloat(x), down = area.height * CGFloat(x), rtl = !c.vertical && Cut.isRTL(track.lines[next].words)
        let line = c.vertical ? CGRect(x: c.blade - w / 2, y: area.maxY - down, width: w, height: down) : CGRect(x: rtl ? area.maxX - done : area.minX, y: c.blade - w / 2, width: done, height: w)
        if bladeLine.frame != line {
            bladeLine.frame = line
            bladeShade.frame = c.vertical ? line.offsetBy(dx: w, dy: 0).insetBy(dx: -w / 2, dy: 0) : line.offsetBy(dx: 0, dy: -w).insetBy(dx: 0, dy: -w / 2)
            glint.position = c.vertical ? CGPoint(x: c.blade, y: line.minY) : CGPoint(x: rtl ? line.minX : line.maxX, y: c.blade)
        }
    }
    private var ahead: (line: Int, cuts: Cuts)?
    private func coming(_ i: Int) -> Cuts {
        if let a = ahead, a.line == i { return a.cuts }
        let c = cuts(i, block(i))
        ahead = (i, c)
        return c
    }

    private func block(_ i: Int) -> CutBlock {
        let u = context.unit, safe = context.safe
        if context.overDesktop {
            return CutBlock(lines, i, context, base: 0.125 * u, weight: .heavy, box: CGSize(width: min(0.84 * u, safe.width), height: min(0.56 * u, safe.height)))
        }
        return CutBlock(lines, i, context, base: (inChorus(i) ? 0.196 : 0.168) * u, weight: .heavy,
                        box: CGSize(width: safe.width * (isVertical(i) ? 0.94 : 0.90), height: safe.height * 0.72), place: isVertical(i) ? .foot : .side, rows: 2)
    }

    private func row(_ i: Int) -> Row {
        if let r = rows[i] { return r }
        let b = block(i), c = cuts(i, b), r = Row(b, c), desk = context.overDesktop
        r.layer.frame = CGRect(origin: .zero, size: context.size)
        if desk {
            let k = b.size / CutBlock.ref
            for ((o, at), h) in zip(zip(b.words, b.origins), Cut.halos(b.words.map { ($0.path, $0.box) }, em: CutBlock.ref, color: cover.shadow)) {
                h.position = CGPoint(x: at.x + o.width * k / 2, y: at.y + (o.ascent - o.descent) * k / 2)
                h.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
                r.layer.addSublayer(h); r.halos.append(h)
            }
        } else { r.bars = bars(i, r) }
        r.pieces = zip(b.words, b.origins).map { o, at in halves(o, at, r) }
        rows[i] = r
        return r
    }

    /// The dark strips under a line's words.
    private func bars(_ i: Int, _ r: Row) -> [Bar] {
        let b = r.block, c = r.cuts, f = b.size, words = track.lines[i].words, u = context.unit
        let drawn = words.indices.filter { !b.words[$0].path.isEmpty }      // (an emoji has no outline: no dark strip with nothing on it)
        var out: [Bar] = []
        for s in c.strips {
            var on: [Int], reach: [(at: Double, to: CGFloat)] = [], jag = abs(c.throwing[s])
            if c.vertical {
                on = drawn.filter { b.origins[$0].x + b.width($0) + 0.05 * f > c.edges[s] && b.origins[$0].x - 0.05 * f < c.edges[s + 1] }
                for k in on { reach.append((words[k].start, b.origins[k].y + 0.90 * f - area.minY)) }
                jag *= 0.13 * u
            } else {
                on = drawn.filter { b.rows[b.row[$0]].base + 0.7 * f > c.edges[s] && b.rows[b.row[$0]].base < c.edges[s + 1] }
                for k in on { reach.append((words[k].start, (b.rtl ? area.maxX - b.origins[k].x : b.origins[k].x + b.width(k) - area.minX) + 0.30 * f)) }
                jag *= 0.16 * u
            }
            guard !on.isEmpty else { continue }
            let l = Cut.picture(cover.dim(inChorus(i)), .zero, scale: context.scale), e = CALayer()
            e.backgroundColor = (inChorus(i) ? accent : cover.rim).cg.copy(alpha: 0.9)
            l.isHidden = true; l.opacity = 1
            l.addSublayer(e); r.layer.addSublayer(l)
            out.append(Bar(layer: l, edge: e, strip: s, reach: reach, jag: jag, words: on))
        }
        return out
    }

    /// A word in two along the strip edge nearest its middle: one clean cut.
    private func halves(_ o: LyricsText.Outline, _ at: CGPoint, _ r: Row) -> [(layer: CAShapeLayer, way: CGFloat)] {
        let k = r.block.size / CutBlock.ref, v = r.cuts.vertical, polygons = Self.flat(o.path, CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: at.x, ty: at.y))
        var lo = CGFloat.infinity, hi = -CGFloat.infinity
        for g in polygons { for q in g { let x = v ? q.x : q.y; lo = min(lo, x); hi = max(hi, x) } }
        guard lo < hi else { return [] }
        let mid = v ? (lo + hi) / 2 : at.y + 0.30 * r.block.size, near = r.cuts.edges.dropFirst().dropLast().min { abs($0 - mid) < abs($1 - mid) } ?? mid
        // No strip edge near enough: it's cut where it would look best.
        let e = near > lo + 0.22 * (hi - lo) && near < hi - 0.22 * (hi - lo) ? near : (v ? mid : min(max(mid, lo + 0.3 * (hi - lo)), hi - 0.3 * (hi - lo)))
        let s = r.cuts.edges.lastIndex { $0 <= e + 0.01 } ?? 0, way: CGFloat = r.cuts.throwing[min(s, r.cuts.throwing.count - 1)] < 0 ? -1 : 1
        return [true, false].compactMap { above in
            let path = CGMutablePath()
            for g in polygons {
                let a = Self.clip(g, at: e, keepAbove: above, vertical: v)
                if a.count > 2 { path.addLines(between: a); path.closeSubpath() }
            }
            guard !path.isEmpty else { return nil }
            let l = CAShapeLayer()
            l.path = path
            l.contentsScale = context.scale
            l.isHidden = true
            r.layer.addSublayer(l)
            return (l, above ? way : -way)
        }
    }

    /// A path as polygons.
    private static func flat(_ p: CGPath, _ m: CGAffineTransform) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], now: [CGPoint] = [], last = CGPoint.zero
        p.applyWithBlock { e in
            let q = e.pointee.points
            func curve(_ f: (CGFloat) -> CGPoint, _ n: Int) { for i in 1...n { now.append(f(CGFloat(i) / CGFloat(n)).applying(m)) } }
            switch e.pointee.type {
            case .moveToPoint: if now.count > 2 { out.append(now) }; now = [q[0].applying(m)]; last = q[0]
            case .addLineToPoint: now.append(q[0].applying(m)); last = q[0]
            case .addQuadCurveToPoint:
                let a = last, b = q[0], c = q[1]
                curve({ t in let s = 1 - t; return CGPoint(x: s * s * a.x + 2 * s * t * b.x + t * t * c.x, y: s * s * a.y + 2 * s * t * b.y + t * t * c.y) }, 10)
                last = c
            case .addCurveToPoint:
                let a = last, b = q[0], c = q[1], d = q[2]
                curve({ t in
                    let s = 1 - t, k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
                    return CGPoint(x: k0 * a.x + k1 * b.x + k2 * c.x + k3 * d.x, y: k0 * a.y + k1 * b.y + k2 * c.y + k3 * d.y)
                }, 14)
                last = d
            default: if now.count > 2 { out.append(now) }; now = []
            }
        }
        if now.count > 2 { out.append(now) }
        return out
    }

    /// The part of a polygon on one side of a line across x (or y). Winding survives, so counters
    /// stay open.
    private static func clip(_ g: [CGPoint], at e: CGFloat, keepAbove: Bool, vertical v: Bool) -> [CGPoint] {
        guard var a = g.last else { return [] }
        var out: [CGPoint] = []
        func inside(_ p: CGPoint) -> Bool { let x = v ? p.x : p.y; return keepAbove ? x >= e : x <= e }
        for b in g {
            if inside(a) != inside(b) {
                let k = v ? (e - a.x) / (b.x - a.x) : (e - a.y) / (b.y - a.y)
                out.append(v ? CGPoint(x: e, y: a.y + (b.y - a.y) * k) : CGPoint(x: a.x + (b.x - a.x) * k, y: e))
            }
            if inside(b) { out.append(b) }
            a = b
        }
        return out
    }

    private func pose(_ r: Row, _ i: Int, _ t: Double, gone: Double, held: CutNote?, pull: Double, offs: [CGFloat]?) {
        let still = context.reduceMotion, line = track.lines[i], v = r.cuts.vertical, f = r.block.size, u = context.unit
        let out = CGFloat(LyricsEase.smooth(gone)), here = 1 - LyricsEase.smooth(gone * 1.5), bright = inChorus(i) ? accent : colors.highlight, cBright = inChorus(i) ? cAccent : cNow

        // The dark strips come up under the words, a moment ahead of them.
        let hair = max(0.0035 * u, 1), most = v ? area.height : area.width
        for b in r.bars {
            var x: CGFloat = 0, seen = 0.0
            for q in b.reach {
                let since = t - q.at + 0.09
                guard since > 0 else { continue }
                seen = max(seen, LyricsEase.smooth(since / 0.25))
                let to = q.to + b.jag
                if to > x { x += (to - x) * (still ? 1 : CGFloat(LyricsEase.spring(since, response: 0.40, damping: 0.80))) }
            }
            if !still {
                if let held, b.words.contains(held.word) { x += (v ? 0.15 : 0.34) * u * CGFloat(pull) * (0.45 + 0.55 * b.jag / ((v ? 0.13 : 0.16) * u)) }
                // They beat with the picture's strips.
                if let offs, x > 0 { x += min(abs(offs[b.strip]), 1.4) * (inChorus(i) ? 0.085 : 0.04) * u }
                x *= 1 - out
            }
            x = min(x, most)
            Cut.set(b.layer, still ? seen * here : x > 0.5 ? 1 : 0)
            guard x > 0.5 else { continue }
            let s = frame(r.cuts, b.strip)
            b.layer.frame = v ? CGRect(x: s.minX, y: s.minY, width: s.width, height: x) : CGRect(x: r.block.rtl ? s.maxX - x : s.minX, y: s.minY, width: x, height: s.height)
            b.edge.frame = v ? CGRect(x: 0, y: x - hair, width: s.width, height: hair) : CGRect(x: r.block.rtl ? 0 : x - hair, y: 0, width: hair, height: s.height)
        }

        for (k, word) in line.words.enumerated() {
            let done = k + 1 < line.words.count ? LyricsEase.ramp(t, from: line.words[k + 1].start, 0.28) : LyricsEase.ramp(t, from: feel.voice(i, k).end + 0.25, 0.5)
            let color = done <= 0 ? cBright : done >= 1 ? cText : bright.mixed(colors.text, done).cg
            let since = t - word.start, a = LyricsEase.smooth(since / (still ? 0.25 : 0.09)) * here
            if !r.halos.isEmpty { Cut.set(r.halos[k], a) }
            // Held, a word stays whole and swells while the picture pulls apart round it: a cut left open in it reads as struck out.
            let grow = !still && held?.word == k ? 1 + 0.075 * CGFloat(pull) : 1, b = r.block
            let mid = CGPoint(x: b.origins[k].x + b.width(k) / 2, y: b.origins[k].y + 0.35 * f)
            for q in r.pieces[k] {
                Cut.set(q.layer, a)
                guard since > 0 else { continue }
                Cut.fill(q.layer, color)
                var off: CGFloat = 0
                if !still {
                    off = q.way * f * (0.34 * CGFloat(1 - LyricsEase.spring(since, response: 0.30, damping: 0.86)) + 0.30 * out)
                }
                if abs(off) < 0.05 { off = 0 }
                let at = CGPoint(x: mid.x * (1 - grow) + (v ? 0 : off), y: mid.y * (1 - grow) + (v ? off : 0)), size = CGAffineTransform(scaleX: grow, y: grow)
                if q.layer.position != at { q.layer.position = at }
                if q.layer.affineTransform() != size { q.layer.setAffineTransform(size) }
            }
        }
    }
}
