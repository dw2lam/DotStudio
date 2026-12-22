//  LyricsSceneWalk.swift — the Walk style: the song as a walk across a map (LyricScene has the rules,
//  LyricsScenePhoneKit what the phone styles share). It looks like the map on a phone at night; the city is ours.

import AppKit
import QuartzCore
import CoreText

final class WalkLyricScene: LyricScene {
    private enum Ink {
        static let card = RGBA(0.090, 0.090, 0.090), text = RGBA.white, sung = RGBA(0.83, 0.83, 0.84), small = RGBA(0.70, 0.73, 0.79)
        /// The way ahead, and the way already gone.
        static let route = RGBA(0.16, 0.53, 1.0), bright = RGBA(0.36, 0.71, 1.0), casing = RGBA(0.055, 0.235, 0.66), gone = RGBA(0.42, 0.53, 0.73), goneEdge = RGBA(0.155, 0.215, 0.345)
        static let me = RGBA(0.04, 0.52, 1.0)
    }
    /// What the road does before the next stop.
    private enum Turn { case left, right, on, arrive }

    private struct Stop {
        var text: PhoneText
        var line: LyricsTrack.Line
        var card: CGSize
        var pin: CGPoint
        /// Where the camera stands to show the pin and its card, and how close.
        var view: CGPoint, zoom: CGFloat
        /// The way here from the stop before.
        var way: [CGPoint], length: CGFloat, walked: CGFloat, box: CGRect
        /// When the camera comes here.
        var leave: Double, arrive: Double
        var turn = Turn.arrive
    }
    private final class Node {
        let pin: CALayer, card: CALayer, text: PhoneText, ring: CAShapeLayer, far: WalkFigures?
        init(pin: CALayer, card: CALayer, text: PhoneText, ring: CAShapeLayer, far: WalkFigures?) { self.pin = pin; self.card = card; self.text = text; self.ring = ring; self.far = far }
    }
    /// The light of one held note, spreading from where the walker was: a beam up each arm of each street, and the places it reaches.
    private final class Spread {
        let layer = CALayer(), line: Int, word: Int
        /// How far off each begins, by the way it takes to get there; how long a beam gets.
        var beams: [(layer: CALayer, from: CGFloat, long: CGFloat)] = [], lights: [(layer: CALayer, from: CGFloat)] = []
        init(line: Int, word: Int) { self.line = line; self.word = word; layer.allowsGroupOpacity = false }
    }
    /// The places along one leg, which come on as the walk passes.
    private final class Row { let layer = CALayer(); var lights: [(layer: CALayer, along: CGFloat)] = [] }
    /// The names on one tile of the city: of its streets, and of the places in it.
    private final class Board { let layer = CALayer(); var names: [(layer: CALayer, at: CGPoint, box: CGRect, place: Bool)] = [] }
    private typealias Print = (picture: CGImage?, names: [(at: CGPoint, angle: CGFloat, sprite: PhoneCity.Sprite)])
    private struct Cell: Hashable { var x: Int, y: Int }
    /// The whole walk so far, seen from far up while nobody sings.
    private final class Atlas {
        let rest: LyricsFeel.Rest, stop: Int, zoom: CGFloat, eye: CGPoint
        let layer = CALayer(), way = CALayer(), strokes: [CAShapeLayer], widths: [CGFloat], pins: CAShapeLayer, ahead: CAShapeLayer, goal: CALayer, trail: [CAShapeLayer], names = CALayer()
        let sign = CALayer(), figures: WalkFigures?, walker: CALayer?, done: CAShapeLayer?
        var map: CALayer?, pinSize: CGFloat = 1, track: (from: CGFloat, to: CGFloat) = (0, 0), posed = (zoom: CGFloat(0), eye: CGPoint.zero)
        init(rest: LyricsFeel.Rest, stop: Int, zoom: CGFloat, eye: CGPoint, strokes: [CAShapeLayer], widths: [CGFloat], pins: CAShapeLayer,
             ahead: CAShapeLayer, goal: CALayer, trail: [CAShapeLayer], figures: WalkFigures?, walker: CALayer?, done: CAShapeLayer?) {
            self.rest = rest; self.stop = stop; self.zoom = zoom; self.eye = eye; self.strokes = strokes; self.widths = widths; self.pins = pins
            self.ahead = ahead; self.goal = goal; self.trail = trail; self.figures = figures; self.walker = walker; self.done = done
        }
    }

    private var stops: [Stop] = [], starts: [Double] = [], comes: [Double] = []
    private let city: PhoneCity
    /// Where the map is: the whole screen, or a card on the owner's desktop.
    private let map: CGRect, safe: CGRect, unit: CGFloat
    private let world = CALayer(), screen = CALayer(), head = CALayer(), core = CALayer(), beam = CALayer(), lamp = CALayer(), odometer = CALayer()
    private var tiles: [CALayer] = [], dry: [CALayer] = [], evening: [CALayer] = [], dusk = CALayer(), dawn = CALayer()
    /// Which tiles are on screen.
    private var seen: [Bool] = []
    private var spread: Spread?, atlas: Atlas?, shadow: CGImage?, balloon: CGImage?, sparks: [CGImage?] = []
    private let lights = CALayer(), labels = CALayer()
    private var rows: [Int: Row] = [:], boards: [Cell: Board] = [:]
    /// Made ahead of time: the names of the tiles that are coming, and the city as the next break will see it.
    private var lettered: [Cell: Baking<Void>] = [:], foreseen = -1, prints: [Double: Baking<Print>] = [:]
    /// The held notes of every line, by word.
    private var held: [[Int]] = []
    private var deck: PhoneDeck<Node>!
    /// The route: the edge and the line of it, behind the walker and ahead.
    private var route: [CAShapeLayer] = [], drawn = (first: -1, last: -1), blaze = -1
    /// The stops on the route: the last few and the next. The walker stands on them, not under them.
    private var spots: [CALayer] = []
    private var distance: WalkFigures!, count: WalkFigures!, bold: WalkFigures.Face!
    private var pill = CGSize.zero
    private var stem: CGFloat = 0, minor: CGFloat = 0, em: CGFloat = 0
    /// The card's measures: its edge, the arrow, what's between the arrow and the words, the distance over them.
    private var pad: CGFloat = 0, arrow: CGFloat = 0, gap: CGFloat = 0, over: CGFloat = 0, corner: CGFloat = 0

    /// No city lies square to the screen.
    private static let tilt: CGFloat = 0.140, cosine = cos(tilt), sine = sin(tilt)
    private func turned(_ v: CGPoint) -> CGPoint { CGPoint(x: v.x * Self.cosine - v.y * Self.sine, y: v.x * Self.sine + v.y * Self.cosine) }
    private func unturned(_ v: CGPoint) -> CGPoint { CGPoint(x: v.x * Self.cosine + v.y * Self.sine, y: v.y * Self.cosine - v.x * Self.sine) }

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        if c.overDesktop {
            unit = 0.74 * c.unit
            let size = CGSize(width: min(c.safe.width, 1.04 * c.unit), height: min(c.safe.height, 0.62 * c.unit))
            map = CGRect(x: (c.safe.midX - size.width / 2).rounded(), y: (c.safe.midY - size.height / 2).rounded(), width: size.width.rounded(), height: size.height.rounded())
            safe = map.insetBy(dx: 0.04 * unit, dy: 0.04 * unit)
        } else { map = CGRect(origin: .zero, size: c.size); safe = c.safe; unit = c.unit }
        // (Larger blocks where the view is a strip far longer than any display, or it would take thousands of them.)
        city = PhoneCity.make(size: map.size, unit: max(unit, max(map.width, map.height) / 12), scale: c.scale, seed: c.seed)
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = unit, s = safe, small = min(max(c.typeScale, 0.8), 1.25)
        minor = 0.025 * u * small; stem = 0.100 * u
        // The directions card, in parts of its type: the words are larger than a phone sets them, the distance smaller.
        em = 0.066 * u * c.typeScale; pad = 0.66 * em; arrow = 1.42 * em; gap = 0.56 * em; over = 0.66 * em; corner = 1.18 * em
        bold = WalkFigures.Face(size: over, weight: .bold, extra: " km")
        let chrome = CGSize(width: 2 * pad + arrow + gap, height: 1.30 * pad + 1.30 * over)
        let most = min(s.width * 0.94, 1.12 * u * max(c.typeScale, 1)) - chrome.width, tall = min(s.height * 0.66, s.height - stem - 0.20 * u) - chrome.height
        let least = bold.width("000 m")
        plan(chrome: chrome, most: most, tall: tall, least: least)

