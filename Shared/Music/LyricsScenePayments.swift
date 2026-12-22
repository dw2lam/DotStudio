//  LyricsScenePayments.swift — the Payments style: each line is a payment (LyricScene has the rules,
//  LyricsScenePhoneKit what the phone styles share). Our own drawing: no other app's marks.

import AppKit
import QuartzCore
import CoreText

final class PaymentsLyricScene: LyricScene {
    /// A card's colour and what's printed on it.
    private static let cards: [(face: RGBA, ink: RGBA)] = [
        (RGBA(0.11, 0.35, 0.27), RGBA(1, 1, 1)), (RGBA(0.95, 0.71, 0.26), RGBA(0.12, 0.08, 0.02)),
        (RGBA(0.43, 0.17, 0.36), RGBA(1, 1, 1)), (RGBA(0.14, 0.26, 0.53), RGBA(1, 1, 1)),
        (RGBA(0.80, 0.32, 0.22), RGBA(1, 1, 1)), (RGBA(0.93, 0.90, 0.83), RGBA(0.11, 0.10, 0.09)),
        (RGBA(0.09, 0.44, 0.48), RGBA(1, 1, 1)),
    ]
    /// What it went on, and what that costs (in cents).
    private static let kinds: [(symbol: String, name: String, low: Double, high: Double)] = [
        ("cup.and.saucer.fill", "Late coffee", 320, 890), ("tram.fill", "Night tram", 275, 640), ("fork.knife", "Supper", 1450, 6200),
        ("music.note", "Jukebox", 100, 450), ("ticket.fill", "Two tickets", 1800, 7400), ("book.fill", "Second-hand books", 650, 2800),
        ("leaf.fill", "Flowers", 900, 3600), ("gift.fill", "A small present", 1200, 5200), ("umbrella.fill", "Umbrella", 1100, 2600),
        ("bolt.fill", "Electricity", 1900, 4800), ("cart.fill", "Corner shop", 480, 3100), ("bicycle", "Bike hire", 350, 1200),
        ("camera.fill", "Film and prints", 1300, 3900), ("moon.stars.fill", "Night porter", 500, 2000),
    ]

    private struct Payment {
        var text: PhoneText
        var line: LyricsTrack.Line
        var top: CGFloat, strip: CGFloat
        var at: Double
        var cents: Int
        /// The total before it.
        var before: Int
        var card: Int, kind: Int
        /// What each word adds, of the whole: long notes run the meter up.
        var meter: [(voice: LyricsFeel.Voice, share: Double)]
        /// In the chorus the cards land hard and lie fanned.
        var loud: Bool, tilt: CGFloat
        /// How much higher the pile rests with this one the newest, to sit in the middle of its room.
        var rise: CGFloat = 0
    }
    private final class Node {
        let card: CALayer, text: PhoneText, amount: PhoneFigures, foot: CALayer
        init(card: CALayer, text: PhoneText, amount: PhoneFigures, foot: CALayer) { self.card = card; self.text = text; self.amount = amount; self.foot = foot }
    }
    /// What a break prints: the lines so far, what they came to, and a barcode that fills until the next one.
    private final class Receipt {
        let clip = CALayer(), paper = CALayer(), ink = CALayer(), rest: LyricsFeel.Rest, rows: Int
        var code = CGSize.zero
        init(rest: LyricsFeel.Rest, rows: Int) { self.rest = rest; self.rows = rows }
    }

