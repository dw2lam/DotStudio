//  LyricsScenePayments.swift — the Payments style: the song as an evening's spending, every line a payment that comes in
//  at the top of the list (LyricScene has the rules, LyricsScenePhoneKit what the phone styles share). Our own drawing: no
//  other app's marks, no card network, no real shops.

import AppKit
import QuartzCore
import CoreText

final class PaymentsLyricScene: LyricScene {
    /// The sorts of spending, each with its colour: eating, getting about, going out, shopping, bills, green things.
    private static let hues = [RGBA(1, 0.624, 0.039), RGBA(0.039, 0.518, 1), RGBA(1, 0.216, 0.373), RGBA(0.965, 0.729, 0.129), RGBA(0.749, 0.353, 0.949), RGBA(0.188, 0.820, 0.345)]
    /// What it went on, and what that costs (in cents).
    private static let kinds: [(symbol: String, name: String, low: Double, high: Double, hue: Int)] = [
        ("cup.and.saucer.fill", "Late coffee", 320, 890, 0), ("tram.fill", "Night tram", 275, 640, 1), ("fork.knife", "Supper", 1450, 6200, 0),
        ("music.note", "Jukebox", 100, 450, 2), ("ticket.fill", "Two tickets", 1800, 7400, 2), ("book.fill", "Second-hand books", 650, 2800, 3),
        ("leaf.fill", "Flowers", 900, 3600, 5), ("gift.fill", "A small present", 1200, 5200, 3), ("umbrella.fill", "Umbrella", 1100, 2600, 3),
        ("bolt.fill", "Electricity", 1900, 4800, 4), ("cart.fill", "Corner shop", 480, 3100, 3), ("bicycle", "Bike hire", 350, 1200, 1),
        ("camera.fill", "Film and prints", 1300, 3900, 2), ("moon.stars.fill", "Night porter", 500, 2000, 4),
    ]
    private static let group = RGBA(0.110, 0.110, 0.118), track = RGBA(1, 1, 1, 0.075), idle = RGBA(1, 1, 1, 0.20)
    private static let label = RGBA(1, 1, 1), second = RGBA(0.922, 0.922, 0.961, 0.60), hairline = RGBA(0.329, 0.329, 0.345, 0.60), faint = RGBA(0.922, 0.922, 0.961, 0.75)

    private struct Payment {
        var text: PhoneText
        var line: LyricsTrack.Line
        /// How tall its row is, and while it only waits.
        var strip: CGFloat, slim: CGFloat
        /// When its row comes in, when it starts to be paid, and when it has been.
        var at: Double, pays: Double, done: Double
        var cents: Int
        /// The total before it.
        var before: Int
        var kind: Int, loud: Bool
        /// The break it waits through, pending.
        var rest: LyricsFeel.Rest?
    }
    private final class Node {
        let row = CALayer(), foot = CALayer(), text: PhoneText, words: CALayer, tile = CALayer(), hue: CALayer, amount: RollingFigures, pending: CALayer, paid: CALayer, rule: CALayer
        var dots: LyricsCountIn?
        init(text: PhoneText, words: CALayer, hue: CALayer, amount: RollingFigures, pending: CALayer, paid: CALayer, rule: CALayer) {
            self.text = text; self.words = words; self.hue = hue; self.amount = amount; self.pending = pending; self.paid = paid; self.rule = rule
        }
    }

    private var payments: [Payment] = [], starts: [Double] = [], paying: [Double] = []
    /// The total, every time it changes: a word at a time, and over and over while a note is held.
    private var ticks: [(at: Double, cents: Int)] = [], tickAt: [Double] = []
    private var deck: PhoneDeck<Node>!
    private var pages: PhonePages?
    /// A point on the phone, here.
    private var pt: CGFloat = 1
    private var small: CGFloat = 1, area = CGRect.zero, tile: CGFloat = 0, under = false
    private let stage = CALayer(), sheet = CALayer(), clip = CALayer(), list = CALayer(), edge = CAGradientLayer()
    private var face: FigureFace!, total: RollingFigures!, count: PhoneFigures!
    private var card: SongCard!, activity: ActivityBars!
    private var groups: [CALayer] = [], ready: [CALayer] = [], receipt: CALayer?, tint = -1, counted = -1
    /// How much of the page the receipt takes.
    private var receiptTall: CGFloat = 0

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let s = c.safe, still = c.reduceMotion
        small = min(max(c.typeScale, 0.8), 1.25)
        // A phone's page, in its own points: a card 1.586 : 1, two tiles and the list. Side by side they are a half-width column
        // and a full-width list; upright they stand as they do on a phone; over two displays the card's page is on one, the list on the other.
        let gap: CGFloat = 8, under: CGFloat = 18, cardShape: CGFloat = 1.586, stacked = s.height > 1.25 * s.width
        var cardBox = CGRect.zero, balance = CGRect.zero, bars = CGRect.zero
        if c.isWide || stacked {
            let tiles: CGFloat = 90, head = 363 / cardShape + under + tiles
            pt = stacked ? min(s.width / 363, s.height / (head + 260)) : min(s.height / head, s.width * 0.46 / 363)
            let w = 363 * pt, h = head * pt, x = stacked ? s.midX - w / 2 : s.minX + s.width * 0.25 - w / 2, top = stacked ? s.maxY : s.midY + h / 2
            cardBox = CGRect(x: x, y: top - w / cardShape, width: w, height: w / cardShape)
            balance = CGRect(x: x, y: top - h, width: (w - gap * pt) / 2, height: tiles * pt)
            bars = CGRect(x: balance.maxX + gap * pt, y: balance.minY, width: balance.width, height: balance.height)
            let wide = min(500 * pt, s.width * 0.46)
            area = stacked ? CGRect(x: x, y: s.minY, width: w, height: top - h - 12 * pt - s.minY) : CGRect(x: s.maxX - s.width * 0.25 - wide / 2, y: top - h, width: wide, height: h)
        } else {
            pt = min(s.height / 330, s.width / 549)
            let left = 168 * pt, right = min(s.width - left - gap * pt, 450 * pt), h = min(s.height, 372 * pt), x = s.midX - (left + gap * pt + right) / 2, top = s.midY + h / 2
            cardBox = CGRect(x: x, y: top - left / cardShape, width: left, height: left / cardShape)
            balance = CGRect(x: x, y: cardBox.minY - (under - 6 + 88) * pt, width: left, height: 88 * pt)
            bars = CGRect(x: x, y: top - h, width: left, height: balance.minY - gap * pt - (top - h))
            area = CGRect(x: x + left + gap * pt, y: top - h, width: right, height: h)
        }
        let p = pt
        tile = 38 * p * small
        // Large type needs the whole width: the amount moves down beside the name.
        self.under = c.typeScale > 1.2
        face = FigureFace(size: 17 * p * small, weight: .regular, scale: c.scale, most: 1.18)

