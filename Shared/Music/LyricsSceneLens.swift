//  LyricsSceneLens.swift — the Lens style: a reel of words seen through a lens (LyricScene has the rules,
//  LyricsSceneType what the moving-type styles share).

import AppKit
import QuartzCore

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