    private var payments: [Payment] = [], starts: [Double] = []
    private var deck: PhoneDeck<Node>!
    private var pages: PhonePages?
    private var area = CGRect.zero, floor: CGFloat = 0, foot: CGFloat = 0, pad: CGFloat = 0, tile: CGFloat = 0, minor: CGFloat = 0, spill: CGFloat = 0
    private let panel = CALayer()
    private var total: PhoneReels!, count: PhoneFigures!
    private let paid = CAShapeLayer(), paying = CALayer()
    private var ready: [CALayer] = [], under = false, dusk: CGImage?
    private var bars = CGRect.zero, barsFor = -1, highest = 1
    private var receipt: Receipt?

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25), still = c.reduceMotion
        minor = 0.027 * u * small
        let em = (c.isWide ? 0.084 : 0.070) * u * c.typeScale
        pad = 0.038 * u; tile = 0.084 * u * small; foot = minor * 1.5 + pad; spill = 0.040 * u
        // The total across the top, the payments under it. On a desk of displays: one on each half.
        let mid = 0.10 * u, wide = min(s.width * 0.97, 1.42 * u), panelWidth = c.isWide ? min(1.10 * u, s.width / 2 - mid) : wide
        let left = c.isWide ? s.midX - mid - panelWidth : s.midX - wide / 2, narrow = s.width < 1.15 * u
        let big = (c.isWide ? 0.30 : narrow ? 0.155 : 0.205) * u, head = minor * 1.6, panelHeight = c.isWide ? 0.62 * u : head + big * 0.95 + 0.010 * u
        area = c.isWide ? CGRect(x: s.midX + mid, y: s.minY, width: min(1.35 * u, s.width / 2 - mid), height: s.height)
            : CGRect(x: left, y: s.minY, width: wide, height: s.height - panelHeight - 0.040 * u)
        floor = s.minY + (c.isWide ? 0.08 * area.height : 0.024 * u)
        // Large type needs the whole width: the amount moves down beside the name.
        under = c.typeScale > 1.2 || narrow
        let textWidth = area.width - 2 * pad - tile - 0.028 * u - (under ? 0 : 0.27 * u * small)

        // What every line costs.
        var y: CGFloat = 0, sum = 0, card = Int(c.seed % UInt64(Self.cards.count)), kind = Int(c.seed / 7 % UInt64(Self.kinds.count))
        for (i, line) in track.lines.enumerated() {
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: textWidth, height: area.height * 0.46)
            text.spread = 0.10
            var r = LyricsSeed(LyricsSeed.of(line.text), 0)
            kind = (kind + 1 + Int(r.next() * Double(Self.kinds.count - 1))) % Self.kinds.count
            let k = Self.kinds[kind], low = k.low / 100, high = k.high / 100, end = [0, 0, 50, 95, 99, 25, 40, 75, 80, 60][Int(r.next() * 10)]
            let voices = feel.voices[i], extra = voices.reduce(0) { $0 + $1.held * min($1.end - $1.start, 6) * 3 }
            let cents = (Int(low + (high - low) * pow(r.next(), 1.6)) + Int(extra)) * 100 + end
            let parts = voices.map { max($0.end - $0.start, 0.05) * (1 + 1.4 * $0.held) }, all = max(parts.reduce(0, +), 0.01)
            let strip = pad * 0.85 + max(text.size.height, tile) + pad * 0.75
            let at = max(line.start - 0.20, i > 0 ? track.lines[i - 1].start + 0.05 : 0), loud = feel.chorus[i]
            payments.append(Payment(text: text, line: line, top: y, strip: strip, at: at, cents: cents, before: sum, card: card, kind: kind, meter: zip(voices, parts).map { ($0, $1 / all) },
                                    loud: loud, tilt: loud ? CGFloat((i % 2 == 0 ? 1 : -1) * r.range(1.3, 2.1) * .pi / 180) : 0))
            starts.append(at)
            y += strip; sum += cents; highest = max(highest, cents)
            // Never the colour of either of the last two.
            let recent = payments.suffix(2).map(\.card)
            card = (card + 1 + Int(r.next() * Double(Self.cards.count))) % Self.cards.count
            while recent.contains(card) { card = (card + 1) % Self.cards.count }
        }
        for n in payments.indices {
            var tall = foot + payments[n].strip, i = n - 1
            while i >= 0, tall + payments[i].strip <= area.maxY - floor + 0.012 * u { tall += payments[i].strip; i -= 1 }
            payments[n].rise = max(area.maxY - floor - tall, 0) * 0.42
        }
        if still { pages = PhonePages(advance: payments.map(\.strip), full: payments.map { $0.strip + foot }, room: area.height) }
        ready = payments.map { self.mark($0) }
        dusk = PhoneKit.shade(CGSize(width: area.width, height: 0.24 * u), radius: 0.040 * u, spill: spill, alpha: 0.60).contents.map { $0 as! CGImage }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)

        // What it has come to.
        let grey = RGBA(0.62, 0.63, 0.68), edge = c.overDesktop ? 0.020 * u : 0, topY = (c.isWide ? s.midY + panelHeight / 2 : s.maxY) - edge * 0.6      // over a desktop it stands on a ground of its own
        let title = PhoneKit.label("Spent tonight", size: minor * 1.1, weight: .medium, color: grey, scale: c.scale, width: panelWidth * 0.6)
        total = PhoneReels(size: big, width: c.isWide ? panelWidth : wide * 0.60, most: sum, color: .white, scale: c.scale, still: still)
        count = PhoneFigures(size: minor * 1.1, weight: .medium, color: grey, scale: c.scale, fromRight: true, extra: "payments of")
        title.position = CGPoint(x: left + edge + title.bounds.width / 2, y: topY - title.bounds.height / 2)
        // The figures stand on the same line as the bars.
        total.layer.position = CGPoint(x: left + edge - total.height * 0.02, y: topY - head - total.height)
        let base = total.layer.position.y + total.base
        bars = c.isWide ? CGRect(x: left + edge, y: base - 0.27 * u, width: panelWidth - 2 * edge, height: 0.17 * u)
            : CGRect(x: left + wide * 0.66, y: base, width: wide * 0.34 - edge, height: total.height * 0.76)
        count.layer.position = CGPoint(x: left + panelWidth - edge, y: title.position.y - minor * 0.38)
        let n = payments.count, step = bars.width / CGFloat(max(n, 12)), low = min(bars.minY, total.layer.position.y)
        panel.addSublayer(PhoneKit.ground(CGRect(x: left, y: low, width: panelWidth, height: topY + edge * 0.6 - low).insetBy(dx: -0.018 * u, dy: -0.014 * u), radius: 0.036 * u, c))
        let stubs = CGMutablePath()
        for i in 0..<n { stubs.addRect(CGRect(x: bars.minX + CGFloat(i) * step, y: bars.minY, width: step * 0.66, height: max(0.003 * u, 0.5))) }
        panel.addSublayer(PhoneKit.shape(stubs, fill: RGBA(1, 1, 1, 0.20), scale: c.scale))
        paid.fillColor = RGBA(1, 1, 1, 0.42).cg
        paid.contentsScale = c.scale
        paying.anchorPoint = .zero
        for l in [paid, paying, title, total.layer, count.layer] { panel.addSublayer(l) }
        root.addSublayer(panel)
    }

    private func mark(_ p: Payment) -> CALayer {
        PhoneKit.symbol(Self.kinds[p.kind].symbol, box: tile * 0.56, color: Self.cards[p.card].ink, scale: context.scale)
    }

    private func bar(_ i: Int) -> CGRect {
        let step = bars.width / CGFloat(max(payments.count, 12))
        return CGRect(x: bars.minX + CGFloat(i) * step, y: bars.minY, width: step * 0.66,
                      height: bars.height * CGFloat(0.10 + 0.90 * Double(payments[i].cents) / Double(highest)))
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let p = payments[i], c = context, u = c.unit, look = Self.cards[p.card], kind = Self.kinds[p.kind]
        let size = CGSize(width: area.width, height: p.strip + foot), holder = CALayer(), card = CALayer(), r = 0.040 * u, hair = max(0.0018 * u, 0.5)
        card.bounds = CGRect(origin: .zero, size: size)
        let shade = CALayer()
        shade.contents = dusk
        shade.frame = card.bounds.insetBy(dx: -spill, dy: -spill)
        // Lit from above, with a light along the upper edge.
        let edge = PhoneKit.panel(size, radius: r, top: look.face.mixed(.white, 0.46), bottom: look.face.mixed(.white, 0.04))
        edge.locations = [0, 0.8, 1]; edge.colors = [look.face.mixed(.white, 0.02).cg, look.face.mixed(.white, 0.10).cg, look.face.mixed(.white, 0.46).cg]
        let face = PhoneKit.panel(CGSize(width: size.width - 2 * hair, height: size.height - 2 * hair), radius: r - hair, top: look.face.mixed(.white, 0.075), bottom: look.face.mixed(.black, 0.13))
        for l in [edge, face] { l.position = CGPoint(x: size.width / 2, y: size.height / 2) }
        for l in [shade, edge, face] { card.addSublayer(l) }
        let top = size.height - pad * 0.85, text = max(p.text.size.height, tile)
        let t = PhoneKit.box(CGSize(width: tile, height: tile), radius: tile * 0.28, color: RGBA(look.ink.r, look.ink.g, look.ink.b, 0.15))
        t.position = CGPoint(x: pad + tile / 2, y: top - (p.text.rows == 1 ? text / 2 : tile / 2))
        let mark = self.mark(p)
        mark.position = CGPoint(x: tile / 2, y: tile / 2)
        t.addSublayer(mark); card.addSublayer(t)
        let words = p.text.build(color: look.ink, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(p.line.text) ? size.width - pad - (under ? 0 : 0.27 * u * min(max(c.typeScale, 0.8), 1.25)) - p.text.size.width : pad + tile + 0.028 * u, y: top - (text + p.text.size.height) / 2)
        card.addSublayer(words)
        let big = 0.054 * u * min(max(c.typeScale, 0.8), 1.25)
        let amount = PhoneFigures(size: big, weight: .semibold, color: look.ink, scale: c.scale, fromRight: true)
        amount.layer.position = CGPoint(x: size.width - pad, y: (under ? foot * 0.5 + pad * 0.1 : t.position.y) - big * 0.35)
        card.addSublayer(amount.layer)
        let faint = RGBA(look.ink.r, look.ink.g, look.ink.b, 0.72)
        let what = PhoneKit.label(kind.name, size: minor, weight: .medium, color: faint, scale: c.scale)
        what.position = CGPoint(x: pad + tile + 0.028 * u + what.bounds.width / 2, y: foot * 0.5 + pad * 0.1)
        let when = PhoneKit.label(PhoneKit.clock(p.line.start, seed: c.seed), size: minor, weight: .medium, color: faint, scale: c.scale)
        when.position = CGPoint(x: size.width - pad - when.bounds.width / 2, y: what.position.y)
        let foot = CALayer()
        foot.addSublayer(what)
        if !under { foot.addSublayer(when) }
        card.addSublayer(foot)
        holder.addSublayer(card)
        return (Node(card: card, text: p.text, amount: amount, foot: foot), holder)
    }

    /// How much of a line has been paid: every word adds its part as it's sung, a held one for as long as it lasts.
    private func paidShare(_ p: Payment, _ t: Double) -> Double {
        var k = 0.0
        for m in p.meter where t > m.voice.start { k += m.share * LyricsEase.clamp((t - m.voice.start) / max(m.voice.end - m.voice.start, 0.05)) }
        return min(k, 1)
    }

    private func print(_ rest: LyricsFeel.Rest, count n: Int) -> Receipt {
        let c = context, u = c.unit, small = min(max(c.typeScale, 0.85), 1.2), ink = RGBA(0.13, 0.125, 0.12), faint = RGBA(0.13, 0.125, 0.12, 0.62)
        let width = min(0.94 * u, area.width * 0.90), line = 0.0365 * u * small, pitch = 0.053 * u * small, edge = 0.044 * u
        let tall = min(area.height, 0.80 * u), codeHeight = 0.080 * u, fixed = 0.066 * u + pitch * 1.5 + 0.058 * u + codeHeight + edge * 0.9
        // As many of the last lines as fit; the ones before them in one row.
        let fit = max(Int((tall - fixed) / pitch), 1), shown = n <= fit ? n : max(fit - 1, 1), rows = shown + (n > shown ? 1 : 0)
        let r = Receipt(rest: rest, rows: rows + 4), size = CGSize(width: width, height: fixed + CGFloat(rows) * pitch)
        r.paper.bounds = CGRect(origin: .zero, size: size)
        let sheet = CGMutablePath(), teeth = max(Int(width / (0.020 * u)), 8), step = width / CGFloat(teeth)
        sheet.move(to: .zero)
        for k in 0...teeth {
            sheet.addLine(to: CGPoint(x: CGFloat(k) * step, y: size.height - 0.011 * u))
            if k < teeth { sheet.addLine(to: CGPoint(x: (CGFloat(k) + 0.5) * step, y: size.height)) }
        }
        sheet.addLine(to: CGPoint(x: width, y: 0)); sheet.closeSubpath()
        r.paper.addSublayer(PhoneKit.shape(sheet, fill: RGBA(0.925, 0.910, 0.870), scale: c.scale))
        func put(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: RGBA, x: CGFloat, y: CGFloat, right: Bool = false, width: CGFloat = .infinity) -> CGFloat {
            let l = PhoneKit.label(s, size: size, weight: weight, color: color, scale: c.scale, width: width)
            l.position = CGPoint(x: right ? x - l.bounds.width / 2 : x + l.bounds.width / 2, y: y)
            r.paper.addSublayer(l)
            return l.bounds.width
        }
        func rule(_ y: CGFloat) {
            let p = CGMutablePath(); p.move(to: CGPoint(x: edge, y: y)); p.addLine(to: CGPoint(x: width - edge, y: y))
            let l = PhoneKit.shape(p, fill: nil, scale: c.scale)
            l.strokeColor = faint.cg; l.lineWidth = max(0.0018 * u, 0.5); l.lineDashPattern = [0.009 * u, 0.007 * u].map { NSNumber(value: Double($0)) }
            r.paper.addSublayer(l)
        }
        var y = size.height - 0.052 * u
        let clock = put(PhoneKit.clock(rest.start, seed: c.seed), minor, .medium, faint, x: width - edge, y: y, right: true)
        _ = put(c.title, line * 1.08, .bold, ink, x: edge, y: y, width: width - 2 * edge - clock - 0.03 * u)
        y -= 0.034 * u; rule(y); y -= pitch * 0.62
        if n > shown {
            let w = put(PhoneReels.money(payments[n - shown].before), line, .medium, faint, x: width - edge, y: y, right: true)
            _ = put("\(n - shown) earlier", line, .medium, faint, x: edge, y: y, width: width - 2 * edge - w)
            y -= pitch
        }
        for p in payments[(n - shown)..<n] {
            let w = put(PhoneReels.money(p.cents), line, .medium, ink, x: width - edge, y: y, right: true)
            _ = put(p.line.text, line, .medium, ink, x: edge, y: y, width: width - 2 * edge - w - 0.03 * u)
            y -= pitch
        }
        y += pitch * 0.38; rule(y); y -= 0.040 * u
        _ = put(PhoneReels.money(payments[n - 1].before + payments[n - 1].cents), line * 1.3, .bold, ink, x: width - edge, y: y, right: true)
        _ = put("Total", line * 1.3, .bold, ink, x: edge, y: y)
        // The barcode: it's there from the start, and inked over while the song plays on.
        let code = CGMutablePath(); r.code = CGSize(width: width - 2 * edge, height: codeHeight - 0.010 * u)
        var seed = LyricsSeed(c.seed, n), x: CGFloat = 0
        while x < r.code.width { let w = CGFloat([0.0028, 0.0028, 0.0056, 0.0084][Int(seed.next() * 4)]) * u; code.addRect(CGRect(x: x, y: 0, width: min(w, r.code.width - x), height: r.code.height)); x += w + CGFloat([0.0032, 0.0048, 0.0064][Int(seed.next() * 3)]) * u }
        let ghost = PhoneKit.shape(code, fill: RGBA(0.13, 0.125, 0.12, 0.17), scale: c.scale), full = PhoneKit.shape(code, fill: ink, scale: c.scale)
        ghost.position = CGPoint(x: edge, y: edge * 0.9)
        r.ink.anchorPoint = .zero; r.ink.position = ghost.position; r.ink.masksToBounds = true
        r.ink.addSublayer(full)
        r.paper.addSublayer(ghost); r.paper.addSublayer(r.ink)
        r.clip.addSublayer(r.paper)
        r.clip.masksToBounds = true
        return r
    }

    override func render(at t: Double) {
        guard !payments.isEmpty else { return }
        let c = context, u = c.unit, still = c.reduceMotion, n = started(starts, t), now = n - 1
        panel.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        var scroll: CGFloat = foot
        let from = max(n - 8, 0)
        if n > 0 { scroll += payments[from].top + payments[max(from - 1, 0)].rise }
        for i in from..<n {
            let p = payments[i], x = t - p.at
            scroll += (p.strip + p.rise - payments[max(i - 1, 0)].rise) * CGFloat(x > 2.5 ? 1 : p.loud ? LyricsEase.spring(x, response: 0.36, damping: 0.62) : LyricsEase.spring(x, response: 0.50, damping: 0.80))
        }
        let head = floor + scroll
        var seen = max(now, 0)
        if let pages { while seen > 0, pages.page[seen - 1] >= pages.page[now] - 1 { seen -= 1 } }
        else { while seen > 0, head - payments[seen - 1].top - payments[seen - 1].strip < area.maxY { seen -= 1 } }
        deck.show(n == 0 ? 0..<0 : seen..<n)
        let hush = showReceipt(t, n)
        deck.layer.fade(1 - 0.86 * hush)
        for (i, e) in deck.nodes {
            let p = payments[i], height = p.strip + foot, x = t - p.at
            var top = head - p.top, shade = 1.0, wait = 0.0
            if let pages {
                top = area.maxY - pages.offset[i]
                if i > 0, pages.offset[i] == 0 { wait = 0.12 }
                if let next = pages.page.firstIndex(of: pages.page[i] + 1) { shade = 1 - LyricsEase.ramp(t, from: payments[next].at, 0.14) }
            } else { shade = LyricsEase.smooth(1 + Double((area.maxY + 0.012 * u - top) / (0.060 * u))) }
            e.layer.fade(shade)
            guard shade > 0 else { continue }
            let land = still || x > 2.5 ? 1 : p.loud ? LyricsEase.spring(x, response: 0.36, damping: 0.62) : LyricsEase.spring(x, response: 0.46, damping: 0.74)
            // The next one landing hard makes this one jump.
            var jolt: CGFloat = 0
            if !still, i < now, payments[now].loud { let y = t - payments[now].at - 0.10 - 0.03 * Double(now - i); if y > 0, y < 1 { jolt = 0.012 * u * CGFloat(sin(y * 15) * exp(-6 * y)) } }
            e.node.card.put(CGPoint(x: area.midX, y: top - height / 2 + (p.loud ? p.strip : -0.16 * u) * CGFloat(1 - land) - jolt))
            let k = p.loud ? CGFloat(1.10 - 0.10 * land) : CGFloat(0.93 + 0.07 * min(land, 1)), a = still ? 0 : p.tilt * CGFloat(p.loud ? 1 + 1.6 * (1 - land) : 1)
            let m = CGAffineTransform(rotationAngle: a).scaledBy(x: k, y: k)
            if e.node.card.affineTransform() != m { e.node.card.setAffineTransform(m) }
            e.node.card.fade(LyricsEase.ramp(x, from: wait, still ? 0.2 : 0.10))
            // What's under the next card can't peep out beside it.
            e.node.foot.fade(i < now && pages == nil ? 1 - LyricsEase.ramp(t, from: payments[i + 1].at, 0.16) : 1)
            p.text.pose(t, .light, still: still)
            e.node.amount.set(PhoneReels.money(Int((Double(p.cents) * paidShare(p, t)).rounded())))
            // A held note: the amount runs up, and grows as it does.
            let swell = still ? 0 : CGFloat(p.text.swell(t))
            let big = 1 + (under ? 0.24 : 0.42) * swell
            e.node.amount.layer.size(big, big)
        }
        // The total rolls with the payment being made.
        guard n > 0 else { total.set(0); count.set(""); paid.path = nil; paying.isHidden = true; barsFor = -1; return }
        let p = payments[now], share = paidShare(p, t), x = t - p.at, lift = feel.lift(at: t)
        total.set(Double(p.before) + (still ? (Double(p.cents) * share).rounded() : Double(p.cents) * share), spin: p.loud && !still ? 1 - LyricsEase.outCubic(x / 1.1) : 0)
        // In the chorus it takes the colour of what it's spent on.
        func bright(_ i: Int) -> RGBA { let f = Self.cards[payments[max(i, 0)].card].face; return f.mixed(.white, f.r + f.g + f.b < 1.2 ? 0.48 : 0.22) }
        total.tint(RGBA.white.mixed(bright(now - 1).mixed(bright(now), (LyricsEase.smooth(x / 0.35) * 8).rounded() / 8), (lift * 8).rounded() / 8))
        count.set(n == 1 ? "1 payment" : "\(n) payments")
        if barsFor != now {
            barsFor = now
            let path = CGMutablePath()
            for i in 0..<now { path.addRect(bar(i)) }
            paid.path = path
            let face = Self.cards[p.card].face
            paying.backgroundColor = (face.r + face.g + face.b < 1.2 ? face.mixed(.white, 0.35) : face).cg
            paying.isHidden = false
        }
        var r = bar(now); r.size.height *= CGFloat(share)
        paying.put(r.origin)
        if paying.bounds.size != r.size { paying.bounds = CGRect(origin: .zero, size: r.size) }
    }

    /// The receipt over a break. Returns how far it has taken over from the cards.
    private func showReceipt(_ t: Double, _ n: Int) -> Double {
        let r = n > 0 ? feel.rest(at: t) : nil, begun = r.map { t - $0.start - 0.8 } ?? -1, left = r.map { $0.end - 0.30 - t } ?? 0
        guard let r, begun > 0, left > 0 else { receipt?.clip.removeFromSuperlayer(); receipt = nil; return 0 }
        if receipt?.rest != r {
            receipt?.clip.removeFromSuperlayer()
            let made = print(r, count: n)
            root.insertSublayer(made.clip, below: panel)
            receipt = made
        }
        guard let receipt else { return 0 }
        let u = context.unit, still = context.reduceMotion, size = receipt.paper.bounds.size, long = min(2.6, (r.end - r.start) * 0.36)
        // It comes out of the bottom edge a row at a time.
        let rows = Double(receipt.rows), at = LyricsEase.clamp(begun / long) * rows, k = still ? 1 : min((at.rounded(.down) + LyricsEase.smooth((at - at.rounded(.down)) * 1.7)) / rows, 1)
        // Torn off as the next line comes: it drops.
        let torn = pow(LyricsEase.clamp(1 - left / 0.50), 2), top = area.maxY - max(area.height - size.height, 0) * 0.45, low = area.minY
        let bounds = CGRect(x: area.midX - size.width / 2 - 0.05 * u, y: low, width: size.width + 0.10 * u, height: context.size.height - low)
        if receipt.clip.frame != bounds { receipt.clip.frame = bounds }
        let y = (top - size.height / 2) - low - (top - low) * CGFloat(1 - k) - (still ? 0 : (size.height + 0.08 * u) * CGFloat(torn))
        receipt.paper.put(CGPoint(x: bounds.width / 2, y: y))
        receipt.paper.setAffineTransform(CGAffineTransform(rotationAngle: still ? 0 : -0.10 * CGFloat(torn)))
        // Where nothing moves they take turns: the cards go before it comes, and it goes before they're back.
        let away = LyricsEase.clamp(1 - left / 0.50)
        receipt.paper.fade(still ? LyricsEase.smooth((begun - 0.25) / 0.4) * (1 - LyricsEase.smooth(away * 2)) : 1)
        let done = r.end.isFinite ? LyricsEase.clamp((t - r.start) / (r.end - 0.45 - r.start)) : LyricsEase.smooth(begun / 3)
        receipt.ink.bounds = CGRect(x: 0, y: 0, width: receipt.code.width * CGFloat(done), height: receipt.code.height)
        return still ? LyricsEase.smooth(begun / 0.3) * (1 - LyricsEase.smooth(away * 2 - 1)) : LyricsEase.smooth(begun / 0.7) * (1 - torn)
    }
}

