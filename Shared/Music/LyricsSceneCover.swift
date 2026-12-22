//  LyricsSceneCover.swift — what is shared by the lyrics styles over the song's cover, full screen: Zoom Blur,
//  Expand, Close-Up (LyricScene has the rules, LyricsSceneCoverArt the cover). `CoverLine` is a line set in type,
//  `CoverLyricScene` the stage, the lines' comings and goings and the title card.
//
//  Over the desktop the same scenes play inside a card (CoverLyricScene.view).

import AppKit
import QuartzCore
import CoreText

/// The colours of the words, and the shade that makes them read: dark under light type, light under dark.
struct CoverInk {
    let sung: RGBA, now: RGBA, next: RGBA
    /// `now` in the chorus: the cover's second colour, when it has one.
    let high: RGBA
    /// The cover's own hue, at full strength.
    let hue: RGBA
    /// What shades are made of: the cover's own colour, all but black (or white).
    let shade: RGBA
    let dark: Bool
    /// The brightest (darkest) the picture may stay under the words.
    static let ceiling = 0.385, floor = 0.80

    init(_ c: LyricsColors, over art: CoverArt, palette: [RGBA]) {
        let dark = c.text.light > 0.2
        func reads(_ x: RGBA, _ least: Double) -> RGBA {
            let g = pow(dark ? Self.ceiling : Self.floor, 2.2)
            var o = x.withAlpha(1)
            for _ in 0..<24 {
                let l = o.light, ratio = (max(l, g) + 0.05) / (min(l, g) + 0.05)
                if ratio >= least, (l > g) == dark { break }
                o = o.mixed(dark ? .white : .black, 0.08)
            }
            return o
        }
        self.dark = dark
        // The mean greys a hue, so it's taken out a little; a cover with none borrows its palette's.
        func chroma(_ x: RGBA) -> Double { max(x.r, x.g, x.b) - min(x.r, x.g, x.b) }
        var m = art.mean
        if chroma(m) < 0.06, let v = palette.max(by: { chroma($0) < chroma($1) }) { m = m.mixed(v, 0.4) }
        let low = min(m.r, m.g, m.b) * 0.55, top = max(max(m.r, m.g, m.b) - low, 0.02)
        let hue = RGBA((m.r - low) / top, (m.g - low) / top, (m.b - low) / top), deep = 0.17 * LyricsEase.clamp(max(m.r, m.g, m.b) * 2.5)
        shade = dark ? RGBA(hue.r * deep, hue.g * deep, hue.b * deep) : RGBA.white.mixed(hue, 0.06)
        self.hue = hue
        sung = reads(c.text, 4.5); now = reads(c.highlight, 3.2); next = sung.withAlpha(0.42)
        high = c.accent.map { reads($0, 3.2) } ?? now
        reading = { reads($0, 3.2) }
    }

    /// A colour lifted (or sunk) until type in it reads.
    let reading: (RGBA) -> RGBA

    /// How opaque the shade has to be over a picture of this brightness.
    func cover(_ r: (lo: Double, hi: Double)) -> Double {
        let s = 0.2126 * shade.r + 0.7152 * shade.g + 0.0722 * shade.b
        return LyricsEase.clamp(dark ? (r.hi - Self.ceiling) / max(r.hi - s, 0.01) : (Self.floor - r.lo) / max(s - r.lo, 0.01))
    }
}

// MARK: - Type

/// How a line is set. Each style has its own hand.
enum CoverSetting {
    /// Rows of one size.
    case even
    /// Rows that widen and grow as they come towards us, each filling its measure.
    case nearing
    /// One of the line's words large, on a row of its own, the others small about it.
    case poster(Int)
}

