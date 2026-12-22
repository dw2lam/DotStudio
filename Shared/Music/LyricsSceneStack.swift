//  LyricsSceneStack.swift — the Stack style: the song as one column of large type (LyricScene has the rules,
//  LyricsSceneType what the moving-type styles share).

import AppKit
import QuartzCore
import CoreText
import simd

/// The song as one column, set from its reading edge: the line being sung near the top, large and white, the ones to come
/// under it, dimmer and further out of focus the later they are. Light runs through each word as it's sung, and the word
/// rises a little and stays up; the letters of a held one swell in turn, with their light behind them. A new line pulls the
/// column up on a spring, each line a moment after the one above it. The chorus is set a size larger, in the cover's
/// colour. In a break three dots take the line's place, breathe, fill, and go as the words return; when the song is over
/// its last lines come back into focus. Behind it, given a cover: its colours, turning slowly.
///
/// Nothing is drawn twice: every word, and every row in two strengths of blur, is one picture made ahead of its time.
final class StackLyricScene: LyricScene {
    /// Type drawn once, and the box it covers in points, from the baseline at its origin.
    private struct Plate { let image: CGImage, box: CGRect }

    private final class Glyph {
        /// Its middle down the word, and its outline about it.
        let mid: CGFloat, width: CGFloat, path: CGPath
        var face: Plate?, glow: Plate?
        init(_ m: CGFloat, _ w: CGFloat, _ p: CGPath) { mid = m; width = w; path = p }
    }
    private final class Word {
        let start: Double, voice: LyricsFeel.Voice, row: Int
        /// In points from the row's left: the word's own origin, and its icon's.
        let x: CGFloat, width: CGFloat, path: CGPath, icon: (x: CGFloat, size: CGSize, path: CGPath)?
        /// Letter by letter only when it's held.
        let letters: [Glyph]
        var face: Plate?, sign: Plate?
        init(start: Double, voice: LyricsFeel.Voice, row: Int, x: CGFloat, width: CGFloat, path: CGPath, icon: (x: CGFloat, size: CGSize, path: CGPath)?, letters: [Glyph]) {
            self.start = start; self.voice = voice; self.row = row; self.x = x; self.width = width; self.path = path; self.icon = icon; self.letters = letters
        }
    }
    /// A line of the song, or the dots of a break.
    private final class Item {
        let line: TypeLine?, rest: (start: Double, end: Double)?, rightToLeft: Bool
        /// When it takes over.
        let at: Double
        var cap: CGFloat = 0, high: CGFloat = 0, tone = RGBA.white
        var words: [Word] = [], rows: [CGPath] = []
        var soft: [[Plate?]] = [[], []], shade: [Plate?] = []
        init(_ l: TypeLine?, rest r: (start: Double, end: Double)?, rtl: Bool, at t: Double) { line = l; rest = r; rightToLeft = rtl; at = t }
        var isLaid: Bool { cap > 0 }
    }

    /// A picture on the stage: in one piece, or in upright strips where the light's soft edge goes through it.
    private final class Face {
        private final class Strip {
            let layer = CALayer()
            var frame = CGRect.null, part = CGRect(x: 0, y: 0, width: 1, height: 1), alpha = 1.0
        }
        private let plate: Plate, stage: CALayer, scale: CGFloat, under: Bool
        private var strips: [Strip] = [], used = 0
        init(_ p: Plate, on s: CALayer, scale k: CGFloat, under u: Bool = false) { plate = p; stage = s; scale = k; under = u }

