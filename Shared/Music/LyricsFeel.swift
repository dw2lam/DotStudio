//  LyricsFeel.swift — how the song is sung, for every lyrics style: which words are held, which
//  lines are the chorus, and where nobody sings. Worked out once per scene from the timed words
//  alone (no audio), and read as pure functions of the time (LyricScene has the rules).

import AppKit
import QuartzCore
import CoreText

struct LyricsFeel {
    /// A stretch with nothing sung. After the last line it has no end.
    struct Rest: Equatable {
        var start: Double, end: Double
        /// The line it ends with (nil after the last one).
        var next: Int?
        var isLast: Bool { next == nil }
    }

    /// One word's voice: when it's really sung until, and how long it's held for what it is.
    struct Voice: Equatable {
        var start: Double, end: Double
        /// 0 for a word said in passing … 1 for a note held for seconds.
        var held: Double

        /// How much of the word has been sung (0…1), for lighting it letter by letter.
        func sung(_ t: Double) -> Double { LyricsEase.ramp(t, from: start - 0.03, max((end - start) * 0.92, 0.12)) }

        /// A held note's swell: up while it's sung, still growing until it's let go, then gone. 0 for quick words.
        func swell(_ t: Double) -> Double {
            guard held > 0, t > start else { return 0 }
            let d = end - start
            let up = LyricsEase.smooth(LyricsEase.ramp(t, from: start, min(0.45 * d, 0.9))), on = 0.82 + 0.18 * LyricsEase.ramp(t, from: start, d)
            return held * up * on * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: end - 0.05, 0.5)))
        }
    }

    /// Per line: it belongs to the part of the song that comes back.
    let chorus: [Bool]
    /// Stretches of chorus, in order.
    let choruses: [(start: Double, end: Double)]
    /// Breaks of `longEnough` seconds and more between lines, and the time after the last line.
    let rests: [Rest]
    let voices: [[Voice]]

    static let longEnough = 4.5

    init(_ track: LyricsTrack) {
        let lines = track.lines
        voices = lines.indices.map { i in
            let ws = lines[i].words, next = i + 1 < lines.count ? lines[i + 1].start : .infinity
            return ws.indices.map { j in
                let w = ws[j], easy = 0.55 + 0.06 * Double(min(w.text.count, 9))
                if track.timing == .word { return Voice(start: w.start, end: w.end, held: LyricsEase.smooth((w.end - w.start - easy) / 0.9)) }
                // Only the line's start is known: a last word with room after it was probably held. A guess, so half as much.
                guard j == ws.count - 1 else { return Voice(start: w.start, end: w.end, held: 0) }
                let long = min((next - w.start) * 0.55, 2.2)
                guard long > w.end - w.start else { return Voice(start: w.start, end: w.end, held: 0) }
                let h = 0.5 * LyricsEase.smooth((long - easy) / 0.9)
                return Voice(start: w.start, end: h > 0 ? w.start + long : w.end, held: h)
            }
        }
        var r: [Rest] = []
        for i in lines.indices {
            let from = max(voices[i].last?.end ?? lines[i].end, lines[i].words.last?.end ?? lines[i].end)
            if i + 1 < lines.count {
                if lines[i + 1].start - from >= Self.longEnough { r.append(Rest(start: from, end: lines[i + 1].start, next: i + 1)) }
            } else { r.append(Rest(start: from, end: .infinity, next: nil)) }
        }
        rests = r
        let c = Self.chorus(lines.map(\.text))
        chorus = c
        var runs: [(start: Double, end: Double)] = []
        for i in lines.indices where c[i] {
            let end = voices[i].last?.end ?? lines[i].end
            if i > 0, c[i - 1], lines[i].start - (runs.last?.end ?? 0) < Self.longEnough { runs[runs.count - 1].end = end } else { runs.append((lines[i].start, end)) }
        }
        choruses = runs
    }

    /// How far into a chorus the song is (0…1, eased at both ends).
    func lift(at t: Double) -> Double {
        var k = 0.0
        for c in choruses where t > c.start - 0.4 && t < c.end + 1.4 {
            k = max(k, LyricsEase.smooth(LyricsEase.ramp(t, from: c.start - 0.35, 0.8)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: c.end + 0.1, 1.2))))
        }
        return k
    }

    /// The break the song is in at `t`.
    func rest(at t: Double) -> Rest? {
        var lo = 0, hi = rests.count
        while lo < hi { let m = (lo + hi) / 2; if rests[m].start <= t { lo = m + 1 } else { hi = m } }
        guard lo > 0, t < rests[lo - 1].end else { return nil }
        return rests[lo - 1]
    }

    /// How much a break has settled in: 0 while singing, up over `rise` seconds once it has lasted `after`, and back
    /// down to 0 by `lead` seconds before the next word.
    func calm(at t: Double, after: Double = 1.0, rise: Double = 1.8, fall: Double = 1.2, lead: Double = 0.25) -> Double {
        guard let r = rest(at: t) else { return 0 }
        let up = LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + after, rise))
        return r.end.isFinite ? up * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - lead - fall, fall))) : up
    }

    func voice(_ line: Int, _ word: Int) -> Voice { voices[line][word] }

    /// Lines that come back as a block later in the song. A line said twice running isn't a chorus, and a song that
    /// is nearly all repeats keeps only the part that comes back most.
    static func chorus(_ texts: [String]) -> [Bool] {
        let keys = texts.map { t in String(t.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }.map(Character.init)) }
        var at: [String: [Int]] = [:]
        for (i, k) in keys.enumerated() where !k.isEmpty { at[k, default: []].append(i) }
        func count(_ i: Int) -> Int {          // how often it comes back, counting echoes once
            var n = 0, last = -10
            for p in at[keys[i]] ?? [] { if p - last >= 4 { n += 1 }; last = p }
            return n
        }
        let n = keys.indices.map(count)
        func pick(_ least: Int) -> [Bool] {
            var out = n.map { $0 >= least }
            // One line of its own words inside a chorus stays in it; a lone repeated line isn't one.
            for i in out.indices.dropFirst().dropLast() where !out[i] && out[i - 1] && out[i + 1] { out[i] = true }
            var i = 0
            while i < out.count {
                guard out[i] else { i += 1; continue }
                var j = i
                while j + 1 < out.count, out[j + 1] { j += 1 }
                if j == i { out[i] = false }
                i = j + 1
            }
            return out
        }
        var least = 2
        while least <= max(n.max() ?? 0, 2) {
            let p = pick(least), share = Double(p.filter { $0 }.count) / Double(max(p.count, 1))
            if share <= 0.6 { return p }
            least += 1
        }
        return keys.map { _ in false }
    }
}