        // What every line costs.
        var sum = 0, kind = Int(c.seed / 7 % UInt64(Self.kinds.count)), known: [String: (kind: Int, cents: Int)] = [:]
        let rests = Dictionary(feel.rests.compactMap { r in r.next.map { ($0, r) } }, uniquingKeysWith: { a, _ in a }), em = (c.isWide ? 29 : 26) * p * c.typeScale
        for (i, line) in track.lines.enumerated() {
            let voices = feel.voices[i], loud = feel.chorus[i]
            var r = LyricsSeed(LyricsSeed.of(line.text), 0), cents = 0
            // The chorus is a payment that comes back: the same thing for the same money.
            if loud, let k = known[line.text.lowercased()] { kind = k.kind; cents = k.cents } else {
                let hue = Self.kinds[kind].hue
                kind = (kind + 1 + Int(r.next() * Double(Self.kinds.count - 1))) % Self.kinds.count
                while Self.kinds[kind].hue == hue { kind = (kind + 1) % Self.kinds.count }
                let k = Self.kinds[kind], low = k.low / 100, high = k.high / 100, end = [0, 0, 50, 95, 99, 25, 40, 75, 80, 60][Int(r.next() * 10)]
                let extra = voices.reduce(0) { $0 + $1.held * min($1.end - $1.start, 6) * 3 }
                cents = (Int(low + (high - low) * pow(r.next(), 1.6)) + Int(extra)) * 100 + end
                known[line.text.lowercased()] = (kind, cents)
            }
            let price = keep(cents, line.text)
            // Held letters only breathe here. One row, or two at most, as a title has, where a little less size does it.
            let quiet = voices.map { LyricsFeel.Voice(start: $0.start, end: $0.end, held: $0.held * 0.5) }, room = area.width - 16 * p - tile - 13.5 * p - 16 * p - (self.under ? 0 : price)
            func set(_ k: CGFloat) -> PhoneText { PhoneText(line, voices: quiet, em: em * k * (loud ? 1.10 : 1), weight: loud ? .bold : .semibold, width: room, height: area.height * 0.44) }
            var text = set(1)
            if text.rows == 2, case let less = set(0.90), less.rows == 1 { text = less }
            if text.rows > 2, let less = [0.93, 0.86, 0.80].lazy.map({ set($0) }).first(where: { $0.rows <= 2 }) { text = less }
            text.spread = 0.10
            let below = gapUnder(text), strip = 28 * p + max(capTop(text, last: true) + below, tile), slim = 28 * p + max(capTop(text, last: false) + below, tile), rest = rests[i]
            let pays = max(line.start - 0.20, i > 0 ? track.lines[i - 1].start + 0.05 : 0)
            let at = rest.map { min(max($0.start + 0.9, (payments.last?.at ?? 0) + 0.05), pays) } ?? pays, done = max(voices.last?.end ?? line.end, line.words.last?.end ?? line.end)
            payments.append(Payment(text: text, line: line, strip: strip, slim: rest == nil ? strip : slim, at: at, pays: pays, done: done, cents: cents, before: sum, kind: kind, loud: loud, rest: rest))
            starts.append(at); paying.append(pays)
            meter(voices, cents, sum)
            sum += cents
        }
        tickAt = ticks.map(\.at)
        if still { pages = PhonePages(advance: payments.map(\.strip), full: payments.map(\.strip), room: area.height) }

        // The symbols are drawn now, not as their rows come in.
        ready = Set(payments.map(\.kind)).map { mark($0) } + [PhoneKit.symbol("repeat", box: 11 * p * small, color: Self.faint, scale: c.scale)]

        // The song's card, what it has come to, and when it was spent.
        card = SongCard(cardBox, pt: p, context: c, small: min(small, 1.1), scale: cardBox.width / (168 * p), hues: Self.hues)
        let little = min(small, 1.1), secondary = Self.second
        let box = put(balance), first = payments[0].line.start, last = payments.last!.done
        write("Spent tonight", 13, .regular, Self.label, x: 16, base: 24, in: box, small: little, width: balance.width - 32 * p)
        total = RollingFigures(FigureFace(size: 32 * p, weight: .bold, scale: c.scale, fits: Self.money(sum), in: balance.width - 32 * p), fromRight: false, still: still)
        total.layer.position = CGPoint(x: 16 * p - total.face.size * 0.03, y: balance.height - 55 * p)
        box.addSublayer(total.layer)
        count = PhoneFigures(size: 12 * p * little, weight: .regular, color: secondary, scale: c.scale, fromRight: false, extra: "payments of")
        count.layer.position = CGPoint(x: 16 * p, y: balance.height - 73 * p)
        box.addSublayer(count.layer)
        let chart = put(bars)
        write("Activity", 13, .regular, Self.label, x: 16, base: 24, in: chart, small: little, width: bars.width - 32 * p)
        activity = ActivityBars(CGRect(x: 16 * p, y: 16 * p, width: bars.width - 32 * p, height: bars.height - 50 * p), pt: p, scale: c.scale, from: first, to: last,
                                payments: payments.map { ($0.pays, $0.cents, Self.hues[Self.kinds[$0.kind].hue], Self.kinds[$0.kind].hue) }, track: Self.track)
        chart.addSublayer(activity.layer)