/// An amount of money on reels, like a meter: each figure rolls the next one over.
private final class PhoneReels {
    let layer = CALayer(), height: CGFloat
    /// The figures' foot, above the layer's own.
    var base: CGFloat { size * 0.12 }
    private let size: CGFloat, digit: CGFloat, mark: CGFloat, still: Bool
    private let strips: [CAShapeLayer], cells: [CALayer], commas: [CAShapeLayer], point: CAShapeLayer, sign: CAShapeLayer
    private var last = -1.0, turned = 0.0, ink = RGBA.white

    static func money(_ cents: Int) -> String {
        let d = cents / 100, r = cents % 100
        return "$" + (d >= 1000 ? "\(d / 1000),\(String(format: "%03d", d % 1000))" : "\(d)") + "." + (r < 10 ? "0" : "") + "\(r)"
    }

    /// As large as `size` while the most it will show fits `width`.
    init(size wanted: CGFloat, width: CGFloat, most: Int, color: RGBA, scale: CGFloat, still: Bool) {
        func face(_ s: CGFloat) -> CTFont { NSFont.monospacedDigitSystemFont(ofSize: s, weight: .semibold) }
        let whole = LyricsText.outline(Self.money(most), font: face(wanted)).width
        size = wanted * min(1, width / max(whole, 1))
        let font = face(size), figures = max(String(most / 100).count, 1) + 2, size = self.size
        self.still = still
        height = size * 0.95
        digit = LyricsText.outline("0", font: font).width
        mark = LyricsText.outline(".", font: font).width
        func one(_ s: String) -> CAShapeLayer { PhoneKit.shape(LyricsText.outline(s, font: font).path, fill: color, scale: scale) }
        sign = one("$"); point = one(".")
        commas = (0..<max((figures - 3) / 3, 0)).map { _ in one(",") }
        let strip = CGMutablePath()
        for k in 0...10 { strip.addPath(LyricsText.outline("\(k % 10)", font: font).path, transform: CGAffineTransform(translationX: 0, y: -CGFloat(k) * size)) }
        var cells: [CALayer] = [], strips: [CAShapeLayer] = []
        for _ in 0..<figures {
            let cell = CALayer(), s = PhoneKit.shape(strip, fill: color, scale: scale)
            cell.bounds = CGRect(x: 0, y: 0, width: digit, height: size * 0.95)
            cell.anchorPoint = .zero
            cell.masksToBounds = true
            cell.addSublayer(s)
            layer.addSublayer(cell)
            cells.append(cell); strips.append(s)
        }
        self.cells = cells; self.strips = strips
        for l in [sign, point] + commas { layer.addSublayer(l) }
    }