/// One line of the song set in type, a layer per word.
final class CoverLine {
    final class Word {
        let layer: CAShapeLayer
        /// Its centre in the block, and the scale that sets it.
        let at: CGPoint, k: CGFloat
        /// Its width and type size, as set.
        let width: CGFloat, em: CGFloat
        /// Which of the line's words it is (a part of).
        let index: Int
        let voice: LyricsFeel.Voice
        /// A colour for each letter, for a word that takes its light from somewhere.
        var inks: ((Int) -> [RGBA])?
        /// Light that streams off a held one.
        var beams: [CALayer] = []
        fileprivate let text: String, face: CTFont
        fileprivate var state = -1, letters: [CAShapeLayer] = [], keys: [Int] = [], colors: [RGBA] = []
        var start: Double { voice.start }

        fileprivate init(layer: CAShapeLayer, at: CGPoint, k: CGFloat, width: CGFloat, em: CGFloat, part: Part, face: CTFont) {
            self.layer = layer; self.at = at; self.k = k; self.width = width; self.em = em; index = part.word; voice = part.voice; text = part.text; self.face = face
            layer.allowsGroupOpacity = false
        }
        /// What it may grow by without closing the gap to the next word.
        func grown(_ by: CGFloat) -> CGFloat { 1 + min(by, 0.13 * em / max(width, 1)) }

        func pose(_ p: CGPoint, scale: CGFloat) {
            layer.position = p
            layer.setAffineTransform(CGAffineTransform(scaleX: k * scale, y: k * scale))
        }
    }

    enum Align { case left, center, right }

    /// Everything of the line: `under` (its shade or patch) then the block.
    let group = CALayer(), block = CALayer()
    let words: [Word]
    let size: CGSize
    /// Above the block's bottom edge: the top of the tallest letters of its first row.
    let top: CGFloat
    /// What tones the picture down under the block, and how far.
    var shade: (layer: CALayer, opacity: Double)?
    private let next: RGBA, now: RGBA

    /// Set as large as `target` allows inside `room`, in at most `rows` rows. `next` is the colour of what's still to be
    /// sung, `now` of what's being sung.
    init(_ line: LyricsTrack.Line, voices: [LyricsFeel.Voice], font: LyricsFont, weight: NSFont.Weight = .bold, setting: CoverSetting = .even,
         target: CGFloat, room: CGSize, rows: Int, align: Align, next: RGBA, now: RGBA, scale: CGFloat) {
        self.next = next; self.now = now
        let face = LyricsText.font(font, size: Self.em, weight: weight)
        // (a colour emoji has no outline: it's left out, not left as a hole)
        let drawn = Self.parts(line, voices).map { ($0, LyricsText.outline($0.text, font: face)) }.filter { !$0.1.path.isEmpty }
        let parts = drawn.map(\.0), outlines = drawn.map(\.1), set = Self.set(drawn, face, setting, target: target, room: room, rows: rows)
        let backwards = Self.rightToLeft(line.text), wide = set.size.width
        size = set.size; top = set.top
        var out: [Word?] = Array(repeating: nil, count: parts.count)
        for row in set.rows {
            let w = row.width * row.k, left = align == .left ? 0 : align == .right ? wide - w : (wide - w) / 2
            var x: CGFloat = 0
            for (n, i) in row.items.enumerated() {
                if n > 0, !parts[i].glued { x += set.space }
                let o = outlines[i], px = left + (backwards ? row.width - x - o.width : x) * row.k
                x += o.width
                let l = LyricsText.layer(o, color: next, scale: scale)
                let word = Word(layer: l, at: CGPoint(x: px + o.width * row.k / 2, y: row.base + (o.ascent - o.descent) / 2 * row.k), k: row.k,
                                width: o.width * row.k, em: Self.em * row.k, part: parts[i], face: face)
                word.pose(word.at, scale: 1)
                out[i] = word
            }
        }
        words = out.compactMap { $0 }
        block.bounds = CGRect(origin: .zero, size: size)
        for w in words { block.addSublayer(w.layer) }
        group.addSublayer(block)
    }

    // MARK: Setting

    private static let em: CGFloat = 100
    /// A row: its words, its width at `em`, the scale that sets it and its baseline.
    private struct Row { var items: [Int], width: CGFloat, k: CGFloat = 1, base: CGFloat = 0 }
    private struct Set { var rows: [Row], size: CGSize, top: CGFloat, space: CGFloat }