        foresee(0)
        if !feel.choruses.isEmpty { city.lightUp() }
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
        let ground = city.picture
        tiles = (0..<20).map { _ in tile(ground, opaque: true) }
        if let d = city.dry {
            dry = tiles.map { t in
                let l = CALayer()
                l.frame = d.frame; l.contents = d.picture; l.isOpaque = true; l.minificationFilter = .trilinear; l.fade(0)
                t.addSublayer(l)
                return l
            }
        }
        seen = tiles.map { _ in true }
        // The chorus: everybody's in, everything's open. Drawn only for a song that has one.
        if !feel.choruses.isEmpty { let all = city.lights; evening = (0..<4).map { _ in tile(all, opaque: false) } }
        world.addSublayer(lights)
        // How sure it is of where you are.
        let round = 0.17 * u
        lamp.bounds = CGRect(x: 0, y: 0, width: round, height: round)
        lamp.cornerRadius = round / 2
        lamp.backgroundColor = RGBA(0.24, 0.60, 1, 0.20).cg
        lamp.borderColor = RGBA(0.40, 0.70, 1, 0.42).cg; lamp.borderWidth = 0.0016 * u
        world.addSublayer(lamp)
        route = [(0.0205, Ink.goneEdge), (0.0140, Ink.gone), (0.0215, Ink.casing), (0.0145, Ink.route)].map { wide, color in
            let l = PhoneKit.shape(CGMutablePath(), fill: nil, scale: c.scale)
            l.strokeColor = color.cg
            l.lineWidth = wide * u
            l.lineCap = .round
            l.lineJoin = .round
            world.addSublayer(l)
            return l
        }
        world.addSublayer(labels)
        screen.frame = map
        screen.masksToBounds = true
        if c.overDesktop { screen.cornerRadius = 0.075 * u; screen.cornerCurve = .continuous }
        // Everything in it is placed in the scene's own coordinates.
        screen.bounds = map
        screen.addSublayer(world)
        // The far streets are a little quieter.
        dusk.frame = map
        dusk.contents = PhoneKit.picture(CGSize(width: 160, height: 100), 2) { g in
            let stops = (0...8).map { k -> CGColor in let x = Double(k) / 8; return RGBA(0.03, 0.045, 0.085, 0.50 * x * x * (3 - 2 * x)).cg }
            guard let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: nil) else { return }
            g.translateBy(x: 80, y: 50); g.scaleBy(x: 1.6, y: 1)
            g.drawRadialGradient(fall, startCenter: .zero, startRadius: 20, endCenter: .zero, endRadius: 72, options: .drawsAfterEndLocation)
        }
        screen.addSublayer(dusk)
        screen.addSublayer(dawn)      // the whole walk goes here
        spots = (0..<8).map { _ in let l = spot(); screen.addSublayer(l); return l }
        // You are here: which way it looks, the white disc and the blue one that breathes in it.
        let d = 0.036 * u, look = 0.17 * u, rim = 0.012 * u
        beam.bounds = CGRect(x: 0, y: 0, width: look, height: look)
        beam.contents = PhoneKit.picture(beam.bounds.size, c.scale) { g in
            let r = look / 2
            guard let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [1, 0.80, 0.34, 0].map { RGBA(0.34, 0.68, 1, $0).cg } as CFArray, locations: [0, 0.38, 0.75, 1]) else { return }
            g.move(to: CGPoint(x: r, y: r)); g.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: -0.55, endAngle: 0.55, clockwise: false); g.closePath(); g.clip()
            g.drawRadialGradient(fall, startCenter: CGPoint(x: r, y: r), startRadius: 0, endCenter: CGPoint(x: r, y: r), endRadius: r, options: [])
        }
        head.bounds = CGRect(x: 0, y: 0, width: d + 2 * rim, height: d + 2 * rim)
        head.contents = PhoneKit.picture(head.bounds.size, c.scale) { g in
            g.setShadow(offset: CGSize(width: 0, height: -0.002 * u * c.scale), blur: 0.008 * u * c.scale, color: CGColor(gray: 0, alpha: 0.5))
            g.setFillColor(RGBA.white.cg); g.fillEllipse(in: head.bounds.insetBy(dx: rim, dy: rim))
        }
        core.bounds = CGRect(x: 0, y: 0, width: d * 0.76, height: d * 0.76)
        core.cornerRadius = d * 0.38
        core.backgroundColor = Ink.me.cg
        core.position = CGPoint(x: d / 2 + rim, y: d / 2 + rim)
        head.addSublayer(core)
        screen.addSublayer(beam); screen.addSublayer(head)
        balloon = drawBalloon()
        sparks = [RGBA(1, 0.60, 0.30), RGBA(1, 0.85, 0.42), RGBA(1, 0.52, 0.72)].map { tone in
            let w = 0.040 * u
            return PhoneKit.picture(CGSize(width: w, height: w), c.scale) { g in
                PhoneKit.pool(g, CGPoint(x: w / 2, y: w / 2), w / 2, RGBA(tone.r, tone.g, tone.b, 0.42))
                PhoneCity.dot(g, CGPoint(x: w / 2, y: w / 2), 0.0088 * u, tone)
            }
        }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        screen.addSublayer(deck.layer)

        // How far it has been, on glass: its icon and its end are drawn round one centre.
        let h = minor * 3.3, edge = minor * 0.42, disc = h - 2 * edge, face = WalkFigures.Face(size: minor * 1.28, weight: .bold, extra: " km"), under = WalkFigures.Face(size: minor * 0.92, weight: .medium, extra: "Stop f")
        distance = WalkFigures(face, color: Ink.text, scale: c.scale)
        count = WalkFigures(under, color: Ink.small, scale: c.scale)
        let widest = max(face.width(stops[stops.count - 1].walked > 47 * u ? "88.88 km" : "8.88 km"), under.width("Stop \(stops.count) of \(stops.count)"))
        let pill = glass(CGSize(width: edge + disc + minor * 0.6 + widest + minor * 1.1, height: h), radius: h / 2)
        let badge = PhoneKit.panel(CGSize(width: disc, height: disc), radius: disc / 2, top: RGBA(0.24, 0.60, 1), bottom: Ink.me), walker = PhoneKit.symbol("figure.walk", box: disc * 0.62, color: .white, scale: c.scale)
        badge.cornerCurve = .circular
        badge.position = CGPoint(x: edge + disc / 2, y: h / 2); walker.position = badge.position
        distance.layer.position = CGPoint(x: edge + disc + minor * 0.6, y: h / 2 + minor * 0.10)
        count.layer.position = CGPoint(x: edge + disc + minor * 0.6, y: h / 2 - minor * 0.96)
        for l in [badge, walker, distance.layer, count.layer] { pill.addSublayer(l) }
        pill.position = CGPoint(x: s.minX + pill.bounds.width / 2, y: s.minY + h / 2)
        self.pill = pill.bounds.size
        odometer.addSublayer(pill)
        screen.addSublayer(odometer)
        root.addSublayer(screen)
    }

    /// The walk: from crossing to crossing, far enough that the cards never meet.
    private func plan(chrome: CGSize, most: CGFloat, tall: CGFloat, least: CGFloat) {
        let c = context, u = unit, s = safe
        var at = (x: city.xs.count / 2, y: city.ys.count / 2), walked: CGFloat = 0, climb = 1.0, cameUp: CGFloat = 0
        let lines = track.lines
        while city.nearWater(city.point(at.x, at.y)), at.y < city.ys.count * 2 { at.y += 1 }
        for (i, line) in lines.enumerated() {
            var r = LyricsSeed(c.seed, 9000 + i)
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: most, height: tall)
            text.spread = 0.08
            let card = CGSize(width: max(text.size.width, least) + chrome.width, height: text.size.height + chrome.height)
            var way = [city.point(at.x, at.y)]
            if i > 0 {
                let old = stops[i - 1].card
                if r.next() < 0.3 { climb = -climb }
                var best = (score: Double.infinity, x: at.x + 2, y: at.y, flat: true)
                for dx in 0...8 {
                    for dy in -8...8 where dx + abs(dy) > 0 {
                        // As it lies on the screen.
                        let a = city.point(at.x, at.y), b = city.point(at.x + dx, at.y + dy), v = turned(CGPoint(x: b.x - a.x, y: b.y - a.y)), w = v.x, h = v.y
                        let apart = w >= card.width / 2 + 0.36 * old.width + 0.04 * u || h >= 0.72 * old.height + 0.05 * u || -h >= card.height + stem + 0.03 * u
                        var score = abs(Double((abs(w) + abs(h)) / u) - 0.84) + r.next() * 0.30
                        score += max(0, Double(w / s.width) - 0.50) * 4
                        // The walker stays in the picture all the way there.
                        let low = s.height / 2 - (stem + old.height) / 2 - 0.05 * u, high = s.height / 2 + (stem + old.height) / 2 - 0.12 * u
                        let under: CGFloat = -h - low, over: CGFloat = h - high, outside: CGFloat = max(0, under, over)
                        score += Double(outside / u) * 12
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
                            let hidden = dy > 0 && (!flat || b.x - a.x < old.width / 2 + 0.05 * u) ? 1.2 : 0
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
            way = Self.rounded(way, 0.030 * u)
            let length = zip(way, way.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
            walked += length
            let pin = way[way.count - 1], up = unturned(CGPoint(x: 0, y: (stem + card.height) / 2))
            var leave = line.start, arrive = line.start
            if i > 0 {
                leave = max(min(lines[i - 1].end, line.start - 0.50), stops[i - 1].arrive)
                arrive = max(line.start + 0.28, leave + 0.05)
                stops[i - 1].turn = Self.turn(from: stops[i - 1].way, onto: way)
            }
            stops.append(Stop(text: text, line: line, card: card, pin: pin, view: CGPoint(x: pin.x + up.x, y: pin.y + up.y),
                              zoom: CGFloat(0.96 + 0.13 * r.next()), way: way, length: length, walked: walked, box: way.reduce(CGRect(origin: pin, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }, leave: leave, arrive: arrive))
            starts.append(max(line.start - 0.22, i > 0 ? lines[i - 1].start + 0.05 : 0))
            comes.append(leave)
        }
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

    /// The one real turn on the way to the next stop: at its corner, or on setting off.
    private static func turn(from old: [CGPoint], onto way: [CGPoint]) -> Turn {
        func way0(_ p: [CGPoint], _ i: Int) -> CGPoint { let d = max(hypot(p[i + 1].x - p[i].x, p[i + 1].y - p[i].y), 0.001); return CGPoint(x: (p[i + 1].x - p[i].x) / d, y: (p[i + 1].y - p[i].y) / d) }
        guard way.count > 1 else { return .on }
        let out = way0(way, 0), end = way0(way, way.count - 2), across = out.x * end.y - out.y * end.x
        if abs(across) > 0.5 { return across > 0 ? .left : .right }
        guard old.count > 1 else { return .on }
        let came = way0(old, old.count - 2), first = came.x * out.y - came.y * out.x
        return abs(first) > 0.5 ? (first > 0 ? .left : .right) : .on
    }

    // MARK: Things on the map

    /// A stop on the route: white, with the route's blue round it.
    private func spot() -> CALayer {
        let d = 0.029 * unit, l = PhoneKit.box(CGSize(width: d, height: d), radius: d, color: .white)
        l.cornerCurve = .circular
        l.borderColor = Ink.casing.mixed(Ink.route, 0.35).cg
        l.borderWidth = 0.20 * d
        return l
    }

    /// The marker a chosen place grows into: a disc in a white rim that comes to a point.
    private var balloonSize: CGSize { CGSize(width: 0.090 * unit, height: 0.102 * unit) }
    private static let tip: CGFloat = 0.012
    private func drawBalloon() -> CGImage? {
        let u = unit, size = balloonSize, r = 0.0290 * u, mid = CGPoint(x: size.width / 2, y: 0.0535 * u), foot = Self.tip * u, k = context.scale
        return PhoneKit.picture(size, k) { g in
            let p = CGMutablePath(), a = -CGFloat.pi / 2 + 0.42, b = -CGFloat.pi / 2 - 0.42
            p.addArc(center: mid, radius: r, startAngle: a, endAngle: b, clockwise: false)
            p.addQuadCurve(to: CGPoint(x: mid.x, y: foot), control: CGPoint(x: mid.x - 0.0035 * u, y: mid.y - r))
            p.addQuadCurve(to: CGPoint(x: mid.x + r * cos(a), y: mid.y + r * sin(a)), control: CGPoint(x: mid.x + 0.0035 * u, y: mid.y - r))
            p.closeSubpath()
            g.saveGState()
            g.setShadow(offset: CGSize(width: 0, height: -0.003 * u * k), blur: 0.012 * u * k, color: CGColor(gray: 0, alpha: 0.55))
            g.addPath(p); g.setFillColor(RGBA.white.cg); g.fillPath()
            g.restoreGState()
            let disc = CGRect(x: mid.x - 0.88 * r, y: mid.y - 0.88 * r, width: 1.76 * r, height: 1.76 * r)
            g.saveGState()
            g.addEllipse(in: disc); g.clip()
            if let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [RGBA(1, 0.45, 0.42).cg, RGBA(0.94, 0.20, 0.20).cg] as CFArray, locations: nil) {
                g.drawLinearGradient(fall, start: CGPoint(x: mid.x, y: disc.maxY), end: CGPoint(x: mid.x, y: disc.minY), options: [])
            }
            g.restoreGState()
            let box = r * 1.16
            if let note = PhoneKit.symbol("music.note", box: box, color: .white, scale: k * 2).contents { g.draw(note as! CGImage, in: CGRect(x: mid.x - box / 2 - 0.03 * r, y: mid.y - box / 2, width: box, height: box)) }
        }
    }
    private func marker() -> CALayer {
        let l = CALayer(), size = balloonSize
        l.bounds = CGRect(origin: .zero, size: size)
        l.contents = balloon
        l.contentsScale = context.scale
        l.anchorPoint = CGPoint(x: 0.5, y: Self.tip * unit / size.height)
        return l
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let stop = stops[i], c = context, u = unit, holder = CALayer(), size = stop.card, rtl = PhoneText.isRTL(stop.line.text)
        let ring = PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.05 * u, y: -0.05 * u, width: 0.1 * u, height: 0.1 * u), transform: nil), fill: nil, scale: c.scale)
        ring.strokeColor = Ink.bright.cg
        ring.lineWidth = 0.004 * u
        // The directions card. Right to left it's the other way round, but a turn is a turn.
        let card = CALayer(), under = CALayer(), spill = 0.05 * u, face = PhoneKit.box(size, radius: min(corner, size.height * 0.40), color: Ink.card)
        card.bounds = CGRect(origin: .zero, size: size)
        if shadow == nil { shadow = PhoneKit.shade(CGSize(width: 0.6 * u, height: 0.25 * u), radius: 0.08 * u, spill: spill, alpha: 0.50).contents.map { $0 as! CGImage } }
        under.contents = shadow
        under.frame = card.bounds.insetBy(dx: -spill, dy: -spill).offsetBy(dx: 0, dy: -0.010 * u)
        face.position = CGPoint(x: size.width / 2, y: size.height / 2)
        card.addSublayer(under); card.addSublayer(face)
        card.anchorPoint = CGPoint(x: 0.5, y: 0)
        let words = stop.text.build(color: .white, scale: c.scale), column = rtl ? size.width - pad - arrow - gap : pad + arrow + gap, top = size.height - 0.68 * pad
        words.position = CGPoint(x: rtl ? column - stop.text.size.width : column, y: 0.62 * pad)
        card.addSublayer(words)
        // The arrow is level with the middle of the card, or of its first two rows.
        let sign = self.sign(stop.turn), rows = CGFloat(min(stop.text.rows, 2)) * stop.text.em * 1.2
        sign.position = CGPoint(x: rtl ? size.width - pad - arrow / 2 : pad + arrow / 2, y: stop.text.rows > 2 ? top - (1.30 * over + rows) / 2 : size.height / 2)
        card.addSublayer(sign)
        var far: WalkFigures?
        let base = top - over * 0.98
        if i == stops.count - 1 {
            let l = PhoneKit.label("Arrived", size: over, weight: .bold, color: Ink.text, scale: c.scale, width: size.width - 2 * pad - arrow - gap)
            l.position = CGPoint(x: column + (rtl ? -1 : 1) * l.bounds.width / 2, y: base + over * 0.36)
            card.addSublayer(l)
        } else {
            let f = WalkFigures(bold, color: Ink.text, scale: c.scale, fromRight: rtl)
            f.layer.position = CGPoint(x: column, y: base)
            card.addSublayer(f.layer); far = f
        }
        let pin = marker()
        for l in [ring, pin, card] { holder.addSublayer(l) }
        return (Node(pin: pin, card: card, text: stop.text, ring: ring, far: far), holder)
    }

    /// What the road does next, as the directions show it.
    private func sign(_ turn: Turn) -> CALayer {
        let l = CALayer(), a = arrow, scale = context.scale
        l.bounds = CGRect(x: 0, y: 0, width: a, height: a)
        func line(_ p: CGPath, _ width: CGFloat) { let s = PhoneKit.shape(p, fill: nil, scale: scale); s.strokeColor = RGBA.white.cg; s.lineWidth = width * a; s.lineCap = .round; s.lineJoin = .round; l.addSublayer(s) }
        func tip(_ x: CGFloat, _ y: CGFloat) {
            let p = CGMutablePath(); p.addLines(between: [CGPoint(x: x * a, y: y * a), CGPoint(x: (x - 0.275) * a, y: (y + 0.265) * a), CGPoint(x: (x - 0.19) * a, y: y * a), CGPoint(x: (x - 0.275) * a, y: (y - 0.265) * a)]); p.closeSubpath()
            let s = PhoneKit.shape(p, fill: .white, scale: scale); s.strokeColor = RGBA.white.cg; s.lineWidth = 0.075 * a; s.lineJoin = .round; l.addSublayer(s)
        }
        switch turn {
        case .left, .right:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0.13 * a, y: 0.08 * a)); p.addLine(to: CGPoint(x: 0.13 * a, y: 0.38 * a))
            p.addArc(tangent1End: CGPoint(x: 0.13 * a, y: 0.67 * a), tangent2End: CGPoint(x: 0.40 * a, y: 0.67 * a), radius: 0.28 * a)
            p.addLine(to: CGPoint(x: 0.70 * a, y: 0.67 * a))
            line(p, 0.145); tip(0.92, 0.67)
            if turn == .left { l.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) }
        case .on:
            let s = PhoneKit.symbol("figure.walk", box: a * 1.04, color: .white, scale: scale)
            s.position = CGPoint(x: a / 2, y: a / 2); l.addSublayer(s)
        case .arrive:
            let p = CGMutablePath(), mid = CGPoint(x: 0.62 * a, y: a / 2), r = 0.355 * a
            p.addArc(center: mid, radius: r, startAngle: .pi * 0.76, endAngle: -.pi * 0.76, clockwise: true)
            line(p, 0.036)
            let q = CGMutablePath(); q.move(to: CGPoint(x: 0.02 * a, y: a / 2)); q.addLine(to: CGPoint(x: 0.26 * a, y: a / 2))
            line(q, 0.105); tip(0.455, 0.5)
            let s = PhoneKit.box(CGSize(width: 0.20 * a, height: 0.20 * a), radius: a, color: .white); s.position = mid; l.addSublayer(s)
            l.sublayers?.forEach { if ($0 as? CAShapeLayer)?.fillColor != nil { let k = CGFloat(0.72); $0.setAffineTransform(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: 0.455 * a * (1 - k), ty: 0.5 * a * (1 - k))) } }
        }
        return l
    }

    /// Dark glass: a light along its upper edge, its shadow baked.
    private func glass(_ size: CGSize, radius r: CGFloat) -> CALayer {
        let u = unit, plate = CALayer(), under = PhoneKit.shade(size, radius: r, spill: 0.03 * u, alpha: 0.42), hair = max(0.0014 * u, 0.5)
        plate.bounds = CGRect(origin: .zero, size: size)
        under.position = CGPoint(x: size.width / 2, y: size.height / 2 - 0.006 * u)
        let edge = PhoneKit.panel(size, radius: r, top: RGBA(0.46, 0.51, 0.60), bottom: RGBA(0.225, 0.255, 0.315)), face = PhoneKit.panel(CGSize(width: size.width - 2 * hair, height: size.height - 2 * hair), radius: r - hair, top: RGBA(0.158, 0.180, 0.222), bottom: RGBA(0.128, 0.146, 0.182))
        for l in [edge, face] { l.position = CGPoint(x: size.width / 2, y: size.height / 2); if r >= size.height / 2 { l.cornerCurve = .circular } }
        for l in [under, edge, face] { plate.addSublayer(l) }
        return plate
    }

    /// The streets around the walker and the places in them, by the way it takes to get there.
    private func makeSpread(_ line: Int, _ word: Int) -> Spread {
        let u = unit, o = spotted(walker(feel.voice(line, word).start).gone), reach = Self.reach * u, made = Spread(line: line, word: word), bit = 0.02 * u
        func beam(_ start: CGPoint, _ angle: CGFloat, _ wide: CGFloat, from: CGFloat, free: (CGPoint) -> Bool) {
            // As far as the first water or park.
            var long: CGFloat = 0
            while from + long < reach, free(CGPoint(x: o.x + start.x + cos(angle) * (long + bit), y: o.y + start.y + sin(angle) * (long + bit))) { long += bit }
            guard long > bit else { return }
            let l = CALayer()
            l.anchorPoint = CGPoint(x: 0, y: 0.5)
            l.bounds = CGRect(x: 0, y: 0, width: 0, height: wide)
            l.contents = ray
            l.position = start
            if angle != 0 { l.setAffineTransform(CGAffineTransform(rotationAngle: angle)) }
            l.fade(0)
            made.layer.addSublayer(l)
            made.beams.append((l, from, long))
        }
        for vertical in [true, false] {
            let mid = vertical ? o.x : o.y
            for (s, wide) in city.streets(from: mid - reach, to: mid + reach, vertical: vertical) {
                let off = s - mid, w = city.width(wide) * 0.66
                for side in [CGFloat(0), .pi] {
                    beam(vertical ? CGPoint(x: off, y: 0) : CGPoint(x: 0, y: off), side + (vertical ? .pi / 2 : 0), w, from: abs(off)) { p in (wide == .avenue || !city.inPark(p)) && (vertical && wide == .avenue || !city.nearWater(p)) }
                }
            }
        }
        // The boulevards run corner to corner.
        let size = city.size, ease = size.height / size.width, slope = atan(ease)
        for q in Int(((o.y - reach - (o.x + reach) * ease) / size.height).rounded(.down))...Int(((o.y + reach - (o.x - reach) * ease) / size.height).rounded(.up)) {
            let x = (o.y - CGFloat(q) * size.height) / ease - o.x
            if abs(x) < reach { for side in [CGFloat(0), .pi] { beam(CGPoint(x: x, y: 0), slope + side, 0.026 * u, from: abs(x)) { _ in true } } }
        }
        var found: [(at: CGPoint, tone: Int)] = []
        city.eachWindow(near: o, reach) { p, tone in if abs(p.x) + abs(p.y) < reach { found.append((p, tone)) } }
        var r = LyricsSeed(context.seed, 9700 + line * 31 + word)
        let keep = 90 / Double(max(found.count, 1)), w = 0.046 * u
        for f in found where r.next() < keep {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: w, height: w); l.contents = sparks[f.tone % sparks.count]; l.position = f.at
            l.fade(0)
            made.layer.addSublayer(l)
            made.lights.append((l, abs(f.at.x) + abs(f.at.y)))
        }
        made.layer.position = o
        return made
    }
    /// How far a held note's light runs.
    private static let reach: CGFloat = 0.80
    /// Light up a street: gone at its far end.
    private lazy var ray = PhoneKit.picture(CGSize(width: 64, height: 1), 1) { g in
        let stops = [0.95, 0.80, 0.62, 0.40, 0].map { RGBA(0.34, 0.65, 1, $0).cg }
        guard let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: [0, 0.3, 0.6, 0.82, 1]) else { return }
        g.drawLinearGradient(fall, start: .zero, end: CGPoint(x: 64, y: 0), options: [])
    }

    /// The places on the way to stop `i`, and how far along it each is.
    private func makeRow(_ i: Int) -> Row {
        let u = unit, row = Row(), way = stops[i].way, from = stops[i].walked - stops[i].length, a = way[0], b = way[way.count - 1], mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        var found: [(at: CGPoint, along: CGFloat, tone: Int)] = []
        city.eachWindow(near: mid, stops[i].length / 2 + 0.12 * u) { p, tone in
            let p = CGPoint(x: p.x + mid.x, y: p.y + mid.y)
            var best = (off: CGFloat.infinity, along: CGFloat(0)), left = from
            for (a, b) in zip(way, way.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y, d = max(hypot(dx, dy), 0.001), k = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / (d * d), 0), 1), off = hypot(p.x - a.x - k * dx, p.y - a.y - k * dy)
                if off < best.off { best = (off, left + k * d) }
                left += d
            }
            if best.off < 0.085 * u, best.off > 0.016 * u { found.append((p, best.along, tone)) }
        }
        var r = LyricsSeed(context.seed, 9500 + i)
        let keep = 18 / Double(max(found.count, 1)), w = 0.040 * u
        for f in found where r.next() < keep {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: w, height: w)
            l.contents = sparks[f.tone % sparks.count]
            l.position = f.at
            l.fade(0)
            row.layer.addSublayer(l)
            row.lights.append((l, f.along))
        }
        return row
    }

    /// Which tiles are in `view`.
    private func cells(_ view: CGRect) -> Set<Cell> {
        var out: Set<Cell> = []
        for x in Int((view.minX / city.size.width).rounded(.down))...Int((view.maxX / city.size.width).rounded(.down)) {
            for y in Int((view.minY / city.size.height).rounded(.down))...Int((view.maxY / city.size.height).rounded(.down)) { out.insert(Cell(x: x, y: y)) }
        }
        return out
    }
    /// Has the names of the next few stops' surroundings made before the walk is there.
    private func foresee(_ i: Int) {
        foreseen = i
        let w = map.width * Self.cosine + map.height * Self.sine, h = map.height * Self.cosine + map.width * Self.sine, city = city, scale = context.scale
        for s in stops[i..<min(i + 3, stops.count)] {
            for c in cells(CGRect(x: s.view.x - 0.6 * w, y: s.view.y - 0.6 * h, width: 1.2 * w, height: 1.2 * h)) where lettered[c] == nil { lettered[c] = Baking(on: PhoneCity.writer) { city.letter(c.x, c.y, scale: scale) } }
        }
    }

    private func makeBoard(_ cell: Cell) -> Board {
        lettered[cell]?.take()
        let board = Board(), o = CGPoint(x: CGFloat(cell.x) * city.size.width, y: CGFloat(cell.y) * city.size.height)
        func add(_ s: PhoneCity.Sprite, _ at: CGPoint, _ angle: CGFloat, place: Bool) {
            let l = CALayer(), a = abs(angle + Self.tilt), w = s.size.width / 2, h = s.size.height / 2
            l.bounds = CGRect(origin: .zero, size: s.size)
            l.anchorPoint = CGPoint(x: s.anchor.x / s.size.width, y: s.anchor.y / s.size.height)
            l.contents = s.image; l.contentsScale = context.scale
            l.position = CGPoint(x: o.x + at.x, y: o.y + at.y)
            // Places stand upright; streets are read along the street.
            if !place { l.setAffineTransform(CGAffineTransform(rotationAngle: angle)) }
            l.fade(0)
            board.layer.addSublayer(l)
            let half = place ? CGSize(width: w, height: h) : CGSize(width: w * cos(a) + h * sin(a), height: w * sin(a) + h * cos(a)), mid = place ? CGPoint(x: w - s.anchor.x, y: h - s.anchor.y) : .zero
            board.names.append((l, l.position, CGRect(x: mid.x - half.width, y: mid.y - half.height, width: 2 * half.width, height: 2 * half.height), place))
        }
        for p in city.plates { add(city.plate(p, cell.x, cell.y, scale: context.scale), p.at, p.angle, place: false) }
        for p in city.places { add(city.sign(p, cell.x, cell.y, scale: context.scale), p.at, 0, place: true) }
        return board
    }

    // MARK: From far up

    /// How far the camera goes up for a break, and where it stands.
    private func outlook(_ last: Int, _ next: Int?) -> (zoom: CGFloat, eye: CGPoint) {
        var box = CGRect(origin: turned(stops[0].pin), size: .zero)
        for i in 0...(next ?? last) { for p in stops[i].way where i > 0 { box = box.union(CGRect(origin: turned(p), size: .zero)) } }
        // Room at the foot for the sign.
        let u = unit, foot = 0.17 * u, side = 0.11 * u, room = CGSize(width: safe.width - 2 * side, height: safe.height - foot - 0.13 * u)
        let z = min(room.width / max(box.width, 1), room.height / max(box.height, 1), 0.46)
        return (z, unturned(CGPoint(x: box.midX + (map.midX - safe.midX) / z, y: box.midY - (safe.minY + foot + room.height / 2 - map.midY) / z)))
    }

    private var wideView: CGSize { CGSize(width: map.width + 0.20 * unit, height: map.height + 0.20 * unit) }
    /// The city from up there, and what's named in it: begun a while before the break.
    private func print(_ rest: LyricsFeel.Rest) -> Baking<Print> {
        if let p = prints[rest.start] { return p }
        let view = outlook(rest.next.map { $0 - 1 } ?? stops.count - 1, rest.next), c = context, city = city, map = map.size, wide = wideView
        let made = Baking<Print> {
            (city.atlas(view.eye, zoom: view.zoom, view: wide, tilt: Self.tilt, scale: min(c.scale, (2_600_000 / (wide.width * wide.height)).squareRoot()), seed: c.seed),
             city.overview(view.eye, zoom: view.zoom, view: map, tilt: Self.tilt, scale: c.scale, seed: c.seed))
        }
        prints = [rest.start: made]
        return made
    }

    private func makeAtlas(_ rest: LyricsFeel.Rest, _ last: Int) -> Atlas {
        let c = context, u = unit, view = outlook(last, rest.next), z = view.zoom
        func at(_ p: CGPoint) -> CGPoint { turned(CGPoint(x: (p.x - view.eye.x) * z, y: (p.y - view.eye.y) * z)) }
        let path = CGMutablePath()
        path.move(to: at(stops[0].pin))
        if last > 0 { for i in 1...last { for p in stops[i].way { path.addLine(to: at(p)) } } }
        let widths = [0.0165, 0.0108].map { CGFloat($0) * u }
        func strokes(_ path: CGPath) -> [CAShapeLayer] { zip(widths, [Ink.casing, Ink.route]).map { w, color in
            let l = PhoneKit.shape(path, fill: nil, scale: c.scale)
            l.strokeColor = color.cg; l.lineWidth = w; l.lineCap = .round; l.lineJoin = .round
            return l
        } }
        // The way so far, and the piece of it being walked now.
        let done0 = strokes(path), trail = strokes(CGMutablePath())
        let pins = PhoneKit.shape(CGMutablePath(), fill: .white, scale: c.scale)
        pins.strokeColor = Ink.casing.mixed(Ink.route, 0.35).cg
        let ahead = PhoneKit.shape(CGMutablePath(), fill: nil, scale: c.scale)
        ahead.strokeColor = Ink.bright.cg; ahead.lineWidth = 0.0070 * u; ahead.lineCap = .round; ahead.lineDashPattern = [0.0001, 0.0135 * u].map { NSNumber(value: Double($0)) }
        let goal = marker()

        // The sheet at its foot: how far to the next stop, or how far it was.
        let small = minor * 1.2, size = CGSize(width: min(0.66 * u, safe.width * 0.6), height: small * 4.1), sheet = glass(size, radius: small * 1.55), y1 = size.height - small * 1.35, y2 = small * 1.20, edge = small * 1.45
        var figures: WalkFigures?, walks: CALayer?, done: CAShapeLayer?, along: (from: CGFloat, to: CGFloat) = (0, 0)
        let left = PhoneKit.label(rest.next.map { "To stop \($0 + 1)" } ?? c.title, size: small * 1.12, weight: .bold, color: Ink.text, scale: c.scale, width: size.width * 0.58)
        left.position = CGPoint(x: edge + left.bounds.width / 2, y: y1)
        sheet.addSublayer(left)
        if rest.next == nil {
            let far = PhoneKit.label("\(stops.count) stops  ·  \(Self.km(stops[last].walked, u)) km", size: small, weight: .medium, color: Ink.small, scale: c.scale, width: size.width - 2 * edge)
            far.position = CGPoint(x: edge + far.bounds.width / 2, y: y2 + small * 0.10)
            let disc = size.height - 2 * small * 0.62, mark = PhoneKit.panel(CGSize(width: disc, height: disc), radius: disc / 2, top: RGBA(0.24, 0.60, 1), bottom: Ink.me), figure = PhoneKit.symbol("figure.walk", box: disc * 0.62, color: .white, scale: c.scale)
            mark.cornerCurve = .circular
            mark.position = CGPoint(x: size.width - small * 0.62 - disc / 2, y: size.height / 2); figure.position = mark.position
            sheet.addSublayer(far); sheet.addSublayer(mark); sheet.addSublayer(figure)
        } else {
            let f = WalkFigures(WalkFigures.Face(size: small, weight: .medium, extra: " km"), color: Ink.small, scale: c.scale, fromRight: true)
            f.layer.position = CGPoint(x: size.width - edge, y: y1 - small * 0.36)
            sheet.addSublayer(f.layer); figures = f
            along = (edge + small * 0.30, size.width - edge - small * 0.30)
            let bed = CGMutablePath(); bed.move(to: CGPoint(x: along.from, y: y2)); bed.addLine(to: CGPoint(x: along.to, y: y2))
            let track = PhoneKit.shape(bed, fill: nil, scale: c.scale), line = PhoneKit.shape(bed, fill: nil, scale: c.scale)
            track.strokeColor = RGBA(1, 1, 1, 0.16).cg; track.lineWidth = small * 0.30; track.lineCap = .round
            line.strokeColor = Ink.route.cg; line.lineWidth = small * 0.30; line.lineCap = .round
            let end = PhoneKit.box(CGSize(width: small * 0.72, height: small * 0.72), radius: small, color: RGBA(1, 0.27, 0.25))
            end.cornerCurve = .circular; end.borderColor = RGBA.white.cg; end.borderWidth = small * 0.11
            end.position = CGPoint(x: along.to, y: y2)
            let me = PhoneKit.box(CGSize(width: small * 0.95, height: small * 0.95), radius: small, color: .white), heart = PhoneKit.box(CGSize(width: small * 0.70, height: small * 0.70), radius: small, color: Ink.me)
            me.cornerCurve = .circular; heart.cornerCurve = .circular
            heart.position = CGPoint(x: small * 0.475, y: small * 0.475)
            me.addSublayer(heart)
            me.position = CGPoint(x: along.from, y: y2)
            for l in [track, line, end, me] { sheet.addSublayer(l) }
            walks = me; done = line
        }
        let a = Atlas(rest: rest, stop: last, zoom: z, eye: view.eye, strokes: done0, widths: widths, pins: pins, ahead: ahead, goal: goal, trail: trail, figures: figures, walker: walks, done: done)
        a.track = along
        // From up there the city is drawn again, the way it looks from there.
        let print = self.print(rest).take(), l = CALayer()
        l.bounds = CGRect(origin: .zero, size: wideView)
        l.contents = print.picture
        a.layer.addSublayer(l); a.map = l
        // Its quarters and its avenues, named where the walk doesn't go.
        var way = (0...last).flatMap { i in stops[i].way.map(at) }
        if let n = rest.next { way += stops[n].way.map(at) }
        let keep = [CGRect(x: safe.midX - size.width / 2, y: safe.minY, width: size.width, height: size.height), CGRect(origin: safe.origin, size: pill)].map { $0.offsetBy(dx: -map.midX, dy: -map.midY).insetBy(dx: -0.02 * u, dy: -0.02 * u) }
        func free(_ r: CGRect) -> Bool {
            if keep.contains(where: { $0.intersects(r) }) || !CGRect(x: -map.width / 2, y: -map.height / 2, width: map.width, height: map.height).insetBy(dx: 0.02 * u, dy: 0.02 * u).contains(r) { return false }
            let near = r.insetBy(dx: -0.035 * u, dy: -0.045 * u)
            for (p, q) in zip(way, way.dropFirst()) where !near.isEmpty {
                let n = max(Int(hypot(q.x - p.x, q.y - p.y) / (0.03 * u)), 1)
                for k in 0...n where near.contains(CGPoint(x: p.x + (q.x - p.x) * CGFloat(k) / CGFloat(n), y: p.y + (q.y - p.y) * CGFloat(k) / CGFloat(n))) { return false }
            }
            return true
        }
        var taken: [CGRect] = []
        for n in print.names {
            let w = n.sprite.size.width / 2, h = n.sprite.size.height / 2, k = abs(n.angle), half = CGSize(width: w * cos(k) + h * sin(k), height: w * sin(k) + h * cos(k)), box = CGRect(x: n.at.x - half.width, y: n.at.y - half.height, width: 2 * half.width, height: 2 * half.height)
            if !free(box) || taken.contains(where: { $0.intersects(box.insetBy(dx: -0.03 * u, dy: -0.03 * u)) }) { continue }
            taken.append(box)
            let l = CALayer()
            l.bounds = CGRect(origin: .zero, size: n.sprite.size); l.contents = n.sprite.image; l.contentsScale = c.scale
            l.position = n.at; l.setAffineTransform(CGAffineTransform(rotationAngle: n.angle))
            a.names.addSublayer(l)
        }
        let mean = last > 0 ? stops[last].walked / CGFloat(last) * z : u
        a.pinSize = min(max(mean / (0.115 * u), 0.50), 0.85)
        for l in done0 { a.way.addSublayer(l) }
        sheet.position = CGPoint(x: safe.midX, y: safe.minY + size.height / 2)
        a.sign.addSublayer(sheet)
        for l in [a.layer, a.names, a.way] + trail + [ahead, pins, goal] { dawn.addSublayer(l) }
        odometer.superlayer.map { $0.insertSublayer(a.sign, above: odometer) }
        return a
    }
    /// As far out as the tiles still cover the screen.
    private var nearest: CGFloat { max((map.width * Self.cosine + map.height * Self.sine) / city.size.width / 4, (map.height * Self.cosine + map.width * Self.sine) / city.size.height / 3) }

    private static func km(_ d: CGFloat, _ u: CGFloat) -> String { String(format: "%.2f", Double(d / u) * 0.21) }
    /// What's left, as directions say it: in round figures.
    private func left(_ d: CGFloat) -> String {
        let m = max(Int((Double(d / unit) * 210 / 10 - 0.02).rounded(.up)) * 10, 0)
        return m < 1000 ? "\(m) m" : String(format: "%.1f km", Double(m) / 1000)
    }

    // MARK: The walk

    /// How far the walker has gone, on the way to which stop, and how much of the way there is behind them.
    private func walker(_ t: Double) -> (gone: CGFloat, stop: Int, share: CGFloat) {
        let i = min(started(lineStarts, t), stops.count)
        guard i > 0 else { return (0, 0, 1) }
        // Without motion nobody walks: the way appears with the stop.
        guard i < stops.count, !context.reduceMotion else { return (stops[i - 1].walked, i - 1, 1) }
        let a = stops[i - 1].line.start, x = LyricsEase.clamp((t - a) / max(stops[i].line.start - a, 0.01)), share = CGFloat(0.35 * x + 0.65 * LyricsEase.smooth(x))
        return (stops[i].walked - stops[i].length * (1 - share), i, share)
    }
    private lazy var lineStarts = stops.map(\.line.start)

    /// The place `d` along the whole walk.
    private func spotted(_ d: CGFloat) -> CGPoint {
        var lo = 0, hi = stops.count - 1
        while lo < hi { let m = (lo + hi) / 2; if stops[m].walked < d { lo = m + 1 } else { hi = m } }
        let s = stops[lo]
        var left = d - (s.walked - s.length)
        if left <= 0 { return s.way[0] }
        for (p, q) in zip(s.way, s.way.dropFirst()) {
            let l = hypot(q.x - p.x, q.y - p.y)
            if left <= l, l > 0 { return CGPoint(x: p.x + (q.x - p.x) * left / l, y: p.y + (q.y - p.y) * left / l) }
            left -= l
        }
        return s.pin
    }

    override func render(at t: Double) {
        guard !stops.isEmpty else { return }
        let c = context, u = unit, s = safe, still = c.reduceMotion
        // The host's title card is under the map until the first line.
        screen.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        guard !screen.isHidden else { return }
        let walk = walker(t), here = spotted(walk.gone)
        if walk.stop != foreseen { foresee(walk.stop) }
        if let next = feel.rests.first(where: { $0.end > t }), next.start < t + 5 { _ = print(next) }

        // The camera: by a stop, following the walker from there and looking a little ahead of them, then on to the next.
        let k = max(started(comes, t) - 1, 0), stop = stops[k]
        func stand(_ i: Int) -> CGPoint {
            let own = stops[i]
            if still || i + 1 >= stops.count { return own.view }
            let d = min(max(walk.gone, own.walked), stops[i + 1].walked)
            var to = CGPoint.zero
            for j in -1...4 { let p = spotted(min(max(d + CGFloat(j) * 0.05 * u, own.walked), stops[i + 1].walked)); to.x += p.x / 6; to.y += p.y / 6 }
            // Never so far that the card leaves the screen.
            let v = turned(CGPoint(x: to.x - own.pin.x, y: to.y - own.pin.y)), room = CGSize(width: max((s.width - own.card.width) / 2 - 0.02 * u, 0.001), height: max((s.height - own.card.height - stem) / 2 - 0.02 * u, 0.001))
            func held(_ x: CGFloat, _ most: CGFloat, _ pull: CGFloat = 0.17) -> CGFloat { most * tanh(x * pull / most) }
            // Beside a wide card it has to follow more closely, or the walker would be gone before the next stop.
            let next = stops[i + 1].pin, end = abs(turned(CGPoint(x: next.x - own.pin.x, y: next.y - own.pin.y)).x), need = min(end - (s.width / 2 - 0.12 * u), 0.96 * room.width)
            let pull = need > 0 ? max(0.17, room.width * atanh(need / room.width) / end) : 0.17
            let lean = unturned(CGPoint(x: held(v.x, room.width, pull), y: held(v.y, room.height)))
            return CGPoint(x: own.view.x + lean.x, y: own.view.y + lean.y)
        }
        var eye = stand(k), zoom = stop.zoom, dip = 1.0
        if k > 0, t < stop.arrive {
            let x = LyricsEase.clamp((t - stop.leave) / (stop.arrive - stop.leave))
            if still {
                // No travel: the picture goes out and comes back at the next stop.
                let cut = max(stop.line.start - 0.16, stop.leave)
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
        func project(_ p: CGPoint) -> CGPoint { let v = turned(CGPoint(x: p.x - eye.x, y: p.y - eye.y)); return CGPoint(x: mid.x + v.x * zoom, y: mid.y + v.y * zoom) }

        world.put(project(.zero))
        let m = CGAffineTransform(a: Self.cosine * zoom, b: Self.sine * zoom, c: -Self.sine * zoom, d: Self.cosine * zoom, tx: 0, ty: 0)
        if world.affineTransform() != m { world.setAffineTransform(m) }
        let half = CGSize(width: (map.width * Self.cosine + map.height * Self.sine) / 2 / zoom, height: (map.height * Self.cosine + map.width * Self.sine) / 2 / zoom)
        let ox = ((eye.x - half.width) / city.size.width).rounded(.down), oy = ((eye.y - half.height) / city.size.height).rounded(.down)
        // From up there it has one river, the one nearest the walk: the tile's others go as the camera rises.
        let wet = atlas.map { city.row($0.eye) } ?? 0
        // From far up another drawing of the city takes over from its tiles.
        let high = atlas.map { a in
            let out = max(a.zoom * 1.12, nearest * 1.03), into = max(a.zoom * 1.75, nearest * 1.45)
            return LyricsEase.smooth(Double((into - zoom) / (into - out)))
        } ?? 0
        for (i, l) in tiles.enumerated() {
            let i0 = i % 5, j0 = i / 5
            let need = high < 1 && (CGFloat(i0) + ox) * city.size.width < eye.x + half.width && (CGFloat(j0) + oy) * city.size.height < eye.y + half.height
            if seen[i] != need { seen[i] = need; l.isHidden = !need }
            guard need else { continue }
            l.put(CGPoint(x: (ox + CGFloat(i0)) * city.size.width, y: (oy + CGFloat(j0)) * city.size.height))
            if i < dry.count { dry[i].fade(Int(oy) + j0 == wet ? 0 : far) }
        }
        for (i, l) in evening.enumerated() {
            l.fade(lift * (1 - far))
            if lift > 0 { l.put(CGPoint(x: (ox + CGFloat(i % 2)) * city.size.width, y: (oy + CGFloat(i / 2)) * city.size.height)) }
        }
        dusk.fade(1 - 0.40 * lift - 0.60 * far)
        world.fade(dip)
        light(t, k, away: far)
        come(walk, away: far)

        let n = started(starts, t), shown = max(n - 5, 0)..<n
        let taken = CGSize(width: s.minX + pill.width + 0.01 * u, height: s.minY + pill.height + 0.01 * u)
        // The route, as much of it as is in the picture, drawn about its first stop so its numbers stay small however
        // long the walk. The way ahead lies over the way gone, from the walker on.
        let view = CGRect(x: eye.x - half.width, y: eye.y - half.height, width: 2 * half.width, height: 2 * half.height), wider = view.insetBy(dx: -0.03 * u, dy: -0.03 * u)
        var first = max(walk.stop - 1, 0), last = min(walk.stop, stops.count - 1)
        for i in max(walk.stop - 8, 1)..<max(walk.stop, 1) where stops[i].box.intersects(wider) { first = min(first, i - 1) }
        for i in walk.stop..<min(walk.stop + 5, stops.count) where stops[i].box.intersects(wider) { last = max(last, i) }
        let o = stops[first].pin, near = far < 1
        if near, drawn != (first, last) {
            drawn = (first, last)
            let path = CGMutablePath()
            path.move(to: .zero)
            if last > first { for i in (first + 1)...last { for p in stops[i].way { path.addLine(to: CGPoint(x: p.x - o.x, y: p.y - o.y)) } } }
            for l in route { l.path = path; l.put(o) }
        }
        let long = max(stops[last].walked - stops[first].walked, 0.001), part = min(max((walk.gone - stops[first].walked) / long, 0), 1)
        for (i, l) in route.enumerated() {
            l.fade(1 - far)
            if near, i > 1, l.strokeStart != part { l.strokeStart = part }
        }
        // In the chorus the way burns brighter.
        let burn = Int((lift * 10).rounded())
        if burn != blaze { blaze = burn; route[3].strokeColor = Ink.route.mixed(Ink.bright, Double(burn) / 10).cg }

        let beat = still ? 0.5 : 0.5 - 0.5 * cos(t * 2 * .pi / 2.8), p = project(here)
        // It's surer of itself, or less: wider in the chorus and while a note is held.
        let wide = CGFloat(0.90 + 0.10 * beat + 0.22 * lift + 1.10 * shining)
        lamp.put(here); lamp.size(wide, wide); lamp.fade((1 - far) * (0.75 + 0.25 * beat))
        let a = spotted(max(walk.gone - 0.035 * u, 0)), b = spotted(min(walk.gone + 0.035 * u, stops[stops.count - 1].walked)), way = turned(CGPoint(x: b.x - a.x, y: b.y - a.y))
        head.put(p); beam.put(p)
        head.fade(dip); beam.fade(dip * (stops.count > 1 ? 0.92 : 0))
        if abs(way.x) + abs(way.y) > 0.001 { let r = CGAffineTransform(rotationAngle: atan2(way.y, way.x)); if beam.affineTransform() != r { beam.setAffineTransform(r) } }
        core.size(CGFloat(0.86 + 0.14 * beat), CGFloat(0.86 + 0.14 * beat))
        distance.set(Self.km(walk.gone, u) + " km")
        count.set("Stop \(max(min(n, stops.count), 1)) of \(stops.count)")

        if let atlas { pose(atlas, t, zoom: zoom, up: CGFloat(up), far: far, dip: dip, walk: walk, high: high, project) }
        deck.show(far < 1 ? shown : 0..<0)
        dip *= max(0, 1 - 1.7 * far)
        for (j, l) in spots.enumerated() {
            let i = n - 5 + j
            if stops.indices.contains(i) { l.put(project(stops[i].pin)); l.fade(dip) } else { l.fade(0) }
        }
        var solid: [(box: CGRect, there: Double)] = [(CGRect(x: p.x - 0.026 * u, y: p.y - 0.026 * u, width: 0.052 * u, height: 0.052 * u), 1), (CGRect(x: map.minX, y: map.minY, width: taken.width, height: taken.height), 1)]
        for (i, e) in deck.nodes {
            let stop = stops[i], at = project(stop.pin), x = t - starts[i], node = e.node
            func gone(_ j: Int) -> Double { j < stops.count ? LyricsEase.smooth(LyricsEase.ramp(t, from: stops[j].leave, max(stops[j].arrive - stops[j].leave, 0.1))) : 0 }
            let past = gone(i + 1), after = gone(i + 2)
            // The marker drops, and shrinks back into its stop when the walk moves on.
            let fall = still || x > 2 ? 0 : abs(1 - LyricsEase.spring(x, response: 0.36, damping: 0.58)), stood = CGFloat(1 - past)
            node.pin.put(CGPoint(x: at.x, y: at.y + (0.012 + 0.16 * CGFloat(fall)) * u))
            node.pin.fade(dip * LyricsEase.ramp(x, from: 0, 0.08) * LyricsEase.clamp(4 * (1 - past)))
            if stood > 0 { node.pin.size(still ? 1 : stood, still ? 1 : stood) }
            let wave = LyricsEase.ramp(x, from: 0.09, 0.7)
            node.ring.put(at)
            node.ring.fade(still || wave <= 0 || wave >= 1 ? 0 : 0.7 * dip * (1 - wave))
            if wave > 0, wave < 1 { let k = CGFloat(0.2 + LyricsEase.outCubic(wave)); node.ring.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
            // Its card: full size while it's sung, small and quiet once the walk has moved on.
            var k = CGFloat(1 - 0.40 * past)
            if !still, x < 2 { k *= CGFloat(0.80 + 0.20 * LyricsEase.spring(x - 0.06, response: 0.38, damping: 0.78)) }
            // It comes down on the pin, and sinks to the street when the marker goes.
            let foot = CGPoint(x: at.x, y: at.y + stem * (1 - 0.55 * CGFloat(past)) + 0.10 * u * CGFloat(fall))
            node.card.put(foot)
            let m = CGAffineTransform(scaleX: k, y: k)
            if node.card.affineTransform() != m { node.card.setAffineTransform(m) }
            let half = stop.card.width * k / 2, room = min(foot.x - half - s.minX, s.maxX - foot.x - half, s.maxY - foot.y - stop.card.height * k, foot.y - s.minY,
                           max(foot.x - half - taken.width, foot.y - taken.height))
            let inside = past > 0 ? LyricsEase.smooth(1 + Double(room / (0.015 * u))) : 1, there = LyricsEase.ramp(x, from: 0.06, 0.12) * (1 - after) * inside
            node.card.fade(dip * there * (1 - 0.20 * past))
            if there > 0 { solid.append((CGRect(x: foot.x - half, y: foot.y, width: 2 * half, height: stop.card.height * k), there)) }
            if past < 1 { solid.append((CGRect(x: at.x - 0.030 * u, y: at.y, width: 0.060 * u, height: 0.085 * u), 1 - past)) }
            // What's left of the way to the next line. Once it's behind, how long that way was.
            if let f = node.far { f.set(left(past < 0.6 && !still ? min(max(stops[i + 1].walked - walk.gone, 0), stops[i + 1].length) : stops[i + 1].length)) }
            stop.text.pose(t, .tint(Ink.sung, Ink.text), still: still)
        }
        name(view, LyricsEase.smooth(Double((zoom - 0.70) / 0.16)) * (still ? 1 - far : 1), here, lift, solid, project)
    }

    /// The names on the map: gone as the camera rises, never under a card, and a place grows as the walk passes it.
    private func name(_ view: CGRect, _ shown: Double, _ here: CGPoint, _ lift: Double, _ solid: [(box: CGRect, there: Double)], _ project: (CGPoint) -> CGPoint) {
        labels.fade(shown)
        guard shown > 0 else { return }
        let cells = self.cells(view)
        for (c, b) in boards where !cells.contains(c) { b.layer.removeFromSuperlayer(); boards[c] = nil }
        for c in cells where boards[c] == nil {
            // Always in the same order, however the song got here: a name may lie over another's edge.
            let b = makeBoard(c), under = boards.keys.filter { ($0.x, $0.y) < (c.x, c.y) }.count
            labels.insertSublayer(b.layer, at: UInt32(under)); boards[c] = b
        }
        let u = unit, still = context.reduceMotion
        for b in boards.values {
            for n in b.names {
                let p = project(n.at), box = n.box.offsetBy(dx: p.x, dy: p.y)
                guard box.intersects(map) else { n.layer.fade(0); continue }
                var o = 1.0
                for s in solid {
                    let apart = max(box.minX - s.box.maxX, s.box.minX - box.maxX, box.minY - s.box.maxY, s.box.minY - box.maxY)
                    if apart < 0.022 * u { o = min(o, 1 - s.there * (1 - LyricsEase.smooth(Double(apart / (0.022 * u))))) }
                }
                if n.place {
                    let near = LyricsEase.smooth(1.5 - Double(hypot(n.at.x - here.x, n.at.y - here.y) / (0.20 * u))), k = still ? 1 : CGFloat(1 + 0.20 * near)
                    if n.layer.transform.m11 != Self.cosine * k { n.layer.setAffineTransform(CGAffineTransform(a: Self.cosine * k, b: -Self.sine * k, c: Self.sine * k, d: Self.cosine * k, tx: 0, ty: 0)) }
                    o *= 0.80 + 0.20 * max(near, lift)
                }
                n.layer.fade(o)
            }
        }
    }

    /// The places the walk passes come on one by one, and go down again behind it.
    private func come(_ walk: (gone: CGFloat, stop: Int, share: CGFloat), away: Double) {
        lights.fade(1 - away)
        guard away < 1 else { return }
        let range = max(walk.stop - 3, 1)..<(walk.stop + 1), pace = Double(walk.stop) - 1 + Double(walk.share)
        for (i, r) in rows where !range.contains(i) { r.layer.removeFromSuperlayer(); rows[i] = nil }
        for i in range {
            if rows[i] == nil { let r = makeRow(i); lights.insertSublayer(r.layer, at: UInt32(rows.keys.filter { $0 < i }.count)); rows[i] = r }
            guard let row = rows[i] else { continue }
            row.layer.fade(1 - LyricsEase.smooth((pace - Double(i) - 1) / 1.9))
            for l in row.lights {
                let k = LyricsEase.smooth(Double((walk.gone - l.along) / (0.075 * unit)) + 0.5)
                l.layer.fade(k); l.layer.size(CGFloat(0.5 + 0.5 * k), CGFloat(0.5 + 0.5 * k))
            }
        }
    }

    /// How bright the held note's light is now.
    private var shining = 0.0

    /// A held note's light runs out from the walker along the streets, and places come on as it passes.
    private func light(_ t: Double, _ k: Int, away: Double) {
        shining = 0
        var on: (Int, Int)?
        // A long note may still be fading as the next line begins.
        for i in [k - 1, k, k + 1] where stops.indices.contains(i) { for w in held[i] { let v = feel.voice(i, w); if t > v.start, t < v.end + 1.1 { on = (i, w) } } }
        guard let on, away < 1 else { spread?.layer.removeFromSuperlayer(); spread = nil; return }
        if spread?.line != on.0 || spread?.word != on.1 {
            spread?.layer.removeFromSuperlayer()
            let made = makeSpread(on.0, on.1)
            world.insertSublayer(made.layer, below: lights)
            spread = made
        }
        guard let spread else { return }
        let v = feel.voice(on.0, on.1), long = v.end - v.start, still = context.reduceMotion, u = unit
        // It goes on spreading for as long as the note lasts; a short one doesn't get as far.
        let most: Double = Double(Self.reach) * (0.55 + 0.45 * LyricsEase.clamp(long / 2.4))
        let left: Double = 1 - LyricsEase.clamp((t - v.start) / long), gotTo: Double = still ? most : 0.06 + most * (1 - pow(left, 2.6))
        let front = CGFloat(gotTo) * u
        let gone = LyricsEase.smooth(LyricsEase.ramp(t, from: v.end, 1.1))
        shining = v.held * LyricsEase.smooth((t - v.start) / 0.8) * (1 - gone)
        spread.layer.fade((0.45 + 0.55 * v.held) * (still ? LyricsEase.ramp(t, from: v.start, 0.4) : 1) * (1 - gone) * (1 - away))
        for b in spread.beams {
            // Round a corner it's faint first: the light that brings it is, that far out.
            let w = min(max(front - b.from * 1.10, 0), b.long)
            if b.layer.bounds.width != w { b.layer.bounds.size.width = w; b.layer.fade((1 - 0.72 * Double(b.from / (Self.reach * u))) * (b.from > 0 ? LyricsEase.smooth(Double(w / (0.12 * u))) : 1)) }
        }
        for l in spread.lights {
            let k = LyricsEase.smooth(Double((front - l.from) / (0.09 * u)))
            l.layer.fade(k); l.layer.size(CGFloat(0.4 + 0.6 * k), CGFloat(0.4 + 0.6 * k))
        }
    }

    /// The whole walk, all its stops, what's left of the way to the next one and the sheet that counts it.
    private func pose(_ a: Atlas, _ t: Double, zoom: CGFloat, up: CGFloat, far: Double, dip: Double, walk: (gone: CGFloat, stop: Int, share: CGFloat), high: Double, _ project: (CGPoint) -> CGPoint) {
        let u = unit, o = project(a.eye), k = zoom / a.zoom, still = context.reduceMotion
        dawn.fade(far * dip)
        a.map?.put(o); a.map?.size(k, k); a.map?.fade(still ? 1 : high)
        a.names.put(o); a.names.size(k, k); a.names.fade(LyricsEase.smooth(Double(up) * 2.6 - 1.5))
        a.way.put(o); a.way.size(k, k)
        if a.posed.zoom != zoom || a.posed.eye != o {
            a.posed = (zoom, o)
            for (l, w) in zip(a.strokes, a.widths) { l.lineWidth = w / k }
            // The stops keep their size on the screen; the more of them, the smaller.
            // (With Reduce Motion the view is there at once, and so is their size.)
            let q = 1 + (a.pinSize - 1) * (still ? 1 : up), d = 0.0225 * u * q, all = CGMutablePath()
            for i in 0...a.stop { let p = project(stops[i].pin); all.addEllipse(in: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)) }
            a.pins.path = all; a.pins.lineWidth = 0.0054 * u * q
            a.goal.size(q, q)
        }
        a.sign.fade(LyricsEase.smooth(Double(up) * 2 - 0.9) * dip)
        a.sign.put(CGPoint(x: 0, y: still ? 0 : -0.03 * u * (1 - up)))
        guard let next = a.rest.next else { a.ahead.isHidden = true; a.goal.isHidden = true; return }
        a.goal.put(project(stops[next].pin))
        guard !still else { a.ahead.isHidden = true; signal(a, LyricsEase.clamp((t - a.rest.start) / (a.rest.end - a.rest.start))); return }
        // From the walker on: dots, to the next stop's marker.
        let way = stops[next].way, path = CGMutablePath(), share = walk.stop == next ? walk.share : 0, here = project(spotted(walk.gone))
        var left = share * stops[next].length
        let behind = CGMutablePath()
        behind.move(to: project(way[0]))
        path.move(to: here)
        for (p, q) in zip(way, way.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if left < d { path.addLine(to: project(q)) } else { behind.addLine(to: project(q)) }
            left -= d
        }
        behind.addLine(to: here)
        a.ahead.path = path
        for l in a.trail { l.path = behind }
        signal(a, Double(share))
    }

    private func signal(_ a: Atlas, _ share: Double) {
        guard let next = a.rest.next, let me = a.walker, let done = a.done else { return }
        a.figures?.set(left(stops[next].length * CGFloat(1 - share)))
        me.put(CGPoint(x: a.track.from + (a.track.to - a.track.from) * CGFloat(share), y: me.position.y))
        if done.strokeEnd != CGFloat(share) { done.strokeEnd = CGFloat(share) }
    }
}

/// Figures that change as the walk goes, put together from glyphs kept ready.
private final class WalkFigures {
    struct Face {
        fileprivate let glyphs: [Character: (path: CGPath, width: CGFloat)]
        init(size: CGFloat, weight: NSFont.Weight, extra: String) {
            let font: CTFont = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            glyphs = Dictionary(("0123456789." + extra).map { c in let o = LyricsText.outline(String(c), font: font); return (c, (o.path, o.width)) }, uniquingKeysWith: { a, _ in a })
        }
        func width(_ s: String) -> CGFloat { s.reduce(0) { $0 + (glyphs[$1]?.width ?? 0) } }
    }
    let layer = CAShapeLayer()
    private let face: Face, fromRight: Bool
    private var shown = ""

    init(_ face: Face, color: RGBA, scale: CGFloat, fromRight: Bool = false) {
        self.face = face; self.fromRight = fromRight
        layer.fillColor = color.cg
        layer.contentsScale = scale
    }
    func set(_ s: String) {
        guard s != shown else { return }
        shown = s
        let p = CGMutablePath()
        var x: CGFloat = fromRight ? -face.width(s) : 0
        for c in s { if let g = face.glyphs[c] { p.addPath(g.path, transform: CGAffineTransform(translationX: x, y: 0)); x += g.width } }
        layer.path = p
    }
}