        // The list: its rows pass under its lower edge, softly.
        sheet.cornerRadius = 26 * p; sheet.cornerCurve = .continuous; sheet.anchorPoint = CGPoint(x: 0, y: 1)
        sheet.position = CGPoint(x: area.minX, y: area.maxY)
        clip.masksToBounds = true; clip.anchorPoint = CGPoint(x: 0, y: 1); clip.position = sheet.position
        edge.anchorPoint = .zero; edge.bounds = CGRect(x: 0, y: 0, width: area.width, height: 46 * p); edge.position = CGPoint(x: 0, y: -area.height)
        edge.startPoint = CGPoint(x: 0.5, y: 0); edge.endPoint = CGPoint(x: 0.5, y: 1); edge.locations = [0.10, 0.45, 1]
        edge.cornerRadius = 26 * p; edge.cornerCurve = .continuous; edge.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        clip.cornerCurve = .continuous
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        list.addSublayer(deck.layer); list.addSublayer(edge); clip.addSublayer(list)
        for l in [card.layer, sheet, clip] { stage.addSublayer(l) }
        stage.insertSublayer(card.glow, at: 0)
        root.addSublayer(stage)
    }

    static func money(_ cents: Int) -> String {
        let d = cents / 100, r = cents % 100
        return "$" + (d >= 1000 ? "\(d / 1000),\(String(format: "%03d", d % 1000))" : "\(d)") + "." + (r < 10 ? "0" : "") + "\(r)"
    }

    private func mark(_ kind: Int) -> CALayer { PhoneKit.symbol(Self.kinds[kind].symbol, box: tile * 0.56, color: RGBA(1, 1, 1), scale: context.scale) }

    /// The room an amount keeps beside the words, at its largest. Words set from the right share one edge.
    private func keep(_ cents: Int, _ text: String) -> CGFloat { max(face.width(Self.money(cents)), PhoneText.isRTL(text) ? face.width("$88.88") : 0) * 1.18 + 7 * pt }

    /// From the words' foot to the grey line's: clear of what hangs under large type, and of an amount beside it.
    private func gapUnder(_ t: PhoneText) -> CGFloat { max(9 * pt, 0.24 * t.em + 3.5 * pt) + (8.5 + (under ? 3.6 : 0)) * pt * small }

    /// From the row's upper inset to the foot of the text's first row, or of its last.
    private func capTop(_ t: PhoneText, last: Bool) -> CGFloat { t.em * 0.705 + 1 * pt + (last ? CGFloat(t.rows - 1) * t.em * 1.2 : 0) }

    /// How the words of one line run the total up: each adds its part as it's sung, a held one again and again.
    private func meter(_ voices: [LyricsFeel.Voice], _ cents: Int, _ before: Int) {
        let parts = voices.map { max($0.end - $0.start, 0.05) * (1 + 1.4 * $0.held) }, all = max(parts.reduce(0, +), 0.01)
        var run = 0.0
        for (v, part) in zip(voices, parts) {
            let steps = v.held > 0.12 ? max(Int(min((v.end - v.start) / 0.30, 400)), 1) : 1       // (a broken file can hold one for years)
            for k in 0..<steps {
                run += part / Double(steps)
                let at = v.start + (v.end - v.start) * Double(k) / Double(steps), value = before + min(Int((Double(cents) * run / all).rounded()), cents)
                // Two in the same instant are one.
                if let l = ticks.last, at - l.at < 0.11, l.cents > before { ticks[ticks.count - 1].cents = value } else { ticks.append((max(at, (ticks.last?.at ?? -1) + 0.02), value)) }
            }
        }
        if !ticks.isEmpty { ticks[ticks.count - 1].cents = before + cents }
    }

    /// One of the page's tiles.
    private func put(_ r: CGRect) -> CALayer {
        let l = PhoneKit.box(r.size, radius: 26 * pt, color: Self.group)
        l.position = CGPoint(x: r.midX, y: r.midY)
        stage.addSublayer(l); groups.append(l)
        return l
    }

    /// Small type with its foot `base` points under the top of `box`, from `x` points in, or up to `right`. Returns its width.
    @discardableResult
    private func write(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: RGBA, x: CGFloat, base: CGFloat, in box: CALayer, small: CGFloat, right: Bool = false, top: CGFloat? = nil, width: CGFloat = .infinity) -> CGFloat {
        let l = PhoneKit.label(s, size: size * pt * small, weight: weight, color: color, scale: context.scale, width: width)
        let foot = (l as? CAShapeLayer).map { -$0.bounds.minY } ?? l.bounds.height * 0.2, w = l.bounds.width
        l.position = CGPoint(x: right ? x * pt - w / 2 : x * pt + w / 2, y: (top ?? box.bounds.height) - base * pt - foot + l.bounds.height / 2)
        box.addSublayer(l)
        return w
    }

    /// A row, drawn down from its upper left corner.
    private func make(_ i: Int) -> (Node, CALayer) {
        let p = payments[i], c = context, u = pt, kind = Self.kinds[p.kind], left = 16 * u + tile + 13.5 * u, right = area.width - 16 * u, top = -14 * u
        let holder = CALayer(), dark = PhoneKit.box(CGSize(width: tile, height: tile), radius: 8.5 * u * small, color: Self.idle), hue = PhoneKit.box(dark.bounds.size, radius: 8.5 * u * small, color: Self.hues[kind.hue])
        let words = p.text.build(color: Self.label, scale: c.scale), first = top - capTop(p.text, last: false), foot = top - capTop(p.text, last: true) - gapUnder(p.text)
        words.position = CGPoint(x: PhoneText.isRTL(p.line.text) ? right - (under ? 0 : keep(p.cents, p.line.text)) - p.text.size.width : left, y: top - 1 * u + 0.245 * p.text.em - p.text.size.height)
        let pending = CALayer(), paid = CALayer(), amount = RollingFigures(face, fromRight: true, still: c.reduceMotion)
        write("Pending", 12, .regular, Self.second, x: left / u, base: 0, in: pending, small: small, top: 0)
        write("\(kind.name), \(PhoneKit.clock(p.line.start, seed: c.seed))", 12, .regular, Self.second, x: left / u, base: 0, in: paid, small: small, top: 0, width: right - left - (under ? 90 * u : 0))
        for l in [pending, paid] { l.position = CGPoint(x: 0, y: foot) }
        amount.layer.position = CGPoint(x: right, y: under ? foot : first)
        // Under every row but the last there's a line, from the words on.
        let rule = CALayer(), thin = max(0.4 * u, 1 / c.scale)
        rule.anchorPoint = .zero
        rule.frame = CGRect(x: left, y: pages == nil ? -p.strip : -thin, width: right - left, height: thin)
        rule.backgroundColor = Self.hairline.cg
        let node = Node(text: p.text, words: words, hue: hue, amount: amount, pending: pending, paid: paid, rule: rule)
        node.tile.position = CGPoint(x: 16 * u + tile / 2, y: top - tile / 2)
        for l in [dark, hue, mark(p.kind)] { l.position = .zero; node.tile.addSublayer(l) }
        for l in [pending, paid] { node.foot.addSublayer(l) }
        (pages == nil ? node.foot : node.row).addSublayer(rule)
        for l in [node.tile, words, amount.layer, node.foot] { node.row.addSublayer(l) }
        // The chorus is a standing payment, and marked as one.
        if p.loud, !under {
            let chip = PhoneKit.box(CGSize(width: 26 * u * small, height: 17 * u * small), radius: 5 * u * small, color: RGBA(1, 1, 1, 0.12)), mark = PhoneKit.symbol("repeat", box: 11 * u * small, color: Self.faint, scale: c.scale)
            mark.position = CGPoint(x: chip.bounds.midX, y: chip.bounds.midY)
            chip.addSublayer(mark)
            chip.position = CGPoint(x: right - chip.bounds.width / 2, y: first - (9 + 5) * u * small)
            node.row.addSublayer(chip)
        }
        if p.rest != nil {
            let r = p.text.em * 0.19, d = LyricsCountIn(radius: r, color: Self.label, track: RGBA(1, 1, 1, 0.24), scale: c.scale, still: c.reduceMotion)
            d.layer.position = CGPoint(x: left + 4.6 * r, y: first + p.text.em * 0.30)
            node.row.addSublayer(d.layer)
            node.dots = d
        }
        holder.addSublayer(node.row)
        return (node, holder)
    }

    private func swell(_ i: Int, _ t: Double) -> Double { feel.voices[i].reduce(0) { max($0, $1.swell(t)) } }

    /// A pending row is one line tall: it opens for the words as they come.
    private func height(_ i: Int, _ t: Double) -> CGFloat {
        let p = payments[i], x = t - p.pays + 0.12
        if context.reduceMotion { return x < 0.12 ? p.slim : p.strip }
        return p.slim == p.strip || x > 2.5 ? p.strip : p.slim + (p.strip - p.slim) * CGFloat(LyricsEase.spring(x, response: 0.42, damping: 0.90))
    }

    private func land(_ i: Int, _ t: Double) -> Double {
        let x = t - payments[i].at
        return i == 0 || x > 2.5 ? 1 : payments[i].loud ? LyricsEase.spring(x, response: 0.44, damping: 0.74) : LyricsEase.spring(x, response: 0.50, damping: 0.86)
    }

    override func render(at t: Double) {
        guard !payments.isEmpty else { return }
        let c = context, u = pt, still = c.reduceMotion, n = started(starts, t), now = n - 1, lift = feel.lift(at: t), calm = feel.calm(at: t)
        stage.fade(PhoneKit.arrival(t, first: track.lines[0].start))

        // Where the total stands, and how far its figures have turned.
        let k = started(tickAt, t) - 1, turn = k < 0 ? 1 : LyricsEase.clamp((t - ticks[k].at) / min(0.46, (k + 1 < ticks.count ? ticks[k + 1].at - ticks[k].at : 1) * 0.96))
        let to = k < 0 ? 0 : ticks[k].cents, from = k < 1 ? 0 : ticks[k - 1].cents
        total.set(from, to, turn)
        let made = started(paying, t)
        if made != counted { counted = made; count.set(made == 1 ? "1 payment" : "\(made) payments") }
        activity.pose(t, from: from, to: to, turn: LyricsEase.outCubic(turn))
        card.pose(t, lift: lift, calm: calm, starts: paying, hues: { Self.kinds[self.payments[$0].kind].hue }, swell: made > 0 ? swell(made - 1, t) : 0)

        // In the chorus the page takes on some of the card.
        let level = Int((lift * 16).rounded())
        if level != tint {
            tint = level
            let g = Self.group.mixed(card.tint, Double(level) / 16 * 0.20)
            for l in groups + [sheet] { l.backgroundColor = g.cg }
            edge.colors = [g.cg, RGBA(g.r, g.g, g.b, 0.72).cg, RGBA(g.r, g.g, g.b, 0).cg]
        }

        // Every payment that comes in pushes the ones before it down.
        var tops: [CGFloat] = [], y: CGFloat = 0, seen = n
        if let pages {
            while seen > 0, pages.page[seen - 1] >= pages.page[now] - 1 { seen -= 1; tops.append(pages.offset[seen]) }
            y = area.height
        } else {
            while seen > 0, y < area.height { seen -= 1; let h = height(seen, t), k = CGFloat(land(seen, t)); tops.append(y - h * (1 - k)); y += h * k }
        }
        deck.show(seen..<max(n, seen))
        // (After one payment or two the sheet grows for the receipt, or its total would be cut off.)
        let away = showReceipt(t), long = min(y, area.height), tall = long + max(receiptTall - long, 0) * CGFloat(away)
        // A plain edge does while only rows pass it, just inside the corners; a whole page needs them round.
        let round = receipt == nil ? 0 : 26 * u, short = receipt == nil ? 4 * u : 0, window = CGRect(x: 0, y: short - tall, width: area.width, height: max(tall - short, 0))
        sheet.isHidden = n == 0; clip.isHidden = n == 0
        if sheet.bounds.height != tall { sheet.bounds = CGRect(x: 0, y: 0, width: area.width, height: tall) }
        if clip.bounds != window { clip.bounds = window; clip.cornerRadius = round }
        edge.fade(pages == nil ? Double((y - area.height - 2 * u) / (7 * u)) : 0)
        for (i, e) in deck.nodes {
            let p = payments[i], node = e.node
            // It comes into view as it comes down, not cut off by the edge.
            var shade = still || i == 0 ? LyricsEase.ramp(t, from: p.at, 0.25) : LyricsEase.smooth((land(i, t) - 0.30) / 0.50)
            if let pages {
                if i > 0, pages.offset[i] == 0 { shade = LyricsEase.ramp(t, from: p.at + 0.12, 0.2) }
                if let next = pages.page.firstIndex(of: pages.page[i] + 1) { shade *= 1 - LyricsEase.ramp(t, from: payments[next].at, 0.14) }
            }
            e.layer.fade(shade)
            guard shade > 0 else { continue }
            node.row.put(CGPoint(x: 0, y: -tops[n - 1 - i]))
            if p.slim != p.strip { let up = p.strip - height(i, t); node.foot.put(CGPoint(x: 0, y: up)) }
            p.text.pose(t, .light, still: still)
            // It's pending until it has been sung.
            let paid = LyricsEase.smooth(LyricsEase.ramp(t, from: p.done, 0.3)), past = i < now ? LyricsEase.smooth(LyricsEase.ramp(t, from: payments[i + 1].at, 0.45)) : 0
            let begun = p.rest == nil ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: p.pays, 0.25))
            node.words.fade((p.rest == nil ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: p.pays + 0.06, 0.18))) * (1 - 0.26 * past)); node.pending.fade(1 - paid); node.paid.fade(paid)
            node.hue.fade(begun); node.amount.layer.fade(begun * (1 - 0.30 * past))
            node.dots?.pose(p.rest, at: t, after: 1.0, presence: 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: p.pays - 0.12, 0.2)))
            node.rule.fade(pages.map { $0.offset[i] > 0 ? 1 : 0 } ?? (i > 0 ? 1 : 0))
            // A held note: the amount runs up, and grows as it does.
            node.amount.set(min(max(from - p.before, 0), p.cents), min(max(to - p.before, 0), p.cents), i < now ? 1 : turn)
            let big = still ? 1 : 1 + 0.18 * CGFloat(swell(i, t))
            node.amount.layer.size(big, big)
        }
        list.fade(still ? 1 - away * 2 : 1 - 0.6 * away); list.isHidden = away >= 1
        list.put(CGPoint(x: still ? 0 : -0.30 * area.width * CGFloat(away), y: 0))
    }

    /// After the last line the list gives way to the whole evening's receipt, pushed in from the right. Returns how far it has.
    private func showReceipt(_ t: Double) -> Double {
        guard let r = feel.rest(at: t), r.isLast, t - r.start > 0.6 else { receipt?.removeFromSuperlayer(); receipt = nil; return 0 }
        // It's made while nothing moves, a moment before it's needed.
        let sheet = receipt ?? print()
        if receipt == nil { receipt = sheet; clip.addSublayer(sheet) }
        let x = max(t - r.start - 1.4, 0), still = context.reduceMotion, k = still ? LyricsEase.smooth(x / 0.6) : min(LyricsEase.spring(x, response: 0.55, damping: 0.92), 1)
        sheet.fade(still ? k * 2 - 1 : x > 0 ? 1 : 0)
        sheet.put(CGPoint(x: still ? 0 : area.width * CGFloat(1 - k), y: 0))
        return k
    }

    private func print() -> CALayer {
        let u = pt, k = small, w = area.width / u, h = area.height / u, out = CALayer(), n = payments.count, pitch = 27 * k
        // A page of its own, over the list it pushes away.
        let page = PhoneKit.box(area.size, radius: 26 * u, color: Self.group)
        page.position = CGPoint(x: area.width / 2, y: -area.height / 2)
        out.addSublayer(page)
        func line(_ y: CGFloat) {
            let l = CALayer(); l.anchorPoint = .zero
            l.frame = CGRect(x: 16 * u, y: -y * u, width: (w - 32) * u, height: max(0.4 * u, 1 / context.scale)); l.backgroundColor = Self.hairline.cg
            out.addSublayer(l)
        }
        func row(_ a: String, _ b: String, _ weight: NSFont.Weight, _ color: RGBA, _ base: CGFloat, size: CGFloat = 15) {
            let right = write(b, size, weight, color, x: w - 16, base: base, in: out, small: k, right: true, top: 0)
            write(a, size, weight, color, x: 16, base: base, in: out, small: k, top: 0, width: (w - 32 - 14) * u - right)
        }
        let head = 14 + 42 * k, foot = 42 * k
        write("Status: Paid", 17, .semibold, Self.label, x: 16, base: 14 + 13 * k, in: out, small: k, top: 0)
        write("Tonight, \(PhoneKit.clock(payments[n - 1].line.start, seed: context.seed))", 12, .regular, Self.second, x: 16, base: 14 + 31 * k, in: out, small: k, top: 0)
        line(head)
        // As many of the last lines as fit; the ones before them in one row.
        let fit = max(Int((h - head - foot - 10) / pitch), 1), shown = n <= fit ? n : max(fit - 1, 1)
        var y = head + 7 + pitch * 0.68
        if n > shown { row("\(n - shown) earlier", Self.money(payments[n - shown].before), .regular, Self.second, y); y += pitch }
        for p in payments[(n - shown)..<n] { row(p.line.text, Self.money(p.cents), .regular, Self.label, y); y += pitch }
        y += 7 - pitch * 0.68; line(y)
        row("Total", Self.money(payments[n - 1].before + payments[n - 1].cents), .semibold, Self.label, y + 26 * k, size: 17)
        receiptTall = min((y + foot) * u, area.height)
        return out
    }
}

