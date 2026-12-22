//  LyricsSceneExpand.swift — the Expand style: the cover grown until it is the screen (LyricScene has the rules,
//  LyricsSceneCover what the cover styles share).

import AppKit
import QuartzCore

/// The Stage layout's centred cover, growing until it is the screen, its foot melting into a blur that holds the line; a
/// long break folds it back into the card. The melt is no higher than the line needs: it breathes with a held note, light
/// coming up from behind it, and stays low in a chorus, when the picture comes alive.
final class ExpandLyricScene: CoverLyricScene {
    private let cover = CALayer(), face = CALayer(), bloom = CALayer(), fall = CALayer(), dawn = CALayer()
    /// The melt for one row of words, for two, and for as many as there may be: between them, a little of both.
    private var melts: [(layer: CALayer, top: CGFloat, height: CGFloat)] = []
    private var shadow: CALayer!, title: CALayer?, count: LyricsCountIn?
    private var closed = CGRect.zero
    /// The open picture's side and centre.
    private let side: CGFloat, center: CGPoint
    /// (starts, seconds) of each opening, and of the closing after it.
    private var moves: [(open: Double, openFor: Double, close: Double)] = []
    private static let closeSeconds = 2.4, opens = 2.6

    override class var lead: Double { 0.5 }

    init(track: LyricsTrack, context: LyricSceneContext) {
        let s = Self.stage(context).size
        side = min(max(s.width, s.height), 1.9 * min(s.width, s.height))
        // Up a little, so the picture's middle is above the words, as far as its edge allows.
        let spare = max(side - s.height, 0) / 2
        center = CGPoint(x: s.width / 2, y: s.height / 2 + min(0.085 * side, 0.55 * spare))
        super.init(track: track, context: context, clipped: false)
        let all = CGRect(origin: .zero, size: size)
        if context.overDesktop {
            let c = size.height * 0.86
            closed = CGRect(x: size.width / 2 - c / 2, y: size.height / 2 - c / 2, width: c, height: c)
        } else {
            closed = card(MusicGeometry.Stage.art)
            view.addSublayer(picture(art.ground(size), all.insetBy(dx: -2, dy: -2)))
            let r = art.range(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.5))
            view.addSublayer(plain(ink.shade, all, opacity: max(ink.cover((r.lo, r.hi * 0.94)), 0.34)))
            view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.5))
        }
        shadow = shadowLayer()
        view.addSublayer(shadow)
        cover.masksToBounds = true
        face.contents = art.crisp(for: side * context.scale)
        cover.addSublayer(face)
        bloom.contents = art.bloom; bloom.isHidden = true
        cover.addSublayer(bloom)
        canvas = CGSize(width: max(size.width, side), height: max(size.height, side))
        let floor = canvas.height / 2 - center.y                         // the screen's bottom edge, on the melt
        let row = 0.128 * u * context.typeScale, most = foot + 0.90 * Self.zone(context) * size.height
        for top in [foot + 0.98 * row, min(foot + 2.02 * row, most - 0.06 * size.height), most] {
            let l = CALayer(), m = art.melt(canvas, side: side, top: floor + top, rise: 0.16 * size.height, ink)
            l.contents = m.image; l.isHidden = true
            cover.addSublayer(l)
            melts.append((l, top, m.height))
        }
        fall.contents = CoverArt.fall(ink.shade)
        cover.addSublayer(fall)
        if !still {
            dawn.contents = CoverArt.dawn(context.colors.highlight); dawn.isHidden = true
            dawn.bounds = CGRect(x: 0, y: 0, width: 2.4 * u, height: 0.42 * u)
            cover.addSublayer(dawn)
        }
        view.addSublayer(cover)
        if !context.overDesktop { let b = titleBlock(top: closed.minY); view.addSublayer(b); title = b }
        view.addSublayer(type)
        if feel.rests.contains(where: { !$0.isLast }) {
            let c = LyricsCountIn(radius: 0.0125 * u, color: ink.sung, track: ink.sung.withAlpha(0.28), scale: context.scale, still: still)
            view.addSublayer(c.layer)
            count = c
        }

        for i in spans.indices {
            let before = i > 0 ? spans[i - 1].end : -.infinity
            if i > 0, spans[i].start - before < Self.closeSeconds + Self.opens + 2.4 { moves[moves.count - 1].close = spans[i].end + 1.4; continue }
            // Words at once: it still opens from the card, quicker, the first of them over it as it grows.
            let start = spans[i].start, early = i == 0 && start < Self.opens
            moves.append((early ? 0.1 : start - Self.opens + 0.1, early ? max(start + 0.15, 1.0) : Self.opens, spans[i].end + 1.4))
        }
    }

    private var canvas = CGSize.zero
    /// Where the lines stand: just inside the safe area.
    private var foot: CGFloat { safe.minY + 0.012 * u }
    /// How much of the stage's height the words may take.
    private static func zone(_ c: LyricSceneContext) -> CGFloat { min(0.33 * max(c.typeScale, 1), 0.46) }

    /// The height of the top of the line on stage, eased from one line to the next.
    private func level(_ t: Double) -> CGFloat {
        // (a line of nothing but emoji has no words to shade: it stays where it was)
        func top(_ i: Int) -> CGFloat { i > 0 && line(i).words.isEmpty ? top(i - 1) : foot + line(i).top }
        guard let c = current(t) else { return spans.isEmpty ? 0.3 * size.height : top(0) }
        func at(_ i: Int) -> CGFloat {
            let k = i > max(c - 3, 0) ? LyricsEase.smooth(LyricsEase.ramp(t, from: spans[i].enter, 0.5)) : 1
            return k >= 1 ? top(i) : at(i - 1) * CGFloat(1 - k) + top(i) * CGFloat(k)
        }
        return at(c)
    }

    /// 0 the card, 1 the whole screen.
    private func open(_ t: Double) -> Double {
        var e = 0.0
        for m in moves where t > m.open && t < m.close + Self.closeSeconds {
            func ease(_ x: Double) -> Double { let k = LyricsEase.clamp(x); return k * k * k * (k * (6 * k - 15) + 10) }
            e = max(e, ease((t - m.open) / m.openFor) * (1 - ease((t - m.close) / Self.closeSeconds)))
        }
        return e
    }

    // MARK: Lines

    override func compose(_ i: Int) -> CoverLine {
        let n = length(i), loud = feel.chorus[i]
        let target = (n <= 2 ? 0.20 : n <= 5 ? 0.150 : n <= 9 ? 0.128 : 0.104) * u * context.typeScale * (loud ? 1.28 : 1)
        // Set from the left like a page (from the right in scripts that are), and on two displays, on one of them.
        let wide = context.isWide ? safe.width / 2 - 0.06 * u : safe.width
        return CoverLine(track.lines[i], voices: feel.voices[i], font: context.font, weight: .bold, target: target,
                         room: CGSize(width: min(wide * 0.985, 1.9 * u), height: Self.zone(context) * size.height),
                         rows: n > 9 ? 3 : 2, align: backwards(i) ? .right : .left, next: ink.next, now: now(i), scale: context.scale)
    }

    private func backwards(_ i: Int) -> Bool { CoverLine.rightToLeft(track.lines[i].text) }
    private func middle(_ i: Int, _ width: CGFloat) -> CGFloat {
        backwards(i) ? safe.maxX - 0.008 * u - width / 2 : safe.minX + 0.008 * u + width / 2
    }

    override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        let s = spans[i]
        let come = LyricsEase.ramp(t, from: s.enter + (i > 0 ? 0.10 : 0), 0.34), go = LyricsEase.ramp(t, from: s.leave, 0.26)
        fade(l.block, LyricsEase.smooth(come) * (1 - LyricsEase.smooth(go)) * LyricsEase.smooth((open(t) - 0.20) / 0.35))
        let rise = still ? 0 : CGFloat((LyricsEase.outCubic(come) - 1) + go * go) * 0.06 * u
        l.block.position = CGPoint(x: middle(i, l.size.width), y: foot + l.size.height / 2 + rise)
        for w in l.words {
            // A held word floats, its letters riding the swell one after another.
            let held = still ? 0 : w.voice.swell(t)
            var wave: ((Int) -> Double)?
            if w.voice.held > 0, !still {
                let turn: Double = (t - w.start) * 2 * Double.pi / 2.3
                wave = { (n: Int) -> Double in held * 0.030 * sin(turn - Double(n) * 0.62) }
            }
            l.light(w, at: t, ink, heat: 0.25 * held, wave: wave)
            guard !still else { continue }
            let x = max(t - w.start + 0.05, 0), k = x < 2 ? x / 0.16 * exp(1 - x / 0.16) : 0
            w.pose(CGPoint(x: w.at.x, y: w.at.y + (CGFloat(k) * 0.045 + CGFloat(held) * 0.05) * w.em), scale: w.grown(0.03 * CGFloat(k)))
        }
    }

    // MARK: Each frame

    override func render(at t: Double) {
        renderFrame(at: t)
        let o = open(t), lift = feel.lift(at: t), note = swell(at: t), held = still ? 0 : note.amount
        var e = o
        if still { e = o > 0.5 ? 1 : 0; fade(cover, LyricsEase.smooth(abs(2 * o - 1))) }
        func grow(_ a: CGFloat, _ b: CGFloat) -> CGFloat { e <= 0 ? a : e >= 1 ? b : a * pow(b / a, CGFloat(e)) }
        let w = grow(closed.width, size.width), h = grow(closed.height, size.height)
        let across = size.width > closed.width ? (w - closed.width) / (size.width - closed.width) : CGFloat(e)
        let mid = CGPoint(x: closed.midX + (size.width / 2 - closed.midX) * across, y: closed.midY + (size.height / 2 - closed.midY) * across)
        let box = CGRect(x: mid.x - w / 2, y: mid.y - h / 2, width: w, height: h)
        // Its own coordinates are the stage's.
        cover.bounds = box; cover.position = mid
        let rounded = context.overDesktop ? 0.05 * size.height : MusicGeometry.Stage.art * 0.057 * u * CGFloat(1 - e)
        if cover.cornerRadius != rounded { cover.cornerRadius = rounded }
        // Open, it never rests: a long push in and out, a wander, and each line's arrival nudging it forward; through a
        // chorus it keeps coming.
        var push = 0.0, wander = CGPoint.zero
        if !still {
            push = 0.045 + 0.055 * (0.5 - 0.5 * cos(t * 2 * .pi / 22))
            if let i = current(t) { for j in max(i - 2, 0)...i { let x = max(t - spans[j].enter, 0) / 0.32; push += 0.022 * x * exp(1 - x) } }
            if lift > 0, let c = feel.choruses.last(where: { t > $0.start - 0.4 }) { push += lift * (0.05 + 0.13 * LyricsEase.ramp(t, from: c.start, max(c.end - c.start, 6))) }
            let room = CGFloat(0.020 * e) * side
            wander = CGPoint(x: room * CGFloat(sin(t * 2 * .pi / 19)), y: 0.7 * room * CGFloat(sin(t * 2 * .pi / 14 + 1)))
        }
        let s = grow(closed.width, side) * CGFloat(1 + push * e)
        let c = CGPoint(x: mid.x + (center.x - size.width / 2) * CGFloat(e) + wander.x, y: mid.y + (center.y - size.height / 2) * CGFloat(e) + wander.y)
        face.frame = CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
        fade(bloom, e * min(0.62 * lift + 0.40 * held, 0.8))
        if !bloom.isHidden { bloom.frame = face.frame }
        let q = s / side, there = LyricsEase.smooth(side < size.width - 1 ? e / 0.3 : (e - 0.25) / 0.6)
        // The melt reaches the top of the words, rising and sinking like breath while a note is held.
        let breath = held * (0.105 + 0.040 * sin((t - (held > 0 ? feel.voice(note.line, note.word).start : 0)) * 2 * .pi / 3.1 - 1.2))
        let top = level(t) + CGFloat(breath) * size.height
        let above = zip(melts, melts.dropFirst()).map { LyricsEase.smooth(Double((top - $0.top) / max($1.top - $0.top, 1))) }
        for (n, m) in melts.enumerated() {
            fade(m.layer, there * (n < above.count && above[n] >= 1 ? 0 : n == 0 ? 1 : above[n - 1]))
            if !m.layer.isHidden { m.layer.frame = CGRect(x: c.x - canvas.width * q / 2, y: c.y - canvas.height * q / 2, width: canvas.width * q, height: canvas.height * q * m.height) }
        }
        // A last breath of shade at the foot.
        fall.frame = CGRect(x: box.minX, y: box.minY, width: w, height: (top / size.height + 0.015) * 1.5 * h)
        fade(fall, 0.20 * LyricsEase.smooth((e - 0.3) / 0.6))
        if !still {
            fade(dawn, held * 0.95 * e)
            if held > 0, let l = Optional(line(note.line)), let v = l.words.first(where: { $0.index == note.word }) {
                dawn.position = CGPoint(x: middle(note.line, l.size.width) - l.size.width / 2 + v.at.x, y: top + CGFloat(0.010 + 0.025 * held) * u)
                let k = CGFloat(0.7 + 0.4 * held)
                dawn.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            }
        }
        shadow.frame = Self.shadowFrame(box)
        fade(shadow, context.overDesktop ? 0 : 0.6 * (1 - e) * Double(cover.opacity))
        if let title {
            fade(title, 1 - LyricsEase.smooth(o / 0.24))
            if !still { title.position = CGPoint(x: size.width / 2, y: size.height / 2 - CGFloat(o) * 0.22 * u) }
        }
        if let count {
            // Under the song's name, then down to where the line will start as the picture opens.
            let r = feel.rest(at: t), d = count.layer.bounds.size
            // Gone before the line it counts in, which is there ahead of its first word.
            count.pose(r, at: t, presence: r?.next.map { 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: spans[$0].enter - 0.12, 0.20)) } ?? 1)
            if let n = r?.next, !count.layer.isHidden {
                let from = CGPoint(x: safe.midX, y: context.overDesktop ? closed.minY + 0.12 * size.height : closed.minY - 0.215 * u)
                let edge = middle(n, d.width), to = CGPoint(x: min(max(edge, box.minX + 0.07 * u), box.maxX - 0.07 * u), y: foot + 0.06 * u), k = CGFloat(still ? (o > 0.5 ? 1 : 0) : LyricsEase.smooth(o))
                count.layer.position = CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)
            }
        }
        renderLines(at: t)
    }
}
