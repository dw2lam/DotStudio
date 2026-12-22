//  LyricsSceneWalk.swift — the Walk style: the song as a walk across a map (LyricScene has the rules,
//  LyricsScenePhoneKit what the phone styles share). Our own city: no other app's maps.

import AppKit
import QuartzCore
import CoreText

final class WalkLyricScene: LyricScene {
    private enum Ink {
        static let card = RGBA(0.058, 0.070, 0.110), cardTop = RGBA(0.098, 0.116, 0.172), text = RGBA(0.97, 0.97, 0.98), hot = RGBA(1.0, 0.73, 0.30), small = RGBA(0.60, 0.64, 0.75)
        static let route = RGBA(1.0, 0.66, 0.22), casing = RGBA(0.05, 0.06, 0.10)
    }

    private struct Stop {
        var text: PhoneText
        var line: LyricsTrack.Line
        var card: CGSize
        var pin: CGPoint
        /// Where the camera stands to show the pin and its card, and how close.
        var view: CGPoint, zoom: CGFloat
        /// The way here from the stop before.
        var way: [CGPoint], length: CGFloat, walked: CGFloat
        /// When the camera comes here.
        var leave: Double, arrive: Double
    }
    private final class Node {
        let pin: CALayer, card: CALayer, text: PhoneText, ring: CAShapeLayer, spot: CALayer
        init(pin: CALayer, card: CALayer, text: PhoneText, ring: CAShapeLayer, spot: CALayer) { self.pin = pin; self.card = card; self.text = text; self.ring = ring; self.spot = spot }
    }
    /// The light of one held note, spreading from where the walker was through the streets, in rings.
    private final class Spread {
        let layer = CALayer(), line: Int, word: Int, rings: [(streets: CAShapeLayer, windows: CAShapeLayer)]
        init(line: Int, word: Int, rings: [(streets: CAShapeLayer, windows: CAShapeLayer)]) { self.line = line; self.word = word; self.rings = rings }
    }
    /// The whole walk so far, seen from far up while nobody sings.
    private final class Atlas {
        let rest: LyricsFeel.Rest, stop: Int, zoom: CGFloat, eye: CGPoint
        let layer = CALayer(), way = CALayer(), strokes: [CAShapeLayer], widths: [CGFloat], pins: CAShapeLayer, holes: CAShapeLayer, start: CAShapeLayer, ahead: CAShapeLayer, goal: CAShapeLayer, trail: [CAShapeLayer]
        let sign = CALayer(), figures: PhoneFigures?, walker: CALayer?, done: CALayer?
        var map: CALayer?, pinSize: CGFloat = 1, track: (from: CGFloat, to: CGFloat) = (0, 0), posed = (zoom: CGFloat(0), eye: CGPoint.zero)
        init(rest: LyricsFeel.Rest, stop: Int, zoom: CGFloat, eye: CGPoint, strokes: [CAShapeLayer], widths: [CGFloat], pins: CAShapeLayer, holes: CAShapeLayer, start: CAShapeLayer,
             ahead: CAShapeLayer, goal: CAShapeLayer, trail: [CAShapeLayer], figures: PhoneFigures?, walker: CALayer?, done: CALayer?) {
            self.rest = rest; self.stop = stop; self.zoom = zoom; self.eye = eye; self.strokes = strokes; self.widths = widths; self.pins = pins; self.holes = holes; self.start = start
            self.ahead = ahead; self.goal = goal; self.trail = trail; self.figures = figures; self.walker = walker; self.done = done
        }
    }

    private var stops: [Stop] = [], starts: [Double] = [], comes: [Double] = []
    private let city: PhoneCity
    /// Where the map is: the whole screen, or a card on the owner's desktop.
    private let map: CGRect, safe: CGRect, unit: CGFloat
    private let world = CALayer(), screen = CALayer(), head = CALayer(), halo = CALayer(), lamp: CALayer, odometer = CALayer()
    private var tiles: [CALayer] = [], dry: [CALayer] = [], evening: [CALayer] = [], blaze: [CAShapeLayer] = [], dusk = CALayer(), dawn = CALayer()
    /// Which tiles are on screen.
    private var seen: [Bool] = []
    private var spread: Spread?, atlas: Atlas?, shadow: CGImage?
    /// The held notes of every line, by word.
    private var held: [[Int]] = []
    private var deck: PhoneDeck<Node>!
    /// The route, as light: a glow in four steps, the line and its bright core.
    private var route: [CAShapeLayer] = []
    private var distance: PhoneFigures!
    private var pill = CGSize.zero
    private var stem: CGFloat = 0, pad: CGFloat = 0, minor: CGFloat = 0

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        if c.overDesktop {
            unit = 0.74 * c.unit
            let size = CGSize(width: min(c.safe.width, 1.04 * c.unit), height: min(c.safe.height, 0.62 * c.unit))
            map = CGRect(x: (c.safe.midX - size.width / 2).rounded(), y: (c.safe.midY - size.height / 2).rounded(), width: size.width.rounded(), height: size.height.rounded())
            safe = map.insetBy(dx: 0.04 * unit, dy: 0.04 * unit)
        } else { map = CGRect(origin: .zero, size: c.size); safe = c.safe; unit = c.unit }
        city = PhoneCity.make(size: map.size, unit: unit, scale: c.scale, seed: c.seed)
        lamp = PhoneKit.glow(0.62 * unit, color: RGBA(1, 0.70, 0.34, 0.34))
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = unit, s = safe, small = min(max(c.typeScale, 0.8), 1.25)
        minor = 0.025 * u * small; pad = 0.032 * u; stem = 0.092 * u
        let em = 0.066 * u * c.typeScale, most = min(s.width * 0.86, 0.92 * u * max(c.typeScale, 1)) - 2 * pad
        let tall = min(s.height * 0.62, s.height - stem - 0.24 * u) - 2 * pad - minor * 1.5

        // The walk: from crossing to crossing, far enough that the cards never meet.
        var at = (x: city.xs.count / 2, y: city.ys.count / 2), walked: CGFloat = 0, climb = 1.0, cameUp: CGFloat = 0
        let lines = track.lines
        while city.nearWater(city.point(at.x, at.y)), at.y < city.ys.count * 2 { at.y += 1 }
        for (i, line) in lines.enumerated() {
            var r = LyricsSeed(c.seed, 9000 + i)
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: most, height: tall)
            text.spread = 0.08
            let card = CGSize(width: max(text.size.width, 0.25 * u * small) + 2 * pad, height: text.size.height + 1.75 * pad + minor * 1.35)
            var way = [city.point(at.x, at.y)]
            if i > 0 {
                let old = stops[i - 1].card
                if r.next() < 0.3 { climb = -climb }
                var best = (score: Double.infinity, x: at.x + 2, y: at.y, flat: true)
                for dx in 0...8 {
                    for dy in -8...8 where dx + abs(dy) > 0 {
                        let a = city.point(at.x, at.y), b = city.point(at.x + dx, at.y + dy), w = b.x - a.x, h = b.y - a.y
                        let apart = w >= card.width / 2 + 0.36 * old.width + 0.04 * u || h >= 0.72 * old.height + 0.05 * u || -h >= card.height + stem + 0.03 * u
                        var score = abs(Double((w + abs(h)) / u) - 0.80) + r.next() * 0.30
                        score += max(0, Double(w / s.width) - 0.50) * 4
                        // The walker stays in the picture all the way there.
                        let low = s.height / 2 - (stem + old.height) / 2 - 0.05 * u, high = s.height / 2 + (stem + old.height) / 2 - 0.12 * u
                        score += Double(max(0, -h - low, h - high) / u) * 12
                        if !apart { score += 3 }
                        if dy != 0, (dy > 0) != (climb > 0) { score += 0.25 }
                        if dx == 0 { score += 0.5 }
                        let back = cameUp != 0 && CGFloat(dy) * cameUp < 0
                        if score > best.score { continue }
                        for flat in [true, false] {
                            // Not straight back down the street it came up.
                            if back, !flat || dx == 0 { continue }
                            let wet = city.crosses(at.x, at.y, at.x + dx, at.y + dy, flatFirst: flat) ? 6.0 : 0
                            // Nor behind the card that's being read.
                            let hidden = h > 0 && (!flat || w < old.width / 2 + 0.05 * u) ? 1.2 : 0
                            if score + wet + hidden < best.score { best = (score + wet + hidden, at.x + dx, at.y + dy, flat) }
                        }
                    }
                }
                let a = way[0], b = city.point(best.x, best.y)
                if a.x != b.x, a.y != b.y { way.append(best.flat ? CGPoint(x: b.x, y: a.y) : CGPoint(x: a.x, y: b.y)) }
                way.append(b)
                at = (best.x, best.y)
                let end = way[way.count - 1], turn = way[way.count - 2]
                cameUp = end.x == turn.x ? end.y - turn.y : 0
            }
            way = Self.rounded(way, 0.026 * u)
            let length = zip(way, way.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
            walked += length
            let pin = way[way.count - 1]
            var leave = line.start, arrive = line.start
            if i > 0 {
                leave = max(min(lines[i - 1].end, line.start - 0.50), stops[i - 1].arrive)
                arrive = max(line.start + 0.28, leave + 0.05)
            }
            stops.append(Stop(text: text, line: line, card: card, pin: pin, view: CGPoint(x: pin.x, y: pin.y + (stem + card.height) / 2),
                              zoom: CGFloat(0.96 + 0.13 * r.next()), way: way, length: length, walked: walked, leave: leave, arrive: arrive))
            starts.append(max(line.start - 0.22, i > 0 ? lines[i - 1].start + 0.05 : 0))
            comes.append(leave)
        }

