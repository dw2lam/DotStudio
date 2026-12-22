//  LyricsSceneOrbit.swift — the Orbit style: the cover as a picture disc, the words round its edge (LyricScene has
//  the rules, LyricsSceneCutout what the cut-cover styles share).

import AppKit
import QuartzCore
import CoreText

/// The cover pressed as a picture disc, larger than the screen has room for, with the line set round its edge. The
/// ring eases round so the word being sung is upright, near the top; where there's room, finished lines spread outwards
/// like ripples.
/// A held word stretches along its arc while rings run out through the grooves; the chorus fills the disc with rings
/// of its line, each turning at its own speed; in a break the view draws back to the whole record, and a ring round
/// its edge closes as the next line comes.
final class OrbitLyricScene: LyricScene {
    private struct Letter { let layer: CAShapeLayer, halo: CALayer?, along: CGFloat }
    private struct Word {
        /// Its layer, or for a held word its letters', one by one.
        let layer: CAShapeLayer?, halo: CALayer?, letters: [Letter]
        /// Its place round the ring (clockwise from the top) and its half-extent.
        let angle: Double, half: CGSize, centre: CGPoint
    }
    private final class Ring {
        let layer = CALayer()
        var words: [Word] = [], radius: CGFloat = 0
        /// The turn that sets each word where it's sung.
        var turns: [Double] = []
        /// In the chorus: the line all the way round the disc, more than once.
        var echoes: [(layer: CAShapeLayer, speed: Double)] = []
    }

    /// A finished line's ring, × the radius of the next.
    private static let spread = 1.30

    private let lines: CutLines, clock: CutClock
    private let colors: LyricsColors, accent: RGBA
    private let cText: CGColor, cNow: CGColor, cAccent: CGColor, cWait: CGColor
    /// The record's middle and radius while words are sung, how far out type may reach, and the type's size.
    private let mid: CGPoint, disc: CGFloat, outer: CGFloat, base: CGFloat
    /// Where the record is when it's shown whole: in a break, and under the song's title.
    private let whole: (at: CGPoint, k: CGFloat), opening: (at: CGPoint, k: CGFloat)
    /// The view never moves: Reduce Motion, and a span, where the record is a dome over both displays.
    private let fixed: Bool
    /// There's room past the words for the lines before them.
    private let roomy: Bool
    private let stage = CALayer(), record = CALayer(), plate = CALayer(), glow: CALayer, ringsHost = CALayer(), echoHost = CALayer()
    private var waves: [CALayer] = []
    private let waveNow: CGImage, waveChorus: CGImage
    /// The cover's shadow, kept as Repeat keeps it.
    private let shadow: RGBA
    private let orbits = CALayer(), rail = CAShapeLayer(), run = CAShapeLayer(), head: CALayer
    /// The part of the edge the count-in runs along: ±this from the top.
    private let sweep: Double
    private let title: CALayer?
    private var rings: [Int: Ring] = [:]
    /// When line i's ring fades for good: the first long gap after it.
    private var quiet: [Double] = []
    private var spin = CutRoad()

