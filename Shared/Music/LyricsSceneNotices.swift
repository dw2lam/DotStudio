//  LyricsSceneNotices.swift — the Notifications style: a Lock Screen at night, where the lines arrive as
//  notifications (LyricScene has the rules, LyricsScenePhoneKit what the phone styles share). Our own drawing: no
//  other app's marks.
//
//  Sizes are the Lock Screen's own, in its points (`pt`); only the lyric, a notification's body, is set larger.
//  The glass is baked: one blurred picture of the cover lies behind everything, and every card shows the brighter
//  copy of it, the part it's in front of.

import AppKit
import QuartzCore
import CoreText

final class NoticesLyricScene: LyricScene {
    private enum Ink {
        static let text = RGBA(1, 1, 1), title = RGBA(1, 1, 1, 0.74), small = RGBA(0.92, 0.92, 0.96, 0.56), loud = RGBA(1, 1, 1, 0.70)
    }
    /// Who's writing: nobody's app, everybody's phone.
    private static let senders: [(symbol: String, name: String, color: RGBA)] = [
        ("bell.fill", "Reminder", RGBA(1.00, 0.27, 0.23)), ("cloud.rain.fill", "Weather", RGBA(0.04, 0.52, 1.00)),
        ("radio.fill", "Night Shift Radio", RGBA(1.00, 0.55, 0.04)), ("calendar", "Calendar", RGBA(1.00, 0.22, 0.37)),
        ("door.left.hand.closed", "Front Door", RGBA(0.52, 0.52, 0.56)), ("tram.fill", "Last Tram", RGBA(0.16, 0.68, 0.72)),
        ("waveform", "Voicemail", RGBA(0.16, 0.76, 0.32)), ("moon.zzz.fill", "Bedtime", RGBA(0.37, 0.36, 0.90)),
        ("water.waves", "Tide Times", RGBA(0.20, 0.62, 0.92)), ("leaf.fill", "Houseplants", RGBA(0.22, 0.70, 0.32)),
        ("book.fill", "Library", RGBA(0.64, 0.50, 0.36)), ("lightbulb.fill", "Hallway Light", RGBA(0.98, 0.74, 0.04)),
    ]

    private struct Notice {
        var text: PhoneText
        var line: LyricsTrack.Line
        var at: Double
        var height: CGFloat
        var sender: Int
        /// How far through the song's lines this is, as a ring.
        var ring: Bool
        /// A line of the chorus: it's the artist who writes, on glass tinted with the cover's colours.
        var loud: Bool
    }
    /// Where a card rests.
    private struct Slot {
        var y: CGFloat = 0, height: CGFloat = 0, scale = 1.0, content = 1.0
        /// How far back it is: the cards behind are darker, never see-through to each other.
        var depth = 0.0
        /// Its place behind the last card that shows (from 3 on nothing of it does).
        var under = 0.0
        mutating func add(_ p: Slot, _ q: Slot, _ k: Double) {
            y += (q.y - p.y) * CGFloat(k); height += (q.height - p.height) * CGFloat(k); scale += (q.scale - p.scale) * k
            content += (q.content - p.content) * LyricsEase.clamp(k * 2); depth += (q.depth - p.depth) * k; under += (q.under - p.under) * LyricsEase.clamp(k)
        }
    }
    private final class Node {
        let pane: Pane, inside: CALayer, text: PhoneText, time: PhoneFigures, arc: CAShapeLayer?
        init(pane: Pane, inside: CALayer, text: PhoneText, time: PhoneFigures, arc: CAShapeLayer?) {
            self.pane = pane; self.inside = inside; self.text = text; self.time = time; self.arc = arc
        }
    }

    private var notices: [Notice] = [], starts: [Double] = []
    /// With each line the newest, where it and the ones before it rest.
    private var rests: [[Slot]] = []
    private var pages: PhonePages?
    private var deck: PhoneDeck<Node>!
    /// One of the Lock Screen's points; and the width of a card, its corners, and where its type starts.
    private var pt: CGFloat = 0, wide: CGFloat = 0, radius: CGFloat = 0, edge: CGFloat = 0
    /// The top of the pile, its middle, and the height of the one card it gathers into.
    private var ceiling: CGFloat = 0, column: CGFloat = 0, gathered: CGFloat = 0, clockScale: CGFloat = 1
    private static let inset: CGFloat = 14, icon: CGFloat = 38, title: CGFloat = 15, figure: CGFloat = 13, gap: CGFloat = 8, kept = 9
    private let header = CALayer(), wash = CALayer()
    private var clock: Clock?
    private var glass: Glass!, icons: [Int: CGImage] = [:], cover: CGImage?