        held = feel.voices.map { v in v.indices.filter { v[$0].held > 0.12 } }
        world.anchorPoint = .zero
        func tile(_ picture: CGImage?, opaque: Bool) -> CALayer {
            let l = CALayer()
            l.anchorPoint = .zero
            l.bounds = CGRect(origin: .zero, size: city.drawn)
            l.contents = picture
            l.isOpaque = opaque
            l.minificationFilter = .trilinear      // a break sees it from far up
            world.addSublayer(l)
            return l
        }
        tiles = (0..<20).map { _ in tile(city.picture, opaque: true) }
        if let d = city.dry {
            dry = tiles.map { t in
                let l = CALayer()
                l.frame = d.frame; l.contents = d.picture; l.isOpaque = true; l.minificationFilter = .trilinear; l.fade(0)
                t.addSublayer(l)
                return l
            }
        }
        seen = tiles.map { _ in true }
        // The chorus: everybody's home. Drawn only for a song that has one.
        if !feel.choruses.isEmpty { city.lightUp(); evening = (0..<4).map { _ in tile(city.lights, opaque: false) } }
        world.addSublayer(lamp)
        func stroke(_ wide: Double, _ color: RGBA) -> CAShapeLayer {
            let l = PhoneKit.shape(CGMutablePath(), fill: nil, scale: c.scale)
            l.strokeColor = color.cg
            l.lineWidth = CGFloat(wide) * u
            l.lineCap = .round
            l.lineJoin = .round
            world.addSublayer(l)
            return l
        }
        // In the chorus the way burns brighter.
        blaze = [(0.168, 0.026), (0.146, 0.034), (0.125, 0.042), (0.105, 0.052), (0.086, 0.066), (0.067, 0.090), (0.048, 0.14), (0.031, 0.30)].map { stroke($0.0, RGBA(1, 0.58, 0.20, $0.1)) }
        route = [(0.082, RGBA(1, 0.58, 0.18, 0.045)), (0.060, RGBA(1, 0.58, 0.18, 0.07)), (0.041, RGBA(1, 0.60, 0.20, 0.11)), (0.026, RGBA(1, 0.62, 0.22, 0.22)), (0.015, Ink.route), (0.0055, RGBA(1, 0.90, 0.70))].map(stroke)
        screen.frame = map
        screen.masksToBounds = true
        if c.overDesktop { screen.cornerRadius = 0.05 * u; screen.cornerCurve = .continuous }
        // Everything in it is placed in the scene's own coordinates.
        screen.bounds = map
        screen.addSublayer(world)
        // The far streets fall away into the dark.
        dusk.frame = map
        dusk.contents = PhoneKit.picture(CGSize(width: 160, height: 100), 2) { g in
            let stops = (0...8).map { k -> CGColor in let x = Double(k) / 8; return RGBA(0.015, 0.02, 0.045, 0.80 * x * x * (3 - 2 * x)).cg }
            guard let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: nil) else { return }
            g.translateBy(x: 80, y: 50); g.scaleBy(x: 1.6, y: 1)
            g.drawRadialGradient(fall, startCenter: .zero, startRadius: 16, endCenter: .zero, endRadius: 68, options: .drawsAfterEndLocation)
        }
        screen.addSublayer(dusk)
        screen.addSublayer(dawn)      // the whole walk goes here
        let d = 0.034 * u
        for (l, k, color) in [(halo, 2.4, RGBA(1, 0.66, 0.22, 0.30)), (head, 1.0, RGBA.white)] {
            l.bounds = CGRect(x: 0, y: 0, width: d * k, height: d * k)
            l.cornerRadius = d * k / 2
            l.backgroundColor = color.cg
            screen.addSublayer(l)
        }
        let core = PhoneKit.box(CGSize(width: d * 0.64, height: d * 0.64), radius: d, color: Ink.route)
        core.cornerCurve = .circular
        core.position = CGPoint(x: d / 2, y: d / 2)
        head.addSublayer(core)
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        screen.addSublayer(deck.layer)

        // How far it has been.
        distance = PhoneFigures(size: minor * 1.25, weight: .semibold, color: Ink.text, scale: c.scale, fromRight: false, extra: " km")
        let widest = LyricsText.outline("88.88 km", font: NSFont.monospacedDigitSystemFont(ofSize: minor * 1.25, weight: .semibold)).width
        let h = minor * 2.5, pill = PhoneKit.box(CGSize(width: widest + minor * 3.4, height: h), radius: h / 2, color: Ink.card)
        let walker = PhoneKit.symbol("figure.walk", box: minor * 1.4, color: Ink.hot, scale: c.scale)
        walker.position = CGPoint(x: minor * 1.4, y: h / 2)
        distance.layer.position = CGPoint(x: minor * 2.4, y: h / 2 - minor * 0.45)
        pill.addSublayer(walker); pill.addSublayer(distance.layer)
        pill.position = CGPoint(x: s.minX + pill.bounds.width / 2, y: s.minY + h / 2)
        self.pill = pill.bounds.size
        odometer.addSublayer(pill)
        screen.addSublayer(odometer)
        root.addSublayer(screen)
    }

    /// A way's corners, turned the way people cut them.
    private static func rounded(_ p: [CGPoint], _ r: CGFloat) -> [CGPoint] {
        guard p.count == 3 else { return p }
        func toward(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            let d = max(hypot(b.x - a.x, b.y - a.y), 0.001), k = min(r, d / 2) / d
            return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
        }
        let a = toward(p[1], p[0]), b = toward(p[1], p[2])
        return [p[0]] + (0...8).map { k in
            let x = CGFloat(k) / 8, i = (1 - x) * (1 - x), j = 2 * x * (1 - x), l = x * x
            return CGPoint(x: i * a.x + j * p[1].x + l * b.x, y: i * a.y + j * p[1].y + l * b.y)
        } + [p[2]]
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let stop = stops[i], c = context, u = unit, holder = CALayer()
        let r = 0.026 * u, p = pinPath(r)
        let pin = CALayer()
        let body = PhoneKit.shape(p, fill: Ink.route, scale: c.scale)
        body.strokeColor = RGBA(1, 0.86, 0.62).cg
        body.lineWidth = 0.0028 * u
        body.lineJoin = .round
        body.shadowPath = p
        body.shadowOpacity = 0.55; body.shadowRadius = 0.010 * u; body.shadowOffset = CGSize(width: 0, height: -0.004 * u)
        pin.addSublayer(body)
        pin.addSublayer(PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.40 * r, y: 1.75 * r, width: 0.8 * r, height: 0.8 * r), transform: nil), fill: Ink.casing, scale: c.scale))
        let ring = PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.05 * u, y: -0.05 * u, width: 0.1 * u, height: 0.1 * u), transform: nil), fill: nil, scale: c.scale)
        ring.strokeColor = Ink.route.cg
        ring.lineWidth = 0.005 * u
        let card = slab(stop.card, loud: feel.chorus[i])
        card.anchorPoint = CGPoint(x: 0.5, y: 0)
        let words = stop.text.build(color: Ink.text, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(stop.line.text) ? stop.card.width - pad - stop.text.size.width : pad, y: pad * 0.75)
        let where_ = PhoneKit.label(i == 0 ? "Start" : "Stop \(i + 1)  ·  \(Self.km(stop.walked, u)) km", size: minor, weight: .medium, color: Ink.small, scale: c.scale, width: stop.card.width - 2 * pad)
        where_.position = CGPoint(x: pad + where_.bounds.width / 2, y: stop.card.height - pad * 0.8 - minor * 0.6)
        card.addSublayer(words); card.addSublayer(where_)
        let d = 0.022 * u, spot = PhoneKit.box(CGSize(width: d, height: d), radius: d, color: RGBA(1, 0.95, 0.86))
        spot.cornerCurve = .circular
        spot.borderColor = Ink.casing.cg
        spot.borderWidth = 0.18 * d
        for l in [spot, ring, pin, card] { holder.addSublayer(l) }
        return (Node(pin: pin, card: card, text: stop.text, ring: ring, spot: spot), holder)
    }

    /// A label on the map: softly lit from above, a thin light along its upper edge, its shadow baked.
    private func slab(_ size: CGSize, loud: Bool = false) -> CALayer {
        let u = unit, card = CALayer(), under = CALayer(), r = 0.036 * u, hair = max(0.0018 * u, 0.5), spill = 0.05 * u
        card.bounds = CGRect(origin: .zero, size: size)
        if shadow == nil { shadow = PhoneKit.shade(CGSize(width: 0.6 * u, height: 0.2 * u), radius: r, spill: spill, alpha: 0.72).contents.map { $0 as! CGImage } }
        under.contents = shadow
        under.frame = card.bounds.insetBy(dx: -spill, dy: -spill).offsetBy(dx: 0, dy: -0.010 * u)
        let edge = PhoneKit.panel(size, radius: r, top: .white, bottom: .white), high = loud ? RGBA(1, 0.80, 0.52, 0.95) : RGBA(0.42, 0.48, 0.62), low = loud ? RGBA(0.50, 0.32, 0.14) : RGBA(0.13, 0.15, 0.215)
        edge.colors = [low.cg, low.mixed(high, 0.25).cg, high.cg]; edge.locations = [0, 0.7, 1]
        let face = PhoneKit.panel(CGSize(width: size.width - 2 * hair, height: size.height - 2 * hair), radius: r - hair, top: loud ? RGBA(0.165, 0.118, 0.105) : Ink.cardTop, bottom: loud ? RGBA(0.080, 0.064, 0.086) : Ink.card)
        for l in [edge, face] { l.position = CGPoint(x: size.width / 2, y: size.height / 2) }
        for l in [under, edge, face] { card.addSublayer(l) }
        return card
    }

    /// The rings of light around `o`: what each lights of the streets and the windows, by the way it takes to get there.
    private func makeSpread(_ line: Int, _ word: Int) -> Spread {
        let u = unit, o = walker(feel.voice(line, word).start).at, step = 0.040 * u, n = 20
        let streets = (0..<n).map { _ in CGMutablePath() }, windows = (0..<n).map { _ in CGMutablePath() }, reach = step * CGFloat(n)
        func lit(_ s: PhoneCity.Street) -> CGFloat { city.width(s) * (s == .avenue ? 0.42 : 0.70) }
        for vertical in [true, false] {
            let mid = vertical ? o.x : o.y
            for (s, wide) in city.streets(from: mid - reach, to: mid + reach, vertical: vertical) {
                let off = s - mid, w = lit(wide)
                for k in 0..<n {
                    let a = max(CGFloat(k) * step - abs(off), 0), b = CGFloat(k + 1) * step - abs(off)
                    guard b > 0 else { continue }
                    for side in [CGFloat(1), -1] {
                        let far = side * (a + b) / 2, low = side > 0 ? a : -b
                        let at = vertical ? CGPoint(x: s, y: o.y + far) : CGPoint(x: o.x + far, y: s)
                        if city.inPark(at) || !(vertical && wide == .avenue) && city.nearWater(at) { continue }
                        streets[k].addRect(vertical ? CGRect(x: off - w / 2, y: low, width: w, height: b - a) : CGRect(x: low, y: off - w / 2, width: b - a, height: w))
                    }
                }
            }
        }
        // The boulevards run corner to corner.
        let size = city.size, ease = size.height / size.width, bit = step / 2, half = 0.0075 * u, d = hypot(size.width, size.height), nx = -size.height / d * half, ny = size.width / d * half
        for q in Int(((o.y - reach - (o.x + reach) * ease) / size.height).rounded(.down))...Int(((o.y + reach - (o.x - reach) * ease) / size.height).rounded(.up)) {
            for i in -Int(reach / bit)..<Int(reach / bit) {
                let x = CGFloat(i) * bit, a = CGPoint(x: x, y: (o.x + x) * ease + CGFloat(q) * size.height - o.y), b = CGPoint(x: x + bit, y: a.y + bit * ease), k = Int((abs(a.x + b.x) + abs(a.y + b.y)) / 2 / step)
                if k < n { streets[k].addLines(between: [CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: b.x + nx, y: b.y + ny)]); streets[k].closeSubpath() }
            }
        }
        let z = 0.0070 * u
        city.eachWindow(near: o, reach) { p in
            let k = Int((abs(p.x) + abs(p.y)) / step)
            if k < n { windows[k].addRect(CGRect(x: p.x - z / 2, y: p.y - z / 2, width: z, height: z)) }
        }
        let made = Spread(line: line, word: word, rings: (0..<n).map { k in
            (PhoneKit.shape(streets[k], fill: RGBA(1, 0.68, 0.32, 0.80), scale: context.scale), PhoneKit.shape(windows[k], fill: RGBA(1, 0.86, 0.60), scale: context.scale))
        })
        for r in made.rings { made.layer.addSublayer(r.streets); made.layer.addSublayer(r.windows) }
        made.layer.position = o
        return made
    }

    /// How far the camera goes up for a break, and where it stands.
    private func outlook(_ last: Int, _ next: Int?) -> (zoom: CGFloat, eye: CGPoint) {
        var box = CGRect(origin: stops[0].pin, size: .zero)
        for i in 0...(next ?? last) { for p in stops[i].way where i > 0 { box = box.union(CGRect(origin: p, size: .zero)) } }
        // Room at the foot for the sign.
        let u = unit, foot = 0.17 * u, side = 0.11 * u, room = CGSize(width: safe.width - 2 * side, height: safe.height - foot - 0.13 * u)
        let z = min(room.width / max(box.width, 1), room.height / max(box.height, 1), 0.46)
        return (z, CGPoint(x: box.midX + (map.midX - safe.midX) / z, y: box.midY - (safe.minY + foot + room.height / 2 - map.midY) / z))
    }

    private func pinPath(_ r: CGFloat) -> CGMutablePath {
        // A pin of our own: a disc on a stalk that comes to a point.
        let p = CGMutablePath()
        p.addArc(center: CGPoint(x: 0, y: 2.15 * r), radius: r, startAngle: -.pi * 0.14, endAngle: .pi * 1.14, clockwise: false)
        p.addQuadCurve(to: .zero, control: CGPoint(x: -0.436 * r, y: 0.73 * r))
        p.addQuadCurve(to: CGPoint(x: r * cos(-.pi * 0.14), y: r * (2.15 + sin(-.pi * 0.14))), control: CGPoint(x: 0.436 * r, y: 0.73 * r))
        p.closeSubpath()
        return p
    }

    private func makeAtlas(_ rest: LyricsFeel.Rest, _ last: Int) -> Atlas {
        let c = context, u = unit, view = outlook(last, rest.next), z = view.zoom
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (stops[0].pin.x - view.eye.x) * z, y: (stops[0].pin.y - view.eye.y) * z))
        if last > 0 { for i in 1...last { for p in stops[i].way { path.addLine(to: CGPoint(x: (p.x - view.eye.x) * z, y: (p.y - view.eye.y) * z)) } } }
        let widths = [0.052, 0.041, 0.031, 0.021, 0.0085, 0.0030].map { CGFloat($0) * u }
        func strokes(_ path: CGPath) -> [CAShapeLayer] { zip(widths, [RGBA(1, 0.58, 0.18, 0.06), RGBA(1, 0.58, 0.18, 0.08), RGBA(1, 0.60, 0.20, 0.11), RGBA(1, 0.62, 0.22, 0.18), Ink.route, RGBA(1, 0.90, 0.70)]).map { w, color in
            let l = PhoneKit.shape(path, fill: nil, scale: c.scale)
            l.strokeColor = color.cg; l.lineWidth = w; l.lineCap = .round; l.lineJoin = .round
            return l
        } }
        // The way so far, and the piece of it being walked now.
        let done0 = strokes(path), trail = strokes(CGMutablePath())
        let pins = PhoneKit.shape(CGMutablePath(), fill: Ink.route, scale: c.scale), holes = PhoneKit.shape(CGMutablePath(), fill: Ink.casing, scale: c.scale)
        pins.strokeColor = RGBA(1, 0.88, 0.66).cg; pins.lineWidth = 0.0020 * u; pins.lineJoin = .round
        let start = PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.011 * u, y: -0.011 * u, width: 0.022 * u, height: 0.022 * u), transform: nil), fill: Ink.casing, scale: c.scale)
        start.strokeColor = RGBA.white.cg; start.lineWidth = 0.0055 * u
        let ahead = PhoneKit.shape(CGMutablePath(), fill: nil, scale: c.scale)
        ahead.strokeColor = RGBA(1, 0.88, 0.66, 0.9).cg; ahead.lineWidth = 0.0060 * u; ahead.lineCap = .round; ahead.lineDashPattern = [0.0001, 0.0135 * u].map { NSNumber(value: Double($0)) }
        let goal = PhoneKit.shape(pinPath(0.021 * u), fill: Ink.casing, scale: c.scale)
        goal.strokeColor = RGBA(1, 0.86, 0.62).cg; goal.lineWidth = 0.0040 * u; goal.lineJoin = .round

        // The sign at its foot: how far to the next stop, or how far it was.
        let small = minor * 1.2, size = CGSize(width: min(0.66 * u, safe.width * 0.6), height: small * 4.0), sign = slab(size), y1 = size.height - small * 1.15, y2 = small * 1.15, edge = small * 1.3
        var figures: PhoneFigures?, walks: CALayer?, done: CALayer?, along: (from: CGFloat, to: CGFloat) = (0, 0)
        let left = PhoneKit.label(rest.next.map { "Stop \($0 + 1)" } ?? c.title, size: small, weight: .semibold, color: Ink.text, scale: c.scale, width: size.width * 0.55)
        left.position = CGPoint(x: edge + left.bounds.width / 2, y: rest.next == nil ? y1 : y1)
        sign.addSublayer(left)
        if rest.next == nil {
            let far = PhoneKit.label("\(stops.count) stops  ·  \(Self.km(stops[last].walked, u)) km", size: small, weight: .medium, color: Ink.small, scale: c.scale, width: size.width - 2 * edge)
            far.position = CGPoint(x: edge + far.bounds.width / 2, y: y2)
            let mark = PhoneKit.symbol("figure.walk", box: small * 1.7, color: Ink.hot, scale: c.scale)
            mark.position = CGPoint(x: size.width - edge - small * 0.7, y: size.height / 2)
            sign.addSublayer(far); sign.addSublayer(mark)
        } else {
            let f = PhoneFigures(size: small, weight: .medium, color: Ink.small, scale: c.scale, fromRight: true, extra: " km")
            f.layer.position = CGPoint(x: size.width - edge, y: y1 - small * 0.36)
            sign.addSublayer(f.layer); figures = f
            along = (edge + small * 0.2, size.width - edge - small * 0.35)
            let bed = CGMutablePath(); bed.move(to: CGPoint(x: along.from, y: y2)); bed.addLine(to: CGPoint(x: along.to, y: y2))
            let dots = PhoneKit.shape(bed, fill: nil, scale: c.scale), line = PhoneKit.shape(bed, fill: nil, scale: c.scale)
            dots.strokeColor = RGBA(1, 1, 1, 0.34).cg; dots.lineWidth = small * 0.20; dots.lineCap = .round; dots.lineDashPattern = [0.0001, small * 0.52].map { NSNumber(value: Double($0)) }
            line.strokeColor = Ink.route.cg; line.lineWidth = small * 0.24; line.lineCap = .round
            let end = PhoneKit.shape(pinPath(small * 0.33), fill: Ink.route, scale: c.scale)
            end.position = CGPoint(x: along.to, y: y2 - small * 0.10)
            let me = PhoneKit.box(CGSize(width: small * 0.95, height: small * 0.95), radius: small, color: .white), heart = PhoneKit.box(CGSize(width: small * 0.60, height: small * 0.60), radius: small, color: Ink.route)
            me.cornerCurve = .circular; heart.cornerCurve = .circular
            heart.position = CGPoint(x: small * 0.475, y: small * 0.475)
            me.addSublayer(heart)
            me.position = CGPoint(x: along.from, y: y2)
            for l in [dots, line, end, me] { sign.addSublayer(l) }
            walks = me; done = line
        }
        let a = Atlas(rest: rest, stop: last, zoom: z, eye: view.eye, strokes: done0, widths: widths, pins: pins, holes: holes, start: start, ahead: ahead, goal: goal, trail: trail, figures: figures, walker: walks, done: done)
        a.track = along
        // Farther up than its tiles reach, the city is drawn again, from there.
        if z < nearest * 1.02 {
            let spare = 0.36 * u, seen = CGRect(x: view.eye.x - map.width / 2 / z, y: view.eye.y - map.height / 2 / z, width: map.width / z, height: map.height / z).insetBy(dx: -spare, dy: -spare)
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: seen.width * z, height: seen.height * z)
            l.contents = city.atlas(seen, zoom: z, scale: min(c.scale, (2_600_000 / (l.bounds.width * l.bounds.height)).squareRoot()), seed: c.seed)
            a.layer.addSublayer(l); a.map = l
        }
        let mean = last > 0 ? stops[last].walked / CGFloat(last) * z : u
        a.pinSize = min(max(mean / (0.115 * u), 0.34), 0.80)
        for l in done0 { a.way.addSublayer(l) }
        sign.position = CGPoint(x: safe.midX, y: safe.minY + size.height / 2)
        a.sign.addSublayer(sign)
        for l in [a.layer, a.way] + trail + [ahead, start, goal, pins, holes] { dawn.addSublayer(l) }
        odometer.superlayer.map { $0.insertSublayer(a.sign, above: odometer) }
        return a
    }
    /// As far out as the tiles still cover the screen.
    private var nearest: CGFloat { max(map.width / city.size.width / 4, map.height / city.size.height / 3) }

    private static func km(_ d: CGFloat, _ u: CGFloat) -> String { String(format: "%.2f", Double(d / u) * 0.21) }

    /// Where the walker is, and how much of the way to the stop ahead is behind them.
    private func walker(_ t: Double) -> (at: CGPoint, stop: Int, share: CGFloat) {
        var i = 0, hi = stops.count
        while i < hi { let m = (i + hi) / 2; if stops[m].line.start <= t { i = m + 1 } else { hi = m } }
        guard i > 0 else { return (stops[0].pin, 0, 1) }
        // Without motion nobody walks: the way appears with the stop.
        guard i < stops.count, !context.reduceMotion else { return (stops[i - 1].pin, i - 1, 1) }
        let a = stops[i - 1].line.start, x = LyricsEase.clamp((t - a) / max(stops[i].line.start - a, 0.01))
        let share = CGFloat(0.35 * x + 0.65 * LyricsEase.smooth(x)), way = stops[i].way
        var left = share * stops[i].length
        for (p, q) in zip(way, way.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if left <= d, d > 0 { return (CGPoint(x: p.x + (q.x - p.x) * left / d, y: p.y + (q.y - p.y) * left / d), i, share) }
            left -= d
        }
        return (stops[i].pin, i, share)
    }

    override func render(at t: Double) {
        guard !stops.isEmpty else { return }
        let c = context, u = unit, s = safe, still = c.reduceMotion
        // The host's title card is under the map until the first line.
        screen.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        guard !screen.isHidden else { return }
        let walk = walker(t)

        // The camera: standing by a stop, leaning after the walker, then on to the next.
        let k = max(started(comes, t) - 1, 0), here = stops[k]
        func stand(_ i: Int) -> CGPoint {
            var v = stops[i].view
            if !still, t > stops[i].line.start {
                let to = walk.stop > i + 1 ? stops[i + 1].pin : walk.stop == i + 1 ? walk.at : stops[i].pin
                v.x += (to.x - stops[i].pin.x) * 0.10; v.y += (to.y - stops[i].pin.y) * 0.10
            }
            return v
        }
        var eye = stand(k), zoom = here.zoom, dip = 1.0
        if k > 0, t < here.arrive {
            let x = LyricsEase.clamp((t - here.leave) / (here.arrive - here.leave))
            if still {
                // No travel: the picture goes out and comes back at the next stop.
                let cut = max(here.line.start - 0.16, here.leave)
                if t < cut { eye = stops[k - 1].view; zoom = stops[k - 1].zoom }
                dip = t < cut ? LyricsEase.clamp((cut - t) / 0.16) : LyricsEase.clamp((t - cut) / 0.26)
            } else {
                let e = CGFloat(x * x * x * (x * (6 * x - 15) + 10)), from = stand(k - 1)
                eye = CGPoint(x: from.x + (eye.x - from.x) * e, y: from.y + (eye.y - from.y) * e)
                zoom = stops[k - 1].zoom + (zoom - stops[k - 1].zoom) * e
            }
        }
        if still { zoom = 1 }
        // A held note opens the view a little, for the light to run into. A break takes it all the way up.
        let lift = feel.lift(at: t)
        if !still { for w in held[k] { zoom *= 1 - 0.06 * CGFloat(feel.voice(k, w).swell(t)) } }
        let rest = feel.rest(at: t), up = rest == nil ? 0 : feel.calm(at: t, after: 0.9, rise: 2.0, fall: 1.5, lead: 0.30)
        if up <= 0 { atlas.map { $0.sign.removeFromSuperlayer(); dawn.sublayers = nil }; atlas = nil }
        else if let rest, atlas?.rest != rest { atlas?.sign.removeFromSuperlayer(); dawn.sublayers = nil; atlas = makeAtlas(rest, rest.next.map { $0 - 1 } ?? stops.count - 1) }
        var far = 0.0
        if let a = atlas {
            if still {
                far = up > 0.5 ? 1 : 0
                if far > 0 { zoom = a.zoom; eye = a.eye }
                dip = min(dip, abs(2 * up - 1))
            } else {
                let from = zoom, to = min(a.zoom, from * 0.98)
                zoom = from * CGFloat(pow(Double(to / from), up))
                let part = (1 / zoom - 1 / from) / (1 / to - 1 / from)
                eye = CGPoint(x: eye.x + (a.eye.x - eye.x) * part, y: eye.y + (a.eye.y - eye.y) * part)
                far = LyricsEase.smooth(up * 2.2)
            }
        }
        let mid = CGPoint(x: map.midX, y: map.midY)
        func project(_ p: CGPoint) -> CGPoint { CGPoint(x: mid.x + (p.x - eye.x) * zoom, y: mid.y + (p.y - eye.y) * zoom) }

        world.put(project(.zero))
        let m = CGAffineTransform(scaleX: zoom, y: zoom)
        if world.affineTransform() != m { world.setAffineTransform(m) }
        let ox = ((eye.x - map.width / 2 / zoom) / city.size.width).rounded(.down), oy = ((eye.y - map.height / 2 / zoom) / city.size.height).rounded(.down)
        // From up there it has one river, the one nearest the walk: the tile's others go as the camera rises.
        let wet = atlas.map { Int((($0.eye.y - city.bank) / city.size.height).rounded()) } ?? 0
        // From far up another drawing of the city takes over from its tiles.
        let high = atlas?.map == nil ? 0 : LyricsEase.smooth(Double((nearest * 1.45 - zoom) / (nearest * 0.42)))
        for (i, l) in tiles.enumerated() {
            let i0 = i % 5, j0 = i / 5
            let need = high < 1 && (CGFloat(i0) + ox) * city.size.width < eye.x + map.width / 2 / zoom && (CGFloat(j0) + oy) * city.size.height < eye.y + map.height / 2 / zoom
            if seen[i] != need { seen[i] = need; l.isHidden = !need }
            guard need else { continue }
            l.put(CGPoint(x: (ox + CGFloat(i0)) * city.size.width, y: (oy + CGFloat(j0)) * city.size.height))
            if i < dry.count { dry[i].fade(Int(oy) + j0 == wet ? 0 : far) }
        }
        for (i, l) in evening.enumerated() {
            l.fade(lift * (1 - far))
            if lift > 0 { l.put(CGPoint(x: (ox + CGFloat(i % 2)) * city.size.width, y: (oy + CGFloat(i / 2)) * city.size.height)) }
        }
        dusk.fade(1 - 0.30 * lift - 0.45 * far)
        world.fade(dip)
        light(t, k, away: far)

        let n = started(starts, t), shown = max(n - 5, 0)..<n
        let corner = CGSize(width: s.minX + pill.width + 0.01 * u, height: s.minY + pill.height + 0.01 * u)
        // The route so far, from the stops still near, drawn about the first of them so its
        // numbers stay small however long the walk.
        let start = max(walk.stop - 7, 0), o = stops[start].pin, path = CGMutablePath(), near = far < 1
        path.move(to: .zero)
        if near, walk.stop > start {
            for i in (start + 1)...walk.stop {
                var left = i < walk.stop || still ? stops[i].length : stops[i].length * walk.share
                for (a, b) in zip(stops[i].way, stops[i].way.dropFirst()) {
                    let d = hypot(b.x - a.x, b.y - a.y), k = d > 0 ? min(left / d, 1) : 1
                    path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * k - o.x, y: a.y + (b.y - a.y) * k - o.y))
                    left -= d
                    if left <= 0 { break }
                }
            }
        }
        for l in route { l.fade(1 - far); if near { l.put(o); l.path = path } }
        for l in blaze { l.fade(lift * (1 - far)); if lift > 0 { l.put(o); l.path = path } }
        lamp.put(walk.at)
        // The light it carries: wider in the chorus and while a note is held.
        let glow = CGFloat(1 + 0.35 * lift + 1.05 * shining)
        lamp.size(glow, glow); lamp.fade(1 - far)
        let p = project(walk.at), beat = still ? 0.5 : 0.5 - 0.5 * cos(t * 2 * .pi / 1.6)
        head.put(p); halo.put(p)
        head.fade(dip)
        halo.fade(dip * (0.35 + 0.65 * (1 - beat)))
        let swell = CGAffineTransform(scaleX: CGFloat(0.75 + 0.35 * beat), y: CGFloat(0.75 + 0.35 * beat))
        halo.setAffineTransform(swell)
        distance.set(Self.km(stops[walk.stop].walked - stops[walk.stop].length * (still ? 0 : 1 - walk.share), u) + " km")

        if let atlas { pose(atlas, t, zoom: zoom, up: CGFloat(up), far: far, dip: dip, walk: walk, project) }
        deck.show(far < 1 ? shown : 0..<0)
        dip *= max(0, 1 - 1.7 * far)
        for (i, e) in deck.nodes {
            let stop = stops[i], at = project(stop.pin), x = t - starts[i], node = e.node
            let fall = still || x > 2 ? 0 : abs(1 - LyricsEase.spring(x, response: 0.36, damping: 0.50))
            node.pin.put(CGPoint(x: at.x, y: at.y + 0.20 * u * CGFloat(fall)))
            node.pin.fade(dip * LyricsEase.ramp(x, from: 0, 0.08))
            let wave = LyricsEase.ramp(x, from: 0.09, 0.7)
            node.ring.put(at)
            node.spot.put(at)
            node.spot.fade(dip * LyricsEase.ramp(x, from: 0.05, 0.1))
            node.ring.fade(still || wave <= 0 || wave >= 1 ? 0 : 0.8 * (1 - wave))
            if wave > 0, wave < 1 { let k = CGFloat(0.2 + LyricsEase.outCubic(wave)); node.ring.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
            // Its card: full size while it's sung, small and quiet once the walk has moved on.
            func gone(_ j: Int) -> Double { j < stops.count ? LyricsEase.smooth(LyricsEase.ramp(t, from: stops[j].leave, max(stops[j].arrive - stops[j].leave, 0.1))) : 0 }
            let past = gone(i + 1), after = gone(i + 2)
            var k = CGFloat(1 - 0.40 * past)
            if !still, x < 2 { k *= CGFloat(0.72 + 0.28 * LyricsEase.spring(x - 0.06, response: 0.38, damping: 0.66)) }
            // It comes down on the pin.
            let foot = CGPoint(x: at.x, y: at.y + stem * (1 - 0.10 * CGFloat(past)) + 0.20 * u * CGFloat(fall))
            node.card.put(foot)
            let m = CGAffineTransform(scaleX: k, y: k)
            if node.card.affineTransform() != m { node.card.setAffineTransform(m) }
            let half = stop.card.width * k / 2, room = min(foot.x - half - s.minX, s.maxX - foot.x - half, s.maxY - foot.y - stop.card.height * k, foot.y - s.minY,
                           max(foot.x - half - corner.width, foot.y - corner.height))
            let inside = past > 0 ? LyricsEase.smooth(1 + Double(room / (0.015 * u))) : 1
            node.card.fade(dip * LyricsEase.ramp(x, from: 0.06, 0.12) * (1 - 0.12 * past) * (1 - after) * inside)
            stop.text.pose(t, .tint(Ink.text, Ink.hot), still: still)
        }
    }

    /// How bright the held note's light is now.
    private var shining = 0.0

    /// A held note's light runs out from the walker along the streets, and windows come on as it passes.
    private func light(_ t: Double, _ k: Int, away: Double) {
        shining = 0
        var on: (Int, Int)?
        // A long note may still be fading as the next line begins.
        for i in [k - 1, k, k + 1] where stops.indices.contains(i) { for w in held[i] { let v = feel.voice(i, w); if t > v.start, t < v.end + 1.1 { on = (i, w) } } }
        guard let on, away < 1 else { spread?.layer.removeFromSuperlayer(); spread = nil; return }
        if spread?.line != on.0 || spread?.word != on.1 {
            spread?.layer.removeFromSuperlayer()
            let made = makeSpread(on.0, on.1)
            world.insertSublayer(made.layer, below: lamp)
            spread = made
        }
        guard let spread else { return }
        let v = feel.voice(on.0, on.1), long = v.end - v.start, n = Double(spread.rings.count), still = context.reduceMotion
        // It goes on spreading for as long as the note lasts; a short one doesn't get as far.
        let reach = n * (0.55 + 0.45 * LyricsEase.clamp(long / 2.4)), front = still ? reach : reach * (1 - pow(1 - LyricsEase.clamp((t - v.start) / long), 2.6)) + 1.5
        let gone = LyricsEase.smooth(LyricsEase.ramp(t, from: v.end, 1.1)), strong = (0.45 + 0.55 * v.held) * (still ? LyricsEase.ramp(t, from: v.start, 0.4) : 1) * (1 - gone) * (1 - away)
        shining = v.held * LyricsEase.smooth((t - v.start) / 0.8) * (1 - gone)
        for (i, r) in spread.rings.enumerated() {
            let d = Double(i), there = LyricsEase.smooth((front - d) / 3), crest = max(0, 1 - abs(front - d - 3) / 3.5), fall = 1 - 0.70 * d / n
            r.streets.fade(strong * there * (0.62 * fall + 0.38 * crest) * fall)
            r.windows.fade(strong * there * (0.55 + 0.45 * fall))
        }
    }

    /// The whole walk, all its pins, what's left of the way to the next stop and the sign that counts it.
    private func pose(_ a: Atlas, _ t: Double, zoom: CGFloat, up: CGFloat, far: Double, dip: Double, walk: (at: CGPoint, stop: Int, share: CGFloat), _ project: (CGPoint) -> CGPoint) {
        let u = unit, o = project(a.eye), k = zoom / a.zoom, still = context.reduceMotion
        dawn.fade(far * dip)
        if let l = a.map {
            l.put(o); l.size(k, k)
            l.fade(still ? 1 : LyricsEase.smooth(Double((nearest * 1.45 - zoom) / (nearest * 0.42))))
        }
        a.way.put(o); a.way.size(k, k)
        if a.posed.zoom != zoom || a.posed.eye != o {
            a.posed = (zoom, o)
            for (l, w) in zip(a.strokes, a.widths) { l.lineWidth = w / k }
            // The pins keep their size on the screen; the more of them, the smaller.
            let q = 1 + (a.pinSize - 1) * up, one = pinPath(0.026 * u * q), all = CGMutablePath(), holes = CGMutablePath(), d = 0.021 * u * q
            for i in 0...a.stop where i > 0 || a.stop == 0 {
                let p = project(stops[i].pin)
                all.addPath(one, transform: CGAffineTransform(translationX: p.x, y: p.y))
                holes.addEllipse(in: CGRect(x: p.x - d / 2, y: p.y + 0.0559 * u * q - d / 2, width: d, height: d))
            }
            a.pins.path = all; a.holes.path = holes
            a.start.put(project(stops[0].pin)); a.start.isHidden = a.stop == 0
            a.goal.size(q, q)
        }
        a.sign.fade(LyricsEase.smooth(Double(up) * 2 - 0.9) * dip)
        a.sign.put(CGPoint(x: 0, y: still ? 0 : -0.03 * u * (1 - up)))
        guard let next = a.rest.next, !still else { a.ahead.isHidden = true; a.goal.isHidden = a.rest.next == nil; if let n = a.rest.next { a.goal.put(project(stops[n].pin)) }; signal(a, still ? LyricsEase.clamp((t - a.rest.start) / (a.rest.end - a.rest.start)) : 1); return }
        // From the walker on: dots, to a pin that isn't there yet.
        let way = stops[next].way, path = CGMutablePath(), share = walk.stop == next ? walk.share : 0
        var left = share * stops[next].length
        let behind = CGMutablePath()
        behind.move(to: project(way[0]))
        path.move(to: project(walk.at))
        for (p, q) in zip(way, way.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if left < d { path.addLine(to: project(q)) } else { behind.addLine(to: project(q)) }
            left -= d
        }
        behind.addLine(to: project(walk.at))
        a.ahead.path = path
        for l in a.trail { l.path = behind }
        a.goal.put(project(stops[next].pin))
        signal(a, Double(share))
    }

    private func signal(_ a: Atlas, _ share: Double) {
        guard let next = a.rest.next, let me = a.walker, let done = a.done else { return }
        a.figures?.set(Self.km(stops[next].length * CGFloat(1 - share), unit) + " km")
        me.put(CGPoint(x: a.track.from + (a.track.to - a.track.from) * CGFloat(share), y: me.position.y))
        if done.isKind(of: CAShapeLayer.self) { (done as! CAShapeLayer).strokeEnd = CGFloat(share) }
    }
}

