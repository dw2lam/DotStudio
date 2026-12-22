//  LyricsTitle.swift — the card a song opens with, under the styles that have none of their own.
//  Main thread only.

import AppKit
import QuartzCore

/// The song's title and artist before the first word: the title lights up letter by letter as the song
/// starts, three dots count the first line in, and it all steps aside for it. A pure function of the time.
final class LyricsTitle {
    let layer = CALayer()
    private let context: LyricSceneContext
    /// When the words start (nil: not known, or there are none yet).
    private let first: Double?
    private let block = CALayer()
    private var letters: [(layer: CAShapeLayer, at: Double)] = []
    private let countIn: LyricsCountIn?
    private var shown = -1.0
    /// The title leaves this long before the first word.
    private static let lead = 0.9

    init(_ c: LyricSceneContext, first: Double?) {
        context = c; self.first = first
        layer.frame = CGRect(origin: .zero, size: c.size)
        block.frame = layer.bounds
        layer.addSublayer(block)
        let u = c.unit, room = CGSize(width: min(c.safe.width * 0.86, 1.5 * u), height: c.safe.height * 0.5)
        // Two displays side by side meet in the middle: there it goes on the first of them.
        let across = c.safe.width / max(c.safe.height, 1), x = c.isWide && across < 4.4 ? c.safe.minX + c.safe.width / 4 : c.safe.midX
        let wide = c.isWide && across < 4.4 ? min(room.width, c.safe.width * 0.43) : room.width

        // The title as large as it goes on one line, or on two when that's too small.
        let words = c.title.split(whereSeparator: \.isWhitespace).map(String.init), em: CGFloat = 100
        let face = LyricsText.font(c.font, size: em, weight: .bold), space = LyricsText.outline(" ", font: face).width
        let outlines = words.map { LyricsText.outline($0, font: face) }, widths = outlines.map(\.width)
        let best = 0.105 * u, one = widths.reduce(0, +) + space * CGFloat(max(words.count - 1, 0))
        var size = min(best, wide / max(one, 1) * em), set = LyricsText.wrap(widths, space: space, width: .greatestFiniteMagnitude)
        if size < 0.078 * u, words.count > 1 {
            size = 0.094 * u
            for _ in 0..<40 {
                set = LyricsText.wrap(widths, space: space, width: wide / size * em)
                if set.lines.count <= 2, (set.lines.max() ?? 0) * size / em <= wide { break }
                size *= 0.94
            }
        }
        let k = size / em, leading = 1.08 * size, rows = CGFloat(max(set.lines.count, 1)), small = 0.036 * u
        let tall = words.isEmpty ? 0 : rows * leading, artist = c.artist.isEmpty ? 0 : small * 1.9
        let top = c.safe.midY + (tall + artist) / 2 + 0.01 * u
        let rtl = words.joined().unicodeScalars.first { $0.properties.isAlphabetic }.map { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) } ?? false
        var n = 0
        for i in words.indices {
            let p = set.place[i], line = set.lines[p.line]
            let left = x - line * k / 2 + (rtl ? line - p.x - widths[i] : p.x) * k, base = top - (CGFloat(p.line) + 0.80) * leading
            for l in LyricsText.letters(words[i], font: face) {
                let s = CAShapeLayer()
                var m = CGAffineTransform(translationX: left, y: base).scaledBy(x: k, y: k)
                s.path = l.path.copy(using: &m)
                s.fillColor = c.colors.text.cg
                s.contentsScale = c.scale
                block.addSublayer(s)
                letters.append((s, 0.25 + 0.055 * Double(min(n, 30))))
                n += 1
            }
        }
        if !c.artist.isEmpty {
            let o = LyricsText.outline(c.artist, font: LyricsText.font(c.font, size: small, weight: .medium))
            let l = LyricsText.layer(o, color: c.colors.secondary, scale: c.scale), f = min(1, wide / max(o.width, 1))
            l.setAffineTransform(CGAffineTransform(scaleX: f, y: f))
            l.position = CGPoint(x: x, y: top - tall - small * 0.95)
            block.addSublayer(l)
        }
        if let first, first >= LyricsFeel.longEnough {
            let dots = LyricsCountIn(radius: 0.0085 * u, color: c.colors.highlight, track: c.colors.secondary.mixed(.black, 0.45), scale: c.scale, still: c.reduceMotion)
            dots.layer.position = CGPoint(x: x, y: max(top - tall - artist - 0.075 * u, c.safe.minY + 0.03 * u))
            layer.addSublayer(dots.layer)
            countIn = dots
        } else { countIn = nil }
    }

    func pose(at t: Double) {
        let first = first ?? .infinity, still = context.reduceMotion
        // No time for a title when the words come at once.
        let out = first < 2 ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: first - Self.lead, 0.6))
        if shown != 1 - out {
            shown = 1 - out
            layer.opacity = Float(shown); layer.isHidden = shown <= 0
            if !still {
                // It comes a little nearer as it goes.
                let s = 1 + 0.05 * out, c = CGPoint(x: context.size.width / 2, y: context.size.height / 2)
                block.position = c
                block.setAffineTransform(CGAffineTransform(scaleX: s, y: s))
            }
        }
        guard shown > 0 else { return }
        for l in letters {
            let o = Float(still ? 1 : 0.22 + 0.78 * LyricsEase.smooth(LyricsEase.ramp(t, from: l.at, 0.55)))
            if l.layer.opacity != o { l.layer.opacity = o }
        }
        // (they count to the word, not to the title's leaving, so they go with it)
        countIn?.pose(LyricsFeel.Rest(start: 0, end: first - Self.lead + 0.35, next: 0), at: t, after: min(1.6, first * 0.25))
    }
}