    /// How big the line comes out, for choosing its place before it's set.
    static func measure(_ line: LyricsTrack.Line, voices: [LyricsFeel.Voice], font: LyricsFont, weight: NSFont.Weight, setting: CoverSetting,
                        target: CGFloat, room: CGSize, rows: Int) -> CGSize {
        let face = LyricsText.font(font, size: em, weight: weight)
        return set(parts(line, voices).map { ($0, LyricsText.outline($0.text, font: face)) }.filter { !$0.1.path.isEmpty }, face, setting, target: target, room: room, rows: rows).size
    }

    private static func set(_ drawn: [(Part, LyricsText.Outline)], _ face: CTFont, _ setting: CoverSetting, target: CGFloat, room: CGSize, rows most: Int) -> Set {
        let space = LyricsText.outline(" ", font: face).width * 0.94, ascent = CTFontGetAscent(face), descent = CTFontGetDescent(face), cap = CTFontGetCapHeight(face)
        guard !drawn.isEmpty else { return Set(rows: [], size: .zero, top: 0, space: space) }
        func row(_ r: Range<Int>) -> Row {
            Row(items: Array(r), width: r.reduce(0) { $0 + drawn[$1].1.width + ($1 > r.lowerBound && !drawn[$1].0.glued ? space : 0) })
        }
        /// `r` in rows no wider than `limit`, evened out: the narrowest measure that keeps their number.
        func lay(_ r: Range<Int>, _ limit: CGFloat) -> [Row] {
            func fill(_ limit: CGFloat) -> [Row] {
                var out: [Row] = [], from = r.lowerBound, x: CGFloat = 0
                for i in r {
                    let gap = i == from || drawn[i].0.glued ? 0 : space, w = drawn[i].1.width
                    if i > from, x + gap + w > limit { out.append(row(from..<i)); from = i; x = w } else { x += gap + w }
                }
                if !r.isEmpty { out.append(row(from..<r.upperBound)) }
                return out
            }
            let loose = fill(limit)
            guard loose.count > 1 else { return loose }
            var lo = r.map { drawn[$0].1.width }.max() ?? 0, hi = limit
            for _ in 0..<12 { let m = (lo + hi) / 2; if fill(m).count <= loose.count { hi = m } else { lo = m } }
            return fill(hi)
        }
        /// Baselines from the bottom up: each row clears the one under it by its own size.
        func stacked(_ rows: [Row]) -> Set {
            var rows = rows, y = descent * (rows.last?.k ?? 1)
            for i in rows.indices.reversed() {
                rows[i].base = y
                if i > 0 { y += em * (0.80 * rows[i].k + 0.25 * rows[i - 1].k) }
            }
            return Set(rows: rows, size: CGSize(width: rows.map { $0.width * $0.k }.max() ?? 0, height: y + ascent * rows[0].k), top: y + cap * rows[0].k, space: space)
        }
        func scaled(_ s: Set, _ k: CGFloat) -> Set { stacked(s.rows.map { Row(items: $0.items, width: $0.width, k: $0.k * k) }) }
        func shrunk(_ make: (CGFloat) -> [Row]) -> Set {
            var size = target
            while true {
                let s = stacked(make(size / em))
                if (s.rows.count <= most && s.size.width <= room.width + 0.5 && s.size.height <= room.height) || size <= 1 { return s }
                size *= 0.94
            }
        }
        let all = drawn.indices
        switch setting {
        case .even:
            return shrunk { k in lay(all, room.width / k).map { Row(items: $0.items, width: $0.width, k: k) } }
        case .poster(let key):
            guard let i = all.first(where: { drawn[$0].0.word == key }), all.filter({ drawn[$0].0.word == key }).count == 1, drawn.count > 1 else {
                return shrunk { k in lay(all, room.width / k).map { Row(items: $0.items, width: $0.width, k: k) } }
            }
            return shrunk { k in
                let big = min(k * (drawn.count > 9 ? 1.6 : 2.1), max(room.width / drawn[i].1.width, k)), measure = room.width / k * 0.94
                let small = (lay(0..<i, measure) + lay(i + 1..<drawn.count, measure)).map { Row(items: $0.items, width: $0.width, k: k) }, n = lay(0..<i, measure).count
                return small[..<n] + [Row(items: [i], width: drawn[i].1.width, k: big)] + small[n...]
            }
        case .nearing:
            // (A whole page on one line: too many ways to divide it to try them all.)
            if drawn.count > 200 { return shrunk { k in lay(all, room.width / k).map { Row(items: $0.items, width: $0.width, k: k) } } }
            // The sizes a number of rows comes out at, each filling a measure wider than the one before it.
            func filled(_ n: Int) -> Set? {
                guard let cut = split(n) else { return nil }
                var rows = cut, last: CGFloat = 0
                for i in rows.indices {
                    let measure = room.width * pow(0.88, CGFloat(n - 1 - i))
                    rows[i].k = min(measure / rows[i].width, target / em, last > 0 ? last * 1.62 : .infinity)
                    last = rows[i].k
                }
                for i in rows.indices.dropLast().reversed() { rows[i].k = min(rows[i].k, rows[i + 1].k) }     // never smaller as it nears
                let s = stacked(rows)
                return s.size.height > room.height ? scaled(s, room.height / s.size.height) : s
            }
            /// `n` rows whose letters grow by about a quarter each.
            func split(_ n: Int) -> [Row]? {
                guard n <= drawn.count else { return nil }
                let share = (0..<n).map { pow(0.84, CGFloat($0)) }, sum = share.reduce(0, +), total = row(all).width
                // (Only widths while it looks: the rows are made once it knows where they end.)
                let rest = all.map { row($0..<drawn.count).width }
                var best: [Int]?, least = CGFloat.infinity
                func go(_ from: Int, _ r: Int, _ ends: [Int], _ cost: CGFloat) {
                    guard cost < least else { return }
                    if r == n - 1 {
                        let c = cost + pow(log(rest[from] / (total * share[r] / sum)), 2)
                        if c < least { least = c; best = ends + [drawn.count] }
                        return
                    }
                    var width: CGFloat = 0
                    for to in from + 1...drawn.count - (n - 1 - r) {
                        width += drawn[to - 1].1.width
                        if to - 1 > from, !drawn[to - 1].0.glued { width += space }
                        let off = log(width / (total * share[r] / sum))
                        go(to, r + 1, ends + [to], cost + off * off)
                        if off > 0.9 { break }
                    }
                }
                go(0, 0, [], 0)
                return best.map { ends in zip([0] + ends, ends).map { row($0..<$1) } }
            }
            func mean(_ s: Set) -> CGFloat { s.rows.reduce(0) { $0 + $1.width * $1.k } / s.rows.reduce(0) { $0 + $1.width } }
            return (1...max(most, 1)).compactMap(filled).max { mean($0) < mean($1) * 1.0001 } ?? stacked([row(all)])
        }
    }