/// A city that isn't anywhere: a grid of uneven streets with an avenue cut across it, a river and
/// some parks. It's drawn once, as a tile whose edges meet, so a walk of any length crosses it.
private final class PhoneCity {
    let size: CGSize
    /// The tile and a hair more, to cover the seam between two.
    let drawn: CGSize
    let xs: [CGFloat], ys: [CGFloat]
    private(set) var picture: CGImage?
    /// Every window lit and the light it throws, to lay over the picture (`lightUp`).
    private(set) var lights: CGImage?
    /// The part of the tile the river runs through, as it is without it: laid over all but one row of tiles when
    /// the whole walk is seen, or the same river would run through it over and over.
    private(set) var dry: (picture: CGImage, frame: CGRect)?
    /// The river's middle.
    var bank: CGFloat { river.y }
    enum Street { case lane, street, avenue }
    /// Where the windows are, block by block; and the parks.
    private var windows: [[CGPoint]] = [], parks: [CGRect] = []
    private let unit: CGFloat, wide: (x: [Bool], y: [Bool]), river: (y: CGFloat, a: CGFloat, b: CGFloat, phase: Double, half: CGFloat)

    /// Displays of one size share it.
    private static var made: [(key: String, city: Weak)] = []
    private final class Weak { weak var city: PhoneCity?; init(_ c: PhoneCity) { city = c } }