    func tint(_ c: RGBA) {
        guard c != ink else { return }
        ink = c
        let g = c.cg
        for l in strips + commas + [point, sign] { l.fillColor = g }
    }

    /// `spin`: every figure this much of a turn away from where it stops, the small ones farther.
    func set(_ cents: Double, spin: Double = 0) {
        guard cents != last || spin != turned else { return }
        last = cents; turned = spin
        var x = digit * 1.04, unit = 1.0
        sign.put(CGPoint(x: 0, y: base))
        var units = [1.0]
        for _ in 1..<cells.count { unit *= 10; units.append(unit) }
        for k in stride(from: cells.count - 1, through: 0, by: -1) {
            let here = units[k], raw = (cents / here).rounded(.down), under = cents - raw * here
            // A figure turns with the last step of the ones under it.
            let roll = still ? 0 : k == 0 ? under : max(0, under - (here - 1))
            let at = (raw.truncatingRemainder(dividingBy: 10) + roll + 10 * spin * Double(2 + (cells.count - k) % 2)).truncatingRemainder(dividingBy: 10)
            // Figures that aren't needed yet take no room.
            let need = k < 3 ? 1 : LyricsEase.smooth((cents - here * 0.97) / (here * 0.03))
            cells[k].put(CGPoint(x: x, y: 0))
            cells[k].fade(raw > 0 || k < 3 ? 1 : roll)
            strips[k].put(CGPoint(x: 0, y: base + CGFloat(at) * size))
            x += digit * CGFloat(need)
            if k == 2 { point.put(CGPoint(x: x, y: base)); x += mark }
            if k > 2, (k - 2) % 3 == 0, (k - 2) / 3 - 1 < commas.count {
                let l = commas[(k - 2) / 3 - 1]
                l.put(CGPoint(x: x, y: base)); l.fade(need)
                x += mark * CGFloat(need)
            }
        }
    }
}