// MARK: - The card

/// The song's own card: a mesh of its cover's colours, which every payment tints with the colour of what it went on.
private final class SongCard {
    let layer = CALayer(), glow = CALayer()
    /// The card's colour, to lend to the page.
    let tint: RGBA
    private let blooms: [CALayer], size: CGSize, seed: UInt64, still: Bool, over: Bool
    private let marks: [CGImage?]
    private var shown: [Int], turns: [Double]

    init(_ r: CGRect, pt: CGFloat, context c: LyricSceneContext, small: CGFloat, scale k: CGFloat, hues: [RGBA]) {
        size = r.size; seed = c.seed; still = c.reduceMotion; over = c.overDesktop
        let grid = Self.colours(c), wave = Double(c.seed % 628) / 100, shape = Double(r.width / r.height)
        // Between the colours it bends, so no edge of the grid shows.
        func mesh(_ x: Double, _ y: Double) -> RGBA {
            let a = x + 0.10 * sin(y * 4.4 + wave), b = y + 0.13 * sin(x * 3.8 + wave * 1.7)
            let fx = min(max(a * 4 - 0.5, 0), 2.999), fy = min(max(b * 3 - 0.5, 0), 1.999), i = Int(fx), j = Int(fy), u = LyricsEase.smooth(fx - Double(i)), v = LyricsEase.smooth(fy - Double(j))
            return grid[j * 4 + i].mixed(grid[j * 4 + i + 1], u).mixed(grid[j * 4 + 4 + i].mixed(grid[j * 4 + 5 + i], u), v)
        }
        let sum = grid.reduce(RGBA(0, 0, 0)) { RGBA($0.r + $1.r / 12, $0.g + $1.g / 12, $0.b + $1.b / 12) }, top = max(sum.r, sum.g, sum.b, 0.01)
        tint = RGBA(sum.r / top, sum.g / top, sum.b / top)
        let radius = 10 * pt * k * 0.75
        layer.bounds = CGRect(origin: .zero, size: r.size); layer.position = CGPoint(x: r.midX, y: r.midY)
        layer.cornerRadius = radius; layer.cornerCurve = .continuous; layer.masksToBounds = true
        let base = CALayer()
        base.frame = layer.bounds
        base.contents = Self.bake(224, 141) { x, y in mesh(x, y) }
        layer.addSublayer(base)
        // The light the card throws on what's behind it, in its own colours.
        let reach = 0.13, tall = reach * shape
        glow.bounds = CGRect(x: 0, y: 0, width: r.width * CGFloat(1 + 2 * reach), height: r.height * CGFloat(1 + 2 * tall))
        glow.position = CGPoint(x: r.midX, y: r.midY - 5 * pt * k)
        glow.contents = Self.bake(96, 72) { x, y in
            let a = x * (1 + 2 * reach) - reach, b = y * (1 + 2 * tall) - tall, dx = max(abs(a - 0.5) - 0.44, 0), dy = max(abs(b - 0.5) - 0.42, 0) / shape
            let m = mesh(min(max(a, 0), 1), min(max(b, 0), 1)), f = 1 - min((dx * dx + dy * dy).squareRoot() / (reach + 0.05), 1)
            return RGBA(m.r, m.g, m.b, f * f * (3 - 2 * f))
        }
        blooms = (0..<6).map { _ in let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: r.width * 1.05, height: r.width * 1.05); l.isHidden = true; return l }
        shown = [Int](repeating: -1, count: 6); turns = [Double](repeating: 0, count: 6)
        // Paler outwards, so two colours meet in light and not in mud.
        marks = hues.map { hue in Self.bake(144, 144) { x, y in
            let d = min(((x - 0.5) * (x - 0.5) + (y - 0.5) * (y - 0.5)).squareRoot() * 2, 1), c = hue.mixed(.white, 0.55 * LyricsEase.smooth(d * 1.1)), f = 1 - d
            return RGBA(c.r, c.g, c.b, f * f * (3 - 2 * f))
        } }
        for b in blooms { layer.addSublayer(b) }
        // Whose card it is.
        let low = mesh(0.2, 0.12), light = 0.2126 * low.r + 0.7152 * low.g + 0.0722 * low.b > 0.60, ink = light ? RGBA(0, 0, 0, 0.82) : RGBA(1, 1, 1)
        let inset = 13 * pt * k * 0.85, wide = r.width - 2 * inset, type = min(k, 1.5) * 0.85 * small
        func name(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ color: RGBA, _ base: CGFloat) {
            guard !s.isEmpty else { return }
            let l = PhoneKit.label(s, size: size * pt * type, weight: w, color: color, scale: c.scale, width: wide), foot = (l as? CAShapeLayer).map { -$0.bounds.minY } ?? l.bounds.height * 0.2
            l.position = CGPoint(x: inset + l.bounds.width / 2, y: base - foot + l.bounds.height / 2)
            layer.addSublayer(l)
        }
        name(c.artist, 12, .regular, RGBA(ink.r, ink.g, ink.b, ink.a * 0.78), inset)
        name(c.title, 14, .semibold, ink, inset + 16 * pt * type)
        let line = CALayer()
        line.frame = layer.bounds; line.cornerRadius = radius; line.cornerCurve = .continuous
        line.borderWidth = max(0.5 * pt, 1 / c.scale); line.borderColor = RGBA(1, 1, 1, 0.26).cg
        layer.addSublayer(line)
    }

    func pose(_ t: Double, lift: Double, calm: Double, starts: [Double], hues: (Int) -> Int, swell: Double) {
        glow.fade((0.30 + 0.32 * lift + 0.10 * swell) * (over ? 0.6 : 1))
        if !still { glow.size(1 + 0.05 * CGFloat(lift), 1 + 0.05 * CGFloat(lift)) }
        let n = started(starts, t)
        for k in 0..<6 {
            // The payment this one shows: the latest whose turn it was.
            let i = n - 1 - (((n - 1 - k) % 6) + 6) % 6
            guard i >= 0 else { blooms[k].fade(0); continue }
            // Each one after it takes some of it away.
            var a = LyricsEase.smooth((t - starts[i]) / 1.1)
            for (d, less) in [0.18, 0.34, 0.50, 1].enumerated() where i + d + 1 < n { a *= 1 - less * LyricsEase.smooth((t - starts[i + d + 1]) / 1.3) }
            // Going, it draws in more than it thins: half a colour over another is mud.
            blooms[k].fade(LyricsEase.outCubic(a * 0.9) * (1 - 0.12 * calm))
            guard a > 0 else { continue }
            if shown[k] != i { shown[k] = i; blooms[k].contents = marks[hues(i)]; var r = LyricsSeed(seed, i + 11); turns[k] = Double(i) * 2.4 + r.next() }
            // It grows out of its place, and wanders; never over the name.
            let turn = turns[k], grow = still ? 1 : 0.55 + 0.45 * LyricsEase.spring(t - starts[i], response: 1.3, damping: 0.95), big = CGFloat(grow * (0.55 + 0.45 * a) * (1 + 0.12 * lift + (i == n - 1 ? 0.30 * swell : 0)))
            let drift = still ? 0 : 0.035 * sin((t * 15).rounded() / 15 * 0.35 + turn)
            blooms[k].put(CGPoint(x: size.width * CGFloat(0.58 + 0.36 * cos(turn) + drift), y: size.height * CGFloat(0.66 + 0.32 * sin(turn) + drift)))
            blooms[k].size(big, big)
        }
    }

    /// Twelve colours, four by three, from below: the cover's own, where they are on it, at their most vivid.
    private static func colours(_ c: LyricSceneContext) -> [RGBA] {
        if let art = c.artwork {
            let w = 48, h = 36
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let drawn = px.withUnsafeMutableBytes { b -> Bool in
                guard let g = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                let k = max(CGFloat(w) / CGFloat(art.width), CGFloat(h) / CGFloat(art.height)), s = CGSize(width: CGFloat(art.width) * k, height: CGFloat(art.height) * k)
                g.interpolationQuality = .high
                g.draw(art, in: CGRect(x: (CGFloat(w) - s.width) / 2, y: (CGFloat(h) - s.height) / 2, width: s.width, height: s.height))
                return true
            }
            if drawn {
                return (0..<12).map { k in
                    let cx = k % 4, cy = 2 - k / 4
                    var r = 0.0, g = 0.0, b = 0.0, all = 0.0
                    for y in cy * 12..<cy * 12 + 12 { for x in cx * 12..<cx * 12 + 12 {
                        let i = (y * w + x) * 4, p = (Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255), chroma = max(p.0, p.1, p.2) - min(p.0, p.1, p.2), m = 0.10 + chroma
                        r += p.0 * m; g += p.1 * m; b += p.2 * m; all += m
                    } }
                    return vivid(RGBA(r / all, g / all, b / all))
                }
            }
        }
        // Without the cover, its palette, or the two colours the words have.
        let a = c.colors.highlight, b = c.colors.accent ?? a.mixed(RGBA(0.45, 0.40, 1), 0.45)
        let from = c.palette.isEmpty ? [a, b, a.mixed(.black, 0.35), b.mixed(.white, 0.30)] : c.palette.map(vivid)
        var r = LyricsSeed(c.seed, 3)
        return (0..<12).map { k in from[(k + k / 4 + Int(r.next() * 2)) % from.count] }
    }

    private static func vivid(_ c: RGBA) -> RGBA {
        let top = max(c.r, c.g, c.b, 0.001), low = min(c.r, c.g, c.b), s = (top - low) / top, more = s < 0.05 ? 1 : min(1 / s, 1.25), bright = 0.26 + 0.74 * pow(top, 0.75)
        func f(_ x: Double) -> Double { min(max((1 - (1 - x / top) * more) * bright, 0), 1) }
        return RGBA(f(c.r), f(c.g), f(c.b))
    }

    /// A small picture from a function of its place (0…1, y up), with a grain finer than one step of colour so that it shows no bands.
    private static func bake(_ w: Int, _ h: Int, _ f: (Double, Double) -> RGBA) -> CGImage? {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let c = f((Double(x) + 0.5) / Double(w), 1 - (Double(y) + 0.5) / Double(h)), i = (y * w + x) * 4
            let grain = Double((UInt32(truncatingIfNeeded: x &* 73_856_093 ^ y &* 19_349_663) &* 2_654_435_761) >> 24) / 256, a = min(UInt8(min(max(c.a, 0), 1) * 254.99 + (c.a >= 1 ? 0.01 : grain * min(c.a * 40, 1))), 255)
            func step(_ v: Double) -> UInt8 { min(UInt8(min(max(v * c.a, 0), 1) * 254 + grain * min(c.a * 40, 1)), a) }
            px[i] = step(c.r); px[i + 1] = step(c.g); px[i + 2] = step(c.b); px[i + 3] = c.a >= 1 ? 255 : a
        } }
        return px.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() }
    }
}