    override init(track: LyricsTrack, context: LyricSceneContext) {
        lines = CutLines(track)
        clock = CutClock(lines.track)
        colors = Cut.colors(context.colors)
        accent = colors.accent ?? colors.highlight
        cText = colors.text.cg; cNow = colors.highlight.cg; cAccent = accent.cg; cWait = colors.secondary.cg
        let u = context.unit, desk = context.overDesktop, safe = context.safe, wide = context.isWide && !desk
        fixed = context.reduceMotion || wide
        base = (desk ? 0.082 : wide ? 0.150 : 0.132) * u * context.typeScale
        // As large as the screen's width allows; what doesn't fit below the foot of the screen is out of sight.
        outer = desk ? min(min(safe.width, safe.height) / 2, 0.66 * u) * 0.84 : wide ? min(safe.width * 0.46, 1.62 * u) : min(safe.width / 2, 0.78 * u)
        roomy = !desk && !wide && safe.height / 2 > outer * (Self.spread + 0.04)
        disc = max(outer - 1.13 * base - 0.012 * u, 0.3 * outer)
        mid = CGPoint(x: safe.midX, y: desk ? safe.midY : min(safe.midY, safe.maxY - outer))
        let there = CGPoint(x: safe.midX, y: safe.midY), short = min(safe.width, safe.height) / 2
        whole = fixed ? (mid, 1) : (there, (desk ? min(short, outer) : short - 0.006 * u) / (disc * 1.055))
        opening = fixed ? (mid, 1) : (there, (desk ? 0.82 : 1) * min(short - 0.125 * u, 0.55 * u) / disc)
        let cover = CutCover.of(context)
        waveNow = cover.wave(colors.highlight); waveChorus = cover.wave(accent)
        shadow = cover.shadow
        head = Cut.picture(cover.light, CGRect(x: 0, y: 0, width: 0.10 * u, height: 0.10 * u))
        glow = Cut.picture(cover.glow, CGRect(x: -disc * 2.1, y: -disc * 2.1, width: disc * 4.2, height: disc * 4.2))
        let visible = fixed ? acos(Double(min(max((context.safe.minY - mid.y) / (disc * 1.055), -1), 1))) : .pi
        sweep = visible > 2.8 ? .pi : visible - 0.08
        title = desk ? nil : CALayer()
        super.init(track: lines.track, context: context)

        let box = CGRect(origin: .zero, size: context.size)
        if !desk { root.addSublayer(Cut.picture(cover.around, box)) }
        // Everything on the stage is drawn about the record's middle.
        root.addSublayer(stage)
        if !desk { stage.addSublayer(glow) }       // (its haze would be a smudge on a desktop)
        circles(u)
        stage.addSublayer(record)
        let face = CGRect(x: -disc, y: -disc, width: 2 * disc, height: 2 * disc)
        plate.contents = cover.disc
        plate.frame = face
        plate.minificationFilter = .trilinear
        record.addSublayer(plate)
        for _ in 0..<3 {
            let w = Cut.picture(waveNow, face)
            w.opacity = 0; w.isHidden = true
            record.addSublayer(w); waves.append(w)
        }
        // The light on the grooves stays where it is while the picture turns under it; so does the rim, a line that's
        // crisp at any size.
        record.addSublayer(Cut.picture(CutCover.sheen, face))
        let rim = CAShapeLayer()
        rim.path = CGPath(ellipseIn: face.insetBy(dx: 0.004 * disc, dy: 0.004 * disc), transform: nil)
        rim.fillColor = nil; rim.strokeColor = cover.rim.cg; rim.lineWidth = 0.009 * disc; rim.contentsScale = context.scale
        record.addSublayer(rim)
        stage.addSublayer(echoHost)
        stage.addSublayer(ringsHost)
        if let title { letter(title, u); root.addSublayer(title) }
        var k = Double.infinity
        quiet = lines.track.lines.indices.reversed().map { i in
            let next = i + 1 < clock.appear.count ? clock.appear[i + 1] : .infinity
            if clock.leave[i] < next { k = clock.leave[i] }
            return k
        }.reversed()
        let f = feel
        spin = CutRoad(until: (lines.track.lines.last?.end ?? 0) + 8) { 0.13 + 0.16 * f.lift(at: $0) + 0.09 * f.calm(at: $0) }
    }

