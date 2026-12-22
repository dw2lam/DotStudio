//  LyricsSceneThread.swift — the Messages style: the song as a conversation (LyricScene has the rules,
//  LyricsScenePhoneKit what the phone styles share). Our own drawing: no other app's marks.

import AppKit
import QuartzCore
import CoreText

final class ThreadLyricScene: LyricScene {
    private enum Ink {
        static let text = RGBA(1, 1, 1), small = RGBA(0.56, 0.57, 0.62), dots = RGBA(1, 1, 1)
        // The colours belong to the screen, not the bubble: lighter high up, deeper low down.
        static let mine = (top: RGBA(0.27, 0.62, 1.0), bottom: RGBA(0.03, 0.33, 0.95))
        static let theirs = (top: RGBA(0.245, 0.255, 0.295), bottom: RGBA(0.140, 0.148, 0.180))
    }

    private struct Bubble {
        var text: PhoneText
        var size: CGSize
        var mine: Bool
        /// Last of its run: it has the tail.
        var speaks: Bool
        /// A line of the chorus, said loud.
        var loud: Bool
        var reaction: String?, reactAt: Double
        var delivered: Bool
        var stamp: String?
        /// Where its top is in the thread, and what it adds to the thread's length.
        var top: CGFloat, advance: CGFloat
        var at: Double
        /// When the dots show before it.
        var typing: Double?
        var stampAt: Double
        var stampHeight: CGFloat
        var line: LyricsTrack.Line
        /// Its corners, and the size of its tail.
        var radius: CGFloat, curl: CGFloat, pad: CGSize
    }

    private final class Node {
        let box: CALayer, body: CAGradientLayer, words: CALayer, text: PhoneText
        var tail: CAShapeLayer?, stamp: CALayer?, reaction: CALayer?, delivered: CALayer?
        var tone = (-1, -1)
        init(box: CALayer, body: CAGradientLayer, words: CALayer, text: PhoneText) { self.box = box; self.body = body; self.words = words; self.text = text }
    }

    private var bubbles: [Bubble] = []
    private var starts: [Double] = []
    private var deck: PhoneDeck<Node>!
    private let header = CALayer(), headerBack = CALayer(), typing = CALayer()
    private var typingBody: CAGradientLayer!, typingTail: [CAShapeLayer] = []
    private var dots: [CALayer] = [], ready: [CALayer] = []
    private var column = CGRect.zero, floor: CGFloat = 0, dotsHeight: CGFloat = 0, small: CGFloat = 0, lid: CGFloat = 0, clear: CGFloat = 0
    private var pages: PhonePages?
    private var tones: (mine: [CGColor], theirs: [CGColor]) = ([], [])
    /// The song itself, sent when it's over.
    private var coda: (size: CGSize, top: CGFloat, advance: CGFloat, at: Double, mine: Bool, alone: Bool)?
    private var codaLayer: CALayer?
    private static let lead = 0.16

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        let u = c.unit, s = c.safe
        small = min(max(c.typeScale, 0.8), 1.25) * 0.025 * u
        let plain = (c.isWide ? 0.098 : 0.074) * u * c.typeScale
        // On a desk of displays one side of the conversation is on each half.
        let wide = c.isWide ? min(s.width * 0.80, 3.4 * u) : min(s.width * 0.98, 1.44 * u)
        column = CGRect(x: s.midX - wide / 2, y: s.minY, width: wide, height: s.height)
        floor = s.minY + 0.030 * s.height
        dotsHeight = plain * 1.84
        lid = 0.078 * u * min(max(c.typeScale, 0.85), 1.15)
        clear = lid + (c.overDesktop ? small * 0.6 : 0)      // the header's ground hangs a little lower
        tones = ((0..<64).map { Ink.mine.bottom.mixed(Ink.mine.top, Double($0) / 63).cg }, (0..<64).map { Ink.theirs.bottom.mixed(Ink.theirs.top, Double($0) / 63).cg })

