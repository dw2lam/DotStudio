//  LyricsSceneThread.swift — the Messages style: the song as a conversation (LyricScene has the rules,
//  LyricsScenePhoneKit what the phone styles share). Our own drawing: no other app's marks.
//
//  Sizes are a phone's: 17 pt type is one em, and `pt` turns its points into ems.

import AppKit
import QuartzCore
import CoreText

final class ThreadLyricScene: LyricScene {
    private enum Ink {
        static let text = RGBA(1, 1, 1), small = RGBA(0.557, 0.557, 0.576), dots = RGBA(1, 1, 1)
        // The colours belong to the screen, not the bubble: a little cyan high up, the system's blue low down.
        static let mine = (top: RGBA(0.255, 0.690, 0.990), bottom: RGBA(0.020, 0.490, 1.0))
        /// Flat, wherever it is.
        static let theirs = RGBA(0.149, 0.149, 0.165), reply = RGBA(0.227, 0.227, 0.243)
    }
    /// Points on a phone whose messages are set in 17, in ems.
    private static func pt(_ x: CGFloat) -> CGFloat { x / 17 }
    /// How far the tail hangs under its bubble.
    private static let drop: CGFloat = 0.374

    private struct Bubble {
        var text: PhoneText
        var size: CGSize
        var mine: Bool
        /// Last of its run: it has the tail.
        var speaks: Bool
        /// A line of the chorus, said loud.
        var loud: Bool
        var reaction: String?, reactAt: Double
        /// "Delivered" is under it, until something else is sent.
        var delivered: ClosedRange<Double>?
        var stamp: Stamp?
        /// Where its foot is in the thread, and what it adds to the thread's length.
        var end: CGFloat, advance: CGFloat
        var at: Double
        /// When the dots show before it.
        var typing: Double?
        var stampAt: Double
        var stampHeight: CGFloat
        var line: LyricsTrack.Line
        var pad: CGSize
        /// The song's name is over it when it's at the top.
        var under: Bool
        /// How far down the thread it is for a shove travelling up it: bubbles that all but touch move nearly as one.
        var depth: Double
    }
    private struct Stamp { var over: String?, day: String, time: String }

    private final class Node {
        let box: CALayer, body: CAGradientLayer, words: CALayer, text: PhoneText
        var tail: CAShapeLayer?, stamp: CALayer?, reaction: CALayer?, disc: CAShapeLayer?, delivered: CALayer?
        var tone = (-1, -1)
        init(box: CALayer, body: CAGradientLayer, words: CALayer, text: PhoneText) { self.box = box; self.body = body; self.words = words; self.text = text }
    }

    private var bubbles: [Bubble] = []
    private var starts: [Double] = []
    private var deck: PhoneDeck<Node>!
    private let header = CALayer(), typing = CALayer(), typingBox = CALayer()
    private var typingBody: CAGradientLayer!, trail: [CALayer] = []
    private var dots: [CALayer] = [], ready: [CALayer] = []
    private var column = CGRect.zero, floor: CGFloat = 0, em: CGFloat = 0, dotsSize = CGSize.zero, dotsRow: CGFloat = 0
    private var small: CGFloat = 0, noted: CGFloat = 0, react: CGFloat = 0
    /// The header's height with the air under it, and the part of the width it covers.
    private var lid: CGFloat = 0, over: ClosedRange<CGFloat> = 0...0
    private var pages: PhonePages?
    private var blues: [CGColor] = []
    /// The song itself, sent when it's over.
    private var coda: (size: CGSize, advance: CGFloat, at: Double, mine: Bool, alone: Bool)?
    private var codaLayer: CALayer?
    private static let lead = 0.16

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        let u = c.unit, s = c.safe, fit = min(max(c.typeScale, 0.8), 1.25)
        small = 0.028 * u * fit
        em = (c.isWide ? 0.094 : 0.072) * u * c.typeScale
        // On a desk of displays one side of the conversation is on each half.
        let wide = c.isWide ? min(s.width * 0.80, 3.4 * u) : min(s.width * 0.98, 1.44 * u), chorus = feel.chorus.contains(true)
        column = CGRect(x: s.midX - wide / 2, y: s.minY, width: wide, height: s.height)
        floor = s.minY + max(Self.drop * em * (chorus ? Self.louder : 1), 0.022 * s.height)
        dotsSize = CGSize(width: Self.pt(57.5) * em, height: Self.pt(35) * em)
        dotsRow = dotsSize.height + Self.pt(10.3) * em
        noted = small * 2.1
        react = 1.36 * em
        blues = (0..<96).map { Ink.mine.bottom.mixed(Ink.mine.top, Double($0) / 95).cg }
        buildHeader()