    // MARK: Singing

    /// The word at `t`: `next` until it's sung, its letters lit one after another as it is, white soon after.
    /// `heat` (0…1) takes what's lit towards the colour of the sung; `wave` lifts letter n of it (in type sizes).
    func light(_ w: Word, at t: Double, _ ink: CoverInk, heat: Double = 0, wave: ((Int) -> Double)? = nil) {
        let over = max(w.voice.end, w.voice.start + 0.2), k = w.voice.sung(t), settled = LyricsEase.smooth((t - over) / (0.24 + 0.3 * w.voice.held))
        let on = k > 0 && settled < 1, state = on ? 1 : k > 0 ? 2 : 0
        if w.state != state {
            w.state = state
            w.layer.fillColor = on ? nil : (state == 2 ? ink.sung : next).cg             // (its letters stand in for it)
            if !on { for l in w.letters { l.removeFromSuperlayer() }; w.letters = []; w.keys = [] }
        }
        guard on else { return }
        if w.letters.isEmpty {
            w.letters = LyricsText.letters(w.text, font: w.face).map { l in
                let s = CAShapeLayer()
                s.anchorPoint = .zero; s.bounds = w.layer.bounds; s.position = w.layer.bounds.origin
                s.path = l.path; s.contentsScale = w.layer.contentsScale
                w.layer.addSublayer(s)
                return s
            }
            w.colors = w.inks?(w.letters.count) ?? []; w.keys = w.letters.map { _ in -1 }
        }
        let n = Double(w.letters.count), edge = 1.5, box = w.layer.bounds.origin
        let white = Int((settled * 24).rounded()), hot = Int((LyricsEase.clamp(heat) * 16).rounded())
        for (j, l) in w.letters.enumerated() {
            let lit = Int((LyricsEase.smooth((k * (n - 1 + edge) - Double(j)) / edge) * 24).rounded()), key = (lit * 32 + white) * 32 + hot
            if w.keys[j] != key {
                w.keys[j] = key
                let c = (j < w.colors.count ? w.colors[j] : now).mixed(ink.sung, Double(hot) / 16)
                l.fillColor = next.mixed(c, Double(lit) / 24).mixed(ink.sung, Double(white) / 24).cg
            }
            if let wave { l.position = CGPoint(x: box.x, y: box.y + CGFloat(wave(j)) * Self.em) }
        }
    }