// MARK: - The bars

/// The song in twelve stretches: a bar for each, as tall as what was spent in it, in the colours of what it went on.
private final class ActivityBars {
    let layer = CALayer()
    private typealias Spent = (at: Double, cents: Int, color: RGBA, sort: Int)
    private let fills: [CAGradientLayer], place: [CGRect], bucket: [Int], payments: [Spent], before: [Int], highest: Double, starts: [Double]
    private var shown: [Int], last = (-1, -1.0)

    init(_ r: CGRect, pt: CGFloat, scale: CGFloat, from: Double, to: Double, payments p: [(Double, Int, RGBA, Int)], track: RGBA) {
        let step = (r.width + 6.9 * pt) / 12, wide = step - 6.9 * pt, path = CGMutablePath(), round = min(wide * 0.5, 2.4 * pt)
        let place = (0..<12).map { CGRect(x: r.minX + CGFloat($0) * step, y: r.minY, width: wide, height: max(r.height, 4 * pt)) }
        for b in place { path.addRoundedRect(in: b, cornerWidth: round, cornerHeight: round) }
        layer.addSublayer(PhoneKit.shape(path, fill: track, scale: scale))
        fills = place.map { b in
            let l = CAGradientLayer()
            l.anchorPoint = .zero; l.position = b.origin; l.cornerRadius = round; l.isHidden = true
            l.startPoint = CGPoint(x: 0.5, y: 0); l.endPoint = CGPoint(x: 0.5, y: 1)
            return l
        }
        for l in fills { layer.addSublayer(l) }
        self.place = place
        payments = p.map { ($0.0, $0.1, $0.2, $0.3) }
        starts = p.map(\.0)
        let b = p.map { min(max(Int(($0.0 - from) / max(to - from, 1) * 12), 0), 11) }
        bucket = b
        var sum = 0, each = [Int](repeating: 0, count: 12), was: [Int] = []
        for (i, x) in p.enumerated() { was.append(sum); sum += x.1; each[b[i]] += x.1 }
        before = was; highest = Double(max(each.max() ?? 1, 1))
        shown = [Int](repeating: -1, count: 12)
    }