    static func make(size: CGSize, unit: CGFloat, scale: CGFloat, seed: UInt64) -> PhoneCity {
        let key = "\(size)|\(scale)|\(seed)"
        made.removeAll { $0.city.city == nil }
        if let c = made.first(where: { $0.key == key })?.city.city { return c }
        let c = PhoneCity(view: size, unit: unit, scale: scale, seed: seed)
        made.append((key, Weak(c)))
        return c
    }

    private init(view: CGSize, unit u: CGFloat, scale: CGFloat, seed: UInt64) {
        let size = CGSize(width: max(view.width * 1.25, 2.6 * u), height: max(view.height * 1.25, 2.1 * u))
        self.size = size
        unit = u
        func streets(_ length: CGFloat, _ step: CGFloat, _ salt: Int) -> [CGFloat] {
            var r = LyricsSeed(seed, salt)
            let n = max(Int((length / step).rounded()), 3), w = (0..<n).map { _ in CGFloat(r.range(0.72, 1.28)) }, k = length / w.reduce(0, +)
            var x: CGFloat = 0
            return w.map { d in defer { x += d * k }; return x }
        }
        xs = streets(size.width, 0.235 * u, 11)
        ys = streets(size.height, 0.165 * u, 12)
        wide = (xs.indices.map { $0 % 3 == 0 }, ys.indices.map { $0 % 4 == 0 })
        var r = LyricsSeed(seed, 13)
        river = (size.height * CGFloat(r.range(0.16, 0.26)), 0.13 * u, 0.05 * u, r.range(0, 6), 0.070 * u)
        // As sharp as the screen, up to about 8 million pixels.
        let sharp = min(scale, (8_000_000 / (size.width * size.height)).squareRoot())
        drawn = CGSize(width: size.width + 2 / sharp, height: size.height + 2 / sharp)
        picture = PhoneKit.picture(drawn, sharp) { self.draw($0, seed) }
        let reach = river.a + river.b + river.half + 0.03 * u, low = ((river.y - reach) * sharp).rounded(.down) / sharp
        let band = CGRect(x: 0, y: low, width: drawn.width, height: (2 * reach * sharp).rounded(.up) / sharp)
        dry = PhoneKit.picture(band.size, sharp) { $0.translateBy(x: 0, y: -low); self.draw($0, seed, dry: true) }.map { ($0, band) }
    }