    /// While nobody sings: the pile gathered under one card that counts it, and the song below as a Live Activity.
    private final class Player {
        let pane: Pane, sum: CALayer, under: Pane?, bar: CALayer, gone: PhoneFigures, left: PhoneFigures, beats: [CALayer], rest: LyricsFeel.Rest, length: CGFloat
        init(pane: Pane, sum: CALayer, under: Pane?, bar: CALayer, gone: PhoneFigures, left: PhoneFigures, beats: [CALayer], rest: LyricsFeel.Rest, length: CGFloat) {
            self.pane = pane; self.sum = sum; self.under = under; self.bar = bar; self.gone = gone; self.left = left; self.beats = beats; self.rest = rest; self.length = length
        }
        func leave() { pane.layer.removeFromSuperlayer(); sum.removeFromSuperlayer() }
    }
    private var player: Player?
    /// From the bottom of the gathered card to the song's.
    private var clear: CGFloat { (context.reduceMotion ? 0 : 16 * pt) + 0.030 * context.unit }

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25)
        // Two displays side by side meet in the middle: the clock goes on the first, the pile on the second.
        let halves = c.isWide && s.width < 4.4 * s.height, room = halves ? s.width / 2 - 0.05 * u : c.isWide ? s.width / 3 : s.width
        pt = 0.0026 * u * small
        wide = min(room * 0.97, (halves ? 1.56 : 1.36) * u)
        column = halves ? s.maxX - s.width / 4 : s.midX
        let head = halves ? s.minX + s.width / 4 : s.midX
        clockScale = min(small, 1) * (halves ? 1.7 : s.height > 1.15 * s.width ? 1.9 : 1)
        ceiling = c.overDesktop ? s.maxY - 35 * pt : halves ? s.maxY - 0.02 * u : s.maxY - 0.196 * u * clockScale
        edge = (Self.inset + Self.icon + 11) * pt
        let em = (halves ? 0.100 : 0.089) * u * c.typeScale, around = 57 * pt, most = ceiling - s.minY
        var sender = Int(c.seed % UInt64(Self.senders.count)), lastRing = -2
        for (i, line) in track.lines.enumerated() {
            var r = LyricsSeed(c.seed, 3000 + i)
            let loud = feel.chorus[i], ring = i - lastRing > 4 && track.lines.count > 3 && r.next() < 0.45 && !loud
            if ring { lastRing = i }
            // A held word needs room to swell in.
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: wide - edge - Self.inset * pt - 0.024 * u, height: min(s.height * 0.55, most - around))
            text.spread = 0.09
            // From the capitals of its title to the last line of its text, with the same air above and below.
            let height = around + text.em * 0.705 + CGFloat(text.rows - 1) * text.size.height / CGFloat(text.rows)
            notices.append(Notice(text: text, line: line, at: max(line.start - 0.20, i > 0 ? track.lines[i - 1].start + 0.05 : 0), height: height, sender: sender, ring: ring, loud: loud))
            starts.append(notices[i].at)
            let recent = notices.suffix(4).map(\.sender)
            sender = (sender + 1 + Int(r.next() * Double(Self.senders.count))) % Self.senders.count
            while recent.contains(sender) { sender = (sender + 1) % Self.senders.count }
        }
        let low = notices.map(\.height).min() ?? 0, gap = Self.gap * pt, peek = 8 * pt
        gathered = 74 * pt
        radius = min(24 * pt, low / 3.08)
        for n in notices.indices {
            var out: [Slot] = [], bottom: CGFloat = 0, host: CGFloat = 0, size = 1.0, depth = 0
            for i in stride(from: n, through: max(n - Self.kept, 0), by: -1) {
                // A list, all on the same two edges; the older ones a little dimmer.
                let age = Double(n - i), h = notices[i].height, y = i == n ? 0 : bottom + gap
                if depth == 0, i == n || y + h <= most - 2 * peek { out.append(Slot(y: y, height: h, content: 1 - 0.34 * min(age, 1.5), depth: min(0.24 * age, 0.6))); bottom = y + h; host = h; continue }
                // No room left: it goes behind the last one that shows.
                depth += 1
                let tall = min(h, host), b = Double(min(depth, 3))
                size = 1 - 0.052 * b
                out.append(Slot(y: bottom + peek * CGFloat(min(depth, 2)) - tall, height: tall, scale: size, content: 0, depth: min(out[out.count - 1].depth + 0.55, 2.4), under: b))
            }
            // A short pile hangs a little lower, so the screen is never all below it.
            let spare = max(most - (out.map { $0.y + $0.height }.max() ?? 0), 0) * (halves || c.overDesktop ? 0.42 : 0.24)
            for i in out.indices { out[i].y += spare }
            rests.append(out)
        }
        if c.reduceMotion { pages = PhonePages(advance: notices.map { $0.height + gap }, full: notices.map(\.height), room: most) }

        let k = clockScale * u
        glass = Glass(c, radius: radius, pt: pt, behind: CGPoint(x: head / c.size.width, y: (halves ? s.midY : s.maxY - 0.08 * k) / c.size.height), reach: CGSize(width: 0.36 * k / c.size.width, height: 0.24 * k / c.size.height))
        cover = icon { g, side in Self.draw(cover: c, in: g, side: side) }
        for n in notices where !n.ring && !n.loud && icons[n.sender] == nil {
            let from = Self.senders[n.sender]
            icons[n.sender] = icon { g, side in Self.draw(symbol: from.symbol, on: from.color, in: g, side: side) }
        }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        if !c.overDesktop {
            wash.frame = root.bounds
            wash.contents = glass.wash
            root.addSublayer(wash)
        }
        root.addSublayer(deck.layer)
        if c.overDesktop { caption(CGPoint(x: head, y: s.maxY - 11 * pt)) } else { lockScreen(head, halves: halves) }
        root.addSublayer(header)
    }

    // MARK: The top of the screen

    /// Where the date goes, the song; where the time goes, how long it has played.
    private func lockScreen(_ x: CGFloat, halves: Bool) {
        let c = context, u = c.unit, s = c.safe, k = clockScale, size = 0.036 * u * k, tint = c.colors.highlight
        let digits = Clock(size: 0.149 * u * k, color: RGBA(1, 1, 1).mixed(tint, 0.18), hair: max(0.0014 * u, 0.5), scale: c.scale)
        let top = halves ? s.midY + (size * 1.5 + digits.tall) / 2 : s.maxY - 0.004 * u, base = top - size * 0.80
        let title = PhoneKit.label(c.title, size: size, weight: .semibold, color: RGBA(1, 1, 1).mixed(tint, 0.18).with(0.78), scale: c.scale, width: min(wide, s.width / (halves ? 2.3 : 1)) * 0.8)
        Self.stand(title, CGPoint(x: x - title.bounds.width / 2, y: base))
        digits.layer.position = CGPoint(x: x, y: base - size * 0.62 - digits.tall)
        header.addSublayer(title); header.addSublayer(digits.layer)
        clock = digits
    }
    /// Over somebody's desktop there's a clock already: only the song's name, on a ground of its own.
    private func caption(_ at: CGPoint) {
        let c = context, size = Self.title * pt
        let title = PhoneKit.label(c.title, size: size, weight: .semibold, color: RGBA(1, 1, 1, 0.86), scale: c.scale, width: wide * 0.8), lead = 25 * pt, side = 19 * pt
        let all = title.bounds.width + lead, left = at.x - all / 2
        let art = picture(cover, side)
        art.position = CGPoint(x: left + side / 2, y: at.y)
        title.position = CGPoint(x: left + lead + title.bounds.width / 2, y: at.y)
        header.addSublayer(PhoneKit.ground(CGRect(x: left - 7 * pt, y: at.y - 14.5 * pt, width: all + 19 * pt, height: 29 * pt), radius: 14.5 * pt, c))
        header.addSublayer(art); header.addSublayer(title)
    }

    /// Sets a label by the start of its baseline.
    private static func stand(_ l: CALayer, _ p: CGPoint) {
        l.anchorPoint = CGPoint(x: 0, y: l.bounds.minY < 0 ? -l.bounds.minY / max(l.bounds.height, 1) : 0.21)
        l.position = p
    }

    // MARK: Icons

    private func icon(_ draw: (CGContext, CGFloat) -> Void) -> CGImage? {
        let side = Self.icon * pt
        return PhoneKit.picture(CGSize(width: side, height: side), context.scale) { draw($0, side) }
    }
    private func picture(_ i: CGImage?, _ side: CGFloat) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        l.contents = i
        l.minificationFilter = .trilinear
        return l
    }
    /// What a notice comes with: its sender's icon, or the song's cover.
    private func icon(_ n: Notice, _ side: CGFloat) -> CALayer { picture(n.loud || n.ring ? cover : icons[n.sender], side) }

    private static func draw(symbol: String, on color: RGBA, in g: CGContext, side: CGFloat) {
        let box = CGRect(x: 0, y: 0, width: side, height: side), sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        g.addPath(Glass.squircle(box, 0.225 * side)); g.clip()
        if let fall = CGGradient(colorsSpace: sRGB, colors: [color.mixed(.white, 0.20).cg, color.mixed(.black, 0.10).cg] as CFArray, locations: nil) {
            g.drawLinearGradient(fall, start: CGPoint(x: 0, y: side), end: .zero, options: [])
        }
        // Centred by its ink, not by the box it's set in.
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 60, weight: .semibold)) else { return }
        let n = 128, k = CGFloat(n) / max(image.size.width, image.size.height, 1), size = CGSize(width: image.size.width * k, height: image.size.height * k)
        func mark(_ g: CGContext, _ r: CGRect) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
            image.draw(in: r)
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let probe = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: sRGB!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let px = probe.data else { return }
        mark(probe, CGRect(origin: .zero, size: size))
        probe.setBlendMode(.sourceAtop); probe.setFillColor(.white); probe.fill(CGRect(x: 0, y: 0, width: n, height: n))
        let p = px.assumingMemoryBound(to: UInt8.self)
        var x0 = n, x1 = 0, y0 = n, y1 = 0
        for y in 0..<n { for x in 0..<n where p[(y * n + x) * 4 + 3] > 40 { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, n - 1 - y); y1 = max(y1, n - y) } }
        guard x1 > x0, y1 > y0, let ink = probe.makeImage() else { return }
        let w = CGFloat(x1 - x0), h = CGFloat(y1 - y0), fit = side * 0.60 / max(w, h) * min(1, 0.80 + 0.20 * max(w, h) / min(w, h))
        g.interpolationQuality = .high
        g.draw(ink, in: CGRect(x: side / 2 - (CGFloat(x0) + w / 2) * fit, y: side / 2 - (CGFloat(y0) + h / 2) * fit, width: CGFloat(n) * fit, height: CGFloat(n) * fit))
    }
    private static func draw(cover c: LyricSceneContext, in g: CGContext, side: CGFloat) {
        g.addPath(Glass.squircle(CGRect(x: 0, y: 0, width: side, height: side), 0.225 * side)); g.clip()
        PhoneKit.cover(c, side: side, radius: 0).render(in: g)
    }

    // MARK: The cards

    private func make(_ i: Int) -> (Node, CALayer) {
        let n = notices[i], c = context, from = Self.senders[n.sender], holder = CALayer(), small = n.loud ? Ink.loud : Ink.small
        let pane = Pane(CGSize(width: wide, height: n.height), glass, loud: n.loud)
        // Hung from the card's top, so the card can close up under it.
        let inside = CALayer(), middle = CGPoint(x: (Self.inset + Self.icon / 2) * pt, y: -n.height / 2), size = Self.title * pt, base = -(17 + 0.705 * Self.title) * pt
        var arc: CAShapeLayer?
        if n.ring {
            let line = 4.6 * pt, circle = CGMutablePath()
            circle.addArc(center: .zero, radius: Self.icon * pt / 2 - line / 2, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
            for (k, color) in [from.color.with(0.28), from.color.mixed(.white, 0.12)].enumerated() {
                let l = PhoneKit.shape(circle, fill: nil, scale: c.scale)
                l.strokeColor = color.cg
                l.lineWidth = line
                l.lineCap = .round
                l.position = middle
                inside.addSublayer(l)
                if k == 1 { arc = l }
            }
            let note = PhoneKit.symbol("music.note", box: 15 * pt, color: .white, scale: c.scale)
            note.position = middle
            inside.addSublayer(note)
        } else {
            let t = icon(n, Self.icon * pt)
            t.position = middle
            inside.addSublayer(t)
        }
        let right = wide - (Self.inset + 2) * pt, song = c.artist.isEmpty ? c.title : c.artist
        let name = PhoneKit.label(n.ring ? "Song Progress" : n.loud ? song : from.name, size: size, weight: .semibold, color: n.loud ? Ink.loud.with(0.88) : Ink.title, scale: c.scale, width: (right - edge) * 0.62)
        Self.stand(name, CGPoint(x: edge, y: base))
        inside.addSublayer(name)
        if n.ring {
            let far = PhoneKit.label("\(i + 1) of \(notices.count)", size: size, weight: .regular, color: small, scale: c.scale)
            Self.stand(far, CGPoint(x: edge + name.bounds.width + 6 * pt, y: base))
            inside.addSublayer(far)
        }
        let words = n.text.build(color: Ink.text, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(n.line.text) ? right - n.text.size.width : edge, y: base - 11 * pt + 0.245 * n.text.em - n.text.size.height)
        let time = PhoneFigures(size: Self.figure * pt, weight: .regular, color: small, scale: c.scale, fromRight: true, extra: "nowmsag ")
        time.layer.position = CGPoint(x: right, y: base)
        inside.addSublayer(words); inside.addSublayer(time.layer)
        pane.layer.addSublayer(inside)
        holder.addSublayer(pane.layer)
        return (Node(pane: pane, inside: inside, text: n.text, time: time, arc: arc), holder)
    }

    /// The song's own card, and the one that counts the pile.
    private func makePlayer(_ rest: LyricsFeel.Rest, count: Int) -> Player {
        let c = context, u = c.unit, small = min(max(c.typeScale, 0.8), 1.25), big = min((wide < 1.1 * u ? 0.0028 : 0.0033) * u * small, (ceiling - gathered - clear - c.safe.minY) / 130), pad = 16 * big
        // As the Lock Screen has it: the cover, the names, the bars at the right, and the line that fills until the singing is back.
        let art = 58 * big, open = !rest.isLast, tall = pad * 2 + art + (open ? (13 + 7 + 9 + 10) * big : 0), pane = Pane(CGSize(width: wide, height: tall), glass, loud: false), top = tall - pad
        let shown = PhoneKit.cover(c, side: art, radius: max(radius - pad, 0.16 * art))
        shown.position = CGPoint(x: pad + art / 2, y: top - art / 2)
        let x = pad + art + 13 * big, stripes = 5, bars = 26 * big, room = wide - x - pad - bars - 10 * big
        let name = PhoneKit.label(c.title, size: 19 * big, weight: .semibold, color: Ink.text, scale: c.scale, width: room)
        let who = PhoneKit.label(c.artist, size: 17 * big, weight: .regular, color: Ink.small, scale: c.scale, width: room)
        Self.stand(name, CGPoint(x: x, y: top - art / 2 + 4 * big)); Self.stand(who, CGPoint(x: x, y: top - art / 2 - 18 * big))
        let line = PhoneKit.box(CGSize(width: wide - 2 * pad, height: 7 * big), radius: 3.5 * big, color: RGBA(1, 1, 1, 0.20)), at = top - art - 16.5 * big
        line.position = CGPoint(x: wide / 2, y: at)
        let bar = PhoneKit.box(CGSize(width: 7 * big, height: 7 * big), radius: 3.5 * big, color: RGBA(1, 1, 1, 0.88))
        bar.anchorPoint = CGPoint(x: 0, y: 0.5)
        bar.position = CGPoint(x: pad, y: at)
        let gone = PhoneFigures(size: 13 * big, weight: .medium, color: Ink.small, scale: c.scale, fromRight: false, extra: ":"), left = PhoneFigures(size: 13 * big, weight: .medium, color: Ink.small, scale: c.scale, fromRight: true, extra: ":\u{2212}")
        gone.layer.position = CGPoint(x: pad, y: at - 3.5 * big - 9 * big - 9.4 * big); left.layer.position = CGPoint(x: wide - pad, y: gone.layer.position.y)
        for l in [shown, name, who] + (open ? [line, bar, gone.layer, left.layer] : []) { pane.layer.addSublayer(l) }
        let hue = RGBA(1, 1, 1).mixed(c.colors.highlight, 0.55), beats = (0..<stripes).map { k -> CALayer in
            let l = PhoneKit.box(CGSize(width: 3.2 * big, height: 24 * big), radius: 1.6 * big, color: hue)
            l.position = CGPoint(x: wide - pad - bars + (1.6 + 5.6 * CGFloat(k)) * big, y: top - art / 2)
            pane.layer.addSublayer(l)
            return l
        }

        // "7 notifications", and who the last of them were from.
        let sum = CALayer(), side = 30 * pt
        var from: [Notice] = [], at2 = Self.inset * pt
        for n in notices[..<count].reversed() where from.count < 3 && !(n.loud || n.ring ? from.contains { $0.loud || $0.ring } : from.contains { !$0.loud && !$0.ring && $0.sender == n.sender }) { from.append(n) }
        let under = c.reduceMotion ? Pane(CGSize(width: wide, height: gathered), glass, loud: false) : nil      // no pile has gathered under it
        if let under { sum.addSublayer(under.layer) }
        for n in from {
            let t = icon(n, side)
            t.position = CGPoint(x: at2 + side / 2, y: 0)
            sum.addSublayer(t)
            at2 += side + 5 * pt
        }
        let label = PhoneKit.label(count == 1 ? "1 notification" : "\(count) notifications", size: 21 * pt, weight: .semibold, color: Ink.text, scale: c.scale, width: wide * 0.6)
        Self.stand(label, CGPoint(x: at2 + 7 * pt, y: -7.4 * pt))
        sum.addSublayer(label)
        return Player(pane: pane, sum: sum, under: under, bar: bar, gone: gone, left: left, beats: beats, rest: rest, length: wide - 2 * pad)
    }

    // MARK: The song

    override func render(at t: Double) {
        guard !notices.isEmpty else { return }
        let c = context, u = c.unit, s = c.safe, still = c.reduceMotion, n = started(starts, t), now = n - 1
        let here = PhoneKit.arrival(t, first: track.lines[0].start)
        header.fade(here)
        wash.fade(here * (0.80 + 0.20 * feel.lift(at: t)))
        clock?.set(Int(max(t, 0)))
        guard n > 0 else { deck.show(0..<0); player?.leave(); player = nil; return }
        var low = max(n - Self.kept, 0)
        if let pages { low = now; while low > 0, pages.page[low - 1] >= pages.page[now] - 1 { low -= 1 } }
        deck.show(low..<n)
        // The arrivals still settling, each pulling the cards to where it leaves them, the near ones first.
        let calm = max(now - 6, 0)
        func pull(_ j: Int, _ i: Int) -> Double {
            let x = t - starts[j] - 0.018 * Double(min(j - i, 6))
            return x <= 0 ? 0 : x > 2.5 ? 1 : LyricsEase.spring(x, response: 0.50, damping: notices[j].loud ? 0.70 : 0.80)
        }
        // Nobody sings: the pile gathers under one card. A held note: the newest is held down too, and lifts while the rest step back.
        let hush = feel.calm(at: t, after: 0.8, rise: 1.3, fall: 0.6), hold = still ? 0 : notices[now].text.swell(t)
        var front: CGFloat = gathered / 2      // how far down the newest card's middle is
        for (i, e) in deck.nodes {
            let a = notices[i], node = e.node, x = t - a.at
            var slot = Slot(), shade = 1.0, grow = 1.0
            if let pages {
                slot = Slot(y: pages.offset[i], height: a.height, content: i == now ? 1 : 0.62)
                if let next = pages.page.firstIndex(of: pages.page[i] + 1) { shade = 1 - LyricsEase.ramp(t, from: starts[next], 0.14) }
                shade *= LyricsEase.ramp(x, from: i > 0 && pages.offset[i] == 0 ? 0.12 : 0, 0.2) * (1 - LyricsEase.smooth(hush * 2))
            } else {
                func rest(_ newest: Int) -> Slot { newest - i < rests[newest].count ? rests[newest][newest - i] : { var l = rests[newest].last!; l.content = 0; return l }() }
                let first = max(calm, i)
                slot = rest(first)
                if first == i {      // it comes from under the clock, small and faint, into its place
                    let k = pull(i, i)
                    slot.y -= 0.085 * u * CGFloat(1 - k)
                    grow = 0.90 + 0.10 * k
                    shade = LyricsEase.smooth(LyricsEase.ramp(x, from: 0, 0.13))
                    slot.content *= LyricsEase.smooth(LyricsEase.ramp(x, from: 0.05, 0.20))      // (its glass first, so two lines are never read through each other)
                }
                if first < now { for j in (first + 1)...now { slot.add(rest(j - 1), rest(j), pull(j, i)) } }
                if hush > 0 {
                    let age = min(now - i, 3)
                    slot.add(slot, Slot(y: 8 * pt * CGFloat(min(age, 2)), height: gathered, scale: 1 - 0.052 * Double(age), content: 0, depth: 0.55 * Double(age), under: Double(age)), hush)
                    slot.content = min(slot.content, 1 - LyricsEase.smooth(hush * 2.4))
                }
                if hold > 0 {
                    if i == now { grow *= 1 + 0.045 * hold } else { slot.y += 0.045 * CGFloat(hold) * notices[now].height; slot.scale *= 1 - 0.035 * hold; slot.depth += 0.9 * hold; slot.content *= 1 - 0.45 * hold }
                }
            }
            e.layer.fade(slot.under > 2.98 ? 0 : shade)
            if i == now, pages == nil { front = slot.y + slot.height / 2 }
            guard !e.layer.isHidden else { continue }
            // The card keeps its own height inside a slot that has scaled it.
            let h = max(slot.height / CGFloat(slot.scale), 1)
            node.pane.height(h)
            node.inside.put(CGPoint(x: 0, y: h))
            node.pane.put(CGPoint(x: column, y: ceiling - slot.y - slot.height / 2 - (i == now ? 0.0225 * CGFloat(hold) * slot.height : 0)), CGFloat(slot.scale * grow), dim: slot.depth * 0.36)
            node.inside.fade(slot.content)
            a.text.pose(t, .rise, still: still)
            let ago = Int(max(t - a.line.start, 0))
            node.time.set(ago < 8 ? "now" : ago < 60 ? "\(ago / 5 * 5)s ago" : "\(ago / 60)m ago")
            if let arc = node.arc {
                let w = a.line.words[0].start, k = still ? 1 : LyricsEase.smooth((t - w) / max(a.line.end - w, 0.4)), v = CGFloat((Double(i) + k) / Double(notices.count))
                if arc.strokeEnd != v { arc.strokeEnd = v }
            }
        }

        guard hush > 0, let r = feel.rest(at: t) else { player?.leave(); player = nil; return }
        if player?.rest != r {
            player?.leave()
            let p = makePlayer(r, count: n)
            root.insertSublayer(p.pane.layer, below: deck.layer); root.addSublayer(p.sum)
            player = p
        }
        guard let p = player else { return }
        let come = LyricsEase.smooth(still ? hush * 2 - 1 : hush * 2.2 - 1.2)
        p.sum.fade(LyricsEase.smooth(still ? hush * 2 - 1 : hush * 2.4 - 0.82))
        let line = CGPoint(x: column - wide / 2, y: ceiling - front)
        p.sum.put(line)
        p.under?.put(CGPoint(x: wide / 2, y: 0), 1, dim: 0, seen: CGPoint(x: column, y: line.y))
        // It rises from the bottom of the screen, where the phone keeps it.
        p.pane.layer.fade(come)
        let below = ceiling - gathered - clear, spare = max(below - s.minY - p.pane.size.height, 0)
        p.pane.put(CGPoint(x: column, y: below - spare * 0.35 - p.pane.size.height / 2 - (still ? 0 : 0.10 * u * CGFloat(1 - come))), still ? 1 : CGFloat(0.92 + 0.08 * come), dim: 0)
        if r.end.isFinite {
            let least = p.bar.bounds.height, k = LyricsEase.clamp((t - r.start) / (r.end - r.start)), w = max(p.length * CGFloat(k), least)
            if p.bar.bounds.width != w { p.bar.bounds = CGRect(x: 0, y: 0, width: w, height: least) }
            p.gone.set(Clock.text(Int(max(t - r.start, 0))))
            p.left.set("\u{2212}" + Clock.text(Int((r.end - t).rounded(.up))))
        }
        for (i, l) in p.beats.enumerated() {
            let most = [0.60, 0.88, 1, 0.80, 0.54][i % 5], v = most * (r.isLast || still ? 0.55 : 0.60 + 0.24 * sin(t * (4.1 + 0.9 * Double(i)) + Double(i) * 1.7) + 0.16 * sin(t * 7.3 + Double(i) * 2.6))
            let h = 24 * p.beats[0].bounds.width / 3.2 * CGFloat(max(v, 0.14))
            if l.bounds.height != h { l.bounds = CGRect(x: 0, y: 0, width: l.bounds.width, height: h) }
        }
    }

    // MARK: - Glass

    /// The cover behind the screen, blurred away and dark; the same picture brighter, as the cards show it (and in
    /// the cover's own colours for the chorus); and what the light does on a card's edges.
    private struct Glass {
        let wash: CGImage?, plain: CGImage?, loud: CGImage?, rim: CGImage?
        let size: CGSize, scale: CGFloat, radius: CGFloat, spill: CGFloat, middle: CGRect

        /// `behind` is where the clock is, and `reach` how far around it the screen is kept quiet (shares of the screen).
        init(_ c: LyricSceneContext, radius r: CGFloat, pt: CGFloat, behind: CGPoint, reach: CGSize) {
            size = c.size; scale = c.scale; radius = r; spill = 17 * pt
            var p = Field(c), far = Field(empty: p.w, p.h)
            let long = max(p.w, p.h)
            p.blur(max(long / 26, 1))
            far = p
            p.blur(max(long / 14, 1))
            let mean = max(p.mean, 0.02), hot = c.colors.highlight, warm = c.colors.accent ?? c.colors.highlight.mixed(.black, 0.3)
            let up = min(0.19 / mean, 1.7), all = far.average, own = Self.vivid(all * (0.100 / max(Self.luma(all), 0.02)), 0.45), hue = Self.vivid(all * (0.30 / max(Self.luma(all), 0.02)), 1.1)
            /// Light that has to come down goes over to the cover's own colour: a dark yellow is only brown.
            func settle(_ v: SIMD3<Float>, _ most: Float) -> SIMD3<Float> {
                let l = Self.luma(v)
                guard l > most * 0.92 else { return v }
                let k = min((l - most * 0.92) * 5, 0.75), m = v * (1 - k) + hue * k
                return m * (most * 0.92 + min((l - most * 0.92) * 0.12, most * 0.08)) / max(Self.luma(m), 0.01)
            }
            // Behind: the cover's colours at their own strength, gone towards the edges of the screen. It lies thinly on what's
            // there, and takes some light from it around the clock (on black, that's nothing).
            let w = Float(p.w), h = Float(p.h), lit = min(0.34 / mean, 2.4), cx = Float(behind.x), cy = Float(behind.y), rx = Float(reach.width), ry = Float(reach.height)
            wash = c.overDesktop ? nil : p.image { q, x, y in
                let dx = (x / w - 0.5) / 0.86, dy = (y / h - 0.42) / 0.86, d = min(dx * dx + dy * dy, 1), a = 0.52 * (1 - d) * (1 - d) + 0.03
                let ex = (x / w - cx) / rx, ey = (y / h - cy) / ry, e = max(1 - ex * ex - ey * ey, 0), full = a + 0.42 * e * e * (1 - a)
                return (settle(Self.vivid(q * lit, 1.35), 0.36) * (a / full), full)
            }
            // The card: more light, less colour, and never so bright that white type is lost on it.
            plain = far.image { q, _, _ in
                (settle(Self.vivid(q * up, 1.30) * 0.76 + own, 0.27), 1)
            }
            let a = Self.deep(hot, 0.150), b = Self.deep(warm, 0.062)
            loud = far.image { q, _, y in
                let k = y / h, v = a + (b - a) * (1 - k) * 0.9, light = min(max(Self.luma(q) / mean, 0.40), 1.35)
                return (v * (0.52 + 0.42 * light) + SIMD3(repeating: 0.010), 1)
            }

            // One picture for every card: the shadow around it and the light on its rim, stretched in the middle.
            let reach = r * 1.53, side = 2 * (spill + reach) + 2 / c.scale, box = CGRect(x: spill, y: spill, width: side - 2 * spill, height: side - 2 * spill), out = spill, thin = max(pt, 1 / c.scale)
            rim = PhoneKit.picture(CGSize(width: side, height: side), c.scale) { g in
                let shape = Self.squircle(box, r), away = side * 3
                g.saveGState()
                g.setShadow(offset: CGSize(width: away * c.scale, height: -out * 0.22 * c.scale), blur: out * 0.95 * c.scale, color: CGColor(gray: 0, alpha: 0.50))
                g.translateBy(x: -away, y: 0); g.addPath(shape); g.setFillColor(.black); g.fillPath()
                g.restoreGState()
                g.addPath(shape); g.setBlendMode(.clear); g.fillPath(); g.setBlendMode(.normal)
                g.addPath(shape); g.clip()
                // A breath of light all round, just inside the edge.
                g.saveGState()
                g.setShadow(offset: CGSize(width: away * c.scale, height: 0), blur: 7 * thin * c.scale, color: CGColor(gray: 1, alpha: 0.13))
                g.translateBy(x: -away, y: 0)
                g.addPath(shape); g.addRect(box.insetBy(dx: -out, dy: -out)); g.setFillColor(.white); g.fillPath(using: .evenOdd)
                g.restoreGState()
                // And a hairline: strongest along the top, gone down the sides, back along the bottom.
                for (width, alpha) in [(0.55, 0.19), (1.1, 0.14)] as [(CGFloat, CGFloat)] {
                    let marks: [(CGFloat, CGFloat)] = [(0, 0.72), (0.20, 0.34), (0.42, 0.20), (0.58, 0.20), (0.80, 0.46), (1, 1)]
                    guard let light = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: marks.map { CGColor(gray: 1, alpha: alpha * $0.1) } as CFArray, locations: marks.map(\.0)) else { continue }
                    g.saveGState()
                    g.addPath(shape); g.setLineWidth(2 * width * thin); g.replacePathWithStrokedPath(); g.clip()
                    g.drawLinearGradient(light, start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY), options: [])
                    g.restoreGState()
                }
            }
            middle = CGRect(x: 0.5 - 0.5 / (side * c.scale), y: 0.5 - 0.5 / (side * c.scale), width: 1 / (side * c.scale), height: 1 / (side * c.scale))
        }

        static func luma(_ q: SIMD3<Float>) -> Float { 0.2126 * q.x + 0.7152 * q.y + 0.0722 * q.z }
        static func vivid(_ q: SIMD3<Float>, _ k: Float) -> SIMD3<Float> { let l = SIMD3<Float>(repeating: luma(q)); return (l + (q - l) * k).clamped(lowerBound: .zero, upperBound: .one) }
        /// A colour deep enough for white type.
        static func deep(_ x: RGBA, _ to: Double) -> SIMD3<Float> {
            let light = 0.2126 * pow(x.r, 2.2) + 0.7152 * pow(x.g, 2.2) + 0.0722 * pow(x.b, 2.2), k = min(1, pow(to / max(light, 0.001), 1 / 2.2))
            return SIMD3(Float(x.r * k), Float(x.g * k), Float(x.b * k))
        }

        /// A rounded rectangle whose sides run into its corners, as every corner on the phone.
        static func squircle(_ b: CGRect, _ radius: CGFloat) -> CGPath {
            let r = min(radius, min(b.width, b.height) / 2 / 1.5287), p = CGMutablePath()
            // One corner, from the side it leaves to the side it joins, in radii.
            let c: [(CGFloat, CGFloat)] = [(1.52866, 0), (1.08849, 0), (0.86841, 0), (0.63149, 0.07491), (0.37282, 0.16906), (0.16906, 0.37282), (0.07491, 0.63149), (0, 0.86841), (0, 1.08849), (0, 1.52866)]
            func corner(_ x: CGFloat, _ y: CGFloat, _ sx: CGFloat, _ sy: CGFloat, turned: Bool) {
                let q = c.map { turned ? CGPoint(x: x + sx * $0.1 * r, y: y + sy * $0.0 * r) : CGPoint(x: x + sx * $0.0 * r, y: y + sy * $0.1 * r) }
                if p.isEmpty { p.move(to: q[0]) } else { p.addLine(to: q[0]) }
                for k in stride(from: 1, to: 10, by: 3) { p.addCurve(to: q[k + 2], control1: q[k], control2: q[k + 1]) }
            }
            corner(b.maxX, b.maxY, -1, -1, turned: false); corner(b.maxX, b.minY, -1, 1, turned: true)
            corner(b.minX, b.minY, 1, 1, turned: false); corner(b.minX, b.maxY, 1, -1, turned: true)
            p.closeSubpath()
            return p
        }
    }

    /// The cover as it would fill the screen, a hundred points across: enough for something so blurred.
    private struct Field {
        let w: Int, h: Int
        var px: [SIMD3<Float>]
        init(empty w: Int, _ h: Int) { self.w = w; self.h = h; px = [] }
        init(_ c: LyricSceneContext) {
            let k = 100 / max(c.size.width, c.size.height, 1), n = max(Int(c.size.width * k), 8), m = max(Int(c.size.height * k), 8)
            w = n; h = m
            px = [SIMD3<Float>](repeating: .zero, count: n * m)
            guard let g = CGContext(data: nil, width: n, height: m, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = g.data else { return }
            let art = PhoneKit.cover(c, side: CGFloat(max(n, m)), radius: 0)
            g.translateBy(x: (CGFloat(n) - art.bounds.width) / 2, y: (CGFloat(m) - art.bounds.height) / 2)
            art.sublayers = nil
            art.render(in: g)
            let p = data.assumingMemoryBound(to: UInt8.self)
            for i in 0..<n * m { px[i] = SIMD3(Float(p[i * 4]), Float(p[i * 4 + 1]), Float(p[i * 4 + 2])) / 255 }
        }
        var average: SIMD3<Float> { px.reduce(.zero, +) / Float(max(px.count, 1)) }
        var mean: Float { Glass.luma(average) }

        /// Three passes of a running mean, across and down: as good as a Gaussian.
        mutating func blur(_ r: Int) {
            var line = [SIMD3<Float>](repeating: .zero, count: max(w, h))
            func run(_ at: Int, _ step: Int, _ n: Int) {
                for k in 0..<n { line[k] = px[at + k * step] }
                var sum = line[0] * Float(r + 1)
                for k in 1...r { sum += line[min(k, n - 1)] }
                for k in 0..<n {
                    px[at + k * step] = sum / Float(2 * r + 1)
                    let new = min(k + r + 1, n - 1), old = max(k - r, 0), change = line[new] - line[old]
                    sum += change
                }
            }
            for _ in 0..<3 { for y in 0..<h { run(y * w, 1, w) }; for x in 0..<w { run(x, w, h) } }
        }

        /// Four times the size, each point through `paint` (the row counted from the bottom), with a grain under one step so dark falls don't band.
        func image(_ paint: (SIMD3<Float>, Float, Float) -> (SIMD3<Float>, Float)) -> CGImage? {
            let k = 4, n = w * k, m = h * k
            guard let g = CGContext(data: nil, width: n, height: m, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = g.data else { return nil }
            let p = data.assumingMemoryBound(to: UInt8.self)
            var grain: UInt32 = 0x9E37
            for y in 0..<m {
                let fy = min(max((Float(y) + 0.5) / Float(k) - 0.5, 0), Float(h - 1)), y0 = Int(fy), y1 = min(y0 + 1, h - 1), ky = fy - Float(y0)
                for x in 0..<n {
                    let fx = min(max((Float(x) + 0.5) / Float(k) - 0.5, 0), Float(w - 1)), x0 = Int(fx), x1 = min(x0 + 1, w - 1), kx = fx - Float(x0)
                    let a = px[y0 * w + x0] * (1 - kx) + px[y0 * w + x1] * kx, b = px[y1 * w + x0] * (1 - kx) + px[y1 * w + x1] * kx
                    let (q, o) = paint(a * (1 - ky) + b * ky, fx + 0.5, Float(h) - fy - 0.5)
                    grain = grain &* 1_664_525 &+ 1_013_904_223
                    let d = Float(grain >> 24) / 256, at = (y * n + x) * 4, alpha = min(max(o, 0), 1) * 255, v = q * alpha + SIMD3(repeating: d)
                    let top = min(alpha + d, 255)
                    p[at] = UInt8(min(v.x, top)); p[at + 1] = UInt8(min(v.y, top)); p[at + 2] = UInt8(min(v.z, top)); p[at + 3] = UInt8(top)
                }
            }
            return g.makeImage()
        }
    }

    /// One card of glass: the bright picture behind it, its shade when it's further back, and its rim.
    private final class Pane {
        let layer = CALayer()
        private let back = CALayer(), veil = CALayer(), rim = CALayer(), spill: CGFloat, screen: CGSize
        private(set) var size: CGSize
        init(_ size: CGSize, _ g: Glass, loud: Bool) {
            self.size = size; spill = g.spill; screen = g.size
            back.contents = loud ? g.loud : g.plain
            back.masksToBounds = true
            veil.backgroundColor = CGColor(gray: 0, alpha: 1)
            veil.isHidden = true; veil.opacity = 0
            for l in [back, veil] { l.cornerRadius = g.radius; l.cornerCurve = .continuous }
            rim.contents = g.rim
            rim.contentsScale = g.scale
            rim.contentsCenter = g.middle
            for l in [back, rim, veil] { l.anchorPoint = .zero; layer.addSublayer(l) }
            lay()
        }
        private func lay() {
            let r = CGRect(origin: .zero, size: size)
            layer.bounds = r; back.frame = r; veil.frame = r
            rim.frame = r.insetBy(dx: -spill, dy: -spill)
        }
        func height(_ h: CGFloat) { if h != size.height { size.height = h; lay() } }
        /// Puts its middle at `p`, and shows the part of the picture that's there (`seen`, when it isn't on the screen itself).
        func put(_ p: CGPoint, _ k: CGFloat, dim: Double, seen: CGPoint? = nil) {
            layer.put(p); layer.size(k, k)
            veil.fade(min(dim, 0.86))
            let q = seen ?? p, w = size.width * k / screen.width, h = size.height * k / screen.height, r = CGRect(x: q.x / screen.width - w / 2, y: q.y / screen.height - h / 2, width: w, height: h)
            if back.contentsRect != r { back.contentsRect = r }
        }
    }

    /// The Lock Screen's time, in large translucent figures of one width.
    private final class Clock {
        let layer = CAShapeLayer(), tall: CGFloat
        private let glyphs: [Character: (path: CGPath, width: CGFloat)]
        private var shown = -1
        init(size: CGFloat, color: RGBA, hair: CGFloat, scale: CGFloat) {
            let font: CTFont = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
            var g: [Character: (CGPath, CGFloat)] = [:]
            tall = LyricsText.outline("0", font: font).path.boundingBox.maxY
            for ch in "0123456789:" {
                let o = LyricsText.outline(String(ch), font: font), b = o.path.boundingBox
                // The colon stands in the middle of the figures, and closer to them.
                var m = CGAffineTransform(translationX: ch == ":" ? -b.minX + 0.055 * size : 0, y: ch == ":" ? tall / 2 - b.midY : 0)
                // (one outline each: where a glyph's strokes overlap, the edge would show)
                let whole = o.path.normalized(using: .winding)
                g[ch] = (whole.copy(using: &m) ?? whole, ch == ":" ? b.width + 0.11 * size : o.width)
            }
            glyphs = g
            layer.fillColor = color.with(0.42).cg
            layer.strokeColor = color.with(0.30).cg
            layer.lineWidth = hair
            layer.contentsScale = scale
        }
        static func text(_ s: Int) -> String {
            let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
            return s < 3600 ? "\(s / 60):" + two(s % 60) : "\(s / 3600):" + two(s / 60 % 60) + ":" + two(s % 60)
        }
        func set(_ s: Int) {
            guard s != shown else { return }
            shown = s
            let text = Self.text(s), p = CGMutablePath()
            var x = -text.reduce(0) { $0 + (glyphs[$1]?.width ?? 0) } / 2
            for c in text { if let g = glyphs[c] { p.addPath(g.path, transform: CGAffineTransform(translationX: x, y: 0)); x += g.width } }
            layer.path = p
        }
    }
}

private extension RGBA {
    func with(_ alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }
}