    func pose(_ t: Double, from: Int, to: Int, turn: Double) {
        let n = started(starts, t), now = Double(from) + Double(to - from) * turn
        guard last != (n, now) else { return }
        last = (n, now)
        for k in 0..<12 {
            // What has been spent in this stretch, by sort, the first at the foot.
            var parts: [(color: RGBA, sort: Int, cents: Double)] = [], key = 0
            for i in 0..<n where bucket[i] == k {
                let c = min(max(now - Double(before[i]), 0), Double(payments[i].cents))
                key = key &* 31 &+ Int(c)
                if let j = parts.firstIndex(where: { $0.sort == payments[i].sort }) { parts[j].cents += c } else if c > 0 { parts.append((payments[i].color, payments[i].sort, c)) }
            }
            guard key != shown[k] else { continue }
            shown[k] = key
            let l = fills[k], all = parts.reduce(0) { $0 + $1.cents }
            l.isHidden = all <= 0
            guard all > 0 else { continue }
            l.bounds = CGRect(x: 0, y: 0, width: place[k].width, height: max(place[k].height * CGFloat(pow(all / highest, 0.65)), place[k].width))
            var colors: [CGColor] = [], stops: [NSNumber] = [], at = 0.0
            for q in parts { let w = q.cents / all; colors += [q.color.cg, q.color.cg]; stops += [NSNumber(value: at + w * 0.25), NSNumber(value: at + w * 0.75)]; at += w }
            l.colors = colors; l.locations = stops
        }
    }
}