extension LyricsColors {
    /// The word being sung, `lift` of the way into the chorus: the cover's second colour takes over from its first.
    func highlight(lift: Double) -> RGBA { accent.map { highlight.mixed($0, LyricsEase.clamp(lift)) } ?? highlight }
}

extension LyricsText {
    struct Letter {
        /// In the word's own coordinates: baseline at y 0, the word's first glyph at x 0.
        let path: CGPath
        let x: CGFloat, width: CGFloat
    }

    /// The word letter by letter, in the order they're sung. Joined scripts come back in one piece.
    static func letters(_ s: String, font: CTFont) -> [Letter] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font as NSFont]))
        let ns = s as NSString
        var cluster: [Int: CGMutablePath] = [:], edge: [Int: (CGFloat, CGFloat)] = [:]
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n), from = [CFIndex](repeating: 0, count: n), wide = [CGSize](repeating: .zero, count: n)
            let all = CFRange(location: 0, length: 0)
            CTRunGetGlyphs(run, all, &glyphs); CTRunGetPositions(run, all, &pos); CTRunGetStringIndices(run, all, &from); CTRunGetAdvances(run, all, &wide)
            for i in 0..<n {
                let key = joined(s) ? 0 : ns.rangeOfComposedCharacterSequence(at: from[i]).location
                var m = CGAffineTransform(translationX: pos[i].x, y: pos[i].y)
                let p = cluster[key] ?? CGMutablePath()
                if let g = CTFontCreatePathForGlyph(f, glyphs[i], &m) { p.addPath(g) }
                cluster[key] = p
                let e = edge[key] ?? (.infinity, -.infinity)
                edge[key] = (min(e.0, pos[i].x), max(e.1, pos[i].x + wide[i].width))
            }
        }
        return cluster.keys.sorted().compactMap { k in
            guard let p = cluster[k], !p.isEmpty, let e = edge[k] else { return nil }
            return Letter(path: p, x: e.0, width: e.1 - e.0)
        }
    }

    private static func joined(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x08FF).contains($0.value) || (0xFB50...0xFEFF).contains($0.value) || (0x0900...0x0DFF).contains($0.value) }
    }
}