        var coin = LyricsSeed(c.seed, 1)
        var side = coin.next() < 0.5, left = 0, lastReaction = -3, lastStamp = 0, y: CGFloat = 0
        let lines = track.lines
        // Whose each line is: runs of one to three.
        var mine: [Bool] = []
        for i in lines.indices {
            if left == 0 {
                side.toggle()
                var r = LyricsSeed(c.seed, 1000 + i)
                let k = r.next()
                left = k < 0.42 ? 1 : k < 0.86 ? 2 : 3
            }
            left -= 1
            mine.append(side)
        }
        for (i, line) in lines.enumerated() {
            var r = LyricsSeed(c.seed, 5000 + i)
            let loud = feel.chorus[i], em = plain * (loud ? 1.30 : 1), pad = CGSize(width: 0.52 * em, height: 0.32 * em)
            let most = (c.isWide ? wide * 0.47 : wide * min((loud ? 0.84 : 0.78) * max(c.typeScale, 1), 0.92)) - 2 * pad.width
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: most, height: s.height * 0.58 - 2 * pad.height)
            let row = 1.84 * text.em
            let size = CGSize(width: max(text.size.width + 2 * pad.width, row * 1.05), height: text.size.height + 2 * pad.height)
            let before = i > 0 ? lines[i - 1].end : 0, quiet = line.start - before
            let at = max(line.start - Self.lead, i > 0 ? lines[i - 1].start + 0.05 : 0)
            let ends = i + 1 < lines.count ? lines[i + 1].start : .infinity
            let dots: Double? = i == 0 ? (line.start > 1.2 ? max(line.start - 2.4, line.start < 2 ? 0.1 : line.start - 0.8) : nil)
                : quiet > 1.1 ? before + 0.45 : nil
            var stamp: String?
            if i > 0, quiet > 4 || (i - lastStamp > 7 && r.next() < 0.4) { stamp = "Today \(PhoneKit.clock(line.start, seed: c.seed))"; lastStamp = i }
            var reaction: String?, reactAt = line.end + 0.35
            if i - lastReaction > 2, line.words.count > 2, r.next() < 0.34 {
                reaction = ["heart.fill", "hand.thumbsup.fill", "star.fill", "sparkles", "exclamationmark.2"][Int(r.next() * 5)]
                lastReaction = i
            }
            if loud {        // it comes while the last word still rings
                reaction = reaction ?? ["heart.fill", "heart.fill", "sparkles", "star.fill"][Int(r.next() * 4)]
                reactAt = min((line.words.last?.start ?? line.start) + 0.45, line.end + 0.35)
            }
            let speaks = i + 1 == lines.count || mine[i + 1] != mine[i]
            let delivered = mine[i] && speaks && ends - line.end > 0.9 && r.next() < 0.75
            let stampHeight = stamp == nil ? 0 : small * 2.6
            var gap = i == 0 ? 0 : (stamp != nil ? 0.004 * u : mine[i] == mine[i - 1] ? 0.009 * u : 0.036 * u)
            if reaction != nil { gap += 0.026 * u }
            let advance = stampHeight + gap + size.height
            bubbles.append(Bubble(text: text, size: size, mine: mine[i], speaks: speaks, loud: loud, reaction: reaction, reactAt: reactAt, delivered: delivered, stamp: stamp,
                                  top: y + stampHeight + gap, advance: advance, at: at, typing: dots, stampAt: dots ?? at, stampHeight: stampHeight, line: line,
                                  radius: 0.60 * text.em, curl: 0.78 * text.em, pad: pad))
            y += advance + (delivered ? small * 1.7 : 0)
            starts.append(dots ?? at)
        }
        if let r = feel.rests.last, r.isLast, let last = bubbles.last {
            // This picture stays up, so the last line rests whole above the song, or goes when there's no room for both.
            let gap = 0.036 * u, room = s.maxY - clear - (last.reaction == nil ? 0.012 : 0.036) * u - floor - last.size.height - (last.delivered ? small * 1.7 : 0) - gap - small * 4.4
            let most = min(0.36 * u, s.height * 0.42, wide * 0.5), art = room > most * 0.62 ? min(most, room) : most
            let size = CGSize(width: art, height: art + small * 4.4)
            coda = (size, y + gap, size.height + gap, r.start + 2.2, !last.mine, art > room)
        }
        if c.reduceMotion {
            var sizes = bubbles.map { $0.advance + ($0.delivered ? small * 1.7 : 0) }
            if let coda { sizes.append(coda.advance) }
            pages = PhonePages(advance: sizes, full: sizes, room: s.maxY - lid - 0.02 * u - s.minY)
        }

        // Symbols come from disk the first time, too slow for a frame: they're read now.
        ready = Set(bubbles.compactMap(\.reaction)).map { reactionMark($0, blue: true) }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)

        // Whose thread it is: the song.
        let d = lid * 0.92, disc: CALayer
        if c.artwork != nil { disc = PhoneKit.cover(c, side: d, radius: d / 2, round: true) } else {
            disc = PhoneKit.panel(CGSize(width: d, height: d), radius: d / 2, top: Ink.mine.top.mixed(.black, 0.12), bottom: Ink.mine.bottom.mixed(.black, 0.30))
            disc.cornerCurve = .circular
            let initial = PhoneKit.label(String((c.artist.isEmpty ? c.title : c.artist).first ?? "♪").uppercased(), size: d * 0.5, weight: .bold, color: Ink.text, scale: c.scale)
            initial.position = CGPoint(x: d / 2, y: d / 2)
            disc.addSublayer(initial)
        }
        let name = PhoneKit.label(c.title, size: small * 1.22, weight: .semibold, color: RGBA(0.94, 0.94, 0.96), scale: c.scale, width: wide * 0.6)
        let who = c.artist.isEmpty ? nil : PhoneKit.label(c.artist, size: small, weight: .medium, color: Ink.small.mixed(.white, 0.12), scale: c.scale, width: wide * 0.6)
        let words = max(name.bounds.width, who?.bounds.width ?? 0), all = d + small * 0.75 + words, y0 = s.maxY - d / 2, x = s.midX - all / 2
        disc.position = CGPoint(x: x + d / 2, y: y0)
        name.position = CGPoint(x: x + all - words + name.bounds.width / 2, y: who == nil ? y0 : y0 + small * 0.68)
        who?.position = CGPoint(x: x + all - words + (who?.bounds.width ?? 0) / 2, y: y0 - small * 0.72)
        headerBack.addSublayer(PhoneKit.ground(CGRect(x: x - small * 0.3, y: s.maxY - d - small * 0.3, width: all + small * 1.4, height: d + small * 0.6), radius: d, c))
        for l in [disc, name, who] { if let l { header.addSublayer(l) } }
        // On its own stage the thread runs over the header's ground, which would nibble a passing reaction; over the desktop the name needs it on top.
        root.insertSublayer(headerBack, at: c.overDesktop ? UInt32(root.sublayers?.count ?? 0) : 0)
        root.addSublayer(header)

        let h = dotsHeight
        typing.bounds = CGRect(x: 0, y: 0, width: h * 1.42, height: h)
        typing.anchorPoint = .zero
        typingTail = [false, true].map { right in PhoneKit.shape(Self.tail(typing.bounds.size, h * 0.44, right: right), fill: .white, scale: c.scale) }
        typingBody = PhoneKit.panel(typing.bounds.size, radius: h / 2, top: .white, bottom: .white)
        typingBody.cornerCurve = .circular
        typingBody.position = CGPoint(x: h * 0.71, y: h / 2)
        for l in typingTail + [typingBody!] { typing.addSublayer(l) }
        for k in 0..<3 {
            let dot = PhoneKit.box(CGSize(width: h * 0.17, height: h * 0.17), radius: h, color: Ink.dots)
            dot.cornerCurve = .circular
            dot.position = CGPoint(x: h * (0.71 + 0.29 * CGFloat(k - 1)), y: h / 2)
            typing.addSublayer(dot)
            dots.append(dot)
        }
        typing.isHidden = true
        root.addSublayer(typing)
    }

    /// The curl a bubble speaks from: it leaves the side, runs out to a point and comes back under the bubble's foot.
    private static func tail(_ size: CGSize, _ r: CGFloat, right: Bool) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: 1.05 * r))
        p.addCurve(to: CGPoint(x: 0.36 * r, y: 0.005 * r), control1: CGPoint(x: -0.01 * r, y: 0.50 * r), control2: CGPoint(x: 0.10 * r, y: 0.17 * r))
        p.addCurve(to: CGPoint(x: -0.60 * r, y: 0.030 * r), control1: CGPoint(x: 0.06 * r, y: -0.030 * r), control2: CGPoint(x: -0.20 * r, y: 0.090 * r))
        p.addLine(to: CGPoint(x: -0.95 * r, y: 0.10 * r))
        p.addLine(to: CGPoint(x: -0.95 * r, y: 1.05 * r))
        p.closeSubpath()
        var m = right ? CGAffineTransform(translationX: size.width, y: 0) : CGAffineTransform(scaleX: -1, y: 1)
        return p.copy(using: &m) ?? p
    }
    /// How far the tail reaches past the bubble's side.
    private func reach(_ r: CGFloat) -> CGFloat { 0.36 * r }

    private func make(_ i: Int) -> (Node, CALayer) {
        let b = bubbles[i], c = context, holder = CALayer(), box = CALayer()
        box.bounds = CGRect(origin: .zero, size: b.size)
        // It grows out of the corner it speaks from.
        box.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
        let body = PhoneKit.panel(b.size, radius: b.radius, top: .black, bottom: .black)
        body.anchorPoint = .zero
        let words = b.text.build(color: Ink.text, scale: c.scale), n = Node(box: box, body: body, words: words, text: b.text)
        if b.speaks {
            let t = PhoneKit.shape(Self.tail(b.size, b.curl, right: b.mine), fill: nil, scale: c.scale)
            box.addSublayer(t); n.tail = t
        }
        box.addSublayer(body); box.addSublayer(words)
        holder.addSublayer(box)
        if let s = b.reaction {
            let d = reactionSize * (b.loud ? 1.2 : 1)
            // Whoever didn't write it reacts, in their colour.
            let disc = PhoneKit.box(CGSize(width: d, height: d), radius: d, color: b.mine ? RGBA(0.26, 0.275, 0.32) : RGBA(0.08, 0.38, 0.92))
            disc.cornerCurve = .circular
            disc.borderColor = RGBA.black.cg
            disc.borderWidth = d * 0.07
            let mark = reactionMark(s, blue: !b.mine)
            mark.position = CGPoint(x: d / 2, y: d / 2)
            mark.setAffineTransform(CGAffineTransform(scaleX: d / reactionSize, y: d / reactionSize))
            disc.addSublayer(mark)
            box.addSublayer(disc)
            n.reaction = disc
        }
        if let s = b.stamp {
            let l = onGround(PhoneKit.label(s, size: small, weight: .medium, color: Ink.small, scale: c.scale), small)
            holder.addSublayer(l); n.stamp = l
        }
        if b.delivered {
            let l = onGround(PhoneKit.label("Delivered", size: small * 0.9, weight: .medium, color: Ink.small, scale: c.scale), small * 0.9)
            holder.addSublayer(l); n.delivered = l
        }
        return (n, holder)
    }

    /// The song as a message: its cover, its name and who it's by.
    private func makeCoda(_ size: CGSize, mine: Bool) -> CALayer {
        let c = context, l = CALayer(), r = small * 1.1, foot = size.height - size.width
        let type = small * min(1, size.width / (0.27 * c.unit)), pad = type * 0.9      // a small card has small print, not a cut title
        l.bounds = CGRect(origin: .zero, size: size)
        l.anchorPoint = CGPoint(x: mine ? 1 : 0, y: 0)
        let tone = mine ? Ink.mine : Ink.theirs
        l.addSublayer(PhoneKit.shape(Self.tail(size, r, right: mine), fill: tone.bottom.mixed(tone.top, 0.10), scale: c.scale))
        let body = PhoneKit.panel(size, radius: r, top: tone.bottom.mixed(tone.top, 0.45), bottom: tone.bottom.mixed(tone.top, 0.10))
        body.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // The cover's lower corners are square: it sits on its caption.
        let art = PhoneKit.cover(c, side: size.width, radius: 0)
        art.cornerRadius = r; art.cornerCurve = .continuous; art.masksToBounds = true
        art.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        art.position = CGPoint(x: size.width / 2, y: foot + size.width / 2)
        l.addSublayer(body); l.addSublayer(art)
        let name = PhoneKit.label(c.title, size: type * 1.22, weight: .semibold, color: Ink.text, scale: c.scale, width: size.width - 2 * pad)
        let who = PhoneKit.label(c.artist, size: type, weight: .medium, color: RGBA(1, 1, 1, 0.66), scale: c.scale, width: size.width - 2 * pad)
        name.position = CGPoint(x: pad + name.bounds.width / 2, y: foot / 2 + (c.artist.isEmpty ? 0 : type * 0.70))
        who.position = CGPoint(x: pad + who.bounds.width / 2, y: foot / 2 - type * 0.78)
        l.addSublayer(name); if !c.artist.isEmpty { l.addSublayer(who) }
        return l
    }

    private var reactionSize: CGFloat { 0.074 * context.unit * min(max(context.typeScale, 0.8), 1.2) }
    private func reactionMark(_ s: String, blue: Bool) -> CALayer {
        PhoneKit.symbol(s, box: reactionSize * 0.52, color: s == "heart.fill" ? (blue ? RGBA(1, 0.72, 0.78) : RGBA(1, 0.44, 0.50)) : RGBA(1, 0.82, 0.38), scale: context.scale)
    }

    private func onGround(_ type: CALayer, _ em: CGFloat) -> CALayer {
        let l = CALayer(), b = CGRect(x: 0, y: 0, width: type.bounds.width + em * 1.1, height: em * 1.5)
        l.bounds = b
        l.addSublayer(PhoneKit.ground(b, radius: em, context))
        type.position = CGPoint(x: b.midX, y: b.midY)
        l.addSublayer(type)
        return l
    }

    private func spring(_ x: Double, _ response: Double, _ damping: Double) -> Double {
        x <= 0 ? 0 : x > 2.5 ? 1 : LyricsEase.spring(x, response: response, damping: damping)
    }
    private func tone(_ y: CGFloat) -> Int { min(max(Int((y - context.safe.minY) / max(context.safe.height, 1) * 63), 0), 63) }
    /// When the item after the lines before it starts to come (the song's own bubble is the last).
    private func comes(_ i: Int) -> Double { i < bubbles.count ? bubbles[i].stampAt : coda?.at ?? .infinity }

    override func render(at t: Double) {
        guard !bubbles.isEmpty else { return }
        let c = context, u = c.unit, s = c.safe, still = c.reduceMotion
        let n = started(starts, t), now = n - 1
        let arrived = PhoneKit.arrival(t, first: track.lines[0].start)
        header.fade(arrived); headerBack.fade(arrived)
        // How far the thread has been pushed up, for the bubble `i`: each arrival shoves the one
        // above it, and the shove takes a moment to travel up the stack.
        let from = max(n - 9, 0), last = bubbles[..<n].last
        let sent = coda.map { n == bubbles.count && t >= $0.at } ?? false
        // A held note: its bubble gives, and leans on the ones above.
        let swell = last.map { still ? 0 : $0.text.swell(t) } ?? 0, taller = CGFloat(swell) * 0.17 * (last?.text.em ?? 0)
        // A loud line lands far too big, then sits down; the ones above make room for that too.
        let burst = last.map { b -> Double in
            guard b.loud, !still else { return 1 }
            let most = min(1.42, Double((column.width - reach(b.curl)) / b.size.width), Double(s.height * 0.5 / b.size.height)), x = t - b.at
            return 1 + max(most - 1, 0) * (1 - LyricsEase.smooth((x - 0.20) / 0.62)) * LyricsEase.smooth(x / 0.22)
        } ?? 1, boom = CGFloat(burst - 1) * (last?.size.height ?? 0)
        func scroll(_ i: Int) -> CGFloat {
            guard let last else { return 0 }
            var y = bubbles[from].top - (bubbles[from].advance - bubbles[from].size.height)
            for j in from..<n {
                let b = bubbles[j]
                if t - b.at > 3, !b.delivered || t - b.line.end > 3 { y += b.advance + (b.delivered ? small * 1.7 : 0); continue }
                let back = Double(min(max(j - i, 0), 7)), late = 0.022 * back, soft = 0.43 + 0.012 * back
                y += b.stampHeight * CGFloat(spring(t - b.stampAt - late, 0.5, 0.95))
                y += (b.advance - b.stampHeight) * CGFloat(spring(t - b.at - late, soft, b.loud ? 0.58 : 0.64))
                if b.delivered { y += small * 1.7 * CGFloat(spring(t - b.line.end - 0.35 - late, 0.5, 0.95)) }
            }
            if let d = last.typing {
                let late = 0.022 * Double(min(max(now - i, 0), 7))
                y += (dotsHeight + 0.036 * u) * CGFloat(spring(t - d - late, 0.46, 0.80) - spring(t - last.at - late, 0.43, 0.64))
            }
            if sent, let coda { y += coda.advance * CGFloat(spring(t - coda.at - 0.022 * Double(min(n - i, 7)), 0.55, 0.72)) }
            return i < now ? y + taller + boom : y
        }
        let pushed = scroll(now)
        // The lines that still show.
        var seen = now
        if pages == nil { while seen > 0, floor + pushed - bubbles[seen - 1].top < s.maxY + 0.05 * u, now - seen < 24 { seen -= 1 } }
        let newest = sent ? bubbles.count : max(now, 0)
        if let pages { while seen > 0, pages.page[seen - 1] >= pages.page[newest] - 1 { seen -= 1 }; while seen < now, pages.page[seen] < pages.page[newest] - 1 { seen += 1 } }
        deck.show(n == 0 ? 0..<0 : max(seen, 0)..<n)
        // While nobody sings the thread sits back, and the dots are what's lit.
        let quiet = 1 - 0.30 * feel.calm(at: t) * (sent ? 0 : 1)

        for (i, e) in deck.nodes {
            let b = bubbles[i], node = e.node
            var top: CGFloat, shade = 1.0
            if let pages {
                let p = pages.page[i], next = pages.page.firstIndex(of: p + 1)
                top = s.maxY - lid - 0.02 * u - pages.offset[i] - (b.advance - b.size.height)
                if let next { shade = 1 - LyricsEase.ramp(t, from: comes(next), 0.14) }
            } else {
                top = floor + scroll(i) - b.top
                shade = LyricsEase.smooth(1 + Double((s.maxY - clear - (b.reaction == nil ? 0.008 : 0.014) * u - top) / (0.034 * u)))
                if sent, let coda, coda.alone { shade *= 1 - LyricsEase.ramp(t, from: coda.at, 0.4) }
            }
            e.layer.fade(shade * quiet)
            guard shade > 0 else { continue }
            let x = t - b.at, side = b.mine ? column.maxX - reach(b.curl) : column.minX + reach(b.curl)
            var foot = top - b.size.height, sx: CGFloat = 1, sy: CGFloat = 1
            if !still, x < 2.5 {
                // Sent: it comes up from the edge, stretched by its own speed, and settles.
                let w = 2 * Double.pi / 0.44, speed = x > 0 ? exp(-0.62 * w * x) * sin(0.785 * w * x) : 0
                let first = b.typing == nil ? 0.45 : min(max(Double(dotsHeight / b.size.height), Double(typing.bounds.width / b.size.width)), 0.85)
                let grow = (first + (1 - first) * spring(x, 0.40, 0.60)) * (i == now ? burst : 1)
                sx = CGFloat(grow * (1 - 0.10 * speed)); sy = CGFloat(grow * (1 + 0.24 * speed))
                if b.typing == nil { foot -= min(0.075 * u, foot - s.minY) * CGFloat(1 - spring(x, 0.40, 0.75)) }
            }
            node.box.put(CGPoint(x: side, y: foot))
            node.box.size(sx, sy)
            node.box.fade(LyricsEase.ramp(t, from: b.at, still ? 0.25 : 0.10))
            // What it's lit by, where it is; and how much its held note stretches it.
            let wider = i == now && swell > 0 ? max(b.text.grown(t) - 0.2 * b.pad.width, 0) : 0, up = i == now ? taller : 0
            let body = CGRect(x: b.mine ? -wider : 0, y: 0, width: b.size.width + wider, height: b.size.height + up)
            if node.body.bounds.size != body.size { node.body.bounds = CGRect(origin: .zero, size: body.size) }
            node.body.put(body.origin)
            let lit = (tone(foot), tone(top + up))
            if lit != node.tone {
                node.tone = lit
                let ramp = b.mine ? tones.mine : tones.theirs
                node.body.colors = [ramp[lit.0], ramp[lit.1]]
                node.tail?.fillColor = ramp[lit.0]
            }
            let inset = PhoneText.isRTL(b.line.text) ? b.size.width - b.text.size.width - b.pad.width : min(b.pad.width, (b.size.width - b.text.size.width) / 2)
            node.words.put(CGPoint(x: inset - (b.mine ? wider : 0), y: (b.size.height - b.text.size.height) / 2 + up * 0.35))
            b.text.pose(t, .rise, still: still)
            if let r = node.reaction {
                let k = still ? 1 : spring(t - b.reactAt, 0.36, 0.50), d = r.bounds.width
                r.fade(LyricsEase.ramp(t, from: b.reactAt, still ? 0.25 : 0.08))
                r.put(CGPoint(x: b.mine ? body.minX + d * 0.02 : body.maxX - d * 0.02, y: body.maxY + d * 0.04))
                r.size(CGFloat(0.3 + 0.7 * k), CGFloat(0.3 + 0.7 * k))
            }
            if let l = node.stamp {      // it runs ahead of its bubble, so it's gone before it reaches the song's name
                let y = top + (b.advance - b.size.height) - b.stampHeight * 0.55
                l.put(CGPoint(x: s.midX, y: y))
                l.fade(LyricsEase.ramp(t, from: b.stampAt, 0.3) * (pages == nil ? LyricsEase.smooth(Double((s.maxY - clear - small * 0.8 - y) / (0.03 * u))) : 1))
            }
            if let l = node.delivered {
                l.put(CGPoint(x: side - l.bounds.width / 2 - small * 0.2, y: top - b.size.height - small * 0.95))
                l.fade(LyricsEase.ramp(t, from: b.line.end + 0.4, 0.3))
            }
        }

        if let b = last, let d = b.typing, t < b.at + 0.12 {
            var foot = floor + pushed - b.top - dotsHeight
            if let pages { foot = s.maxY - lid - 0.02 * u - pages.offset[now] - (b.advance - b.size.height) - dotsHeight }
            // Over a break the dots fill one after another; as the last does, the bubble is about to be sent.
            let rest = feel.rest(at: t), count = rest?.next == now ? rest : nil
            let share = count.map { ($0.end - 0.35 - d) > 0 ? (t - d) / ($0.end - 0.35 - d) * 3 : 3 } ?? -1
            let near = count == nil ? 0 : LyricsEase.smooth(LyricsEase.ramp(t, from: b.at - 0.75, 0.7)), big = still ? 1 : CGFloat(1 + (count == nil ? 0 : 0.10 * feel.calm(at: t, lead: 0)) + 0.14 * near)
            let out = reach(dotsHeight * 0.44)
            typing.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
            typing.put(CGPoint(x: b.mine ? column.maxX - out : column.minX + out, y: foot))
            typing.size(big, big)
            typingTail[0].isHidden = b.mine; typingTail[1].isHidden = !b.mine
            let low = tone(foot), high = tone(foot + dotsHeight), ramp = b.mine ? tones.mine : tones.theirs
            typingBody.colors = [ramp[low], ramp[high]]
            typingTail[b.mine ? 1 : 0].fillColor = ramp[low]
            typing.fade(LyricsEase.ramp(t, from: d, 0.2) * (1 - LyricsEase.ramp(t, from: b.at, 0.1)))
            for (k, dot) in dots.enumerated() {
                let wave = max(0, sin((t - d) * 2 * .pi / (1.15) - Double(k) * 0.85)), full = share < 0 ? 0 : LyricsEase.smooth(share - Double(k))
                dot.fade(max(0.34 + 0.40 * wave, full))
                let k0 = still ? 1 : CGFloat(1 + 0.30 * full + 0.10 * wave)
                dot.size(k0, k0)
                dot.put(CGPoint(x: dotsHeight * (0.71 + 0.29 * CGFloat(k - 1)), y: dotsHeight * (0.5 + (still ? 0 : 0.075 * CGFloat(wave)))))
            }
        } else { typing.fade(0) }

        guard sent, let coda else { codaLayer?.removeFromSuperlayer(); codaLayer = nil; return }
        let l = codaLayer ?? makeCoda(coda.size, mine: coda.mine)
        if codaLayer == nil { codaLayer = l; root.insertSublayer(l, above: deck.layer) }
        let x = t - coda.at, r = reach(small * 1.1)
        var y = floor + scroll(n) - coda.top - coda.size.height
        if let pages { y = s.maxY - lid - 0.02 * u - pages.offset[bubbles.count] - coda.advance }
        l.put(CGPoint(x: coda.mine ? column.maxX - r : column.minX + r, y: y))
        let k = still ? 1 : CGFloat(0.5 + 0.5 * spring(x, 0.46, 0.66))
        l.size(k, k)
        l.fade(LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.12))
    }
}