// MARK: - The figures

/// Figures drawn once, sharp and out of focus.
private final class FigureFace {
    let size: CGFloat, digit: CGFloat, spill: CGFloat, foot: CGFloat, height: CGFloat
    fileprivate let glyphs: [Character: (sharp: CGImage?, soft: CGImage?, width: CGFloat)]

    /// As large as `size`, or as `fits` needs to stay inside a width. `most` is how much larger it will ever be shown.
    init(size wanted: CGFloat, weight: NSFont.Weight, scale: CGFloat, most: CGFloat = 1, fits text: String = "", in width: CGFloat = .infinity) {
        let whole = LyricsText.outline(text, font: NSFont.monospacedDigitSystemFont(ofSize: wanted, weight: weight)).width, s = wanted * min(1, width / max(whole, 1))
        let font: CTFont = NSFont.monospacedDigitSystemFont(ofSize: s, weight: weight), out = s * 0.14, low = s * 0.20, tall = s * 1.02
        var g: [Character: (CGImage?, CGImage?, CGFloat)] = [:]
        for c in "0123456789$.," {
            let o = LyricsText.outline(String(c), font: font), box = CGSize(width: o.width + 2 * out, height: tall + 2 * out), k = scale * most, away = box.width * 2
            func draw(_ blur: CGFloat) -> CGImage? {
                PhoneKit.picture(box, blur > 0 ? min(k, 1.5) : k) { x in
                    x.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                    x.translateBy(x: out - (blur > 0 ? away : 0), y: out + low)
                    // Its shadow alone, thrown back onto the picture.
                    if blur > 0 { x.setShadow(offset: CGSize(width: away * min(k, 1.5), height: 0), blur: blur * min(k, 1.5), color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)) }
                    x.addPath(o.path); x.fillPath()
                }
            }
            g[c] = (draw(0), draw(s * 0.13), o.width)
        }
        glyphs = g; size = s; spill = out; foot = low; height = tall
        digit = g["0"]!.2
    }

    func width(_ s: String) -> CGFloat { s.reduce(0) { $0 + (glyphs[$1]?.width ?? 0) } }
}

