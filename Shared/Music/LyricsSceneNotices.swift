//  LyricsSceneNotices.swift — the Notifications style: lines arrive as notifications (LyricScene has the
//  rules, LyricsScenePhoneKit what the phone styles share). Our own drawing: no other app's marks.

import AppKit
import QuartzCore
import CoreText

final class NoticesLyricScene: LyricScene {
    private enum Ink {
        static let card = (top: RGBA(0.205, 0.214, 0.252), bottom: RGBA(0.128, 0.135, 0.164)), text = RGBA(1, 1, 1), small = RGBA(0.66, 0.67, 0.73)
    }
    /// Who's writing: nobody's app, everybody's phone.
    private static let senders: [(symbol: String, name: String, color: RGBA)] = [
        ("bell.fill", "Reminder", RGBA(0.93, 0.36, 0.28)), ("cloud.moon.fill", "Weather", RGBA(0.22, 0.45, 0.80)),
        ("radio.fill", "Night Shift Radio", RGBA(0.80, 0.50, 0.12)), ("calendar", "Calendar", RGBA(0.72, 0.24, 0.40)),
        ("door.left.hand.closed", "Front Door", RGBA(0.36, 0.38, 0.46)), ("tram.fill", "Last Tram", RGBA(0.10, 0.52, 0.50)),
        ("waveform", "Voicemail", RGBA(0.16, 0.56, 0.32)), ("moon.zzz.fill", "Bedtime", RGBA(0.33, 0.30, 0.66)),
        ("water.waves", "Tide Times", RGBA(0.10, 0.48, 0.66)), ("leaf.fill", "Houseplants", RGBA(0.28, 0.50, 0.20)),
        ("book.fill", "Library", RGBA(0.55, 0.34, 0.20)), ("lightbulb.fill", "Hallway Light", RGBA(0.78, 0.58, 0.10)),
    ]

    private struct Notice {
        var text: PhoneText
        var line: LyricsTrack.Line
        var at: Double
        var height: CGFloat
        var sender: Int
        /// The wide one: how far through the song's lines this is, as a ring.
        var ring: Bool
        /// A line of the chorus: it's the song that writes, on its cover's colours.
        var loud: Bool
    }
    /// Where a card rests.
    private struct Slot {
        var y: CGFloat = 0, height: CGFloat = 0, scale = 1.0, content = 1.0
        /// How far back it is: the cards behind are darker, never see-through.
        var depth = 0.0
        mutating func add(_ p: Slot, _ q: Slot, _ k: Double) {
            y += (q.y - p.y) * CGFloat(k); height += (q.height - p.height) * CGFloat(k); scale += (q.scale - p.scale) * k
            content += (q.content - p.content) * LyricsEase.clamp(k * 3); depth += (q.depth - p.depth) * k
        }
    }
    private final class Node {
        let card: CALayer, shade: CALayer, edge: CAGradientLayer, face: CAGradientLayer, inside: CALayer, text: PhoneText, time: PhoneFigures
        var arc: CAShapeLayer?, back = -1
        init(card: CALayer, shade: CALayer, edge: CAGradientLayer, face: CAGradientLayer, inside: CALayer, text: PhoneText, time: PhoneFigures) {
            self.card = card; self.shade = shade; self.edge = edge; self.face = face; self.inside = inside; self.text = text; self.time = time
        }
    }

    private var notices: [Notice] = [], starts: [Double] = []
    /// With each line the newest, where it and the ones before it rest.
    private var rests: [[Slot]] = []
    private var pages: PhonePages?
    private var deck: PhoneDeck<Node>!, ready: [CALayer] = []
    private var wide: CGFloat = 0, pad: CGFloat = 0, tile: CGFloat = 0, minor: CGFloat = 0, ceiling: CGFloat = 0, dial: CGFloat = 0, hair: CGFloat = 0, spill: CGFloat = 0
    private let header = CALayer()
    /// A card's face at every depth: bottom and top, for the verse and for the chorus.
    private var faces: (plain: [[CGColor]], loud: [[CGColor]]) = ([], []), dusk: CGImage?
    private static let kept = 9