    func point(_ i: Int, _ j: Int) -> CGPoint {
        func at(_ v: [CGFloat], _ k: Int, _ length: CGFloat) -> CGFloat {
            let q = Int((Double(k) / Double(v.count)).rounded(.down))
            return v[k - q * v.count] + CGFloat(q) * length
        }
        return CGPoint(x: at(xs, i, size.width), y: at(ys, j, size.height))
    }

    func width(_ s: Street) -> CGFloat { (s == .avenue ? 0.0265 : s == .street ? 0.0155 : 0.0100) * unit }
    private func kind(_ k: Int, vertical: Bool) -> Street {
        let n = vertical ? xs.count : ys.count, q = ((k % n) + n) % n
        return (vertical ? wide.x[q] : wide.y[q]) ? .avenue : q % (vertical ? 3 : 4) == (vertical ? 1 : 2) ? .street : .lane
    }
    /// The streets between two places, however far from the tile.
    func streets(from a: CGFloat, to b: CGFloat, vertical: Bool) -> [(CGFloat, Street)] {
        let v = vertical ? xs : ys, length = vertical ? size.width : size.height, q = Int((a / length).rounded(.down)), e = Int((b / length).rounded(.down))
        return (q...max(q, e)).flatMap { t in v.indices.map { (v[$0] + CGFloat(t) * length, kind($0, vertical: vertical)) } }.filter { $0.0 > a && $0.0 < b }
    }
    /// The windows around `o`, from `o`.
    func eachWindow(near o: CGPoint, _ reach: CGFloat, _ body: (CGPoint) -> Void) {
        let x0 = Int(((o.x - reach) / size.width).rounded(.down)), x1 = Int(((o.x + reach) / size.width).rounded(.down)), y0 = Int(((o.y - reach) / size.height).rounded(.down)), y1 = Int(((o.y + reach) / size.height).rounded(.down))
        for q in x0...x1 { for r in y0...y1 { for block in windows {
            guard let f = block.first else { continue }
            let dx = CGFloat(q) * size.width - o.x, dy = CGFloat(r) * size.height - o.y
            if abs(f.x + dx) > reach + 0.4 * unit || abs(f.y + dy) > reach + 0.4 * unit { continue }
            for p in block { body(CGPoint(x: p.x + dx, y: p.y + dy)) }
        } } }
    }