    fileprivate struct Part { var text: String, word: Int, voice: LyricsFeel.Voice, glued: Bool }

    /// The line's words; scripts written without spaces arrive as one long "word", set character by character
    /// over its time.
    private static func parts(_ line: LyricsTrack.Line, _ voices: [LyricsFeel.Voice]) -> [Part] {
        line.words.enumerated().flatMap { n, w -> [Part] in
            var bits: [(String, Bool)] = []                               // text, no space before it
            for chunk in w.text.split(whereSeparator: \.isWhitespace) {
                var first = true
                func add(_ s: String) { bits.append((s, !first)); first = false }
                guard chunk.filter(ideographic).count > 4 else { add(String(chunk)); continue }
                var run = ""
                for c in chunk {
                    if "、。，．！？…」』）》〉・ー~～!?,.)".contains(c), !run.isEmpty { run.append(c); continue }
                    if let l = run.last, ideographic(c) || ideographic(l), !"「『（《〈(".contains(l) { add(run); run = "" }
                    run.append(c)
                }
                if !run.isEmpty { add(run) }
            }
            guard bits.count > 1 else { return [Part(text: w.text, word: n, voice: voices[n], glued: false)] }
            let total = Double(bits.reduce(0) { $0 + $1.0.count })
            var t = w.start
            return bits.map { s, glued in
                let d = (w.end - w.start) * Double(s.count) / total
                defer { t += d }
                return Part(text: s, word: n, voice: .init(start: t, end: t + d, held: 0), glued: glued)
            }
        }
    }

    fileprivate static func ideographic(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xAC00...0xD7AF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x3FFFF).contains(v)
    }

    static func rightToLeft(_ s: String) -> Bool {
        for u in s.unicodeScalars where u.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(u.value) || (0xFB1D...0xFDFF).contains(u.value) || (0xFE70...0xFEFF).contains(u.value)
        }
        return false
    }
}

// MARK: - What the three share

/// The picture's stage, the lines' comings and goings, the title card.
class CoverLyricScene: LyricScene {
    let art: CoverArt
    let ink: CoverInk
    /// How far a bright cover is brought down everywhere: these play in dark rooms.
    let dim: Double
    /// Where the scene plays: the screen, or a card over the desktop. Its own coordinates from here on.
    let view = CALayer()
    let size: CGSize
    let safe: CGRect
    /// The design unit there.
    let u: CGFloat
    let still: Bool
    /// Lines' groups go here, in order.
    let type = CALayer()

    /// When each line comes and goes, its first word's and its last word's times.
    struct Span { var start: Double, last: Double, end: Double, enter: Double, leave: Double }
    private(set) var spans: [Span] = []
    /// The held notes, in order.
    private var notes: [(line: Int, word: Int, voice: LyricsFeel.Voice)] = []
    private var set: [Int: CoverLine] = [:]
    private var shown: [Int] = []