    /// The chorus's orbits, out past the words, and the ring that counts a break down.
    private func circles(_ u: CGFloat) {
        func ring(_ l: CAShapeLayer, _ r: CGFloat, _ width: CGFloat, _ c: CGColor, _ half: Double) {
            let p = CGMutablePath()
            p.addArc(center: .zero, radius: r, startAngle: .pi / 2 + CGFloat(half), endAngle: .pi / 2 - CGFloat(half), clockwise: true)
            l.path = p; l.fillColor = nil; l.strokeColor = c; l.lineWidth = width; l.contentsScale = context.scale
        }
        // (Between the lines already sung, where those have room.)
        for (k, a) in roomy ? [(1.045, 0.75), (1.36, 0.5), (1.77, 0.32)] : [(1.10, 0.75), (1.24, 0.5), (1.42, 0.32)] {
            let l = CAShapeLayer()
            ring(l, outer * CGFloat(k), 0.0035 * u, accent.cg.copy(alpha: a)!, .pi)
            orbits.addSublayer(l)
        }
        orbits.opacity = 0; orbits.isHidden = true
        stage.addSublayer(orbits)
        let r = disc * 1.045, w = 0.013 * u / max(whole.k, 0.3)
        // From the top all the way round to the top.
        ring(rail, r, w * 0.55, colors.text.cg.copy(alpha: 0.26)!, sweep)
        ring(run, r, w, colors.highlight.cg, sweep)
        if sweep == .pi { for l in [rail, run] {
            let p = CGMutablePath()
            p.addArc(center: .zero, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
            l.path = p
        } }
        run.lineCap = .round; rail.lineCap = .round
        for l in [rail, run, head] { l.opacity = 0; l.isHidden = true; stage.addSublayer(l) }
    }

    /// The title round the record's edge: over the top, with the artist under its foot — or after it, where the foot isn't in sight.
    private func letter(_ title: CALayer, _ u: CGFloat) {
        title.frame = CGRect(origin: .zero, size: context.size)
        func add(_ path: CGPath, _ c: RGBA, _ at: CGPoint) {
            let l = CAShapeLayer()
            l.path = path; l.fillColor = c.cg; l.position = at; l.contentsScale = context.scale
            title.addSublayer(l)
        }
        let quiet = colors.text.mixed(colors.secondary, 0.5)
        if fixed {
            var f = 0.085 * u, a = context.title.isEmpty ? 0 : outline(context.title, f, .semibold).width, b = context.artist.isEmpty ? 0 : outline(context.artist, f, .regular).width
            let r = disc + 0.05 * u, gap = a > 0 && b > 0 ? 0.5 * f : 0, fit = min(1, CGFloat(min(sweep, 1.3)) * 1.9 * r / max(a + gap + b, 1))
            f *= fit; a *= fit; b *= fit
            let from = -(a + gap * fit + b) / 2
            if a > 0 { add(bend(context.title, f, .semibold, radius: r, from: from), colors.text, mid) }
            if b > 0 { add(bend(context.artist, f, .regular, radius: r, from: -from - b), quiet, mid) }
            return
        }
        let d = disc * opening.k, v = d / 0.325
        for (s, top) in [(context.title, true), (context.artist, false)] where !s.isEmpty {
            var f = (top ? 0.066 : 0.042) * v, w = outline(s, f, top ? .semibold : .medium).width
            let fit = min(1, 2.5 * d / max(w, 1)); f *= fit; w *= fit
            let r = d + 0.034 * v + (top ? 0.22 : 0.80) * f
            add(bend(s, f, top ? .semibold : .medium, radius: r, from: -w / 2, under: !top), top ? colors.text : quiet, opening.at)
        }
    }

    private func outline(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> (line: CTLine, width: CGFloat) {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: LyricsText.font(context.font, size: size, weight: weight) as NSFont]))
        return (l, CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)))
    }

    /// Text along a circle about the origin, glyph by glyph, starting `from` points clockwise of
    /// the top — or, `under`, of the bottom, anticlockwise with its feet outwards.
    private func bend(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, radius r: CGFloat, from: CGFloat, under: Bool = false) -> CGPath {
        let out = CGMutablePath()
        for run in CTLineGetGlyphRuns(outline(s, size, weight).line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n), adv = [CGSize](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &at)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &adv)
            for i in 0..<n {
                let a = (from + at[i].x + adv[i].width / 2) / r
                var m = CGAffineTransform(translationX: r * sin(a), y: (under ? -r : r) * cos(a)).rotated(by: under ? a : -a)
                    .translatedBy(x: -adv[i].width / 2, y: at[i].y)
                if let p = CTFontCreatePathForGlyph(f, glyphs[i], &m) { out.addPath(p) }
            }
        }
        return out
    }

    private func ring(_ i: Int) -> Ring {
        if let r = rings[i] { return r }
        let words = track.lines[i].words, r = Ring(), still = context.reduceMotion, desk = context.overDesktop, chorus = inChorus(i)
        let widths = words.map { max(outline($0.text, 100, .bold).width, 1) / 100 }, gaps = lines.spaces(i, 0.28)
        let length = widths.reduce(0, +) + gaps.reduce(0, +)
        // Smaller type sits on a wider circle. A long line shrinks to fit over the top; past that it
        // runs on, and only the part near the top shows. One word never wraps past the sides.
        func radius(_ f: CGFloat) -> CGFloat { outer - 0.80 * f }
        var f = base * (chorus ? 1.10 : 1)
        let room = CGFloat(2 * min(sweepOf(f), 2.4)), least = still ? 0 : base * 0.68
        while f > least, length * f / radius(f) > room { f *= 0.96 }
        while f > 1, widths.max()! * f / radius(f) > min(room, 2.3) { f *= 0.96 }
        r.radius = radius(f)
        let way: CGFloat = Cut.isRTL(words) ? -1 : 1
        func shade(_ p: CGPath, _ b: CGRect, _ at: CGPoint) -> CALayer? {
            guard desk, !p.isEmpty else { return nil }
            let h = Cut.halo(p, box: b, em: f, color: shadow)
            h.position = at
            r.layer.insertSublayer(h, at: 0)
            return h
        }
        var x = -length * f / 2
        for (k, w) in words.enumerated() {
            x += gaps[k] * f
            let wide = widths[k] * f, centre = x + wide / 2, from = way * centre - wide / 2, a = Double(way * centre / r.radius), half = CGSize(width: wide / 2, height: 0.5 * f)
            x += wide
            let glyphs = feel.voice(i, k).held > 0.12 && !still ? LyricsText.letters(w.text, font: LyricsText.font(context.font, size: f, weight: .bold)) : []
            if glyphs.count > 1 || (glyphs.count == 1 && w.text.count == 1) {
                let letters = glyphs.map { g -> Letter in
                    let l = CAShapeLayer(), b = CGRect(x: g.x, y: 0, width: max(g.width, 1), height: 0.72 * f)
                    l.bounds = b; l.anchorPoint = CGPoint(x: 0.5, y: 0); l.path = g.path; l.contentsScale = context.scale
                    let h = shade(g.path, b, .zero)
                    if let h { h.anchorPoint = CGPoint(x: 0.5, y: (b.minY - h.bounds.minY) / h.bounds.height) }
                    r.layer.addSublayer(l)
                    return Letter(layer: l, halo: h, along: g.x + g.width / 2 - wide / 2)
                }
                r.words.append(Word(layer: nil, halo: nil, letters: letters, angle: a, half: half, centre: .zero))
                continue
            }
            let path = bend(w.text, f, .bold, radius: r.radius, from: from)
            let l = CAShapeLayer(), b = path.isEmpty ? CGRect(x: 0, y: r.radius, width: 1, height: 1) : path.boundingBoxOfPath, at = CGPoint(x: b.midX, y: b.midY)
            l.bounds = b
            l.position = at
            l.path = path
            l.contentsScale = context.scale
            r.layer.addSublayer(l)
            r.words.append(Word(layer: l, halo: shade(path, b, at), letters: [], angle: a, half: half, centre: at))
        }
        // The line stays as it's centred over the top, turned only as far as each word needs to be nearly upright.
        var rest = 0.0
        if context.isWide {             // two displays meet at the top: a space goes there
            let cuts = r.words.indices.dropFirst().map { (r.words[$0 - 1].angle + r.words[$0].angle) / 2 + Double(way * (r.words[$0 - 1].half.width - r.words[$0].half.width) / 2 / r.radius) }
            rest = cuts.min { abs($0) < abs($1) } ?? Double((r.words[0].half.width + 0.4 * f) / r.radius) * (i % 2 == 0 ? 1 : -1)
        }
        let tilt = context.isWide ? 0.95 : 0.34
        r.turns = r.words.map { still ? rest : min(max(rest, $0.angle - tilt), $0.angle + tilt) }
        if chorus {
            let size = 0.058 * (disc / 0.6), text = track.lines[i].text
            let l = CAShapeLayer(), rr = disc * 0.845, one = outline(text, size, .bold).width
            // One ring of it, pressed into the disc: as many times as fit, spaced to close the circle exactly.
            let times = max(Int(2 * .pi * rr / (one + 0.7 * size)), 1), step = 2 * .pi * rr / CGFloat(times), p = CGMutablePath()
            if one < 2 * .pi * rr - 0.3 * size {
                let bent = bend(text, size, .bold, radius: rr, from: -one / 2)
                for q in 0..<times { p.addPath(bent, transform: CGAffineTransform(rotationAngle: CGFloat(q) * step / rr)) }
                l.path = p; l.fillColor = accent.mixed(.white, 0.45).cg; l.contentsScale = context.scale
                echoHost.addSublayer(l)
                r.echoes.append((l, still ? 0 : 0.17))
            }
        }
        ringsHost.addSublayer(r.layer)
        rings[i] = r
        return r
    }
    /// How far round from the top type of size `f` can be seen.
    private func sweepOf(_ f: CGFloat) -> Double {
        let r = outer - 0.8 * f, y = (context.safe.minY - mid.y) / r
        return y <= -1 ? .pi : acos(Double(min(y, 1)))
    }
    private func drop(_ r: Ring) { r.layer.removeFromSuperlayer(); for e in r.echoes { e.layer.removeFromSuperlayer() } }

    override func render(at t: Double) {
        let still = context.reduceMotion, desk = context.overDesktop, intro = clock.title(t), lift = feel.lift(at: t)
        if let title { Cut.set(title, intro) }
        Cut.set(stage, desk ? 1 - intro : 1)
        let now = clock.current(t), held = now.flatMap { note(at: t, line: $0) }

        // The view: close on the record's edge while there are words, back to all of it when there are none.
        if !fixed {
            let back = CGFloat(back(t)), first = CGFloat(LyricsEase.smooth(clock.title(t - 0.35)))
            var at = mid, k: CGFloat = 1
            for (pose, q) in [(whole, back), (opening, first)] { at.x += (pose.at.x - at.x) * q; at.y += (pose.at.y - at.y) * q; k += (pose.k - k) * q }
            stage.position = at
            stage.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        } else { stage.position = mid }

        // The disc: a slow turn, and a small kick on every word.
        var kick = 0.0
        if let now, !still {
            for l in max(now - 1, 0)...now { for w in track.lines[l].words {
                let s = t - w.start
                if s > 0, s < 0.6 { kick += s < 0.07 ? s / 0.07 : pow(1 - (s - 0.07) / 0.53, 2) }
            } }
            kick = min(kick, 1.2)
        }
        if !still {
            plate.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(spin.at(t).truncatingRemainder(dividingBy: 2 * .pi))))
            let k = 1 + 0.012 * CGFloat(kick), g = 1 + 0.05 * CGFloat(kick)
            record.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            glow.setAffineTransform(CGAffineTransform(scaleX: g, y: g))
        }
        Cut.set(glow, 0.76 + 0.20 * min(kick, 1))
        groove(t, held, lift)
        countDown(t)
        Cut.set(orbits, 0.9 * lift)

        // The rings
        let first = now.map { max($0 - 3, 0) } ?? 0
        for i in rings.keys where now == nil || i > now! || i < first { drop(rings.removeValue(forKey: i)!) }
        guard let now else { return }
        for i in first...now { pose(i, now: now, t, held: held?.line == i ? held : nil) }
    }

    /// How far the view has drawn back, in a break: 0…1. The last line fades as it goes, or it would leave the screen.
    private func back(_ t: Double) -> Double { fixed ? 0 : feel.calm(at: t, after: 1.0, rise: 1.9, fall: 1.3, lead: 0.12) }

    /// A held note, running out through the grooves for as long as it lasts.
    private func groove(_ t: Double, _ held: CutNote?, _ lift: Double) {
        let picture = lift > 0.5 ? waveChorus : waveNow, still = context.reduceMotion, every = 0.72
        var shown = [Double](repeating: 0, count: 3), size = shown
        if let v = held?.voice {
            if still { shown[0] = 0.8 * v.swell(t); size[0] = 1 } else {
                let from = v.start + 0.10, last = Int(((t - from) / every).rounded(.down))
                for n in max(last - 2, 0)...max(last, 0) where last >= 0 && from + Double(n) * every < v.end - 0.15 {
                    let x = (t - from - Double(n) * every) / (3 * every)
                    guard x > 0, x < 1 else { continue }
                    size[n % 3] = 0.12 + 0.87 * (0.35 * x + 0.65 * LyricsEase.smooth(x))
                    shown[n % 3] = min(v.held * 1.3, 1) * LyricsEase.smooth(x * 7) * (1 - LyricsEase.smooth((x - 0.72) / 0.28))
                }
            }
        }
        for (n, w) in waves.enumerated() {
            Cut.set(w, shown[n])
            guard shown[n] > 0.004 else { continue }
            if w.contents as! CGImage? !== picture { w.contents = picture }
            w.setAffineTransform(CGAffineTransform(scaleX: CGFloat(size[n]), y: CGFloat(size[n])))
        }
    }

    /// The ring round the record: closed as the next line comes.
    private func countDown(_ t: Double) {
        var a = 0.0, x = 0.0
        if let r = feel.rest(at: t), r.end.isFinite {
            let from = r.start + (fixed ? clock.quiet(r, 1.4) + 0.5 : 1.7)
            a = LyricsEase.smooth(LyricsEase.ramp(t, from: from, 0.8)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.30, 0.3)))
            x = LyricsEase.ramp(t, from: from, max(r.end - 0.35 - from, 0.1))
        }
        Cut.set(rail, a); Cut.set(run, x > 0.001 ? a : 0); Cut.set(head, context.reduceMotion ? 0 : a)
        guard a > 0.004 else { return }
        run.strokeEnd = CGFloat(x)
        let at = CGFloat(sweep == .pi ? 2 * .pi * x : sweep * (2 * x - 1)), r = disc * 1.045
        head.position = CGPoint(x: r * sin(at), y: r * cos(at))
    }

    private func pose(_ i: Int, now: Int, _ t: Double, held: CutNote?) {
        let still = context.reduceMotion
        // −1 behind the disc, 0 the line being sung, then further out with every line since.
        var out = -1.0
        for j in i...now {
            let room = j + 1 < clock.appear.count ? clock.appear[j + 1] - clock.appear[j] : 1
            out += LyricsEase.smooth((t - clock.appear[j]) / min(0.62, max(room, 0.05)))
        }
        var a = out < 0 ? LyricsEase.smooth((out + 1) * 1.6 - 0.35) : 0
        if out >= 0 { a = still || !roomy ? 1 - LyricsEase.smooth(out * 1.6) : out < 1 ? 1 - 0.58 * out : out < 2 ? 0.42 - 0.24 * (out - 1) : 0.18 * (3 - out) }
        let ends = (1 - LyricsEase.smooth((t - quiet[i]) / 1.2)) * (1 - LyricsEase.smooth(back(t) * 2.7))
        a *= ends
        guard a > 0.004 else { if let r = rings[i] { Cut.set(r.layer, 0); for e in r.echoes { Cut.set(e.layer, 0) } }; return }
        let r = ring(i), words = track.lines[i].words, bright = inChorus(i) ? accent : colors.highlight, cBright = inChorus(i) ? cAccent : cNow
        Cut.set(r.layer, a)
        // The rings on the disc come with their line, and hand over to the next line's.
        for (n, e) in r.echoes.enumerated() {
            Cut.set(e.layer, (1 - abs(min(out, 1))) * ends * 0.66)
            if !e.layer.isHidden {
                let turned: Double = e.speed * t + 0.8 * Double(n), angle = turned.truncatingRemainder(dividingBy: 2 * Double.pi)
                e.layer.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(angle)))
            }
        }
        // Without room for it further out, a finished line only starts on its way, fading as one.
        let k = still ? 1 : roomy || out < 0 ? CGFloat(pow(Self.spread, out)) : 1 + 0.05 * CGFloat(out)

        var turn = r.turns[0]
        if !still {
            for n in words.indices.dropFirst() {
                let s = t - words[n].start + 0.10
                guard s > 0 else { break }
                turn += (r.turns[n] - r.turns[n - 1]) * LyricsEase.smooth(s / 0.5)
            }
            // Older rings keep turning, slowly.
            if i + 1 < clock.appear.count { turn += 0.05 * max(t - clock.appear[i + 1], 0) }
        }
        r.layer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(turn)).scaledBy(x: k, y: k))

        // A held word takes more of the arc, and the words beside it make way.
        let pull = still ? 0 : held?.voice.swell(t) ?? 0, long = held.map { r.words[$0.word] }
        let more = long.map { Double($0.half.width / r.radius) * 0.55 * pull } ?? 0
        for (n, w) in r.words.enumerated() {
            let word = words[n], since = t - word.start
            var angle = w.angle
            if let long, more > 0, n != held!.word { angle += angle < long.angle ? -more : more }
            let at = angle - turn, next = n + 1 < words.count ? words[n + 1].start : feel.voice(i, n).end + 0.4
            let lit = LyricsEase.smooth(since / 0.12), done = LyricsEase.smooth((t - next) / 0.35)
            // To come: quiet. Sung: bright.
            var o = 0.74 + 0.26 * lit - 0.06 * done
            // Nothing leaves the safe area: words fade where they would.
            // (Measured along the arc: how far up, down and to the sides its ends or the top of the ring between them reach.)
            let h = Double(w.half.width / r.radius), lo = at - h, hi = at + h, far = (r.radius + w.half.height) * k
            let up = lo < 0 && hi > 0 ? 1 : max(cos(lo), cos(hi)), down = min(cos(lo), cos(hi)), side = lo < -.pi / 2 && hi > -.pi / 2 || lo < .pi / 2 && hi > .pi / 2 ? 1 : max(abs(sin(lo)), abs(sin(hi)))
            let safe = context.safe, dx = abs(mid.x - safe.midX)
            let room = min(safe.width / 2 - dx - far * CGFloat(side), safe.maxY - mid.y - far * CGFloat(up), mid.y + far * CGFloat(down) - safe.minY)
            o *= LyricsEase.smooth(Double(room / (0.05 * context.unit)) + 0.9 - (roomy ? 0.7 * min(max(out, 0) * 4, 1) : 0))
            // Round the back, a long line never meets itself; a finished one keeps only what can be read.
            if !still { o *= 1 - LyricsEase.smooth((abs(at) - 2.35 + (roomy ? 1.1 * min(max(out, 0) * 2, 1) : 0)) / 0.5) }
            let pop = still ? 1 : 1 + min(0.06, 0.055 * w.half.height / w.half.width) * CGFloat(lit * (1 - done))      // (never into its neighbour)
            func color(_ lit: Double) -> CGColor {
                lit <= 0 ? cWait : done >= 1 ? cText : lit < 1 ? colors.secondary.mixed(bright, lit).cg : done <= 0 ? cBright : bright.mixed(colors.text, done).cg
            }
            if let l = w.layer {
                Cut.set(l, o)
                if let h = w.halo { Cut.set(h, o) }
                guard o > 0.004 else { continue }
                Cut.fill(l, color(lit))
                let d = CGFloat(w.angle - angle), m = CGAffineTransform(rotationAngle: d).scaledBy(x: pop, y: pop), at = w.centre.applying(CGAffineTransform(rotationAngle: d))
                for x in [l, w.halo].compactMap({ $0 }) { x.position = at; x.setAffineTransform(m) }
                continue
            }
            // Letter by letter as it's sung, each wider and further apart the longer it lasts.
            let sung = feel.voice(i, n).sung(t) * Double(w.letters.count), wide = n == held?.word ? CGFloat(pull) : 0
            for (q, l) in w.letters.enumerated() {
                Cut.set(l.layer, o)
                if let h = l.halo { Cut.set(h, o) }
                guard o > 0.004 else { continue }
                Cut.fill(l.layer, color(LyricsEase.smooth((sung - Double(q)) * 1.2)))
                let a = CGFloat(angle) + l.along * (1 + 0.55 * wide) / r.radius
                let m = CGAffineTransform(rotationAngle: -a).scaledBy(x: pop * (1 + 0.34 * wide), y: pop * (1 + 0.10 * wide)), at = CGPoint(x: r.radius * sin(a), y: r.radius * cos(a))
                for x in [l.layer, l.halo].compactMap({ $0 }) { x.position = at; x.setAffineTransform(m) }
            }
        }
    }
}