/// An amount whose figures change one by one: the old one leaves upwards, out of focus, as the new one comes into it.
private final class RollingFigures {
    let layer = CALayer(), face: FigureFace
    private struct Column { var sharp = CALayer(), others: [CALayer] = [], chars: [Character?] = [nil, nil] }
    private var columns: [Column] = [], sign = CALayer()
    private let fromRight: Bool, still: Bool
    private var last = (-1, -1, -1.0)

    init(_ face: FigureFace, fromRight: Bool, still: Bool) {
        self.face = face; self.fromRight = fromRight; self.still = still
        dress(sign, "$", soft: false)
        layer.addSublayer(sign)
    }

    private func dress(_ l: CALayer, _ c: Character, soft: Bool) {
        guard let g = face.glyphs[c] else { return }
        l.anchorPoint = .zero
        l.bounds = CGRect(x: 0, y: 0, width: g.width + 2 * face.spill, height: face.height + 2 * face.spill)
        l.contents = soft ? g.soft : g.sharp
    }

    /// From one amount to another, `turn` of the way (0…1).
    func set(_ from: Int, _ to: Int, _ turn: Double) {
        let turn = from == to ? 1 : turn, from = turn >= 1 ? to : from
        guard last != (from, to, turn) else { return }
        last = (from, to, turn)
        let a = PaymentsLyricScene.money(from), b = PaymentsLyricScene.money(to)
        let old = Array(a.dropFirst().reversed()), new = Array(b.dropFirst().reversed()), n = max(old.count, new.count)
        while columns.count < n { let c = Column(); layer.addSublayer(c.sharp); columns.append(c) }
        let ease = CGFloat(LyricsEase.outCubic(turn)), signs = face.glyphs["$"]!.width, wa = face.width(String(a.dropFirst())), wb = face.width(String(b.dropFirst())), wide = wa + (wb - wa) * ease
        var x = fromRight ? 0 : signs + wide
        sign.put(CGPoint(x: (fromRight ? -wide - signs : 0) - face.spill, y: -face.spill - face.foot))
        for i in columns.indices {
            let from = i < old.count ? old[i] : nil, to = i < new.count ? new[i] : nil, moving = from != to
            x -= (to ?? from).flatMap { face.glyphs[$0]?.width } ?? 0
            let home = CGPoint(x: x - face.spill, y: -face.spill - face.foot)
            if columns[i].chars[0] != to { columns[i].chars[0] = to; if let to { dress(columns[i].sharp, to, soft: false) } }
            guard moving else {
                columns[i].sharp.fade(to == nil ? 0 : 1); columns[i].sharp.put(home)
                for l in columns[i].others { l.fade(0) }
                continue
            }
            // The larger figures lead a little.
            let lead = 0.22 * Double(i) / Double(max(n - 1, 1)), k = LyricsEase.clamp((turn * 1.22 - lead)), e = LyricsEase.outCubic(k), far = still ? 0 : face.size * 0.22
            if columns[i].others.isEmpty { columns[i].others = (0..<3).map { _ in let l = CALayer(); layer.addSublayer(l); return l }; columns[i].chars[1] = nil }
            let o = columns[i].others
            if let to { dress(o[0], to, soft: true) }
            if columns[i].chars[1] != from { columns[i].chars[1] = from; if let from { dress(o[1], from, soft: false); dress(o[2], from, soft: true) } }
            let up = CGPoint(x: home.x, y: home.y + far * CGFloat(e)), low = CGPoint(x: home.x, y: home.y - far * CGFloat(1 - e))
            columns[i].sharp.put(low); o[0].put(low); o[1].put(up); o[2].put(up)
            columns[i].sharp.fade(to == nil ? 0 : LyricsEase.smooth(still ? k : (e - 0.45) / 0.5))
            o[0].fade(to == nil || still ? 0 : LyricsEase.smooth(e / 0.5) * (1 - LyricsEase.smooth((e - 0.6) / 0.4)) * 0.9)
            o[1].fade(from == nil ? 0 : 1 - LyricsEase.smooth(still ? k : e / 0.45))
            o[2].fade(from == nil || still ? 0 : LyricsEase.smooth(e / 0.35) * (1 - LyricsEase.smooth((e - 0.3) / 0.6)) * 0.8)
        }
    }
}