        private func piece(_ n: Int, _ frame: CGRect, _ part: CGRect, _ alpha: Double) {
            if n == strips.count {
                let s = Strip()
                s.layer.contents = plate.image
                s.layer.edgeAntialiasingMask = []           // (strips meet on whole pixels)
                if under { stage.insertSublayer(s.layer, at: 0) } else { stage.addSublayer(s.layer) }
                strips.append(s)
            }
            let s = strips[n]
            if s.frame != frame { s.frame = frame; s.layer.frame = frame }
            if s.part != part { s.part = part; s.layer.contentsRect = part }
            let a = alpha < 0.004 ? 0 : min(alpha, 1)
            if s.alpha != a { if (a == 0) != (s.alpha == 0) { s.layer.isHidden = a == 0 }; s.alpha = a; s.layer.opacity = Float(a) }
        }
        private func done(_ n: Int) {
            for i in n..<max(used, n) where strips[i].alpha != 0 { strips[i].alpha = 0; strips[i].layer.isHidden = true; strips[i].layer.opacity = 0 }
            used = n
        }
        /// All of it, its origin at `x`, `y`.
        func pose(_ x: CGFloat, _ y: CGFloat, _ grow: CGFloat = 1, _ alpha: Double) {
            let b = plate.box
            piece(0, CGRect(x: x + b.minX * grow, y: y + b.minY * grow, width: b.width * grow, height: b.height * grow), CGRect(x: 0, y: 0, width: 1, height: 1), alpha)
            done(1)
        }
        /// Lit up to `light` (points past its origin, the way it's read), over a soft edge of `edge`.
        func pose(_ x: CGFloat, _ y: CGFloat, _ grow: CGFloat, light: CGFloat, edge: CGFloat, rtl: Bool, lit: Double, faint: Double) {
            let b = plate.box, way: CGFloat = rtl ? -1 : 1
            if light <= (rtl ? -b.maxX : b.minX) { return pose(x, y, grow, faint) }
            if light - edge >= (rtl ? -b.minX : b.maxX) { return pose(x, y, grow, lit) }
            let left = x + b.minX * grow, right = x + b.maxX * grow, w = right - left, foot = y + b.minY * grow, high = b.height * grow
            let ends = [x + way * (light - edge) * grow, x + way * light * grow], hi = max(ends[0], ends[1])
            let step = max((abs(ends[1] - ends[0]) * scale / 20).rounded(.up), 1) / scale
            var a = (min(ends[0], ends[1]) * scale).rounded() / scale, n = 0
            func add(_ from: CGFloat, _ to: CGFloat, _ alpha: Double) {
                let f = max(from, left), e = min(to, right)
                guard e - f > 0.001 else { return }
                piece(n, CGRect(x: f, y: foot, width: e - f, height: high), CGRect(x: (f - left) / w, y: 0, width: (e - f) / w, height: 1), alpha)
                n += 1
            }
            add(left, a, rtl ? faint : lit)
            while a < min(hi, right) {
                let on = LyricsEase.smooth(Double((light - way * (a + step / 2 - x) / grow) / edge))
                add(a, a + step, faint + (lit - faint) * on)
                a += step
            }
            add(a, right, rtl ? lit : faint)
            done(n)
        }
        func leave() { for s in strips { s.layer.removeFromSuperlayer() } }
    }
    /// An item on the stage.
    private final class Cast {
        let stage = CALayer()
        var faces: [[Face]] = [], signs: [Face?] = [], glows: [[Face]] = [], soft: [[Face?]] = [[], []], shade: [Face?] = []
        var at = CGPoint.zero, size: CGFloat = 1
        func clear() { for f in faces.joined() { f.leave() }; for f in signs { f?.leave() }; for f in glows.joined() { f.leave() }; faces = []; signs = []; glows = [] }
    }

    private var items: [Item] = []
    private var casts: [Int: Cast] = [:]
    private let sheet = CALayer(), dots: [CAShapeLayer], row = CALayer()
    private let ground: Ground?, title: LyricsTitle?
    private let font: CTFont, em: CGFloat = 100, unitCap: CGFloat, space: CGFloat
    /// The capitals of a verse, the column's edge, and how wide it may be.
    private let cap: CGFloat, inset: CGFloat, most: CGFloat
    private let faint: Double
    private var dotsAlpha = -1.0, tidied = -2

    /// In cap heights: from row to row, from line to line besides, how far a sung word rises, the light's soft edge.
    private static let pitch: CGFloat = 1.71, gap: CGFloat = 1.03, rise: CGFloat = 0.08, edge: CGFloat = 1.0
    private static let iconSize: CGFloat = 0.92, iconGap: CGFloat = 0.26
    /// How much the letters blur: the next line, and all the later ones.
    private static let blurs: [CGFloat] = [0.045, 0.095]

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        font = LyricsText.font(c.font, size: em, weight: .bold)
        unitCap = max(CTFontGetCapHeight(font), 1)
        space = LyricsText.outline(" ", font: font).width / unitCap
        cap = (c.isWide ? 0.130 : 0.079) * c.unit * c.typeScale
        inset = (c.isWide ? 0.025 : 0.055) * c.safe.width
        most = c.safe.width - inset - 0.02 * c.safe.width
        ground = c.overDesktop ? nil : c.artwork.flatMap { Ground($0, c) }
        faint = c.overDesktop ? 0.62 : ground != nil ? 0.5 : 0.42
        // (its ground would hide the card the others open with)
        title = ground == nil ? nil : LyricsTitle(c, first: track.lines.first?.start)
        dots = (0..<3).map { _ in CAShapeLayer() }
        super.init(track: track, context: c)
        if let g = ground { root.addSublayer(g.layer) }
        if let t = title { root.addSublayer(t.layer) }
        stack(sheet)
        let d = 0.42 * cap
        for (i, l) in dots.enumerated() {
            l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            l.path = CGPath(ellipseIn: l.bounds, transform: nil)
            l.fillColor = c.colors.text.cg
            l.contentsScale = c.scale
            l.position = CGPoint(x: CGFloat(i - 1) * 1.62 * d, y: 0)
            row.addSublayer(l)
        }
        if c.overDesktop, let p = plate({ let p = CGMutablePath(); for l in dots { p.addEllipse(in: l.frame) }; return p }(), RGBA(0, 0, 0), [(0.30 * cap, 0.85), (0.10 * cap, 0.85)]) {
            let l = CALayer()
            l.contents = p.image; l.frame = p.box; l.opacity = 0.62
            row.insertSublayer(l, at: 0)
        }
        row.isHidden = true
        sheet.addSublayer(row)