    /// How long before its first word a line may appear, and how long it stays after its last.
    class var lead: Double { 0.45 }
    fileprivate class var hold: Double { 1.8 }
    static let leaveSeconds = 0.42

    /// `clipped`: the stage is one picture with corners of its own when it's a card.
    init(track: LyricsTrack, context c: LyricSceneContext, clipped: Bool) {
        art = CoverArt.of(c)
        ink = CoverInk(c.colors, over: art, palette: c.palette)
        dim = max(art.luma.reduce(0, +) / Double(art.luma.count) - 0.42, 0) * 0.62
        still = c.reduceMotion
        let frame = Self.stage(c)
        if c.overDesktop {
            let w = frame.width, h = frame.height
            size = frame.size
            u = min(h, w / 1.6) * 1.1
            safe = CGRect(origin: .zero, size: size).insetBy(dx: 0.07 * h, dy: 0.07 * h)
        } else {
            size = c.size; safe = c.safe; u = c.unit
        }
        super.init(track: track, context: c)
        let lines = track.lines
        var s: [Span] = []
        for i in lines.indices {
            let w = lines[i].words, start = w.first?.start ?? lines[i].start, last = w.last?.start ?? start
            let earliest = i > 0 ? min(s[i - 1].last + 0.24, start) : -.infinity
            let enter = max(start - Self.lead, earliest)
            if i > 0 { s[i - 1].leave = min(s[i - 1].leave, enter) }
            let end = max(feel.voices[i].last?.end ?? lines[i].end, w.last?.end ?? lines[i].end)
            s.append(Span(start: start, last: last, end: end, enter: enter, leave: end + Self.hold))
        }
        spans = s
        for i in lines.indices { for j in lines[i].words.indices where feel.voice(i, j).held > 0.15 { notes.append((i, j, feel.voice(i, j))) } }
        view.frame = frame
        type.frame = view.bounds
        // (the window it's in gives the card its shadow)
        if c.overDesktop, clipped {
            view.cornerRadius = 0.05 * size.height
            view.masksToBounds = true
        }
        root.addSublayer(view)
    }

    static func stage(_ c: LyricSceneContext) -> CGRect {
        guard c.overDesktop else { return CGRect(origin: .zero, size: c.size) }
        let w = min(0.86 * c.unit, c.safe.width * 0.94), h = min(0.46 * c.unit, c.safe.height * 0.94)
        return CGRect(x: c.safe.midX - w / 2, y: c.safe.midY - h / 2, width: w, height: h)
    }

    // MARK: Pieces

    func picture(_ i: CGImage, _ frame: CGRect, opacity: Double = 1) -> CALayer {
        let l = CALayer()
        l.contents = i
        l.contentsGravity = .resize
        l.frame = frame
        l.opacity = Float(opacity)
        return l
    }

    func plain(_ c: RGBA, _ frame: CGRect, opacity: Double = 1) -> CALayer {
        let l = CALayer()
        l.backgroundColor = c.cg
        l.frame = frame
        l.opacity = Float(opacity)
        return l
    }

    func shadowLayer() -> CALayer { picture(CoverArt.box, .zero, opacity: 0.55) }
    static func shadowFrame(_ r: CGRect) -> CGRect {
        let m = min(r.width, r.height)
        return r.insetBy(dx: -0.20 * m, dy: -0.20 * m).offsetBy(dx: 0, dy: -0.05 * m)
    }

    /// The song's name under a centred cover, as the Stage layout sets it; `top` is the cover's bottom edge.
    func titleBlock(top: CGFloat) -> CALayer {
        typealias S = MusicGeometry.Stage
        let box = CALayer()
        box.frame = CGRect(origin: .zero, size: size)
        var y = top - S.artGap * u
        func row(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ c: RGBA) {
            guard !s.isEmpty else { return }
            let o = LyricsText.outline(s, font: LyricsText.font(context.font, size: size, weight: weight))
            let l = LyricsText.layer(o, color: c, scale: context.scale), k = min(1, safe.width * 0.86 / max(o.width, 1))
            l.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            l.position = CGPoint(x: safe.midX, y: y - size * MusicGeometry.lineBox / 2)
            box.addSublayer(l)
            y -= size * MusicGeometry.lineBox + S.artistGap * u
        }
        row(context.title, S.title * u, .bold, ink.sung)
        row(context.artist, S.artist * u, .medium, ink.sung.withAlpha(0.74))
        return box
    }