        var coin = LyricsSeed(c.seed, 1)
        var side = coin.next() < 0.5, left = 0, lastReaction = -3, lastStamp = 0, y: CGFloat = 0, depth = 0.0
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
            let loud = feel.chorus[i], wanted = em * (loud ? Self.louder : 1), pad = CGSize(width: Self.pt(13) * wanted, height: Self.pt(9.8) * wanted)
            let most = (c.isWide ? wide * 0.47 : wide * min((loud ? 0.84 : 0.78) * max(c.typeScale, 1), 0.92)) - 2 * pad.width
            let text = PhoneText(line, voices: feel.voices[i], em: wanted, weight: .regular, width: most, height: s.height * 0.58 - 2 * pad.height)
            let size = CGSize(width: max(text.size.width + 2 * pad.width, Self.pt(48) * text.em), height: text.size.height + 2 * pad.height)
            let before = i > 0 ? lines[i - 1].end : 0, quiet = line.start - before
            let at = max(line.start - Self.lead, i > 0 ? lines[i - 1].start + 0.05 : 0)
            let ends = i + 1 < lines.count ? lines[i + 1].start : .infinity
            let dots: Double? = i == 0 ? (line.start > 1.2 ? max(line.start - 2.4, line.start < 2 ? 0.1 : line.start - 0.8) : nil)
                : quiet > 1.1 ? before + 0.45 : nil
            var stamp: Stamp?
            if i == 0 || quiet > 4 || (i - lastStamp > 7 && r.next() < 0.4) {
                // The first one, and one after a break, say who's singing.
                stamp = Stamp(over: c.artist.isEmpty || i > 0 && quiet < LyricsFeel.longEnough ? nil : c.artist, day: "Today", time: Self.clock(line.start, seed: c.seed))
                lastStamp = i
            }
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
            let next = lines.indices.first { $0 > i && mine[$0] }.map { max(lines[$0].start - Self.lead, line.end + 0.6) } ?? .infinity
            let delivered = mine[i] && speaks && ends - line.end > 0.9 && r.next() < 0.75 ? (line.end + 0.35)...next : nil
            let stampHeight = stamp.map { small * ($0.over == nil ? 2.2 : 3.5) + (i == 0 ? 0 : 0.5 * em) } ?? 0
            var gap = i == 0 || stamp != nil ? 0 : Self.pt(mine[i] == mine[i - 1] ? 2 : 10.3) * em
            if reaction != nil { gap = max(gap, react * (stamp == nil ? 0.95 : 0.6)) }
            depth += stamp != nil ? 1 : min(Double((gap - (reaction == nil ? 0 : react * 0.8)) / (Self.pt(10.3) * em)), 1)
            let advance = stampHeight + gap + size.height, edge = size.width + small, x = mine[i] ? column.maxX - edge : column.minX + edge
            bubbles.append(Bubble(text: text, size: size, mine: mine[i], speaks: speaks, loud: loud, reaction: reaction, reactAt: reactAt, delivered: delivered, stamp: stamp,
                                  end: y + advance, advance: advance, at: at, typing: dots, stampAt: dots ?? at, stampHeight: stampHeight, line: line, pad: pad,
                                  under: mine[i] ? x < over.upperBound : x > over.lowerBound, depth: depth))
            y += advance
            starts.append(dots ?? at)
        }
        if let r = feel.rests.last, r.isLast, let last = bubbles.last {
            // This picture stays up, so the last line rests whole above the song, or goes when there's no room for both.
            let gap = Self.pt(10.3) * em, room = s.maxY - lid - (last.reaction == nil ? 0 : react * 0.8) - floor - last.size.height - (last.delivered == nil ? 0 : noted) - gap - small * 4.4
            let most = min(0.36 * u, s.height * 0.42, wide * 0.5), art = room > most * 0.62 ? min(most, room) : min(0.48 * u, s.height * 0.5, wide * 0.5)
            let size = CGSize(width: art, height: art + small * 4.4)
            coda = (size, size.height + gap, r.start + 2.2, !last.mine, art > room)
        }
        if c.reduceMotion {
            var sizes = bubbles.map { $0.advance + ($0.delivered == nil ? 0 : noted) }
            if let coda { sizes.append(coda.advance) }
            pages = PhonePages(advance: sizes, full: sizes, room: s.maxY - lid - floor)
        }

        // Symbols come from disk the first time, too slow for a frame: they're read now.
        ready = Set(bubbles.compactMap(\.reaction)).flatMap { [reactionMark($0, blue: true), reactionMark($0, blue: false)] }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)
        buildTyping()
        root.addSublayer(typing)
        root.addSublayer(header)
    }
    /// How big the dots' bubble has grown when it's about to be sent.
    private static let ripe = 1.10
    /// How much bigger the chorus is said.
    private static let louder: CGFloat = 1.26

    /// Whose thread it is: the song's cover over a capsule of glass with its name.
    private func buildHeader() {
        let c = context, s = c.safe, type = small * 1.16, d = type * 3.0, high = type * Self.pt(32), lap = type * 0.32
        let name = PhoneKit.label(c.title, size: type, weight: .semibold, color: Ink.text, scale: c.scale, width: column.width * 0.46)
        let size = CGSize(width: max(name.bounds.width + type * 2.0, high * 1.6), height: high), glass = Self.glass(size, c)
        let y = s.maxY - d + lap - high / 2, x = s.midX - size.width / 2
        glass.position = CGPoint(x: s.midX, y: y)
        name.position = CGPoint(x: x + type * 0.76 + (size.width - type * 2.0) / 2, y: y)
        let go = CGMutablePath(), k = type * 0.20
        go.move(to: CGPoint(x: -k / 2, y: k * 1.5)); go.addLine(to: CGPoint(x: k / 2, y: 0)); go.addLine(to: CGPoint(x: -k / 2, y: -k * 1.5))
        let chevron = PhoneKit.shape(go, fill: nil, scale: c.scale)
        chevron.fillColor = nil; chevron.strokeColor = RGBA(0.922, 0.922, 0.961, 0.36).cg
        chevron.lineWidth = type * 0.13; chevron.lineCap = .round; chevron.lineJoin = .round
        chevron.position = CGPoint(x: x + size.width - type * 0.84, y: y)
        let disc: CALayer
        if c.artwork != nil { disc = PhoneKit.cover(c, side: d, radius: d / 2, round: true) } else {
            disc = PhoneKit.panel(CGSize(width: d, height: d), radius: d / 2, top: RGBA(0.66, 0.76, 0.88), bottom: RGBA(0.44, 0.46, 0.71))
            disc.cornerCurve = .circular
            let letter = String((c.artist.isEmpty ? c.title : c.artist).first ?? "♪").uppercased()
            let initial = PhoneKit.type(letter, font: LyricsText.font(.rounded, size: d * 0.5, weight: .semibold), color: Ink.text, scale: c.scale).layer
            initial.position = CGPoint(x: d / 2, y: d / 2)
            disc.addSublayer(initial)
        }
        disc.position = CGPoint(x: s.midX, y: s.maxY - d / 2)
        // It stands a little proud of the glass.
        let spill = type * 0.5, shade = PhoneKit.shade(CGSize(width: d, height: d), radius: d / 2, spill: spill, alpha: 0.35)
        shade.position = CGPoint(x: s.midX, y: s.maxY - d / 2 - type * 0.10)
        for l in [glass, shade, disc, name, chevron] { header.addSublayer(l) }
        lid = d + high - lap + small * 0.7
        over = (x - small)...(x + size.width + small)
    }

    /// Dark glass: what's behind it barely shows, and light catches its rim, most of all along the top.
    private static func glass(_ size: CGSize, _ c: LyricSceneContext) -> CALayer {
        let l = CALayer(), line = max(1 / c.scale, 0.0013 * c.unit), r = size.height / 2
        l.bounds = CGRect(origin: .zero, size: size)
        l.contentsScale = c.scale
        l.contents = PhoneKit.picture(size, c.scale) { g in
            g.addPath(CGPath(roundedRect: l.bounds, cornerWidth: r, cornerHeight: r, transform: nil))
            g.clip()
            g.setFillColor(RGBA(0.135, 0.135, 0.150, 0.92).cg)
            g.fill(l.bounds)
            g.addPath(CGPath(roundedRect: l.bounds.insetBy(dx: line / 2, dy: line / 2), cornerWidth: r - line / 2, cornerHeight: r - line / 2, transform: nil))
            g.setLineWidth(line)
            g.replacePathWithStrokedPath()
            g.clip()
            let stops = [0.20, 0.07, 0.10, 0.42].map { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: $0) }
            if let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: [0, 0.35, 0.65, 1]) {
                g.drawLinearGradient(fall, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
        return l
    }

    /// Somebody is writing: a bubble that thinks, with two smaller ones trailing off, and three dots in it.
    private func buildTyping() {
        let h = dotsSize.height
        typing.bounds = CGRect(origin: .zero, size: dotsSize); typing.anchorPoint = .zero
        typingBox.bounds = typing.bounds; typingBox.anchorPoint = .zero
        trail = [4.75, 9.25].map { w in
            let l = PhoneKit.box(CGSize(width: Self.pt(w) * em, height: Self.pt(w) * em), radius: em, color: Ink.theirs)
            l.cornerCurve = .circular
            typing.addSublayer(l)
            return l
        }
        typingBody = PhoneKit.panel(dotsSize, radius: h / 2, top: Ink.theirs, bottom: Ink.theirs)
        typingBody.cornerCurve = .circular
        typingBody.position = CGPoint(x: dotsSize.width / 2, y: h / 2)
        typingBox.addSublayer(typingBody)
        for k in 0..<3 {
            let dot = PhoneKit.box(CGSize(width: h * 0.245, height: h * 0.245), radius: h, color: Ink.dots)
            dot.cornerCurve = .circular
            dot.position = CGPoint(x: dotsSize.width / 2 + h * 0.358 * CGFloat(k - 1), y: h / 2)
            typingBox.addSublayer(dot)
            dots.append(dot)
        }
        typing.addSublayer(typingBox)
        typing.isHidden = true
    }

    /// The tail: it leaves the corner (of radius `r`), draws in to a neck and falls to a small blunt point that looks
    /// outward. Traced in ems from the bubble's own corner; it reaches into the bubble, so there's no seam.
    private static func tail(_ em: CGFloat, _ r: CGFloat, right: Bool) -> CGPath {
        let p = CGMutablePath(), r = r / em, y = CGFloat(0.333), w = (r * r - (r - y) * (r - y)).squareRoot(), from = CGPoint(x: w - r, y: y)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        p.move(to: from)
        p.addCurve(to: at(-0.614, -0.031), control1: at(from.x - 0.144 * (r - y) / r, y - 0.144 * w / r), control2: at(-0.614, 0.142))
        p.addCurve(to: at(-0.492, -0.318), control1: at(-0.614, -0.155), control2: at(-0.534, -0.226))
        p.addCurve(to: at(-0.560, -0.384), control1: at(-0.470, -0.366), control2: at(-0.502, -0.398))
        p.addCurve(to: at(-1.290, 0), control1: at(-0.730, -0.344), control2: at(-1.130, 0))
        p.addLine(to: at(-1.290, 0.50)); p.addLine(to: at(-0.55, 0.75))
        p.closeSubpath()
        var m = CGAffineTransform(scaleX: right ? em : -em, y: em)
        return p.copy(using: &m) ?? p
    }
    /// A bubble's corners: one line's are all but a half circle, and more lines keep the same size, eased.
    private static func corner(_ size: CGSize, _ em: CGFloat) -> (radius: CGFloat, curve: CALayerCornerCurve) {
        size.height < 3 * em ? (pt(18.7) * em, .circular) : (min(pt(20) * em, size.height / 3.06), .continuous)
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let b = bubbles[i], c = context, holder = CALayer(), box = CALayer(), (r, curve) = Self.corner(b.size, b.text.em)
        box.bounds = CGRect(origin: .zero, size: b.size)
        // It grows out of the corner it speaks from.
        box.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
        let body = PhoneKit.panel(b.size, radius: r, top: Ink.theirs, bottom: Ink.theirs)
        body.anchorPoint = .zero; body.cornerCurve = curve
        let words = b.text.build(color: Ink.text, scale: c.scale), n = Node(box: box, body: body, words: words, text: b.text)
        if b.speaks {
            let t = PhoneKit.shape(Self.tail(b.text.em, r, right: b.mine), fill: Ink.theirs, scale: c.scale)
            t.position = CGPoint(x: b.mine ? b.size.width : 0, y: 0)
            box.addSublayer(t); n.tail = t
        }
        box.addSublayer(body); box.addSublayer(words)
        holder.addSublayer(box)
        if let s = b.reaction {
            // Whoever didn't write it reacts, in their colour: a bubble that trails off to its author.
            let d = react, l = CALayer(), way: CGFloat = b.mine ? -1 : 1
            func rounds(_ more: CGFloat) -> CGPath {
                let p = CGMutablePath()
                for (x, y, w) in [(0, 0, 1), (0.333, -0.451, 0.285), (0.521, -0.690, 0.147)] as [(CGFloat, CGFloat, CGFloat)] {
                    let w = w * d + 2 * more
                    p.addEllipse(in: CGRect(x: way * x * d - w / 2, y: y * d - w / 2, width: w, height: w))
                }
                return p
            }
            // A little of the ground shows round it, where it's over the bubble.
            let corner = CGRect(x: b.mine ? -0.088 * d : 0.088 * d - b.size.width, y: -0.303 * d - b.size.height, width: b.size.width, height: b.size.height)
            let ring = rounds(0.038 * d).intersection(CGPath(roundedRect: corner, cornerWidth: r, cornerHeight: r, transform: nil))
            let disc = PhoneKit.shape(rounds(0), fill: Ink.reply, scale: c.scale), mark = reactionMark(s, blue: !b.mine)
            l.addSublayer(PhoneKit.shape(ring, fill: .black, scale: c.scale)); l.addSublayer(disc); l.addSublayer(mark)
            box.addSublayer(l)
            n.reaction = l; n.disc = disc
        }
        if let s = b.stamp { let l = stampLayer(s); holder.addSublayer(l); n.stamp = l }
        if b.delivered != nil {
            let l = onGround([PhoneKit.label("Delivered", size: small, weight: .semibold, color: Ink.small, scale: c.scale)])
            holder.addSublayer(l); n.delivered = l
        }
        return (n, holder)
    }

    /// The day and the time, and over them who's singing.
    private func stampLayer(_ s: Stamp) -> CALayer {
        let c = context, step = small * Self.pt(14) * 17 / 11
        let who = s.over.map { PhoneKit.label($0, size: small, weight: .regular, color: Ink.small, scale: c.scale, width: column.width * 0.6) }
        let l = onGround([PhoneKit.label(s.day, size: small, weight: .semibold, color: Ink.small, scale: c.scale), PhoneKit.label(s.time, size: small, weight: .regular, color: Ink.small, scale: c.scale)],
                         width: (who?.bounds.width ?? 0) + small * 1.1, more: who == nil ? 0 : step)
        if let who { who.position = CGPoint(x: l.bounds.midX, y: l.bounds.midY + step); l.addSublayer(who) }
        return l
    }

    /// The song as a message: its cover, its name and who it's by.
    private func makeCoda(_ size: CGSize, mine: Bool) -> CALayer {
        let c = context, l = CALayer(), foot = size.height - size.width, r = min(Self.pt(20) * em, foot * 0.62), k = r / Self.pt(20)
        let type = small * min(1, size.width / (0.27 * c.unit)), pad = max(type * 0.9, r * 0.6)      // a small card has small print, not a cut title
        l.bounds = CGRect(origin: .zero, size: size)
        l.anchorPoint = CGPoint(x: mine ? 1 : 0, y: 0)
        let tail = PhoneKit.shape(Self.tail(k, r, right: mine), fill: Ink.theirs, scale: c.scale)
        tail.position = CGPoint(x: mine ? size.width : 0, y: 0)
        let body = PhoneKit.box(size, radius: r, color: Ink.theirs)
        body.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // The cover's lower corners are square: it sits on its caption.
        let art = PhoneKit.cover(c, side: size.width, radius: 0)
        if let i = art.contents, CFGetTypeID(i as CFTypeRef) == CGImage.typeID {
            art.contents = PhoneKit.picture(art.bounds.size, c.scale) { g in
                g.addPath(CGPath(roundedRect: art.bounds.insetBy(dx: 0, dy: -r).offsetBy(dx: 0, dy: -r), cornerWidth: r, cornerHeight: r, transform: nil)); g.clip()
                g.draw(i as! CGImage, in: art.bounds)
            }
        }
        art.position = CGPoint(x: size.width / 2, y: foot + size.width / 2)
        l.addSublayer(tail); l.addSublayer(body); l.addSublayer(art)
        let name = PhoneKit.label(c.title, size: type * 1.16, weight: .semibold, color: Ink.text, scale: c.scale, width: size.width - 2 * pad)
        let who = PhoneKit.label(c.artist, size: type, weight: .regular, color: RGBA(0.922, 0.922, 0.961, 0.60), scale: c.scale, width: size.width - 2 * pad)
        name.position = CGPoint(x: pad + name.bounds.width / 2, y: foot / 2 + (c.artist.isEmpty ? 0 : type * 0.70))
        who.position = CGPoint(x: pad + who.bounds.width / 2, y: foot / 2 - type * 0.72)
        l.addSublayer(name); if !c.artist.isEmpty { l.addSublayer(who) }
        return l
    }

    private func reactionMark(_ s: String, blue: Bool) -> CALayer {
        PhoneKit.symbol(s, box: react * 0.54, color: s == "heart.fill" ? (blue ? RGBA(1, 0.70, 0.80) : RGBA(1, 0.36, 0.55)) : s.hasPrefix("s") ? RGBA(1, 0.84, 0.04) : Ink.text, scale: context.scale)
    }

    /// Small type on the backdrop itself, in a row; the ground under it can be wider, and go up by `more`.
    private func onGround(_ type: [CALayer], width: CGFloat = 0, more: CGFloat = 0) -> CALayer {
        let l = CALayer(), space = small * 0.27, row = type.reduce(-space) { $0 + $1.bounds.width + space }, b = CGRect(x: 0, y: 0, width: max(row + small * 1.1, width), height: small * 1.5)
        l.bounds = b
        l.addSublayer(PhoneKit.ground(CGRect(x: 0, y: 0, width: b.width, height: b.height + more), radius: small * 0.75, context))
        var x = b.midX - row / 2
        for t in type { t.position = CGPoint(x: x + t.bounds.width / 2, y: b.midY); l.addSublayer(t); x += t.bounds.width + space }
        return l
    }

    /// The scene's clock, as a message says it: the song begins on a late evening of its own.
    private static func clock(_ t: Double, seed: UInt64) -> String {
        let p = PhoneKit.clock(t, seed: seed).split(separator: ":"), h = Int(p[0]) ?? 0
        return "\((h + 11) % 12 + 1):\(p[1])\u{202F}\(h < 12 ? "AM" : "PM")"
    }

    /// How things settle here: softly, and past where they stop by a hair.
    private func soft(_ x: Double, _ response: Double = 0.50, _ damping: Double = 0.78) -> Double {
        x <= 0 ? 0 : x > 2.5 ? 1 : LyricsEase.spring(x, response: response, damping: damping)
    }
    private func tone(_ y: CGFloat) -> Int { min(max(Int((y - context.safe.minY) / max(context.safe.height, 1) * 95), 0), 95) }
    /// When the item after the lines before it starts to come (the song's own bubble is the last).
    private func comes(_ i: Int) -> Double { i < bubbles.count ? bubbles[i].stampAt : coda?.at ?? .infinity }

    override func render(at t: Double) {
        guard !bubbles.isEmpty else { return }
        let c = context, u = c.unit, s = c.safe, still = c.reduceMotion
        let n = started(starts, t), now = n - 1
        header.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        let last = bubbles[..<n].last
        let sent = coda.map { n == bubbles.count && t >= $0.at } ?? false
        // A held note: its bubble gives, and leans on the ones above.
        let swell = last.map { still ? 0 : $0.text.swell(t) } ?? 0, taller = CGFloat(swell) * 0.17 * (last?.text.em ?? 0)
        // A loud line lands far too big, then sits down; the ones above make room for that too.
        let burst = last.map { b -> Double in
            guard b.loud, !still else { return 1 }
            let most = min(1.36, Double(column.width / b.size.width), Double(s.height * 0.5 / b.size.height)), x = t - b.at
            return 1 + max(most - 1, 0) * (1 - LyricsEase.smooth((x - 0.20) / 0.62)) * LyricsEase.smooth(x / 0.22)
        } ?? 1, boom = CGFloat(burst - 1) * (last?.size.height ?? 0)
        // Room the dots take, until their bubble has it.
        func waiting(_ late: Double) -> CGFloat {
            guard let last, let d = last.typing else { return 0 }
            return dotsRow * CGFloat(soft(t - d - late, 0.46, 0.80) - soft(t - last.at - late))
        }
        // How far the thread has been pushed up under the bubble `i`: each arrival shoves the one above
        // it, and the shove takes a moment to travel up the stack.
        func late(_ i: Int, _ depth: Double, _ far: CGFloat) -> Double { 0.018 * min(depth - bubbles[i].depth, 7) * min(Double(0.2 * u * c.typeScale / max(far, 1)), 1) }
        func push(_ i: Int) -> CGFloat {
            guard let last else { return 0 }
            var y = last.end - bubbles[i].end
            for j in max(i, n - 9)..<n {
                let b = bubbles[j], late = late(i, b.depth, b.advance)
                if let d = b.delivered, t > d.lowerBound, t < d.upperBound + 3 { y += noted * CGFloat(soft(t - d.lowerBound - late) - soft(t - d.upperBound - late)) }
                if j == i || t - b.at > 3 { continue }
                y -= b.stampHeight * CGFloat(1 - soft(t - b.stampAt - late, 0.5, 0.95))
                y -= (b.advance - b.stampHeight) * CGFloat(1 - soft(t - b.at - late))
            }
            if i < now { y += waiting(late(i, last.depth, dotsRow)) + taller + boom }
            if sent, let coda { y += coda.advance * CGFloat(soft(t - coda.at - late(i, last.depth + 1, coda.advance), 0.55)) }
            return y
        }
        // The lines that still show.
        var seen = now
        if pages == nil { while seen > 0, floor + push(seen - 1) + bubbles[seen - 1].size.height < s.maxY + bubbles[seen - 1].size.height, now - seen < 24 { seen -= 1 } }
        let newest = sent ? bubbles.count : max(now, 0)
        if let pages { while seen > 0, pages.page[seen - 1] >= pages.page[newest] - 1 { seen -= 1 }; while seen < now, pages.page[seen] < pages.page[newest] - 1 { seen += 1 } }
        deck.show(n == 0 ? 0..<0 : max(seen, 0)..<n)
        // While nobody sings the thread sits back, and the dots are what's lit.
        let quiet = 1 - 0.30 * feel.calm(at: t) * (sent ? 0 : 1)

        for (i, e) in deck.nodes {
            let b = bubbles[i], node = e.node, x = t - b.at
            var foot: CGFloat, shade = 1.0
            if let pages {
                let p = pages.page[i], next = pages.page.firstIndex(of: p + 1)
                foot = s.maxY - lid - pages.offset[i] - b.advance
                if let next { shade = 1 - LyricsEase.ramp(t, from: comes(next), 0.14) }
            } else {
                foot = floor + push(i)
                // At the top it goes under the song's name; one that's clear of the name dims on its way out beside it.
                let peak = foot + b.size.height - (i < now ? boom + taller : 0)
                shade = b.under ? LyricsEase.smooth(1 + Double((s.maxY - lid - peak) / (0.022 * u))) : LyricsEase.smooth(Double((s.maxY + 0.035 * u - peak) / (0.045 * u)))
                if sent, let coda, coda.alone { shade *= 1 - LyricsEase.ramp(t, from: coda.at, 0.4) }
            }
            e.layer.fade(shade * quiet)
            guard shade > 0 else { continue }
            let side = b.mine ? column.maxX : column.minX, rest = foot
            var sx: CGFloat = 1, sy: CGFloat = 1, morph: CGFloat = 1, shown = still ? LyricsEase.ramp(t, from: b.at + 0.06, 0.2) : LyricsEase.ramp(t, from: b.at, 0.10)
            if !still, x < 2.5 {
                if b.typing != nil {      // the dots' bubble becomes the line's
                    morph = CGFloat(soft(x, 0.32, 0.80)); shown = x < 0 ? 0 : 1
                } else if b.mine, !c.overDesktop {
                    // Sent: it comes up from under the edge with the whole thread, a little stretched by its own speed, and settles.
                    let w = 2 * Double.pi / 0.50, speed = x > 0 ? CGFloat(exp(-0.78 * w * x) * sin(0.626 * w * x)) : 0
                    foot -= (b.advance - b.stampHeight) * CGFloat(1 - soft(x))
                    sx = 0.94 + 0.06 * CGFloat(soft(x, 0.40, 0.80)); sy = sx + 0.10 * speed
                } else {      // Received: it grows out of the corner it speaks from.
                    sx = CGFloat(0.12 + 0.88 * soft(x - 0.02)); sy = sx
                }
                if i == now { sx *= CGFloat(burst); sy *= CGFloat(burst) }
            }
            node.box.put(CGPoint(x: side, y: foot))
            node.box.size(sx, sy)
            node.box.fade(shown)
            // What it's lit by, where it is; and how much its held note stretches it.
            let wider = i == now && swell > 0 ? max(b.text.grown(t) - 0.2 * b.pad.width, 0) : 0, up = i == now ? taller : 0
            var body = CGRect(x: b.mine ? -wider : 0, y: 0, width: b.size.width + wider, height: b.size.height + up)
            let settled = morph == 1 || x > 0.8, r = Self.corner(b.size, b.text.em)
            if !settled {
                let k = CGFloat(feel.rests.contains { $0.next == i } ? Self.ripe : 1), from = CGSize(width: dotsSize.width * k, height: dotsSize.height * k), out = Self.pt(4.9) * em * (1 - morph)
                body.size = CGSize(width: from.width + (body.width - from.width) * morph, height: from.height + (body.height - from.height) * morph)
                body.origin.x = b.mine ? b.size.width - body.width - out : out
            }
            let radius = settled ? r.radius : min(dotsSize.height / 2 + (r.radius - dotsSize.height / 2) * morph, body.height / 2)
            if node.body.bounds.size != body.size { node.body.bounds = CGRect(origin: .zero, size: body.size) }
            if node.body.cornerRadius != radius { node.body.cornerRadius = radius; node.body.cornerCurve = settled ? r.curve : .circular }
            if b.typing != nil, !still {      // the words wait until there's a bubble round them
                node.words.fade(settled ? 1 : LyricsEase.smooth(Double((morph - 0.78) / 0.18)))
                node.tail?.fade(LyricsEase.smooth(LyricsEase.ramp(x, from: 0.03, 0.12)))
            }
            node.body.put(body.origin)
            let lit = (tone(foot), tone(foot + body.height))
            if lit != node.tone {
                node.tone = lit
                if b.mine { node.body.colors = [blues[lit.0], blues[lit.1]]; node.tail?.fillColor = blues[lit.0] } else { node.disc?.fillColor = blues[lit.1] }
            }
            node.words.put(CGPoint(x: (b.size.width - b.text.size.width) / 2 - (b.mine ? wider : 0), y: (b.size.height - b.text.size.height) / 2 + up * 0.35))
            b.text.pose(t, .rise, still: still)
            if let r = node.reaction {
                let k = CGFloat(still ? 1 : soft(t - b.reactAt, 0.38, 0.56)), d = react, way: CGFloat = b.mine ? -1 : 1
                // It goes under the song's name, or off the top, before its bubble does.
                let mid = side + way * (body.width - d * 0.088), roof = over.overlaps((mid - d * 0.45)...(mid + d * 0.45)) ? s.maxY - lid : s.maxY + 0.02 * u
                let left = Double((roof - foot - body.height - d * 0.81) / (0.008 * u)), clear = pages != nil ? 1 : LyricsEase.smooth(1 + left)
                r.fade(LyricsEase.ramp(t, from: b.reactAt, still ? 0.25 : 0.10) * clear)
                // It comes out of its smallest dot.
                let from = CGPoint(x: way * 0.521 * d * (1 - k), y: -0.690 * d * (1 - k))
                r.put(CGPoint(x: (b.mine ? body.minX + d * 0.088 : body.maxX - d * 0.088) + from.x, y: body.maxY + d * 0.303 + from.y))
                r.size(max(k, 0.01), max(k, 0.01))
            }
            if let l = node.stamp {      // it runs ahead of its bubble, so it's gone before it reaches the song's name
                let gap = b.advance - b.stampHeight, up = (b.stamp?.over == nil ? 0 : small * 1.3)
                var y = rest + gap + small * 1.29
                if pages == nil { y = rest + (i == now ? waiting(0) : 0) + gap * CGFloat(soft(x)) + small * 1.29 - b.stampHeight * 0.5 * CGFloat(1 - soft(t - b.stampAt, 0.5, 0.95)) }
                l.put(CGPoint(x: s.midX, y: y))
                l.fade(LyricsEase.ramp(t, from: b.stampAt, 0.3) * (pages == nil ? LyricsEase.smooth(Double((s.maxY - lid - y - up) / (0.03 * u))) : 1))
            }
            if let l = node.delivered {
                l.put(CGPoint(x: side - l.bounds.width / 2 - 1.2 * em + small * 0.55, y: rest - small * 1.12))
                l.fade(b.delivered.map { LyricsEase.ramp(t, from: $0.lowerBound + 0.05, 0.3) * (1 - LyricsEase.ramp(t, from: $0.upperBound, 0.15)) } ?? 0)
            }
        }

        if let b = last, let d = b.typing, t < b.at + 0.12 {
            // Over a break the dots fill one after another; as the last does, the bubble is about to be sent.
            let rest = feel.rest(at: t), count = rest?.next == now ? rest : nil
            let share = count.map { ($0.end - 0.35 - d) > 0 ? (t - d) / ($0.end - 0.35 - d) * 3 : 3 } ?? -1
            let near = count == nil ? 0 : LyricsEase.smooth(LyricsEase.ramp(t, from: b.at - 0.75, 0.7)), big = still ? 1 : CGFloat(1 + (count == nil ? 0 : 0.08 * feel.calm(at: t, lead: 0)) + (Self.ripe - 1) * near)
            // The bubble stands in from the edge by as much as its last dot trails.
            let out = Self.pt(4.9) * em, way: CGFloat = b.mine ? -1 : 1, edge: CGFloat = b.mine ? dotsSize.width : 0
            var foot = floor
            if let pages { foot = s.maxY - lid - pages.offset[now] - b.stampHeight - dotsSize.height }
            typing.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
            typing.put(CGPoint(x: b.mine ? column.maxX - out : column.minX + out, y: foot))
            typing.size(big, big)
            typing.fade(LyricsEase.ramp(t, from: d, 0.12) * (1 - LyricsEase.ramp(t, from: b.at, 0.1)))
            // It comes from its smallest dot up, and each of them breathes at its own pace.
            func breath(_ period: Double, _ much: Double) -> Double { still ? 1 : 1 + much * LyricsEase.smooth(1 - abs(((t - d) / period).truncatingRemainder(dividingBy: 2) - 1)) }
            func pop(_ late: Double) -> Double { still ? 1 : soft(t - d - late, 0.36, 0.70) }
            for (k, (at, period, much)) in [(CGPoint(x: -2.5, y: -4.2), 0.7, 0.15), (CGPoint(x: 3.25, y: 1.5), 0.9, 0.10)].enumerated() {
                trail[k].put(CGPoint(x: edge + way * Self.pt(at.x) * em, y: Self.pt(at.y) * em))
                let w = CGFloat(max(pop(0.07 * Double(k)) * breath(period, much), 0.01)); trail[k].size(w, w)
                trail[k].backgroundColor = b.mine ? blues[tone(foot)] : Ink.theirs.cg
            }
            typingBox.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
            typingBox.put(CGPoint(x: edge, y: 0))
            let whole = CGFloat(max(pop(0.14) * breath(1.9, 0.03), 0.01)); typingBox.size(whole, whole)
            typingBody.colors = b.mine ? [blues[tone(foot)], blues[tone(foot + dotsSize.height)]] : [Ink.theirs.cg, Ink.theirs.cg]
            for (k, dot) in dots.enumerated() {
                // Half a second up and half down, each a quarter behind the last.
                let wave = t - d < 0.25 * Double(k) ? 0 : LyricsEase.smooth(1 - abs(((t - d - 0.25 * Double(k)) / 0.5).truncatingRemainder(dividingBy: 2) - 1)), full = share < 0 ? 0 : LyricsEase.smooth(share - Double(k))
                dot.fade(max(0.28 + 0.36 * wave, full))
                let k0 = still ? 1 : CGFloat(1 + 0.18 * full); dot.size(k0, k0)
            }
        } else { typing.fade(0) }

        guard sent, let coda else { codaLayer?.removeFromSuperlayer(); codaLayer = nil; return }
        let l = codaLayer ?? makeCoda(coda.size, mine: coda.mine)
        if codaLayer == nil { codaLayer = l; root.insertSublayer(l, above: deck.layer) }
        let x = t - coda.at
        var y = floor, k: CGFloat = 1
        if let pages { y = s.maxY - lid - pages.offset[bubbles.count] - coda.advance }
        if !still {
            // It comes the way any line does.
            if coda.mine, !c.overDesktop { y -= coda.advance * CGFloat(1 - soft(x, 0.55)); k = 0.94 + 0.06 * CGFloat(soft(x, 0.46, 0.80)) } else { k = CGFloat(0.12 + 0.88 * soft(x - 0.02, 0.55)) }
        }
        l.put(CGPoint(x: coda.mine ? column.maxX : column.minX, y: y))
        l.size(k, k)
        l.fade(LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.14))
    }
}