    private func water(_ x: CGFloat) -> CGFloat {
        let a = Double(x / size.width) * 2 * .pi
        return river.y + river.a * CGFloat(sin(a + river.phase)) + river.b * CGFloat(sin(3 * a + river.phase * 2))
    }
    func inPark(_ p: CGPoint) -> Bool {
        let q = CGPoint(x: p.x - (p.x / size.width).rounded(.down) * size.width, y: p.y - (p.y / size.height).rounded(.down) * size.height)
        return parks.contains { $0.contains(q) }
    }
    func nearWater(_ p: CGPoint) -> Bool {
        var d = (p.y - water(p.x)).truncatingRemainder(dividingBy: size.height)
        if d < 0 { d += size.height }
        return min(d, size.height - d) < river.half + 0.035 * unit
    }
    /// Whether the way between two crossings leaves dry land anywhere but on a bridge.
    func crosses(_ i: Int, _ j: Int, _ k: Int, _ l: Int, flatFirst: Bool) -> Bool {
        let a = point(i, j), b = point(k, l), y = flatFirst ? a.y : b.y, up = flatFirst ? k : i
        if nearWater(b) { return true }
        for s in 0...10 where nearWater(CGPoint(x: a.x + (b.x - a.x) * CGFloat(s) / 10, y: y)) { return true }
        let q = ((up % xs.count) + xs.count) % xs.count
        if wide.x[q] { return false }
        let x = flatFirst ? b.x : a.x
        for s in 0...10 where nearWater(CGPoint(x: x, y: a.y + (b.y - a.y) * CGFloat(s) / 10)) { return true }
        return false
    }