        let lines = TypeLine.lines(track, TypeSetter(c.font, weight: .bold), feel)
        for (i, l) in lines.enumerated() {
            // It takes over a little before its first word, in the breath after the last one.
            let before = i > 0 ? max(lines[i - 1].words.last?.voice.end ?? 0, lines[i - 1].end - 0.5) : 0, last = items.last?.at ?? -1
            let at = max(l.start - min(max(l.start - before, 0.14), 0.42), last + 0.001)
            items.append(Item(l, rest: nil, rtl: l.rightToLeft, at: at))
            if let r = l.rest, r.end.isFinite, i + 1 < lines.count { items.append(Item(nil, rest: r, rtl: lines[i + 1].rightToLeft, at: max(r.start + 0.5, at + 0.001))) }
        }
        if c.icons { _ = LyricsIcons.glyph("star.fill") }       // the first symbol loads them all
        for i in items.indices.prefix(2) { lay(items[i]) }
    }

    // MARK: Setting it

    private func lay(_ item: Item) {
        guard !item.isLaid else { return }
        let c = context, tall = c.safe.height
        guard let line = item.line else { item.cap = cap; item.high = (Self.pitch + Self.gap) * cap; return }
        struct Set { var letters: [LyricsText.Letter], width: CGFloat, icon: LyricsIcons.Glyph? }
        let k0 = 1 / unitCap
        let sets = line.words.map { w -> Set in
            let o = LyricsText.outline(w.text, font: font)
            return Set(letters: LyricsText.letters(w.text, font: font), width: max(o.width * k0, 0.1), icon: c.icons ? LyricsIcons.symbol(for: w.text).flatMap { LyricsIcons.glyph($0) } : nil)
        }
        let space = line.space < 0.2 ? line.space : space
        let widths = sets.map { $0.width + ($0.icon.map { $0.size.width * Self.iconSize + Self.iconGap } ?? 0) }
        // The type keeps its size, and the line wraps; only what still doesn't fit is set smaller.
        var cap = cap * (line.chorus ? 1.32 : 1), set = LyricsText.wrap(widths, space: space, width: 1)
        for _ in 0..<60 {
            let measure = min(c.isWide ? most : 14.5 * self.cap * (line.chorus ? 1.15 : 1), most)
            set = LyricsText.wrap(widths, space: space, width: max(measure / cap, min(widths.max() ?? 1, most / cap)))
            if (CGFloat(set.lines.count - 1) * Self.pitch + 1.4) * cap <= 0.90 * tall, (set.lines.max() ?? 0) * cap <= most { break }
            cap *= 0.95
        }
        item.cap = cap
        item.high = (CGFloat(set.lines.count) * Self.pitch + Self.gap) * cap
        // The chorus is in the cover's colour: as much of it as still reads over the ground.
        item.tone = line.chorus ? c.colors.text.mixed(c.colors.highlight, ground != nil ? 0.40 : 0.60) : c.colors.text
        let k = cap * k0, paths = set.lines.map { _ in CGMutablePath() }
        for (i, s) in sets.enumerated() {
            let p = set.place[i], sign = s.icon.map { $0.size.width * Self.iconSize + Self.iconGap } ?? 0, rtl = item.rightToLeft
            let x = snap((rtl ? -(p.x + widths[i]) : p.x + sign) * cap), whole = CGMutablePath(), up = CGAffineTransform(scaleX: k, y: k)
            for l in s.letters { whole.addPath(l.path, transform: up) }
            let icon = s.icon.map { g -> (x: CGFloat, size: CGSize, path: CGPath) in
                let h = Self.iconSize * cap, size = CGSize(width: g.size.width * h, height: g.size.height * h)
                // About its middle, for it to grow from there.
                let path = CGMutablePath()
                path.addPath(g.path, transform: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2).scaledBy(x: h, y: h))
                return (rtl ? x + s.width * cap + Self.iconGap * cap + size.width / 2 : p.x * cap + size.width / 2, size, path)
            }
            let letters = line.words[i].voice.held <= 0.15 ? [] : s.letters.map { l -> Glyph in
                let b = l.path.boundingBoxOfPath, mid = b.midX * k, path = CGMutablePath()
                path.addPath(l.path, transform: CGAffineTransform(translationX: -mid, y: 0).scaledBy(x: k, y: k))
                return Glyph(mid, l.width * k, path)
            }
            item.words.append(Word(start: line.words[i].start, voice: line.words[i].voice, row: p.line, x: x, width: s.width * cap, path: whole, icon: icon, letters: letters))
            paths[p.line].addPath(whole, transform: CGAffineTransform(translationX: x, y: 0))
            if let g = icon { paths[p.line].addPath(g.path, transform: CGAffineTransform(translationX: g.x, y: 0.5 * cap)) }
        }
        item.rows = paths
        item.soft = [paths.map { _ in nil }, paths.map { _ in nil }]
        item.shade = paths.map { _ in nil }
    }

    private func snap(_ x: CGFloat) -> CGFloat { (x * context.scale).rounded() / context.scale }

    /// `path` filled with `color`; or only its blurs, one over another (points, strength), which take fewer pixels.
    private func plate(_ path: CGPath, _ color: RGBA, _ blurs: [(CGFloat, CGFloat)] = []) -> Plate? {
        let ink = path.boundingBoxOfPath
        guard !ink.isNull, ink.width > 0, ink.height > 0 else { return nil }
        let wide = blurs.map(\.0).max() ?? 0, fine = blurs.map(\.0).min() ?? 0
        let unit = blurs.isEmpty ? context.scale : min(context.scale, 2.4 / fine), room = blurs.isEmpty ? 1.5 / unit : 3 * wide
        let x0 = ((ink.minX - room) * unit).rounded(.down), y0 = ((ink.minY - room) * unit).rounded(.down)
        let w = Int(((ink.maxX + room) * unit).rounded(.up) - x0), h = Int(((ink.maxY + room) * unit).rounded(.up) - y0)
        guard w > 0, h > 0, w < 16000, h < 16000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // (what casts the blurs is off to the left of the picture)
        let off = blurs.isEmpty ? 0 : CGFloat(w) * 2
        c.translateBy(x: -x0 - off, y: -y0)
        c.scaleBy(x: unit, y: unit)
        c.setFillColor(color.cg)
        if blurs.isEmpty { c.addPath(path); c.fillPath() }
        for (blur, strong) in blurs {
            c.setShadow(offset: CGSize(width: off, height: 0), blur: 2 * blur * unit, color: RGBA(color.r, color.g, color.b, Double(strong)).cg)
            c.addPath(path); c.fillPath()
        }
        return c.makeImage().map { Plate(image: $0, box: CGRect(x: x0 / unit, y: y0 / unit, width: CGFloat(w) / unit, height: CGFloat(h) / unit)) }
    }
    private func soft(_ i: Item, _ level: Int, _ r: Int) -> Plate? {
        if i.soft[level][r] == nil { i.soft[level][r] = plate(i.rows[r], i.tone, [(Self.blurs[level] * i.cap, 1)]) }
        return i.soft[level][r]
    }
    private func face(_ i: Item, _ w: Word) -> Plate? { if w.face == nil { w.face = plate(w.path, i.tone) }; return w.face }
    private func sign(_ i: Item, _ w: Word) -> Plate? { if w.sign == nil { w.sign = w.icon.flatMap { plate($0.path, i.tone) } }; return w.sign }
    private func face(_ i: Item, _ g: Glyph) -> Plate? { if g.face == nil { g.face = plate(g.path, i.tone) }; return g.face }
    private func glow(_ i: Item, _ g: Glyph) -> Plate? {
        if g.glow == nil { g.glow = plate(g.path, context.colors.highlight(lift: i.line?.chorus == true ? 1 : 0).mixed(.white, ground != nil ? 0.80 : 0.45), [(0.34 * i.cap, 0.85), (0.14 * i.cap, 0.55)]) }
        return g.glow
    }

    /// One picture a frame is made ahead (two before the first words), so that no line has to make all of its own as it comes.
    private func ahead(_ c: Int) {
        for _ in 0..<(c < 0 ? 2 : 1) where !makeOne(c) { return }
    }
    /// The next picture there will be a need for; false when there's nothing left to make.
    private func makeOne(_ c: Int) -> Bool {
        var y = -context.safe.height
        for k in max(c, 0)..<min(max(c, 0) + 9, items.count) where y < 0 {
            let i = items[k]
            if !i.isLaid {
                if context.icons, let l = i.line, let n = l.words.lazy.compactMap({ LyricsIcons.symbol(for: $0.text) }).first(where: { !LyricsIcons.isReady($0) }) { _ = LyricsIcons.glyph(n) } else { lay(i) }
                return true
            }
            if k > c { y += i.high }
            if k > c, !context.overDesktop {
                for level in k > c + 1 ? [1, 0] : [0] where level == 1 || k < c + 4 { if let r = i.rows.indices.first(where: { i.soft[level][$0] == nil }) { _ = soft(i, level, r); return true } }
            }
            guard k <= c + 1 else { continue }
            for w in i.words {
                if w.letters.isEmpty, w.face == nil { _ = face(i, w); return true }
                if w.icon != nil, w.sign == nil { _ = sign(i, w); return true }
                for g in w.letters {
                    if g.face == nil { _ = face(i, g); return true }
                    if g.glow == nil, !context.overDesktop { _ = glow(i, g); return true }
                }
            }
        }
        return false
    }

    // MARK: The column

    /// Down from the top of the safe area to item `k`'s capitals while `c` is being sung (-1: before the first).
    private func place(_ k: Int, _ c: Int) -> CGFloat {
        guard c >= 0 else { return place(k, 0) + 0.30 * context.safe.height }
        let now = items[c], tall = context.safe.height
        lay(now)
        let inked = now.high - (Self.pitch + Self.gap - 1.35) * now.cap
        var y = max(min(0.30 * tall, 0.97 * tall - inked), 0.28 * now.cap)
        // The dots take a line's room only while they're there.
        if k >= c { for i in c..<k where items[i].line != nil || i == c { lay(items[i]); y += items[i].high } } else { for i in k..<c where items[i].line != nil { lay(items[i]); y -= items[i].high } }
        return snap(y)
    }
    /// How many lines `k` is from the one being sung.
    private func rank(_ k: Int, _ c: Int) -> Double {
        guard c >= 0 else { return rank(k, 0) + 1 }
        var n = 0
        if k >= c { for i in c..<k where items[i].line != nil || i == c { n += 1 } } else { for i in k..<c where items[i].line != nil { n -= 1 } }
        return Double(n)
    }

    private static func along(_ v: [Double], _ x: Double) -> Double {
        let i = Int(x), f = x - Double(i)
        return i + 1 < v.count ? v[i] + (v[i + 1] - v[i]) * f : v[v.count - 1]
    }

    override func render(at t: Double) {
        let c = context, still = c.reduceMotion, u = c.unit
        title?.pose(at: t)
        ground?.pose(t, lift: feel.lift(at: t))
        var lo = 0, hi = items.count
        while lo < hi { let m = (lo + hi) / 2; if items[m].at <= t { lo = m + 1 } else { hi = m } }
        let cur = lo - 1
        ahead(cur)
        guard cur >= 0 else { pose(dots: nil, t, .zero, 0); return keep([], cur) }

        // The changes that are still settling: where each line was, and a spring for every one since.
        var base = cur
        // (Nobody sings ten lines a second: a file that says so doesn't get to move them all at once.)
        while base >= 0, cur - base < 24, t - items[base].at < 2.4 { base -= 1 }
        var now = cur, veil = 1.0
        if still {
            // Nothing travels: the column goes out where it was and comes back where it is.
            let s = (t - items[cur].at) / 0.36
            if s < 0.5 { now = cur - 1; veil = LyricsEase.smooth(1 - 2 * s) } else { veil = LyricsEase.smooth(2 * s - 1) }
            base = now
        }
        // Over: the last lines come back into focus, in the middle.
        var close = 0.0, last: [Int: (y: CGFloat, size: CGFloat, alpha: Double)] = [:]
        if cur == items.count - 1, let r = items[cur].line?.rest, !r.end.isFinite {
            close = LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + 1.6, still ? 1.2 : 1.9))
            if still { veil *= abs(2 * close - 1); close = close < 0.5 ? 0 : 1 }
        }
        if close > 0 {
            // As many as fit at one size, no smaller than two thirds of a verse's.
            var tall: CGFloat = 0, k = cur, size = cap
            while k >= 0, last.count < 4 {
                let i = items[k]
                if i.line != nil {
                    lay(i)
                    // (one with a word as wide as the screen can't be set larger than it was)
                    let more = tall + i.high / i.cap, fit = min(size, i.cap, 0.90 * c.safe.height / (more - Self.gap))
                    if !last.isEmpty, fit < 0.66 * cap { break }
                    last[k] = (more, 1, [1, 0.72, 0.52, 0.36][last.count]); tall = more; size = fit
                }
                k -= 1
            }
            let top = (c.safe.height - (tall - Self.gap - Self.pitch + 1) * size) / 2
            for (k, v) in last { last[k] = (top + (tall - v.y) * size, size / items[k].cap, v.alpha) }
        }

        var ids: Set<Int> = [], dotted = false
        let first = max(0, min(now, base) - (close > 0 ? 7 : 3))
        for k in first..<min(max(now, 0) + 8, items.count) {
            let item = items[k]
            var y = place(k, base), a = rank(k, base)
            if now > base {
                for j in (base + 1)...now {
                    let s = t - items[j].at, wait = 0.045 * Double(min(max(k - j + 1, 0), 7))
                    y += (place(k, j) - place(k, j - 1)) * CGFloat(LyricsEase.spring(s - wait, response: 0.62, damping: 0.84))
                    a += (rank(k, j) - rank(k, j - 1)) * Settle.step(s - 0.5 * wait, 9)
                }
            }
            if k > cur, y > c.safe.height { break }
            lay(item)
            guard item.line != nil else {
                if k == now || k == cur { dotted = true; pose(dots: item, t, CGPoint(x: item.rightToLeft ? c.safe.maxX - inset : c.safe.minX + inset, y: c.safe.maxY - y - 0.5 * item.cap), veil) }
                continue
            }
            // Out of focus with every line it is away, sooner once it's been sung.
            var blur = min(a >= 0 ? a : -1.7 * a, 2), alpha = 1.0, size: CGFloat = 1
            let soften = c.overDesktop ? [faint, 0.60, 0.42, 0.20, 0] : [faint, 0.38, 0.31, 0.25, 0.19, 0.13, 0.07, 0], past = c.overDesktop ? [1, 0.42, 0] : [1, 0.20, 0.09, 0]
            var quiet = a >= 0 ? Self.along(soften, a) : Self.along(past, -a)
            if c.overDesktop { blur = 0 }          // nothing blurred reads over a desktop
            if close > 0 {
                let l = last[k]
                y += ((l?.y ?? y) - y) * CGFloat(close); blur *= 1 - close; size += ((l?.size ?? 1) - 1) * CGFloat(close)
                alpha = 1 + ((l?.alpha ?? 0) - 1) * close
                quiet += ((l == nil ? 0 : 1) - quiet) * close
            }
            guard quiet * alpha * veil > 0.004 else { continue }
            // Up from under the edge when the first words come, or come back.
            let enter = now == 0 || base < 0 ? LyricsEase.smooth(LyricsEase.ramp(t, from: items[0].at, 0.5)) : 1
            ids.insert(k)
            pose(k, top: c.safe.maxY - y, size: size, away: a, blur: blur, sharp: alpha * veil * enter, soft: quiet * alpha * veil * enter, u, t)
        }
        if !dotted { pose(dots: nil, t, .zero, 0) }
        keep(ids, cur)
    }

    private func pose(_ k: Int, top: CGFloat, size: CGFloat, away: Double, blur: Double, sharp: Double, soft quiet: Double, _ u: CGFloat, _ t: Double) {
        let c = context, item = items[k], still = c.reduceMotion, rtl = item.rightToLeft, cap = item.cap
        let cast = casts[k] ?? Cast()
        if casts[k] == nil { casts[k] = cast; cast.soft = item.soft.map { $0.map { _ in nil } }; cast.shade = item.rows.map { _ in nil }; sheet.addSublayer(cast.stage) }
        let at = CGPoint(x: snap(rtl ? c.safe.maxX - inset : c.safe.minX + inset), y: top - cap * size)
        if cast.at != at { cast.at = at; cast.stage.position = at }
        if cast.size != size { cast.size = size; cast.stage.setAffineTransform(CGAffineTransform(scaleX: size, y: size)) }
        let up = snap(Self.rise * cap)
        /// Whole inside the safe area, or not there: rows go out as they near its edges.
        func room(_ r: Int) -> Double {
            let cap = cap * size, y = at.y - CGFloat(r) * Self.pitch * cap
            return LyricsEase.smooth(Double(min(c.safe.maxY - y - 1.12 * cap, y - 0.34 * cap - c.safe.minY) / (0.05 * u)) + max(1 - 4 * away.magnitude, 0))
        }
        // In focus: word by word.
        let clear = max(1 - blur, 0)
        if clear > 0.004 {
            if cast.faces.isEmpty {
                for w in item.words {
                    cast.faces.append(w.letters.isEmpty ? [face(item, w)].compactMap { $0.map { Face($0, on: cast.stage, scale: c.scale) } } : w.letters.compactMap { face(item, $0).map { Face($0, on: cast.stage, scale: c.scale) } })
                    cast.signs.append(sign(item, w).map { Face($0, on: cast.stage, scale: c.scale) })
                    cast.glows.append([])
                }
            }
            // A line that's yet to come fades between its two weights; one that's over has all its light.
            let lit = sharp * clear * (away < 0 ? 1 - (1 - quiet / max(sharp, 0.001)) * min(-1.7 * away, 1) : 1), dim = away > 0 ? quiet * clear : lit * faint
            for (i, w) in item.words.enumerated() { sing(cast, item, w, i, lit * room(w.row), dim * room(w.row), up, t) }
        } else if !cast.faces.isEmpty { cast.clear() }
        // Out of focus: row by row, one strength of blur melting into the next.
        let weight = [blur <= 1 ? blur : 2 - blur, max(blur - 1, 0)]
        for r in item.rows.indices {
            let y = -CGFloat(r) * Self.pitch * cap + (away < 0 && !still ? up : 0), out = room(r)
            for l in 0..<2 {
                let a = quiet * weight[l] * out
                if a > 0.004, cast.soft[l][r] == nil { cast.soft[l][r] = soft(item, l, r).map { Face($0, on: cast.stage, scale: c.scale) } }
                cast.soft[l][r]?.pose(0, y, 1, a)
            }
            if c.overDesktop {
                if item.shade[r] == nil { item.shade[r] = plate(item.rows[r], RGBA(0, 0, 0), [(0.30 * cap, 0.85), (0.10 * cap, 0.85)]) }
                if cast.shade[r] == nil { cast.shade[r] = item.shade[r].map { Face($0, on: cast.stage, scale: c.scale, under: true) } }
                cast.shade[r]?.pose(0, y, 1, (away.magnitude < 1 ? 1 - 0.4 * away.magnitude : max(quiet / 0.7, 0)) * min(sharp, 1) * 0.62 * out)
            }
        }
    }

    /// A word of the line in focus: the light goes through it, and it rises.
    private func sing(_ cast: Cast, _ item: Item, _ w: Word, _ i: Int, _ lit: Double, _ dim: Double, _ up: CGFloat, _ t: Double) {
        let still = context.reduceMotion, rtl = item.rightToLeft, y = -CGFloat(w.row) * Self.pitch * item.cap, edge = Self.edge * item.cap, v = w.voice
        let since = t - w.start, sung = v.sung(t), light = CGFloat(sung) * (w.width + edge)
        if let s = cast.signs[i], let g = w.icon {
            // The icon comes on with the word's first letter, with a small bounce.
            let on = LyricsEase.smooth(LyricsEase.ramp(since, from: -0.05, 0.25)), rises = still ? 0 : up * CGFloat(Settle.step(since, 8))
            let hop = still || since <= 0 ? 0 : exp(-5.5 * since) * sin(11 * since)
            s.pose(g.x, y + 0.5 * item.cap + rises, CGFloat(1 + 0.22 * hop), dim + (lit - dim) * on)
        }
        guard !w.letters.isEmpty else {
            if still { for f in cast.faces[i] { f.pose(w.x, y, 1, dim + (lit - dim) * LyricsEase.smooth(LyricsEase.ramp(since, from: -0.05, 0.3))) }; return }
            for f in cast.faces[i] { f.pose(w.x, y + up * CGFloat(Settle.step(since, 8)), 1, light: rtl ? light - w.width : light, edge: edge, rtl: rtl, lit: lit, faint: dim) }
            return
        }
        // Held: its letters swell one after another as the light reaches them, and settle. (Without motion they only light up.)
        let d = max(v.end - v.start, 0.1), n = Double(w.letters.count), hum = v.swell(t)
        let waves = w.letters.indices.map { q -> Double in
            let mid = v.start + 0.92 * d * (Double(q) + 0.5) / n, from = max(v.start, mid - max(0.30 * d, 0.25)), rise = max(mid - from, 0.18)
            return v.held * LyricsEase.smooth(LyricsEase.ramp(t, from: from, rise)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: from + rise + 0.05 * d, max(0.45 * d, 0.5))))
        }
        let size = w.letters.count == 1 ? 0.07 : 0.15, grows = waves.map { CGFloat(still ? 1 : 1 + size * $0 + 0.02 * hum) }
        // They make room for each other, about the word's middle and never past the edge.
        let extra = zip(grows, w.letters).map { ($0 - 1) * $1.width }, total = extra.reduce(0, +)
        let give = max(min(total / 2, 0.10 * item.cap), total - (most - (rtl ? -w.x : w.x + w.width))), x = w.x - (rtl ? total - give : give)
        var before: CGFloat = 0
        if hum > 0.004, !context.overDesktop, cast.glows[i].isEmpty { cast.glows[i] = w.letters.compactMap { glow(item, $0).map { Face($0, on: cast.stage, scale: context.scale, under: true) } } }
        for (q, g) in w.letters.enumerated() where q < cast.faces[i].count {
            let far = rtl ? w.width - g.mid : g.mid, on = LyricsEase.smooth(Double((light - far) / edge) + 0.5)
            let at = still ? CGPoint(x: x + g.mid, y: y) : CGPoint(x: x + (rtl ? total - before - extra[q] / 2 : before + extra[q] / 2) + g.mid, y: y + up * CGFloat(Settle.step(t - v.start - 0.92 * d * Double(q) / n, 8)) - (grows[q] - 1) * 0.36 * item.cap + CGFloat(0.05 * waves[q]) * item.cap)
            before += extra[q]
            if still { cast.faces[i][q].pose(at.x, at.y, 1, dim + (lit - dim) * on) } else { cast.faces[i][q].pose(at.x, at.y, grows[q], light: light - far, edge: edge, rtl: rtl, lit: lit, faint: dim) }
            if q < cast.glows[i].count { cast.glows[i][q].pose(at.x, at.y, grows[q], lit * min(0.62 * waves[q] + 0.34 * hum * on, 1)) }
        }
    }

    /// Three dots where the next line will be: they breathe together, fill one after another, swell and are gone.
    private func pose(dots item: Item?, _ t: Double, _ at: CGPoint, _ veil: Double) {
        var a = 0.0
        if let i = item, let r = i.rest { a = veil * LyricsEase.smooth(LyricsEase.ramp(t, from: i.at + 0.1, 0.6)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.48, 0.26))) }
        if a != dotsAlpha { dotsAlpha = a; row.isHidden = a <= 0.004 }
        guard a > 0.004, let i = item, let r = i.rest else { return }
        let still = context.reduceMotion, from = i.at + 0.7, k = (t - from) / max(r.end - 1.05 - from, 0.5) * 3, d = dots[0].bounds.width
        let swell = LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 1.05, 0.5)), go = LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.52, 0.32))
        let s = CGFloat(still ? 1 : (0.7 + 0.3 * LyricsEase.spring(t - i.at - 0.1, response: 0.5, damping: 0.8)) * (1 + 0.07 * sin((t - i.at) * 2 * .pi / 3.6) * (1 - swell) + 0.30 * swell) * (1 - 0.75 * go))
        row.position = CGPoint(x: at.x + (i.rightToLeft ? -1 : 1) * 2.12 * d, y: at.y)
        row.setAffineTransform(CGAffineTransform(scaleX: i.rightToLeft ? -s : s, y: s))
        if let l = row.sublayers?.first, l !== dots[0] { l.opacity = Float(0.62 * a) }
        for (n, l) in dots.enumerated() { l.opacity = Float(a * (0.28 + 0.72 * LyricsEase.smooth(k - Double(n)))) }
    }

    private func keep(_ ids: Set<Int>, _ cur: Int) {
        for (k, c) in casts where !ids.contains(k) {
            c.stage.removeFromSuperlayer()
            casts[k] = nil
        }
        // The pictures of lines long gone, or far ahead after a jump back, go too.
        guard cur != tidied else { return }
        tidied = cur
        for (k, i) in items.enumerated() where i.isLaid && !ids.contains(k) && (k < cur - 1 || k > cur + 8) {
            for w in i.words { w.face = nil; w.sign = nil; for g in w.letters { g.face = nil; g.glow = nil } }
            i.soft = i.soft.map { $0.map { _ in nil } }; i.shade = i.shade.map { _ in nil }
        }
    }

    // MARK: Behind it

    /// The cover's colours: a picture of 64 points a side with all its shapes blurred out of it, drawn once, laid over itself
    /// three times and turned slowly. It has its shade in it, more where it's bright, so the words always read.
    private final class Ground {
        let layer = CALayer()
        private let sheets: [CALayer], size: CGSize, still: Bool
        private var at = -1.0, light = -1.0

        init?(_ art: CGImage, _ c: LyricSceneContext) {
            size = c.size; still = c.reduceMotion
            guard let (whole, spot) = Self.melted(art) else { return nil }
            sheets = [whole, spot, spot].map { let l = CALayer(); l.contents = $0; return l }
            layer.frame = CGRect(origin: .zero, size: c.size)
            layer.backgroundColor = CGColor(gray: 0, alpha: 1)
            layer.masksToBounds = true
            let far = hypot(size.width, size.height)
            for (l, s) in zip(sheets, [1.16 * far, 1.30 * far, 1.05 * far]) { l.bounds = CGRect(x: 0, y: 0, width: s, height: s); layer.addSublayer(l) }
        }

        func pose(_ t: Double, lift: Double) {
            // Twenty steps a second are plenty for something with no edges, and the screen rests in between.
            let t = still ? 0 : (max(t, 0) * 20).rounded(.down) / 20, light = 0.80 + 0.20 * lift
            if abs(light - self.light) > 0.002 { self.light = light; for l in sheets { l.opacity = Float(light) } }
            guard t != at else { return }
            at = t
            let far = Double(hypot(size.width, size.height)), m = CGPoint(x: size.width / 2, y: size.height / 2)
            func turn(_ l: CALayer, _ a: Double, _ r: Double, _ b: Double) {
                l.position = CGPoint(x: m.x + CGFloat(cos(b) * r * far), y: m.y + CGFloat(sin(b) * r * far))
                l.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(a)))
            }
            turn(sheets[0], 0.35 + t * 2 * .pi / 150, 0.05, t * 2 * .pi / 90)
            turn(sheets[1], 2.4 - t * 2 * .pi / 110, 0.34, 0.6 + t * 2 * .pi / 130)
            turn(sheets[2], 4.3 + t * 2 * .pi / 80, 0.38, 3.6 - t * 2 * .pi / 100)
        }

        /// The cover without its shapes, and the same as a round spot that fades out at its edge.
        private static func melted(_ art: CGImage) -> (CGImage, CGImage)? {
            let n = 64, info = CGImageAlphaInfo.premultipliedLast.rawValue, space = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: info) else { return nil }
            c.interpolationQuality = .high
            c.draw(art, in: CGRect(x: 0, y: 0, width: n, height: n))
            guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var px = (0..<n * n).map { SIMD3<Float>(Float(p[$0 * 4]), Float(p[$0 * 4 + 1]), Float(p[$0 * 4 + 2])) / 255 }
            let sigma: Float = 5, reach = 14, w = (-reach...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }, sum = w.reduce(0, +)
            for stride in [(1, n), (n, 1)] {
                let from = px
                for i in 0..<n { for j in 0..<n {
                    var v = SIMD3<Float>()
                    for k in -reach...reach {
                        let near = min(max(j + k, 0), n - 1) * stride.0 + i * stride.1, part: SIMD3<Float> = from[near] * w[k + reach]
                        v += part
                    }
                    px[j * stride.0 + i * stride.1] = v / sum
                } }
            }
            let weigh = SIMD3<Float>(0.2126, 0.7152, 0.0722)
            func image(_ fade: (Int, Int) -> Float) -> CGImage? {
                for y in 0..<n { for x in 0..<n {
                    var v = px[y * n + x]
                    let l = (v * weigh).sum()
                    // Blurring greys it: its colour back, then the shade.
                    v = simd_clamp(SIMD3(repeating: l) + (v - SIMD3(repeating: l)) * 1.5, SIMD3(repeating: 0), SIMD3(repeating: 1)) * (0.90 - 0.44 * l)
                    let a = fade(x, y), i = (y * n + x) * 4
                    for k in 0..<3 { p[i + k] = UInt8(v[k] * a * 255 + 0.5) }
                    p[i + 3] = UInt8(a * 255 + 0.5)
                } }
                return c.makeImage()
            }
            let half = Float(n - 1) / 2
            guard let whole = image({ _, _ in 1 }), let spot = image({ x, y in
                let r = min(hypotf(Float(x) - half, Float(y) - half) / half, 1), k = 1 - r
                return k * k * (3 - 2 * k)
            }) else { return nil }
            return (whole, spot)
        }
    }
}