    /// The centred cover `side` units wide with its title under it, as one block in the middle of `safe`.
    func card(_ side: CGFloat) -> CGRect {
        typealias S = MusicGeometry.Stage
        let s = side * u
        let text = S.artGap * u + (S.title + S.artist) * u * MusicGeometry.lineBox + S.artistGap * u
        let top = safe.midY + (s + text) / 2
        return CGRect(x: safe.midX - s / 2, y: top - s, width: s, height: s)
    }

    /// How much of this brightness is too bright (too dark, for dark type) to read on, 0…1.
    func glare(_ v: [Double]) -> Double { v.reduce(0) { $0 + LyricsEase.smooth(ink.cover(($1, $1)) / 0.3) } / Double(max(v.count, 1)) }

    /// A picture laid out over `size`, just around `r`: whole under it, gone `soft` away from it, its corners round. With where that is.
    func patch(_ i: CGImage, _ size: CGSize, around r: CGRect, soft: CGFloat, shade: Double = 0) -> (image: CGImage, frame: CGRect) {
        var f = r.insetBy(dx: -soft, dy: -soft).intersection(CGRect(origin: .zero, size: size))
        if f.isEmpty { f = CGRect(x: 0, y: 0, width: size.width / 100, height: size.height / 100) }
        let k = 224 / max(f.width, f.height), w = max((f.width * k).rounded(), 2), h = max((f.height * k).rounded(), 2)
        let g = CoverArt.canvas(Int(w), Int(h))
        g.interpolationQuality = .low
        g.draw(i, in: CGRect(x: -f.minX * k, y: -f.minY * k, width: size.width * k, height: size.height * k))
        if shade > 0 { g.setFillColor(ink.shade.withAlpha(shade).cg); g.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow, round = 0.14 * min(r.width, r.height), r = r.insetBy(dx: round, dy: round), soft = soft + round
        let far = (0..<Int(w)).map { x in let v = f.minX + (CGFloat(x) + 0.5) / k; return Double(max(r.minX - v, v - r.maxX, 0) / soft) }
        for y in 0..<Int(h) {
            let v = f.minY + (h - CGFloat(y) - 0.5) / k, d = Double(max(r.minY - v, v - r.maxY, 0) / soft)
            for x in 0..<Int(w) {
                let a = 1 - LyricsEase.smooth((far[x] * far[x] + d * d).squareRoot())
                guard a < 1 else { continue }
                let q = p + y * row + x * 4
                for c in 0..<4 { q[c] = UInt8(Double(q[c]) * a) }
            }
        }
        return (g.makeImage()!, f)
    }

    /// The count-in: light over a dark picture, dark over a pale one, with a breath of shade behind it where it's neither.
    /// `lit`: the dimmest and the brightest it stands on.
    func countIn(at p: CGPoint, over lit: (lo: Double, hi: Double)) -> (dots: LyricsCountIn, pool: CALayer, shaded: Double) {
        let pale = ink.dark && lit.lo > 0.56, c = pale ? ink.shade : ink.sung
        let d = LyricsCountIn(radius: 0.0125 * u, color: c, track: c.withAlpha(pale ? 0.24 : 0.34), scale: context.scale, still: still), w = d.layer.bounds.size
        let pool = picture(CoverArt.glow(ink.shade), CGRect(x: 0, y: 0, width: 4 * w.width, height: 9 * w.height), opacity: 0)
        d.layer.position = p; pool.position = p
        return (d, pool, pale ? 0 : 0.85 * LyricsEase.smooth((ink.dark ? lit.hi - 0.48 : 0.62 - lit.lo) / 0.35))
    }

    // MARK: The song

    /// How far the note being held has swelled, and which word it is.
    func swell(at t: Double) -> (amount: Double, line: Int, word: Int) {
        var lo = 0, hi = notes.count
        while lo < hi { let m = (lo + hi) / 2; if notes[m].voice.start <= t { lo = m + 1 } else { hi = m } }
        guard lo > 0 else { return (0, 0, 0) }
        let n = notes[lo - 1], a = n.voice.swell(t), b = lo > 1 ? notes[lo - 2].voice.swell(t) : 0
        return (max(a, b), n.line, n.word)
    }

    /// How long a line is, in words (or what would be, in a script that doesn't space them).
    func length(_ i: Int) -> Int { max(track.lines[i].words.count, track.lines[i].text.filter(CoverLine.ideographic).count / 3) }

    /// The colour of the word being sung, in line `i`.
    func now(_ i: Int) -> RGBA { feel.chorus[i] ? ink.high : ink.now }

    // MARK: Each frame

    func fade(_ l: CALayer, _ o: Double) {
        let o = Float(LyricsEase.clamp(o))
        if l.opacity != o { l.opacity = o }
        if l.isHidden != (o <= 0.001) { l.isHidden = o <= 0.001 }
    }

    /// Set line `i` (its group's layers, at rest).
    func compose(_ i: Int) -> CoverLine { fatalError() }
    /// Pose a line that's on stage.
    func pose(_ l: CoverLine, _ i: Int, at t: Double) {}

    /// A line has come on or gone, for a scene with something of it elsewhere.
    func staged(_ l: CoverLine, _ on: Bool) {}

    /// The last line that has come in by `t`.
    func current(_ t: Double) -> Int? {
        var lo = 0, hi = spans.count
        while lo < hi { let m = (lo + hi) / 2; if spans[m].enter <= t { lo = m + 1 } else { hi = m } }
        return lo > 0 ? lo - 1 : nil
    }

    /// Line `i`, set the first time it's asked for.
    func line(_ i: Int) -> CoverLine {
        if let l = set[i] { return l }
        let l = compose(i)
        set[i] = l
        return l
    }

    /// Bring on the lines of this moment, pose them, take off the others, and set the next one ahead of time.
    func renderLines(at t: Double) {
        let c = current(t)
        var on: [Int] = []
        if let c { for i in max(c - 2, 0)...c where t < spans[i].leave + Self.leaveSeconds { on.append(i) } }
        if on != shown {
            for i in shown where !on.contains(i) { if let l = set[i] { l.group.removeFromSuperlayer(); staged(l, false) } }
            for i in on where !shown.contains(i) {
                let g = line(i).group
                staged(line(i), true)
                if let above = on.first(where: { $0 > i && set[$0]?.group.superlayer != nil }) { type.insertSublayer(g, below: set[above]!.group) } else { type.addSublayer(g) }
            }
            shown = on
            let near = (c ?? -1) - 3 ... (c ?? -1) + 3
            set = set.filter { near.contains($0.key) || on.contains($0.key) }
        } else if let n = ((c ?? -1) + 1 ... (c ?? -1) + 2).first(where: { $0 < spans.count && set[$0] == nil }) {
            _ = line(n)
        } else if let l = set[(c ?? -1) + 1] { prepare(l, (c ?? -1) + 1) }
        for i in on { pose(line(i), i, at: t) }
    }

    /// A little more of what line `i` will need, while there's a frame to spare before it.
    func prepare(_ l: CoverLine, _ i: Int) {}

    /// How present the words are (0…1).
    func presence(_ i: Int, at t: Double, over seconds: Double = 0.35) -> Double {
        LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].enter, seconds)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].leave, Self.leaveSeconds)))
    }

    func renderFrame(at t: Double) {
        if context.overDesktop {
            // The host's title leaves the middle first.
            let first = spans.first?.start ?? 0
            let o = first < 2 ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: first - 0.75, 0.5))
            fade(view, o)
        }
    }
}