    private func draw(_ c: CGContext, _ seed: UInt64, dry: Bool = false) {
        let u = unit, w = size.width, h = size.height, all = CGRect(x: 0, y: 0, width: w + u, height: h + u)
        let gutter = RGBA(0.043, 0.054, 0.090), land = RGBA(0.068, 0.083, 0.130), roof = RGBA(0.235, 0.275, 0.405)
        let lane = RGBA(0.105, 0.127, 0.190), street = RGBA(0.143, 0.171, 0.250), road = RGBA(0.215, 0.253, 0.355), boulevard = RGBA(0.262, 0.305, 0.418)
        let park = RGBA(0.058, 0.158, 0.128), sea = RGBA(0.044, 0.122, 0.215)
        c.setFillColor(gutter.cg); c.fill(all)
        let gx = xs + [w], gy = ys + [h]
        var r = LyricsSeed(seed, 21)
        func round(_ b: CGRect, _ k: CGFloat, _ color: RGBA) {
            let k = min(k, b.width / 2, b.height / 2)
            c.addPath(CGPath(roundedRect: b, cornerWidth: k, cornerHeight: k, transform: nil)); c.setFillColor(color.cg); c.fillPath()
        }
        var block: [CGPoint] = []
        // One building: its shadow, its roof, the light on its far edge, and its windows.
        func house(_ b: CGRect, _ bias: Double, count: Int) {
            guard b.width > 0.006 * u, b.height > 0.006 * u else { return }
            c.setFillColor(RGBA(0.02, 0.025, 0.05, 0.55).cg); c.fill(b.offsetBy(dx: 0.0026 * u, dy: -0.0026 * u))
            let tone = land.mixed(roof, min(max(r.range(0.08, 0.36) + bias, 0.04), 0.55))
            c.setFillColor(tone.cg); c.fill(b)
            c.setFillColor(tone.mixed(roof, 0.42).cg); c.fill(CGRect(x: b.minX, y: b.maxY - 0.0017 * u, width: b.width, height: 0.0017 * u))
            let z = 0.0052 * u
            for k in 0..<count {
                let side = r.next() < 0.5, x = side ? CGFloat(r.next()) : (r.next() < 0.5 ? 0.12 : 0.88), y = side ? (r.next() < 0.5 ? 0.14 : 0.86) : CGFloat(r.next())
                let p = CGPoint(x: b.minX + z / 2 + (b.width - z) * x, y: b.minY + z / 2 + (b.height - z) * y)
                block.append(p)
                if k == 0, r.next() < 0.36 {      // a light left on
                    c.setFillColor(RGBA(1, 0.80, 0.48, r.range(0.25, 0.80)).cg)
                    c.fill(CGRect(x: p.x - z / 2, y: p.y - z / 2, width: z, height: z))
                }
            }
        }
        // The blocks, each with a character of its own.
        for i in xs.indices { for j in ys.indices {
            func half(_ k: Int, _ v: Bool) -> CGFloat { width(kind(k, vertical: v)) / 2 + 0.0035 * u }
            let x0 = gx[i] + half(i, true), y0 = gy[j] + half(j, false), b = CGRect(x: x0, y: y0, width: gx[i + 1] - half(i + 1, true) - x0, height: gy[j + 1] - half(j + 1, false) - y0)
            block = []
            round(b, 0.008 * u, land)
            let inner = b.insetBy(dx: 0.0048 * u, dy: 0.0048 * u), bias = r.range(-0.07, 0.09), what = r.next(), gap = 0.0030 * u
            if what < 0.20 {
                // Houses round a yard.
                let deep = min(inner.width, inner.height) * CGFloat(r.range(0.24, 0.32)), yard = inner.insetBy(dx: deep + gap, dy: deep + gap)
                round(yard, 0.006 * u, land.mixed(park, r.next() < 0.6 ? 0.75 : 0.1))
                for top in [true, false] {
                    var x = inner.minX
                    while x < inner.maxX - 0.012 * u { let d = min(CGFloat(r.range(0.040, 0.085)) * u, inner.maxX - x); house(CGRect(x: x, y: top ? inner.maxY - deep : inner.minY, width: d - gap, height: deep), bias, count: 3); x += d }
                    var y = inner.minY + deep + gap
                    while y < inner.maxY - deep - 0.012 * u { let d = min(CGFloat(r.range(0.035, 0.070)) * u, inner.maxY - deep - y); house(CGRect(x: top ? inner.maxX - deep : inner.minX, y: y, width: deep, height: d - gap), bias, count: 2); y += d }
                }
            } else if what < 0.34 {
                // One or two large ones, with something on the roof.
                let split = inner.width > 0.17 * u ? CGFloat(r.range(0.38, 0.62)) : 1
                for part in [CGRect(x: inner.minX, y: inner.minY, width: inner.width * split - gap, height: inner.height), CGRect(x: inner.minX + inner.width * split, y: inner.minY, width: inner.width * (1 - split), height: inner.height)] where part.width > 0.03 * u {
                    house(part, bias + 0.10, count: 9)
                    let top = part.insetBy(dx: part.width * 0.18, dy: part.height * 0.20)
                    c.setStrokeColor(land.mixed(roof, 0.55).cg); c.setLineWidth(0.0014 * u); c.stroke(top)
                    c.setFillColor(land.mixed(roof, 0.48).cg); c.fill(CGRect(x: top.minX + top.width * CGFloat(r.range(0.1, 0.6)), y: top.minY + top.height * CGFloat(r.range(0.1, 0.5)), width: top.width * 0.22, height: top.height * 0.30))
                }
            } else if what < 0.40 {
                // A square, with trees and a fountain.
                round(inner, 0.012 * u, land.mixed(roof, 0.16))
                let trees = max(Int(inner.width / (0.024 * u)), 2)
                for k in 0..<trees { for y in [inner.minY + 0.012 * u, inner.maxY - 0.012 * u] {
                    let d = 0.0125 * u, x = inner.minX + (CGFloat(k) + 0.5) * inner.width / CGFloat(trees)
                    c.setFillColor(park.mixed(.white, 0.05).cg); c.fillEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
                } }
                let d = min(inner.width, inner.height) * 0.30
                c.setFillColor(sea.mixed(.white, 0.05).cg); c.fillEllipse(in: CGRect(x: inner.midX - d / 2, y: inner.midY - d / 2, width: d, height: d))
                c.setStrokeColor(land.mixed(roof, 0.5).cg); c.setLineWidth(0.0024 * u); c.strokeEllipse(in: CGRect(x: inner.midX - d / 2, y: inner.midY - d / 2, width: d, height: d))
            } else {
                // Rows of lots, back to back.
                let k = CGFloat(r.range(0.38, 0.62))
                for row in 0..<2 {
                    var x = inner.minX
                    let y = row == 0 ? inner.minY : inner.minY + inner.height * k + 0.0035 * u, tall = row == 0 ? inner.height * k - 0.0035 * u : inner.height * (1 - k) - 0.0035 * u, small = what > 0.72
                    while x < inner.maxX - 0.010 * u {
                        let d = min(CGFloat(small ? r.range(0.022, 0.046) : r.range(0.036, 0.090)) * u, inner.maxX - x), back = CGFloat(r.range(0, 0.22)) * tall
                        house(CGRect(x: x, y: row == 0 ? y : y + back, width: d - gap, height: tall - back), bias, count: small ? 1 : 3)
                        x += d
                    }
                }
            }
            // Not where the river and the boulevard will run.
            if !dry { windows.append(block.filter { p in
                abs(p.y - water(p.x)) > river.half + 0.022 * u && abs(p.x * h - p.y * w) / hypot(w, h) > 0.026 * u
            }) }
        } }
        func lines(_ v: [(CGPoint, CGPoint)], _ width: CGFloat, _ color: RGBA) {
            c.setStrokeColor(color.cg); c.setLineWidth(width); c.setLineCap(.butt)
            for (a, b) in v { c.move(to: a); c.addLine(to: b) }
            c.strokePath()
        }
        func down(_ k: Int) -> (CGPoint, CGPoint) { (CGPoint(x: gx[k], y: -u), CGPoint(x: gx[k], y: h + u)) }
        func over(_ k: Int) -> (CGPoint, CGPoint) { (CGPoint(x: -u, y: gy[k]), CGPoint(x: w + u, y: gy[k])) }
        func some(_ s: Street) -> [(CGPoint, CGPoint)] { gx.indices.filter { kind($0, vertical: true) == s }.map(down) + gy.indices.filter { kind($0, vertical: false) == s }.map(over) }
        lines(some(.lane), width(.lane), lane)
        lines(some(.street), width(.street), street)
        // Parks, a few blocks each, with paths, trees in clumps and a pond.
        for k in 0..<4 {
            let i = min(Int(r.next() * Double(xs.count)), xs.count - 2), j = min(Int((Double(k) + r.next()) / 4 * Double(ys.count)), ys.count - 2)
            let i2 = min(i + 1 + Int(r.next() * 2), xs.count), j2 = min(j + 1 + Int(r.next() * 3), ys.count)
            let b = CGRect(x: gx[i], y: gy[j], width: gx[i2] - gx[i], height: gy[j2] - gy[j]).insetBy(dx: 0.012 * u, dy: 0.012 * u)
            if !dry { parks.append(b) }
            for q in i..<i2 { for p in j..<j2 { windows[q * ys.count + p] = [] } }
            round(b.insetBy(dx: -0.003 * u, dy: -0.003 * u), 0.020 * u, park.mixed(.black, 0.35))
            round(b, 0.018 * u, park)
            c.saveGState()
            c.addPath(CGPath(roundedRect: b, cornerWidth: 0.018 * u, cornerHeight: 0.018 * u, transform: nil)); c.clip()
            for _ in 0..<5 { PhoneKit.pool(c, CGPoint(x: b.minX + b.width * CGFloat(r.next()), y: b.minY + b.height * CGFloat(r.next())), CGFloat(r.range(0.05, 0.11)) * u, RGBA(0.10, 0.26, 0.19, 0.5)) }
            if b.width * b.height > 0.05 * u * u {
                let e = CGRect(x: b.minX + b.width * CGFloat(r.range(0.45, 0.62)), y: b.minY + b.height * CGFloat(r.range(0.22, 0.45)), width: b.width * 0.26, height: min(b.height * 0.22, b.width * 0.2))
                c.setFillColor(sea.cg); c.fillEllipse(in: e); c.setStrokeColor(park.mixed(.white, 0.12).cg); c.setLineWidth(0.0025 * u); c.strokeEllipse(in: e)
            }
            c.setStrokeColor(park.mixed(.white, 0.13).cg); c.setLineWidth(0.0045 * u)
            c.move(to: CGPoint(x: b.minX, y: b.minY + b.height * 0.2))
            c.addCurve(to: CGPoint(x: b.maxX, y: b.maxY - b.height * 0.2), control1: CGPoint(x: b.midX, y: b.minY), control2: CGPoint(x: b.midX, y: b.maxY))
            c.move(to: CGPoint(x: b.minX + b.width * 0.7, y: b.minY))
            c.addQuadCurve(to: CGPoint(x: b.minX + b.width * 0.25, y: b.maxY), control: CGPoint(x: b.minX + b.width * 0.15, y: b.midY))
            c.strokePath()
            for _ in 0..<Int(b.width * b.height / (u * u) * 110) {
                let at = CGPoint(x: b.minX + b.width * CGFloat(r.next()), y: b.minY + b.height * CGFloat(r.next()))
                for _ in 0..<4 {
                    let d = CGFloat(r.range(0.008, 0.016)) * u, p = CGPoint(x: at.x + CGFloat(r.range(-0.018, 0.018)) * u, y: at.y + CGFloat(r.range(-0.018, 0.018)) * u)
                    c.setFillColor(park.mixed(.black, 0.30).cg); c.fillEllipse(in: CGRect(x: p.x - d / 2 + 0.002 * u, y: p.y - d / 2 - 0.002 * u, width: d, height: d))
                    c.setFillColor(park.mixed(RGBA(0.24, 0.50, 0.34), r.range(0.14, 0.34)).cg); c.fillEllipse(in: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
                }
            }
            c.restoreGState()
        }
        // The wide streets: a kerb, the road and a line down the middle.
        let kerb = RGBA(0.040, 0.050, 0.084)
        func wideStreet(_ v: [(CGPoint, CGPoint)], _ width: CGFloat, _ color: RGBA) {
            lines(v, width + 0.007 * u, kerb); lines(v, width, color)
            c.setLineDash(phase: 0, lengths: [0.014 * u, 0.018 * u]); lines(v, 0.0016 * u, color.mixed(.white, 0.22)); c.setLineDash(phase: 0, lengths: [])
        }
        let majorX = gx.indices.filter { kind($0, vertical: true) == .avenue }, majorY = gy.indices.filter { kind($0, vertical: false) == .avenue }
        wideStreet(majorY.map(over), width(.avenue), road)
        // The river: an embankment, deep at its sides, a little light down its middle; and the bridges over it.
        let flow = river(from: -0.1 * w, to: 1.1 * w)
        c.setLineJoin(.round)
        if !dry { for (extra, color) in [(0.020, land.mixed(roof, 0.42)), (0.012, RGBA(0.03, 0.05, 0.09)), (0.004, sea.mixed(.black, 0.22)), (-0.030, sea), (-0.075, sea.mixed(RGBA(0.12, 0.30, 0.46), 0.30))] {
            c.addPath(flow); c.setStrokeColor(color.cg); c.setLineWidth(2 * river.half + CGFloat(extra) * u); c.strokePath()
        } }
        for _ in 0..<(dry ? 0 : Int(w / (0.035 * u))) {      // ripples
            let x = w * CGFloat(r.next()), y = water(x) + river.half * CGFloat(r.range(-0.75, 0.75)), d = CGFloat(r.range(0.010, 0.032)) * u
            c.setStrokeColor(RGBA(0.45, 0.68, 0.88, r.range(0.06, 0.16)).cg); c.setLineWidth(0.0016 * u)
            c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + d, y: y + water(x + d) - water(x))); c.strokePath()
        }
        wideStreet(majorX.map(down), width(.avenue), road)
        wideStreet([(CGPoint(x: -w, y: -h), CGPoint(x: 2 * w, y: 2 * h))], 0.037 * u, boulevard)
        // Street lamps, and the light under them.
        eachLamp { p in
            PhoneKit.pool(c, p, 0.034 * u, RGBA(1, 0.74, 0.42, 0.20))
            c.setFillColor(RGBA(1, 0.86, 0.62, 0.85).cg)
            c.fillEllipse(in: CGRect(x: p.x - 0.0020 * u, y: p.y - 0.0020 * u, width: 0.0040 * u, height: 0.0040 * u))
        }
    }

    private func river(from a: CGFloat, to b: CGFloat) -> CGPath {
        let p = CGMutablePath(), n = max(Int((b - a) / size.width * 100), 8)
        for k in 0...n { let x = a + (b - a) * CGFloat(k) / CGFloat(n), q = CGPoint(x: x, y: water(x)); if k == 0 { p.move(to: q) } else { p.addLine(to: q) } }
        return p
    }
    private func eachLamp(_ body: (CGPoint) -> Void) {
        let u = unit, w = size.width, h = size.height, gx = xs + [w], gy = ys + [h], nx = Int(w / (0.115 * u)), ny = Int(h / (0.115 * u))
        for k in ys.indices where wide.y[k] { for i in 0..<nx {
            let p = CGPoint(x: (CGFloat(i) + 0.5) * w / CGFloat(nx), y: gy[k] + (i % 2 == 0 ? 0.016 : -0.016) * u)
            if !nearWater(p) { body(p) }
        } }
        for k in xs.indices where wide.x[k] { for i in 0..<ny { body(CGPoint(x: gx[k] + (i % 2 == 0 ? 0.016 : -0.016) * u, y: (CGFloat(i) + 0.5) * h / CGFloat(ny))) } }
    }

    /// The same streets with everybody in: nearly every window lit, the avenues glowing.
    func lightUp() {
        guard lights == nil else { return }
        let u = unit, w = size.width, h = size.height, sharp = CGFloat(picture?.width ?? 1) / drawn.width
        lights = PhoneKit.picture(drawn, min(sharp, (3_600_000 / (w * h)).squareRoot())) { c in
            var r = LyricsSeed(LyricsSeed.of("evening"), windows.count)
            let gx = xs + [w], gy = ys + [h]
            c.setFillColor(RGBA(1, 0.50, 0.20, 0.050).cg); c.fill(CGRect(x: 0, y: 0, width: w + u, height: h + u))
            func some(_ s: Street) -> [(CGPoint, CGPoint)] {
                gx.indices.filter { kind($0, vertical: true) == s }.map { (CGPoint(x: gx[$0], y: -u), CGPoint(x: gx[$0], y: h + u)) } + gy.indices.filter { kind($0, vertical: false) == s }.map { (CGPoint(x: -u, y: gy[$0]), CGPoint(x: w + u, y: gy[$0])) }
            }
            let kinds: [([(CGPoint, CGPoint)], CGFloat, Double)] = [(some(.lane), width(.lane), 0.16), (some(.street), width(.street), 0.25), (some(.avenue), width(.avenue), 0.36), ([(CGPoint(x: -w, y: -h), CGPoint(x: 2 * w, y: 2 * h))], 0.037 * u, 0.34)]
            func glow(_ g: CGContext, _ passes: [(Double, Double)]) {
                for (v, k, a) in kinds { for (wide, part) in passes {
                    g.setStrokeColor(RGBA(1, 0.66, 0.30, a * part).cg); g.setLineWidth(k * CGFloat(wide))
                    for (p, q) in v { g.move(to: p); g.addLine(to: q) }
                    g.strokePath()
                } }
            }
            // What the streets throw on the houses is soft: drawn small, laid over large.
            let haze = PhoneKit.picture(drawn, 420 / w) { glow($0, [(4.2, 0.05), (3.6, 0.06), (3.0, 0.08), (2.4, 0.10), (1.8, 0.13), (1.3, 0.16)]) }
            if let haze { c.interpolationQuality = .medium; c.draw(haze, in: CGRect(origin: .zero, size: drawn)) }
            glow(c, [(0.9, 0.42)])
            // The water and the parks stay dark, but for what falls on them.
            c.setBlendMode(.destinationOut)
            c.addPath(river(from: -0.1 * w, to: 1.1 * w)); c.setLineWidth(2 * river.half); c.setStrokeColor(RGBA(0, 0, 0, 0.72).cg); c.strokePath()
            for b in parks { c.addPath(CGPath(roundedRect: b, cornerWidth: 0.018 * u, cornerHeight: 0.018 * u, transform: nil)) }
            c.setFillColor(RGBA(0, 0, 0, 0.66).cg); c.fillPath()
            c.setBlendMode(.normal)
            eachLamp { PhoneKit.pool(c, $0, 0.052 * u, RGBA(1, 0.72, 0.38, 0.30)) }
            for (n, block) in windows.enumerated() {
                let crowd = LyricsSeed(LyricsSeed.of("home"), n), full = { var x = crowd; return x.range(0.55, 0.98) }()
                for p in block where r.next() < full {
                    let z = CGFloat(r.range(0.0056, 0.0086)) * u, tone = RGBA(1, r.range(0.74, 0.90), r.range(0.42, 0.66))
                    if r.next() < 0.30 { PhoneKit.pool(c, p, 0.017 * u, RGBA(1, 0.70, 0.36, 0.30)) }
                    c.setFillColor(RGBA(tone.r, tone.g, tone.b, r.range(0.70, 1)).cg)
                    c.fill(CGRect(x: p.x - z / 2, y: p.y - z / 2, width: z, height: z))
                }
            }
        }
    }

    /// The city from far up: the same avenues, as many as can be told apart, its parks and river, and its lights.
    func atlas(_ r: CGRect, zoom z: CGFloat, scale: CGFloat, seed: UInt64) -> CGImage? {
        let u = unit, view = CGSize(width: r.width * z, height: r.height * z)
        return PhoneKit.picture(view, scale) { c in
            let land = RGBA(0.060, 0.074, 0.118), road = RGBA(0.185, 0.220, 0.315), sea = RGBA(0.040, 0.112, 0.200), park = RGBA(0.050, 0.132, 0.112)
            c.setFillColor(land.cg); c.fill(CGRect(origin: .zero, size: view))
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - r.minX) * z, y: (p.y - r.minY) * z) }
            let x0 = Int((r.minX / size.width).rounded(.down)), x1 = Int((r.maxX / size.width).rounded(.down)), y0 = Int((r.minY / size.height).rounded(.down)), y1 = Int((r.maxY / size.height).rounded(.down))
            // Quarters: some lie brighter than others. Drawn small, they have nothing sharp in them.
            var s = LyricsSeed(seed, 77)
            let quarters = PhoneKit.picture(view, 96 / view.width) { g in
                g.setFillColor(land.cg); g.fill(CGRect(origin: .zero, size: view).insetBy(dx: -u, dy: -u))
                for _ in 0..<24 { PhoneKit.pool(g, CGPoint(x: view.width * CGFloat(s.next()), y: view.height * CGFloat(s.next())), CGFloat(s.range(0.14, 0.40)) * u, s.next() < 0.62 ? RGBA(0.140, 0.165, 0.255, 0.55) : RGBA(0.034, 0.042, 0.072, 0.55)) }
            }
            if let quarters { c.interpolationQuality = .medium; c.draw(quarters, in: CGRect(origin: .zero, size: view)) }
            // The parks, fewer of them the farther up.
            for q in x0...x1 { for t in y0...y1 { for (k, b) in parks.enumerated() {
                var pick = LyricsSeed(seed, 7 * (q * 131 + t * 17) + k)
                if Double(z) < 0.2, pick.next() > Double(z) / 0.2 * 0.8 + 0.1 { continue }
                let grow = max(1, 0.10 / z) - 1, o = at(CGPoint(x: b.minX + CGFloat(q) * size.width, y: b.minY + CGFloat(t) * size.height)), box = CGRect(origin: o, size: CGSize(width: b.width * z, height: b.height * z)).insetBy(dx: -b.width * z * min(grow, 1.4) / 2, dy: -b.height * z * min(grow, 1.4) / 2)
                let k = min(0.010 * u, box.width / 2, box.height / 2)
                c.addPath(CGPath(roundedRect: box, cornerWidth: k, cornerHeight: k, transform: nil)); c.setFillColor(park.cg); c.fillPath()
            } } }
            // Street lamps, from this far up: strings of tiny lights.
            func lamps(_ v: [(CGPoint, CGPoint)], _ a: Double) {
                let d = 0.0021 * u, pace = 0.0125 * u
                c.setFillColor(RGBA(1, 0.74, 0.38, a).cg)
                for (p, q) in v {
                    let long = hypot(q.x - p.x, q.y - p.y), n = Int(long / pace), dx = (q.x - p.x) / long * pace, dy = (q.y - p.y) / long * pace
                    c.fill((0..<max(n, 1)).map { CGRect(x: p.x + CGFloat($0) * dx - d / 2, y: p.y + CGFloat($0) * dy - d / 2, width: d, height: d) })
                }
            }
            // Streets, as far as they can be told apart; every few avenues a brighter one.
            for vertical in [true, false] {
                let lines = streets(from: vertical ? r.minX : r.minY, to: vertical ? r.maxX : r.maxY, vertical: vertical), low = vertical ? r.minX : r.minY
                let pace = (vertical ? size.width / CGFloat(xs.count) : size.height / CGFloat(ys.count)) * z, avenue = pace * (vertical ? 3 : 4)
                func draw(_ v: [CGFloat], _ width: CGFloat, _ color: RGBA) {
                    c.setFillColor(color.cg)
                    c.fill(v.map { let q = ($0 - low) * z - width / 2; return vertical ? CGRect(x: q, y: 0, width: width, height: view.height) : CGRect(x: 0, y: q, width: view.width, height: width) })
                }
                let fine = LyricsEase.smooth(Double((pace - 0.009 * u) / (0.030 * u))), mid = LyricsEase.smooth(Double((avenue - 0.010 * u) / (0.045 * u)))
                if fine > 0 { draw(lines.filter { $0.1 != .avenue }.map(\.0), max(0.012 * u * z, 0.0009 * u), RGBA(road.r, road.g, road.b, 0.30 * fine)) }
                let wide = lines.filter { $0.1 == .avenue }.map(\.0), step = max(Int((0.125 * u / avenue).rounded(.up)), 1)
                if mid > 0 { draw(wide, max(0.022 * u * z, 0.0012 * u), RGBA(road.r, road.g, road.b, 0.42 * mid)) }
                // Counted from the city's own corner, so the same ones shine at every height.
                let period = (vertical ? size.width : size.height) / CGFloat(max((vertical ? wideCount.x : wideCount.y), 1))
                let main = wide.filter { ((Int(($0 / period).rounded()) % step) + step) % step == 0 }
                for (k, a) in [(0.011, 0.035), (0.0065, 0.055)] { draw(main, CGFloat(k) * u, RGBA(1, 0.70, 0.36, a)) }
                draw(main, max(0.026 * u * z, 0.0021 * u), RGBA(road.r, road.g, road.b, 0.70))
                lamps(main.map { k in let q = (k - low) * z; return vertical ? (CGPoint(x: q, y: 0), CGPoint(x: q, y: view.height)) : (CGPoint(x: 0, y: q), CGPoint(x: view.width, y: q)) }, 0.52)
            }
            // The boulevards, corner to corner.
            let tall = size.height * z, stride = max(Int((0.55 * u / tall).rounded(.up)), 1), ease = size.height / size.width
            let across = ((y0 - x1 - 2)...(y1 - x0 + 2)).filter { (($0 % stride) + stride) % stride == 0 }.map { t in
                (at(CGPoint(x: r.minX, y: r.minX * ease + CGFloat(t) * size.height)), at(CGPoint(x: r.maxX, y: r.maxX * ease + CGFloat(t) * size.height)))
            }
            c.setStrokeColor(RGBA(0.235, 0.270, 0.375).cg); c.setLineWidth(max(0.037 * z, 0.0034) * u)
            for (a, b) in across { c.move(to: a); c.addLine(to: b) }
            c.strokePath()
            lamps(across, 0.55)
            // The river: all of it from low down, one from high up.
            let every = max(Int((0.62 * u / (size.height * z)).rounded(.up)), 1), middle = (y0 + y1) / 2
            for t in (y0 - 1)...(y1 + 1) where (((t - middle) % every) + every) % every == 0 {
                let p = CGMutablePath(), n = 90
                for k in 0...n {
                    // Slower bends from higher up.
                    let f = CGFloat(k) / CGFloat(n), x = r.minX + r.width * f, own = water(x), broad = river.y + 0.16 * u / z * CGFloat(sin(Double(f) * 5.2 + river.phase)) + 0.05 * u / z * CGFloat(sin(Double(f) * 12 + 2 * river.phase))
                    let mix = CGFloat(LyricsEase.smooth(Double((0.26 - z) / 0.12))), q = at(CGPoint(x: x, y: own + (broad - own) * mix + CGFloat(t) * size.height))
                    if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                let wide = max(2 * river.half * z, 0.030 * u)
                c.setLineJoin(.round)
                for (k, color) in [(1.0, sea.mixed(.black, 0.30)), (0.84, sea), (0.45, sea.mixed(RGBA(0.12, 0.30, 0.46), 0.25))] { c.addPath(p); c.setStrokeColor(color.cg); c.setLineWidth(wide * CGFloat(k)); c.strokePath() }
            }
            // The lights people left on.
            for _ in 0..<1500 {
                let p = CGPoint(x: view.width * CGFloat(s.next()), y: view.height * CGFloat(s.next())), d = CGFloat(s.range(0.0012, 0.0028)) * u, a = s.next()
                c.setFillColor(RGBA(1, 0.80, 0.50, 0.10 + 0.55 * a * a * a).cg); c.fill(CGRect(x: p.x, y: p.y, width: d, height: d))
            }
        }
    }
    private var wideCount: (x: Int, y: Int) { (wide.x.filter { $0 }.count, wide.y.filter { $0 }.count) }
}