/// The count-in: three dots that fill, one after another, over a break, and go as the next word lands.
/// A scene adds `layer`, places it (`position` is its centre), and poses it each frame.
final class LyricsCountIn {
    let layer = CALayer()
    private let dots: [CAShapeLayer], fills: [CAShapeLayer]
    private let radius: CGFloat, still: Bool
    private var alpha = -1.0

    /// `radius` of a dot at rest; the row is about 9 radii wide.
    init(radius r: CGFloat, color: RGBA, track: RGBA, scale: CGFloat, still: Bool) {
        radius = r; self.still = still
        func dot(_ c: RGBA) -> CAShapeLayer {
            let l = CAShapeLayer()
            l.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            l.path = CGPath(ellipseIn: l.bounds, transform: nil)
            l.fillColor = c.cg
            l.contentsScale = scale
            return l
        }
        dots = (0..<3).map { _ in dot(track) }
        fills = (0..<3).map { _ in dot(color) }
        layer.bounds = CGRect(x: 0, y: 0, width: 9.2 * r, height: 2.8 * r)
        for i in 0..<3 {
            let p = CGPoint(x: layer.bounds.midX + CGFloat(i - 1) * 3.4 * r, y: layer.bounds.midY)
            for l in [dots[i], fills[i]] { l.position = p; layer.addSublayer(l) }
        }
        layer.opacity = 0; layer.isHidden = true
    }

    func color(_ c: RGBA) { let g = c.cg; for f in fills where f.fillColor != g { f.fillColor = g } }

    /// `presence` scales the lot (a scene that fades it with something else).
    func pose(_ rest: LyricsFeel.Rest?, at t: Double, after: Double = 1.2, presence: Double = 1) {
        var a = 0.0
        if let r = rest, r.end.isFinite {
            a = presence * LyricsEase.smooth(LyricsEase.ramp(t, from: r.start + after, 0.7)) * (1 - LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.22, 0.2)))
        }
        if a != alpha { alpha = a; layer.opacity = Float(a); layer.isHidden = a <= 0.002 }
        guard a > 0.002, let r = rest else { return }
        let from = r.start + after, span = max(r.end - 0.45 - from, 0.5), k = (t - from) / span * 3
        // They draw together and up as the word comes.
        let go = LyricsEase.smooth(LyricsEase.ramp(t, from: r.end - 0.45, 0.42))
        for i in 0..<3 {
            let full = LyricsEase.smooth(k - Double(i)), lit = Double(i) <= k && k < Double(i) + 1
            let breath = still ? 0 : (lit ? 0.10 : 0.05) * sin(t * 2 * .pi / 2.2 - Double(i) * 0.7)
            let s = CGFloat(still ? 1 : (0.86 + 0.20 * full + breath) * (1 + 0.25 * go))
            dots[i].setAffineTransform(CGAffineTransform(scaleX: s, y: s))
            fills[i].setAffineTransform(CGAffineTransform(scaleX: s, y: s))
            fills[i].opacity = Float(full)
            let p = CGPoint(x: layer.bounds.midX + CGFloat(i - 1) * 3.4 * radius * CGFloat(still ? 1 : 1 - 0.45 * go), y: layer.bounds.midY)
            dots[i].position = p; fills[i].position = p
        }
    }
}