    /// While nobody sings: the pile gathered under one card that counts it, and the song playing below.
    private final class Player {
        let layer = CALayer(), sum = CALayer(), bar = CALayer(), left: PhoneFigures, beats: [CALayer], rest: LyricsFeel.Rest
        var length: CGFloat = 0
        init(left: PhoneFigures, beats: [CALayer], rest: LyricsFeel.Rest) { self.left = left; self.beats = beats; self.rest = rest }
    }
    private var player: Player?
    private var gathered: CGFloat = 0

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25)
        wide = min(s.width * 0.96, (c.isWide ? 1.85 : 1.36) * u); pad = 0.036 * u; tile = 0.098 * u * small; minor = 0.027 * u * small; dial = 0.170 * u * small
        ceiling = s.maxY - minor * 2.7; hair = max(0.0018 * u, 0.5); spill = 0.045 * u
        gathered = 0.118 * u * small
        let em = (c.isWide ? 0.104 : 0.084) * u * c.typeScale, gap = 0.016 * u
        var sender = Int(c.seed % UInt64(Self.senders.count)), lastRing = -2
        for (i, line) in track.lines.enumerated() {
            var r = LyricsSeed(c.seed, 3000 + i)
            let loud = feel.chorus[i], ring = i - lastRing > 4 && track.lines.count > 3 && r.next() < 0.45 && !loud
            if ring { lastRing = i }
            let lead = ring ? dial : loud ? tile * 1.3 : tile
            // A held word needs room to swell in.
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: wide - 2.6 * pad - lead - 0.030 * u, height: s.height * 0.55)
            text.spread = 0.09
            let height = max(text.size.height + minor * 1.5, lead) + pad * 1.6
            notices.append(Notice(text: text, line: line, at: max(line.start - 0.20, i > 0 ? track.lines[i - 1].start + 0.05 : 0), height: height, sender: sender, ring: ring, loud: loud))
            starts.append(notices[i].at)
            let recent = notices.suffix(4).map(\.sender)
            sender = (sender + 1 + Int(r.next() * Double(Self.senders.count))) % Self.senders.count
            while recent.contains(sender) { sender = (sender + 1) % Self.senders.count }
        }
        let peek = 0.024 * u, room = ceiling - s.minY - 2 * peek
        for n in notices.indices {
            var out: [Slot] = [], bottom: CGFloat = 0, host: CGFloat = 0, size = 1.0, depth = 0
            for i in stride(from: n, through: max(n - Self.kept, 0), by: -1) {
                // The older it is, the smaller and the dimmer.
                let age = Double(n - i), k = 1 - 0.075 * min(age, 4), h = notices[i].height * CGFloat(k), y = i == n ? 0 : bottom + gap
                if depth == 0, i == n || y + h <= room { out.append(Slot(y: y, height: h, scale: k, depth: min(0.42 * age, 1.4))); bottom = y + h; host = h; size = k; continue }
                // No room left: it goes behind the last one that shows.
                depth += 1
                let tall = min(h, host * 0.8), b = Double(min(depth, 3))
                out.append(Slot(y: bottom + peek * CGFloat(min(depth, 2)) - tall, height: tall, scale: size * (1 - 0.055 * b), content: 0, depth: min(out[out.count - 1].depth + 0.8, 3)))
            }
            // A short pile hangs a little lower, so the screen is never all below it.
            let spare = max(room + 2 * peek - (out.map { $0.y + $0.height }.max() ?? 0), 0) * 0.42
            for i in out.indices { out[i].y += spare }
            rests.append(out)
        }
        if c.reduceMotion { pages = PhonePages(advance: notices.map { $0.height + gap }, full: notices.map(\.height), room: ceiling - s.minY) }

        // The cover's colours, deep enough for white type.
        func deep(_ x: RGBA, _ to: Double) -> RGBA {
            let light = 0.2126 * pow(x.r, 2.2) + 0.7152 * pow(x.g, 2.2) + 0.0722 * pow(x.b, 2.2)
            return x.mixed(.black, 1 - min(1, pow(to / max(light, 0.001), 1 / 2.2)))
        }
        let hot = c.colors.highlight, warm = c.colors.accent ?? c.colors.highlight
        func ramp(_ top: RGBA, _ bottom: RGBA) -> [[CGColor]] {
            (0...24).map { let k = Double($0) / 24 * 0.76; return [bottom.mixed(.black, k).cg, top.mixed(.black, k).cg] }
        }
        faces = (ramp(Ink.card.top, Ink.card.bottom), ramp(deep(hot, 0.150), deep(warm, 0.050)))
        dusk = PhoneKit.shade(CGSize(width: wide, height: 0.2 * u), radius: 0.044 * u, spill: spill, alpha: 0.62).contents.map { $0 as! CGImage }
        ready = notices.map { self.mark($0) }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)

        let title = PhoneKit.label(c.title, size: minor * 1.08, weight: .semibold, color: Ink.small.mixed(.white, 0.35), scale: c.scale, width: wide * 0.8)
        let art = c.artwork == nil ? nil : PhoneKit.cover(c, side: minor * 1.7, radius: minor * 0.4), lead = art == nil ? 0 : minor * 2.2, y = s.maxY - minor * 0.95
        let all = title.bounds.width + lead
        title.position = CGPoint(x: s.midX - all / 2 + lead + title.bounds.width / 2, y: y)
        art?.position = CGPoint(x: s.midX - all / 2 + minor * 0.85, y: y)
        header.addSublayer(PhoneKit.ground(CGRect(x: s.midX - all / 2 - minor * 0.6, y: y - minor * 1.0, width: all + minor * 1.3, height: minor * 2.0), radius: minor, c))
        header.addSublayer(title); if let art { header.addSublayer(art) }
        root.addSublayer(header)
    }

    private func mark(_ n: Notice) -> CALayer {
        PhoneKit.symbol(Self.senders[n.sender].symbol, box: tile * 0.58, color: .white, scale: context.scale)
    }
    /// The little square a notice comes with: its sender's, or the song's cover.
    private func icon(_ n: Notice, _ side: CGFloat) -> CALayer {
        if n.loud { return PhoneKit.cover(context, side: side, radius: side * 0.24) }
        let from = Self.senders[n.sender].color
        let t = PhoneKit.panel(CGSize(width: tile, height: tile), radius: tile * 0.27, top: from.mixed(.white, 0.14), bottom: from.mixed(.black, 0.16)), m = mark(n)
        m.position = CGPoint(x: tile / 2, y: tile / 2)
        t.addSublayer(m)
        if side != tile { t.setAffineTransform(CGAffineTransform(scaleX: side / tile, y: side / tile)) }
        return t
    }

    /// A card's body: a shadow under it, a light along its upper edge, its face.
    private func body(_ size: CGSize, loud: Bool) -> (card: CALayer, shade: CALayer, edge: CAGradientLayer, face: CAGradientLayer) {
        let r = 0.044 * context.unit, card = CALayer(), under = CALayer(), looks = loud ? faces.loud : faces.plain
        card.bounds = CGRect(origin: .zero, size: size)
        under.contents = dusk
        let edge = PhoneKit.panel(size, radius: r, top: loud ? RGBA(1, 1, 1, 0.60) : RGBA(1, 1, 1, 0.34), bottom: RGBA(1, 1, 1, 0.07))
        let face = PhoneKit.panel(size, radius: r - hair, top: .black, bottom: .black)
        // The light is on the upper edge alone.
        edge.locations = [0, 0.75, 1]; edge.colors = [RGBA(1, 1, 1, 0.07).cg, RGBA(1, 1, 1, 0.10).cg, (loud ? RGBA(1, 1, 1, 0.58) : RGBA(1, 1, 1, 0.34)).cg]
        face.colors = looks[0]
        for l in [under, edge, face] { l.anchorPoint = .zero; card.addSublayer(l) }
        resize(card, under, edge, face, size)
        return (card, under, edge, face)
    }
    private func resize(_ card: CALayer, _ under: CALayer, _ edge: CALayer, _ face: CALayer, _ size: CGSize) {
        card.bounds = CGRect(origin: .zero, size: size)
        under.frame = CGRect(origin: .zero, size: size).insetBy(dx: -spill, dy: -spill).offsetBy(dx: 0, dy: -spill * 0.35)
        edge.frame = CGRect(origin: .zero, size: size)
        face.frame = CGRect(origin: .zero, size: size).insetBy(dx: hair, dy: hair)
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let n = notices[i], c = context, u = c.unit, from = Self.senders[n.sender], holder = CALayer()
        let b = body(CGSize(width: wide, height: n.height), loud: n.loud), small = n.loud ? RGBA(1, 1, 1, 0.78) : Ink.small
        // Hung from the card's top, so the card can close up under it.
        let inside = CALayer(), lead = n.ring ? dial : n.loud ? tile * 1.3 : tile, x = pad + lead + 0.030 * u
        let mid = -n.height / 2
        var arc: CAShapeLayer?
        if n.ring {
            let r = dial * 0.43, circle = CGMutablePath()
            circle.addArc(center: .zero, radius: r, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
            for (k, color) in [from.color.mixed(.black, 0.62), from.color.mixed(.white, 0.22)].enumerated() {
                let l = PhoneKit.shape(circle, fill: nil, scale: c.scale)
                l.strokeColor = color.cg
                l.lineWidth = dial * 0.12
                l.lineCap = .round
                l.position = CGPoint(x: pad + dial / 2, y: mid)
                inside.addSublayer(l)
                if k == 1 { arc = l }
            }
            let a = PhoneKit.label("\(i + 1)", size: dial * 0.30, weight: .bold, color: Ink.text, scale: c.scale, width: dial * 0.6)
            let b = PhoneKit.label("of \(notices.count)", size: dial * 0.13, weight: .medium, color: Ink.small, scale: c.scale, width: dial * 0.6)
            a.position = CGPoint(x: pad + dial / 2, y: mid + dial * 0.06)
            b.position = CGPoint(x: pad + dial / 2, y: mid - dial * 0.15)
            inside.addSublayer(a); inside.addSublayer(b)
        } else {
            let t = icon(n, lead)
            t.position = CGPoint(x: pad + lead / 2, y: n.text.rows == 1 ? mid : -pad * 0.9 - lead / 2)
            inside.addSublayer(t)
        }
        let block = n.text.size.height + minor * 1.5, top = mid + block / 2, song = c.artist.isEmpty ? c.title : c.artist
        let name = PhoneKit.label(n.ring ? "Song Progress" : n.loud ? song : from.name, size: minor, weight: n.loud ? .semibold : .medium, color: small, scale: c.scale, width: (wide - x) * 0.6)
        name.position = CGPoint(x: x + name.bounds.width / 2, y: top - minor * 0.6)
        let words = n.text.build(color: Ink.text, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(n.line.text) ? wide - pad - n.text.size.width : x, y: top - block)
        let time = PhoneFigures(size: minor, weight: .medium, color: small, scale: c.scale, fromRight: true, extra: "nowmsag ")
        time.layer.position = CGPoint(x: wide - pad, y: top - minor * 0.95)
        for l in [name, words, time.layer] { inside.addSublayer(l) }
        b.card.addSublayer(inside)
        holder.addSublayer(b.card)
        let node = Node(card: b.card, shade: b.shade, edge: b.edge, face: b.face, inside: inside, text: n.text, time: time)
        node.arc = arc
        return (node, holder)
    }

    /// The song's own card, and the one that counts the pile.
    private func makePlayer(_ rest: LyricsFeel.Rest, count: Int) -> Player {
        let c = context, u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25), portrait = s.width < 1.1 * u
        let art = min((c.isWide ? 0.50 : 0.42) * u, s.height * 0.46, wide * 0.42), size = CGSize(width: wide, height: art + 2 * pad)
        let p = Player(left: PhoneFigures(size: minor * 1.35, weight: .semibold, color: RGBA(1, 1, 1, 0.80), scale: c.scale, fromRight: true, extra: ":"),
                       beats: (0..<4).map { _ in PhoneKit.box(CGSize(width: minor * 0.34, height: minor * 1.7), radius: minor * 0.17, color: RGBA(1, 1, 1, 0.92)) }, rest: rest)
        let b = body(size, loud: true)
        let cover = PhoneKit.cover(c, side: art, radius: 0.026 * u)
        cover.position = CGPoint(x: pad + art / 2, y: size.height / 2)
        let x = pad + art + pad * 1.3, room = wide - x - pad * 1.2
        let name = PhoneKit.label(c.title, size: min(0.080, 0.080 * small) * u * (portrait ? 0.7 : 1), weight: .bold, color: Ink.text, scale: c.scale, width: room)
        let who = PhoneKit.label(c.artist, size: 0.044 * u * small * (portrait ? 0.8 : 1), weight: .medium, color: RGBA(1, 1, 1, 0.74), scale: c.scale, width: room)
        name.position = CGPoint(x: x + name.bounds.width / 2, y: size.height * 0.63)
        who.position = CGPoint(x: x + who.bounds.width / 2, y: name.position.y - name.bounds.height * 0.5 - who.bounds.height * 0.45)
        let track = PhoneKit.box(CGSize(width: room, height: minor * 0.42), radius: minor, color: RGBA(1, 1, 1, 0.24))
        track.position = CGPoint(x: x + room / 2, y: pad + minor * 2.1)
        p.bar.backgroundColor = RGBA(1, 1, 1, 0.94).cg
        p.bar.cornerRadius = minor * 0.21
        p.bar.anchorPoint = CGPoint(x: 0, y: 0.5)
        p.bar.position = CGPoint(x: x, y: track.position.y)
        p.length = room
        p.left.layer.position = CGPoint(x: x + room, y: pad + minor * 0.2)
        for l in [cover, name, who, track, p.bar, p.left.layer] { b.card.addSublayer(l) }
        for (k, l) in p.beats.enumerated() {
            l.anchorPoint = CGPoint(x: 0.5, y: 0)
            l.position = CGPoint(x: x + minor * (0.17 + 0.62 * CGFloat(k)), y: pad + minor * 0.05)
            b.card.addSublayer(l)
        }
        b.card.anchorPoint = CGPoint(x: 0.5, y: 1)
        p.layer.addSublayer(b.card)

        // "7 notifications", and who the last of them were from.
        var last: [CALayer] = [], at = pad
        var from: [Notice] = []
        for n in notices[..<count].reversed() where from.count < 3 && !(n.loud ? from.contains(where: \.loud) : from.contains { !$0.loud && $0.sender == n.sender }) { from.append(n) }
        for n in from {
            let side = gathered * 0.60, t = icon(n, side), ring = PhoneKit.box(CGSize(width: side * 1.10, height: side * 1.10), radius: side * 0.30, color: Ink.card.top.mixed(Ink.card.bottom, 0.5))
            t.position = CGPoint(x: at + side / 2, y: 0); ring.position = t.position
            last.insert(ring, at: 0); last.insert(t, at: 1)
            at += side * 0.72
        }
        if c.reduceMotion {      // no pile has gathered under it
            let b = body(CGSize(width: wide, height: gathered), loud: notices[count - 1].loud)
            b.card.position = CGPoint(x: wide / 2, y: 0)
            p.sum.addSublayer(b.card)
        }
        for l in last { p.sum.addSublayer(l) }
        let label = PhoneKit.label(count == 1 ? "1 notification" : "\(count) notifications", size: minor * 1.55, weight: .semibold, color: Ink.text, scale: c.scale, width: wide * 0.6)
        label.position = CGPoint(x: at + gathered * 0.60 * 0.28 + pad * 0.6 + label.bounds.width / 2, y: 0)
        p.sum.addSublayer(label)
        return p
    }

    override func render(at t: Double) {
        guard !notices.isEmpty else { return }
        let c = context, u = c.unit, s = c.safe, still = c.reduceMotion, n = started(starts, t), now = n - 1
        header.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        guard n > 0 else { deck.show(0..<0); player?.layer.removeFromSuperlayer(); player?.sum.removeFromSuperlayer(); player = nil; return }
        var low = max(n - Self.kept, 0)
        if let pages { low = now; while low > 0, pages.page[low - 1] >= pages.page[now] - 1 { low -= 1 } }
        deck.show(low..<n)
        // The arrivals still settling, each pulling the cards to where it leaves them, the near ones first.
        let calm = max(now - 6, 0)
        func pull(_ j: Int, _ i: Int) -> Double {
            let x = t - starts[j] - 0.024 * Double(min(j - i, 6))
            return x <= 0 ? 0 : x > 2.5 ? 1 : LyricsEase.spring(x, response: 0.46, damping: notices[j].loud ? 0.52 : 0.66)
        }
        // Nobody sings: the pile gathers under one card. A held note: the newest is held down too, and the rest step back.
        let hush = feel.calm(at: t, after: 0.8, rise: 1.3, fall: 0.6), hold = still ? 0 : notices[now].text.swell(t)
        var front: CGFloat = 0      // how far down the newest card hangs
        for (i, e) in deck.nodes {
            let a = notices[i], node = e.node, x = t - a.at
            var slot = Slot(), shade = 1.0, grow = 1.0
            if let pages {
                slot = Slot(y: pages.offset[i], height: a.height)
                if let next = pages.page.firstIndex(of: pages.page[i] + 1) { shade = 1 - LyricsEase.ramp(t, from: starts[next], 0.14) }
                shade *= LyricsEase.ramp(x, from: i > 0 && pages.offset[i] == 0 ? 0.12 : 0, 0.2) * (1 - LyricsEase.smooth(hush * 2))
            } else {
                func rest(_ newest: Int) -> Slot { newest - i < rests[newest].count ? rests[newest][newest - i] : { var l = rests[newest].last!; l.content = 0; return l }() }
                let first = max(calm, i)
                slot = rest(first)
                if first == i {      // dropping in, and in the chorus from closer by
                    let k = pull(i, i)
                    slot.y -= 0.16 * u * CGFloat(1 - k)
                    grow = a.loud ? 1.08 - 0.08 * min(k, 1.4) : 0.88 + 0.12 * k
                    shade = LyricsEase.ramp(x, from: 0, 0.12)
                }
                if first < now { for j in (first + 1)...now { slot.add(rest(j - 1), rest(j), pull(j, i)) } }
                if hush > 0 {
                    let age = min(now - i, 3), tall = age == 0 ? gathered : gathered * 0.8
                    slot.add(slot, Slot(y: age == 0 ? 0 : gathered + 0.020 * u * CGFloat(min(age, 2)) - tall, height: tall, scale: 1 - 0.055 * Double(age), content: 0, depth: Double(age)), hush)
                    slot.content = min(slot.content, 1 - LyricsEase.smooth(hush * 1.9))
                }
                if hold > 0 {
                    if i == now { grow *= 1 + 0.045 * hold } else { slot.y += 0.045 * CGFloat(hold) * notices[now].height; slot.scale *= 1 - 0.035 * hold; slot.depth += 1.5 * hold; slot.content *= 1 - 0.45 * hold }
                }
            }
            e.layer.fade(shade)
            guard !e.layer.isHidden else { continue }
            if i == now, pages == nil { front = slot.y }
            // The card keeps its own height inside a slot that has scaled it.
            let k = CGFloat(slot.scale * grow), h = max(slot.height / CGFloat(slot.scale), 1)
            if node.card.bounds.height != h { resize(node.card, node.shade, node.edge, node.face, CGSize(width: wide, height: h)) }
            node.inside.put(CGPoint(x: 0, y: h))
            node.card.put(CGPoint(x: s.midX, y: ceiling - slot.y - slot.height / 2 - (i == now ? 0.0225 * CGFloat(hold) * slot.height : 0)))
            node.card.size(k, k)
            node.inside.fade(slot.content)
            let back = min(Int((LyricsEase.clamp(slot.depth / 3) * 24).rounded()), 24)
            if node.back != back { node.back = back; node.face.colors = (a.loud ? faces.loud : faces.plain)[back] }
            a.text.pose(t, .rise, still: still)
            let ago = Int(max(t - a.line.start, 0))
            node.time.set(ago < 8 ? "now" : ago < 60 ? "\(ago / 5 * 5)s ago" : "\(ago / 60)m ago")
            if let arc = node.arc {
                let w = a.line.words[0].start, k = still ? 1 : LyricsEase.smooth((t - w) / max(a.line.end - w, 0.4)), v = CGFloat((Double(i) + k) / Double(notices.count))
                if arc.strokeEnd != v { arc.strokeEnd = v }
            }
        }

        guard hush > 0, let r = feel.rest(at: t) else {
            if let p = player { p.layer.removeFromSuperlayer(); p.sum.removeFromSuperlayer(); player = nil }
            return
        }
        if player?.rest != r {
            player?.layer.removeFromSuperlayer(); player?.sum.removeFromSuperlayer()
            let p = makePlayer(r, count: n)
            root.insertSublayer(p.layer, below: deck.layer); root.addSublayer(p.sum)
            player = p
        }
        guard let p = player, let card = p.layer.sublayers?.first else { return }
        let come = LyricsEase.smooth(still ? hush * 2 - 1 : hush * 2.2 - 1.2)
        p.sum.fade(LyricsEase.smooth(still ? hush * 2 - 1 : hush * 2.2 - 0.7))
        p.sum.put(CGPoint(x: s.midX - wide / 2, y: ceiling - front - gathered / 2))
        p.layer.fade(come)
        let below = ceiling - gathered - 0.075 * u, spare = max(below - s.minY - card.bounds.height, 0)
        card.put(CGPoint(x: s.midX, y: below - spare * 0.35 - (still ? 0 : 0.10 * u * CGFloat(1 - come))))
        let k = still ? 1 : CGFloat(0.94 + 0.06 * come)
        card.size(k, k)
        let done = r.end.isFinite ? LyricsEase.clamp((t - r.start) / (r.end - r.start)) : 1
        p.bar.bounds = CGRect(x: 0, y: 0, width: max(p.length * CGFloat(done), minor * 0.42), height: minor * 0.42)
        p.left.set(r.end.isFinite ? { let q = Int((r.end - t).rounded(.up)); return "-\(q / 60):" + (q % 60 < 10 ? "0" : "") + "\(q % 60)" }() : "")
        for (i, l) in p.beats.enumerated() {
            let v = r.isLast || still ? 0.35 + 0.15 * Double(i % 2) : 0.55 + 0.27 * sin(t * (4.1 + 0.9 * Double(i)) + Double(i) * 1.7) + 0.15 * sin(t * 7.3 + Double(i) * 2.6)
            l.size(1, CGFloat(max(v, 0.2)))
        }
    }
}
