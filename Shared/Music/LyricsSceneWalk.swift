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

        // The walk: from crossing to crossing, far enough that the cards never meet.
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
        let widest = max(face.width(walked > 47 * u ? "88.88 km" : "8.88 km"), under.width("Stop \(stops.count) of \(stops.count)"))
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

/// Something made in the background while the song plays on, and waited for only if it's needed sooner.
private final class Baking<T> {
    private final class Oven { var made: T?, make: (() -> T)?; init(_ make: @escaping () -> T) { self.make = make } }
    private let oven: Oven
    private var work: DispatchWorkItem?
    init(on queue: DispatchQueue = .global(qos: .userInitiated), _ make: @escaping () -> T) {
        let o = Oven(make), w = DispatchWorkItem(qos: .userInitiated) { o.made = o.make?(); o.make = nil }
        oven = o; work = w
        queue.async(execute: w)
    }
    /// On the main thread. (A block may be waited for only once.)
    func take() -> T { work?.wait(); work = nil; return oven.made! }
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

/// A city that isn't anywhere: a grid of uneven streets with an avenue cut across it, a river and
/// some parks. It's drawn once, as a tile whose edges meet, so a walk of any length crosses it.
private final class PhoneCity {
    /// The colours of a map at night, measured. Up close streets are darker than the land; from far up they're lighter.
    private enum Tone {
        static let road = RGBA(0.184, 0.212, 0.263), kerb = RGBA(0.208, 0.275, 0.365), mark = RGBA(0.300, 0.330, 0.392)
        static let ground = RGBA(0.233, 0.302, 0.400), lively = RGBA(0.252, 0.284, 0.408)
        static let roofs = [RGBA(0.298, 0.404, 0.529), RGBA(0.280, 0.384, 0.506), RGBA(0.268, 0.362, 0.478), RGBA(0.306, 0.420, 0.530)]
        static let warm = [RGBA(0.345, 0.345, 0.478), RGBA(0.326, 0.330, 0.462), RGBA(0.366, 0.350, 0.482), RGBA(0.392, 0.352, 0.450), RGBA(0.352, 0.326, 0.440)]
        static let park = RGBA(0.047, 0.322, 0.333), lawn = RGBA(0.012, 0.384, 0.353), path = RGBA(0.200, 0.440, 0.450), sea = RGBA(0.084, 0.170, 0.412)
        static let edge = RGBA(0.120, 0.150, 0.205)
        /// Orange, yellow, pink.
        static let lights = [RGBA(0.94, 0.56, 0.31), RGBA(0.92, 0.78, 0.36), RGBA(0.90, 0.46, 0.70)]
    }

    let size: CGSize
    /// The tile and a hair more, to cover the seam between two.
    let drawn: CGSize
    let xs: [CGFloat], ys: [CGFloat]
    var picture: CGImage? { tile.take() }
    /// Every place open and the light it throws, to lay over the picture (`lightUp`).
    var lights: CGImage? { evening?.take() }
    /// The part of the tile the river runs through, as it is without it: laid over all but one row of tiles when
    /// the whole walk is seen, or the same river would run through it over and over.
    var dry: (picture: CGImage, frame: CGRect)? { land.take().map { ($0, band) } }
    private var tile: Baking<CGImage?>!, land: Baking<CGImage?>!, evening: Baking<CGImage?>?, band = CGRect.zero, sharp: CGFloat = 1
    enum Street { case lane, street, avenue }
    /// Where the places are, block by block, and which of the lights each is; whether the block is a lively one; and the parks.
    private var windows: [[(at: CGPoint, tone: Int)]] = [], busy: [Bool] = [], parks: [CGRect] = []
    /// What stands in each block: its roofs, for the city seen from above.
    private var houses: (plain: [CGRect], warm: [CGRect]) = ([], [])
    /// The blocks but for squares and parks: quiet ones, lively ones.
    private var fronts: [CGPath] = []
    private let unit: CGFloat, wide: (x: [Bool], y: [Bool]), river: (y: CGFloat, a: CGFloat, b: CGFloat, phase: Double, half: CGFloat), mood: (Double, Double, Double)

    /// A name along a street (or on the water), and a place with its marker.
    struct Plate { var at: CGPoint, angle: CGFloat, road: Street?, vertical: Bool, index: Int, water = false }
    struct Place { var at: CGPoint, kind: Int, left: Bool, pick: Int }
    struct Sprite { var image: CGImage?, size: CGSize, anchor: CGPoint }
    private(set) var plates: [Plate] = [], places: [Place] = []
    private var made: [String: Sprite] = [:]
    private let door = NSLock()
    /// Names are made one tile after another: the next one needs mostly the same.
    static let writer = DispatchQueue(label: "walk.names", qos: .userInitiated)

    /// Displays of one size share it.
    private static var all: [(key: String, city: Weak)] = []
    private final class Weak { weak var city: PhoneCity?; init(_ c: PhoneCity) { city = c } }

    static func make(size: CGSize, unit: CGFloat, scale: CGFloat, seed: UInt64) -> PhoneCity {
        let key = "\(size)|\(scale)|\(seed)"
        all.removeAll { $0.city.city == nil }
        if let c = all.first(where: { $0.key == key })?.city.city { return c }
        let c = PhoneCity(view: size, unit: unit, scale: scale, seed: seed)
        all.append((key, Weak(c)))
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
        mood = (r.range(0, 6), r.range(0, 6), r.range(0, 6))
        // As sharp as the screen, up to about 8 million pixels.
        sharp = min(scale, (8_000_000 / (size.width * size.height)).squareRoot())
        drawn = CGSize(width: size.width + 2 / sharp, height: size.height + 2 / sharp)
        let reach = river.a + river.b + river.half + 0.03 * u, low = ((river.y - reach) * sharp).rounded(.down) / sharp
        band = CGRect(x: 0, y: low, width: drawn.width, height: (2 * reach * sharp).rounded(.up) / sharp)
        let plan = self.plan(seed)
        tile = Baking { [self] in PhoneKit.picture(drawn, sharp) { self.paint($0, plan, seed) } }
        land = Baking { [self] in PhoneKit.picture(band.size, sharp) { $0.translateBy(x: 0, y: -self.band.minY); $0.clip(to: self.band); self.paint($0, plan, seed, dry: true) } }
        settle(seed)
    }

    func point(_ i: Int, _ j: Int) -> CGPoint { CGPoint(x: along(xs, i, size.width), y: along(ys, j, size.height)) }
    private func along(_ v: [CGFloat], _ k: Int, _ length: CGFloat) -> CGFloat {
        let q = Int((Double(k) / Double(v.count)).rounded(.down))
        return v[k - q * v.count] + CGFloat(q) * length
    }
    /// The row of tiles whose river is nearest.
    func row(_ p: CGPoint) -> Int { Int(((p.y - river.y) / size.height).rounded()) }

    func width(_ s: Street) -> CGFloat { (s == .avenue ? 0.0310 : s == .street ? 0.0235 : 0.0165) * unit }
    private var boulevard: CGFloat { 0.040 * unit }
    private func kind(_ k: Int, vertical: Bool) -> Street {
        let n = vertical ? xs.count : ys.count, q = ((k % n) + n) % n
        return (vertical ? wide.x[q] : wide.y[q]) ? .avenue : q % (vertical ? 3 : 4) == (vertical ? 1 : 2) ? .street : .lane
    }
    /// The streets between two places, however far from the tile.
    func streets(from a: CGFloat, to b: CGFloat, vertical: Bool) -> [(CGFloat, Street)] { numbered(from: a, to: b, vertical: vertical).map { ($0.0, $0.1) } }
    private func numbered(from a: CGFloat, to b: CGFloat, vertical: Bool) -> [(CGFloat, Street, Int)] {
        let v = vertical ? xs : ys, length = vertical ? size.width : size.height, q = Int((a / length).rounded(.down)), e = Int((b / length).rounded(.down))
        var found: [(CGFloat, Street, Int)] = []
        for t in q...max(q, e) {
            for k in v.indices {
                let place: CGFloat = v[k] + CGFloat(t) * length
                if place > a, place < b { found.append((place, kind(k, vertical: vertical), k + t * v.count)) }
            }
        }
        return found
    }
    /// The places around `o`, from `o`.
    func eachWindow(near o: CGPoint, _ reach: CGFloat, _ body: (CGPoint, Int) -> Void) {
        let x0 = Int(((o.x - reach) / size.width).rounded(.down)), x1 = Int(((o.x + reach) / size.width).rounded(.down)), y0 = Int(((o.y - reach) / size.height).rounded(.down)), y1 = Int(((o.y + reach) / size.height).rounded(.down))
        for q in x0...x1 { for r in y0...y1 { for block in windows {
            guard let f = block.first?.at else { continue }
            let dx = CGFloat(q) * size.width - o.x, dy = CGFloat(r) * size.height - o.y
            if abs(f.x + dx) > reach + 0.4 * unit || abs(f.y + dy) > reach + 0.4 * unit { continue }
            for p in block { body(CGPoint(x: p.at.x + dx, y: p.at.y + dy), p.tone) }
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
    func nearWater(_ p: CGPoint) -> Bool { toWater(p) < 0.035 * unit }
    private func toWater(_ p: CGPoint) -> CGFloat {
        var d = (p.y - water(p.x)).truncatingRemainder(dividingBy: size.height)
        if d < 0 { d += size.height }
        return min(d, size.height - d) - river.half
    }
    /// From the middle of the boulevard.
    private func toBoulevard(_ p: CGPoint) -> CGFloat { abs(p.x * size.height - p.y * size.width) / hypot(size.width, size.height) }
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
    /// How lively a part of town is: a few quarters of it are, with more places in them.
    private func lively(_ x: CGFloat, _ y: CGFloat) -> Bool {
        let a = Double(x / size.width) * 2 * .pi, b = Double(y / size.height) * 2 * .pi
        return sin(a + mood.0) + sin(b + mood.1) + 0.9 * sin(2 * a + b + mood.2) > 0.10
    }

    // MARK: The tile

    /// A place seen from above: a dot of light with a dark edge.
    static func dot(_ c: CGContext, _ p: CGPoint, _ d: CGFloat, _ color: RGBA) {
        for (k, tone) in [(1.55, Tone.edge), (1.0, color)] { let d = d * CGFloat(k); c.setFillColor(tone.cg); c.fillEllipse(in: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)) }
    }

    private static func round(_ p: CGMutablePath, _ b: CGRect, _ k: CGFloat) { if b.width > 0, b.height > 0 { let k = min(k, b.width / 2, b.height / 2); p.addRoundedRect(in: b, cornerWidth: k, cornerHeight: k) } }

    /// What's drawn of the city, by colour: the whole of each is painted at once, so it takes a few strokes of the brush.
    private struct Plan {
        let kerbs = CGMutablePath(), grounds = [CGMutablePath(), CGMutablePath()], roofs = (0..<(Tone.roofs.count + Tone.warm.count)).map { _ in CGMutablePath() }, tops = CGMutablePath(), squares = CGMutablePath(), rings = CGMutablePath()
        var parks: [(rim: CGPath, shape: CGPath, lawns: [CGPath], walks: CGPath, ring: CGRect, pond: CGPath?)] = []
    }
    private func plan(_ seed: UInt64) -> Plan {
        var plan = Plan(), r = LyricsSeed(seed, 21)
        let u = unit, gx = xs + [size.width], gy = ys + [size.height], open = [CGMutablePath(), CGMutablePath()], round = Self.round
        // The blocks, each with a character of its own.
        for i in xs.indices { for j in ys.indices {
            func half(_ k: Int, _ v: Bool) -> CGFloat { width(kind(k, vertical: v)) / 2 }
            let x0 = gx[i] + half(i, true), y0 = gy[j] + half(j, false), b = CGRect(x: x0, y: y0, width: gx[i + 1] - half(i + 1, true) - x0, height: gy[j + 1] - half(j + 1, false) - y0)
            let warm = lively(b.midX, b.midY), inner = b.insetBy(dx: 0.0060 * u, dy: 0.0060 * u), what = r.next(), gap = 0.0024 * u
            round(plan.kerbs, b, 0.007 * u); round(plan.grounds[warm ? 1 : 0], inner, 0.0045 * u)
            // One building. A few in a lively quarter are as plain as elsewhere, and the other way round.
            func house(_ b: CGRect) {
                guard b.width > 0.006 * u, b.height > 0.006 * u else { return }
                let odd = r.next() < (warm ? 0.12 : 0.04), k = r.next()
                round(plan.roofs[warm != odd ? Tone.roofs.count + Int(k * Double(Tone.warm.count)) : Int(k * Double(Tone.roofs.count))], b, 0.0030 * u)
                if warm != odd { houses.warm.append(b) } else { houses.plain.append(b) }
            }
            if what < 0.20 {
                // Houses round a yard.
                let deep = min(inner.width, inner.height) * CGFloat(r.range(0.26, 0.34))
                for top in [true, false] {
                    var x = inner.minX
                    while x < inner.maxX - 0.012 * u { let d = min(CGFloat(r.range(0.040, 0.085)) * u, inner.maxX - x); house(CGRect(x: x, y: top ? inner.maxY - deep : inner.minY, width: d - gap, height: deep)); x += d }
                    var y = inner.minY + deep + gap
                    while y < inner.maxY - deep - 0.012 * u { let d = min(CGFloat(r.range(0.035, 0.070)) * u, inner.maxY - deep - y); house(CGRect(x: top ? inner.maxX - deep : inner.minX, y: y, width: deep, height: d - gap)); y += d }
                }
            } else if what < 0.34 {
                // One or two large ones, with something on the roof.
                let split = inner.width > 0.17 * u ? CGFloat(r.range(0.38, 0.62)) : 1
                for part in [CGRect(x: inner.minX, y: inner.minY, width: inner.width * split - gap, height: inner.height), CGRect(x: inner.minX + inner.width * split, y: inner.minY, width: inner.width * (1 - split), height: inner.height)] where part.width > 0.03 * u {
                    house(part)
                    round(plan.tops, part.insetBy(dx: part.width * 0.18, dy: part.height * 0.20), 0.003 * u)
                }
            } else if what < 0.40 {
                // A square: a lawn, and paths across it that meet at a fountain.
                round(plan.squares, inner, 0.006 * u)
                let d = min(inner.width, inner.height) * 0.22
                plan.rings.move(to: CGPoint(x: inner.minX, y: inner.minY)); plan.rings.addLine(to: CGPoint(x: inner.maxX, y: inner.maxY))
                plan.rings.move(to: CGPoint(x: inner.minX, y: inner.maxY)); plan.rings.addLine(to: CGPoint(x: inner.maxX, y: inner.minY))
                plan.rings.addEllipse(in: CGRect(x: inner.midX - d / 2, y: inner.midY - d / 2, width: d, height: d))
            } else {
                // Rows of lots, back to back.
                let k = CGFloat(r.range(0.38, 0.62))
                for row in 0..<2 {
                    var x = inner.minX
                    let y = row == 0 ? inner.minY : inner.minY + inner.height * k + gap, tall = row == 0 ? inner.height * k : inner.height * (1 - k) - gap, small = what > 0.72
                    while x < inner.maxX - 0.010 * u {
                        let d = min(CGFloat(small ? r.range(0.026, 0.050) : r.range(0.040, 0.095)) * u, inner.maxX - x), back = CGFloat(r.range(0, 0.30)) * tall
                        house(CGRect(x: x, y: row == 0 ? y : y + back, width: d - gap, height: tall - back))
                        x += d
                    }
                }
            }
            // The places are at its fronts.
            var block: [(at: CGPoint, tone: Int)] = []
            for _ in 0..<(warm ? 22 : 9) {
                let q = CGFloat(r.next()), side = r.next(), deep = CGFloat(r.range(0.010, 0.026)) * u, tone = r.next()
                let p = side < 0.34 ? CGPoint(x: b.minX + b.width * q, y: b.minY + deep) : side < 0.68 ? CGPoint(x: b.minX + b.width * q, y: b.maxY - deep) : side < 0.84 ? CGPoint(x: b.minX + deep, y: b.minY + b.height * q) : CGPoint(x: b.maxX - deep, y: b.minY + b.height * q)
                block.append((p, tone < 0.62 ? 0 : tone < 0.86 ? 1 : 2))
            }
            // Not where the river and the boulevard will run.
            let square = what >= 0.34 && what < 0.40
            busy.append(warm)
            // None over another: a map leaves out what doesn't fit.
            var kept: [(at: CGPoint, tone: Int)] = []
            for p in square ? [] : block where toWater(p.at) > 0.022 * u && toBoulevard(p.at) > 0.030 * u && b.insetBy(dx: 0.008 * u, dy: 0.008 * u).contains(p.at)
                && !kept.contains(where: { hypot($0.at.x - p.at.x, $0.at.y - p.at.y) < 0.020 * u }) { kept.append(p) }
            windows.append(kept)
            if !square { round(open[warm ? 1 : 0], b, 0.007 * u) }
        } }
        fronts = open
        // Parks, a few blocks each: lawns between paths that meet at a ring, and a pond.
        for k in 0..<4 {
            let i = min(Int(r.next() * Double(xs.count)), xs.count - 2), j = min(Int((Double(k) + r.next()) / 4 * Double(ys.count)), ys.count - 2)
            let i2 = min(i + 1 + Int(r.next() * 2), xs.count), j2 = min(j + 1 + Int(r.next() * 3), ys.count)
            let b = CGRect(x: gx[i], y: gy[j], width: gx[i2] - gx[i], height: gy[j2] - gy[j]).insetBy(dx: 0.0155 * u, dy: 0.0155 * u)
            parks.append(b)
            for q in i..<i2 { for p in j..<j2 { windows[q * ys.count + p] = [] } }
            let shape = CGMutablePath(), rim = CGMutablePath(), walks = CGMutablePath()
            round(rim, b.insetBy(dx: -0.005 * u, dy: -0.005 * u), 0.009 * u); round(shape, b, 0.006 * u)
            let mid = CGPoint(x: b.minX + b.width * CGFloat(r.range(0.40, 0.60)), y: b.minY + b.height * CGFloat(r.range(0.42, 0.58))), ring = min(b.width, b.height) * 0.10
            let gates = [CGPoint(x: b.minX, y: b.minY + b.height * CGFloat(r.range(0.1, 0.4))), CGPoint(x: b.minX + b.width * CGFloat(r.range(0.15, 0.45)), y: b.maxY), CGPoint(x: b.maxX, y: b.maxY - b.height * CGFloat(r.range(0.1, 0.4))), CGPoint(x: b.maxX - b.width * CGFloat(r.range(0.15, 0.45)), y: b.minY)]
            let bends = gates.map { g in CGPoint(x: (g.x + mid.x) / 2 + CGFloat(r.range(-0.10, 0.10)) * b.width, y: (g.y + mid.y) / 2 + CGFloat(r.range(-0.10, 0.10)) * b.height) }
            let lawns = [0, 2].map { n -> CGPath in
                let a = CGMutablePath(); a.move(to: mid); a.addQuadCurve(to: gates[n], control: bends[n])
                a.addLine(to: n == 0 ? CGPoint(x: b.minX, y: b.maxY) : CGPoint(x: b.maxX, y: b.minY)); a.addLine(to: gates[n + 1]); a.addQuadCurve(to: mid, control: bends[n + 1])
                return a
            }
            for (g, q) in zip(gates, bends) { walks.move(to: mid); walks.addQuadCurve(to: g, control: q) }
            walks.addEllipse(in: b.insetBy(dx: b.width * 0.20, dy: b.height * 0.20))
            // The pond lies in the loop of the path, like a bean.
            var pond: CGPath?
            if b.width * b.height > 0.05 * u * u {
                let w = b.width * 0.15, h = min(b.height * 0.10, w), o = CGPoint(x: b.minX + b.width * 0.62, y: b.minY + b.height * CGFloat(r.range(0.30, 0.36))), p = CGMutablePath()
                p.move(to: CGPoint(x: o.x - w, y: o.y))
                p.addCurve(to: CGPoint(x: o.x + w, y: o.y + 0.5 * h), control1: CGPoint(x: o.x - w, y: o.y + 1.5 * h), control2: CGPoint(x: o.x + 0.3 * w, y: o.y + 0.3 * h))
                p.addCurve(to: CGPoint(x: o.x - w, y: o.y), control1: CGPoint(x: o.x + 1.5 * w, y: o.y - 1.1 * h), control2: CGPoint(x: o.x - w, y: o.y - 1.5 * h))
                pond = p
            }
            plan.parks.append((rim, shape, lawns, walks, CGRect(x: mid.x - ring, y: mid.y - ring, width: 2 * ring, height: 2 * ring), pond))
        }
        return plan
    }

    private func paint(_ c: CGContext, _ plan: Plan, _ seed: UInt64, dry: Bool = false) {
        let u = unit, w = size.width, h = size.height, gx = xs + [w], gy = ys + [h]
        c.setFillColor(Tone.road.cg); c.fill(CGRect(x: 0, y: 0, width: w + u, height: h + u))
        func fill(_ p: CGPath, _ color: RGBA) { c.addPath(p); c.setFillColor(color.cg); c.fillPath() }
        fill(plan.kerbs, Tone.kerb); fill(plan.grounds[0], Tone.ground); fill(plan.grounds[1], Tone.lively)
        for (p, color) in zip(plan.roofs, Tone.roofs + Tone.warm) { fill(p, color) }
        fill(plan.tops, RGBA(1, 1, 1, 0.045)); fill(plan.squares, Tone.lawn)
        c.addPath(plan.rings); c.setStrokeColor(Tone.path.cg); c.setLineWidth(0.0032 * u); c.strokePath()

        func lines(_ v: [(CGPoint, CGPoint)], _ width: CGFloat, _ color: RGBA) {
            c.setStrokeColor(color.cg); c.setLineWidth(width); c.setLineCap(.butt)
            for (a, b) in v { c.move(to: a); c.addLine(to: b) }
            c.strokePath()
        }
        func some(_ s: Street) -> [(CGPoint, CGPoint)] {
            gx.indices.filter { kind($0, vertical: true) == s }.map { (CGPoint(x: gx[$0], y: -u), CGPoint(x: gx[$0], y: h + u)) } + gy.indices.filter { kind($0, vertical: false) == s }.map { (CGPoint(x: -u, y: gy[$0]), CGPoint(x: w + u, y: gy[$0])) }
        }
        // The boulevard cuts through the blocks; the streets run on across its edges.
        let diagonal = [(CGPoint(x: -w, y: -h), CGPoint(x: 2 * w, y: 2 * h))]
        lines(diagonal, boulevard + 0.012 * u, Tone.kerb)
        for s in [Street.lane, .street] { lines(some(s), width(s), Tone.road) }
        for p in plan.parks {
            fill(p.rim, Tone.kerb); fill(p.shape, Tone.park)
            c.saveGState()
            c.addPath(p.shape); c.clip()
            for l in p.lawns { fill(l, Tone.lawn) }
            c.addPath(p.walks); c.setStrokeColor(Tone.path.cg); c.setLineWidth(0.0032 * u); c.strokePath()
            c.setFillColor(Tone.park.cg); c.fillEllipse(in: p.ring); c.strokeEllipse(in: p.ring)
            if let pond = p.pond { fill(pond, Tone.sea.mixed(RGBA(0.13, 0.36, 0.56), 0.45)) }
            c.restoreGState()
        }
        // The river, and the bridges over it.
        let flow = stream(from: -0.1 * w, to: 1.1 * w)
        c.setLineJoin(.round)
        let avenues = some(.avenue), over = avenues.filter { $0.0.x != $0.1.x }, down = avenues.filter { $0.0.x == $0.1.x }
        lines(over, width(.avenue), Tone.road)
        if !dry {
            for (extra, color) in [(0.014, Tone.kerb), (0.0, Tone.sea), (-0.070, Tone.sea.mixed(RGBA(0.12, 0.23, 0.52), 0.35))] { c.addPath(flow); c.setStrokeColor(color.cg); c.setLineWidth(2 * river.half + CGFloat(extra) * u); c.strokePath() }
            c.saveGState()
            c.addPath(flow.copy(strokingWithWidth: 2 * river.half + 0.02 * u, lineCap: .butt, lineJoin: .round, miterLimit: 4)); c.clip()
            lines(down, width(.avenue) + 0.009 * u, Tone.kerb); lines(diagonal, boulevard + 0.010 * u, Tone.kerb)
            c.restoreGState()
        }
        lines(down, width(.avenue), Tone.road); lines(diagonal, boulevard, Tone.road)
        // Zebras where wide streets meet.
        let bars = CGMutablePath()
        for i in gx.indices where kind(i, vertical: true) != .lane { for j in gy.indices where kind(j, vertical: false) != .lane {
            let p = CGPoint(x: gx[i], y: gy[j]), a = width(kind(i, vertical: true)) / 2, b = width(kind(j, vertical: false)) / 2, deep = 0.0072 * u
            if kind(i, vertical: true) == .street && kind(j, vertical: false) == .street || toWater(p) < 0.05 * u || toBoulevard(p) < 0.07 * u || inPark(CGPoint(x: p.x + 0.02 * u, y: p.y + 0.02 * u)) { continue }
            for s in [CGFloat(-1), 1] {
                bars.move(to: CGPoint(x: p.x - a, y: p.y + s * (b + deep * 0.8))); bars.addLine(to: CGPoint(x: p.x + a, y: p.y + s * (b + deep * 0.8)))
                bars.move(to: CGPoint(x: p.x + s * (a + deep * 0.8), y: p.y - b)); bars.addLine(to: CGPoint(x: p.x + s * (a + deep * 0.8), y: p.y + b))
            }
        } }
        c.saveGState()
        c.addPath(bars); c.setStrokeColor(Tone.mark.cg); c.setLineWidth(0.0072 * u); c.setLineCap(.butt); c.setLineDash(phase: 0, lengths: [0.0016 * u, 0.0022 * u]); c.strokePath()
        c.restoreGState()
        // Some places are always open.
        var open = LyricsSeed(seed, 31)
        for (n, block) in windows.enumerated() { for p in block where open.next() < (busy[n] ? 0.24 : 0.14) { Self.dot(c, p.at, 0.0062 * u, Tone.lights[p.tone]) } }
    }

    private func stream(from a: CGFloat, to b: CGFloat) -> CGPath {
        let p = CGMutablePath(), n = max(Int((b - a) / size.width * 100), 8)
        for k in 0...n { let x = a + (b - a) * CGFloat(k) / CGFloat(n), q = CGPoint(x: x, y: water(x)); if k == 0 { p.move(to: q) } else { p.addLine(to: q) } }
        return p
    }

    /// The same streets with everything open: a light in nearly every front, and the blocks warm with it.
    func lightUp() {
        guard evening == nil else { return }
        evening = Baking { [self] in
            let u = unit, w = size.width, h = size.height
            return PhoneKit.picture(drawn, min(sharp, (3_600_000 / (w * h)).squareRoot())) { c in
                var r = LyricsSeed(LyricsSeed.of("evening"), windows.count)
                for (p, a) in zip(fronts, [0.075, 0.175]) { c.addPath(p); c.setFillColor(RGBA(1, 0.54, 0.32, a).cg); c.fillPath() }
                // Not the water, the boulevard or the parks.
                c.setBlendMode(.clear)
                for (path, wide) in [(stream(from: -0.1 * w, to: 1.1 * w), 2 * river.half + 0.012 * u), ({ let p = CGMutablePath(); p.move(to: CGPoint(x: -w, y: -h)); p.addLine(to: CGPoint(x: 2 * w, y: 2 * h)); return p }(), boulevard)] { c.addPath(path); c.setLineWidth(wide); c.setLineJoin(.round); c.strokePath() }
                for b in parks { c.fill(b.insetBy(dx: -0.006 * u, dy: -0.006 * u)) }
                c.setBlendMode(.normal)
                let halo = [0, 1, 2].map { k in PhoneKit.picture(CGSize(width: 32, height: 32), 1) { let t = Tone.lights[k]; PhoneKit.pool($0, CGPoint(x: 16, y: 16), 16, RGBA(1, t.g, t.b * 0.9, 0.50)) } }
                for (n, block) in windows.enumerated() { for p in block where r.next() < (busy[n] ? 0.92 : 0.62) {
                    let k = CGFloat(r.range(0.85, 1.2)), d = 0.036 * u * k
                    if let i = halo[p.tone] { c.draw(i, in: CGRect(x: p.at.x - d / 2, y: p.at.y - d / 2, width: d, height: d)) }
                    Self.dot(c, p.at, 0.0084 * u * k, Tone.lights[p.tone].mixed(RGBA(1, 0.92, 0.74), 0.42))
                } }
            }
        }
    }

    // MARK: Names

    private static let trees = ["Maple", "Willow", "Cedar", "Hazel", "Juniper", "Linden", "Rowan", "Elm", "Birch", "Laurel", "Fern", "Aspen", "Poplar", "Holly", "Lilac", "Clover", "Heather", "Primrose", "Myrtle", "Alder", "Plum", "Quince", "Ivy", "Olive", "Walnut", "Violet"]
    private static let boulevards = ["Magnolia", "Orchard", "Wisteria", "Chestnut"], waters = ["Slow River", "Old River"]
    private static let quarters = ["Old Town", "Hillside", "Lantern Hill", "West End", "The Gardens", "Riverside", "Market Quarter", "Northgate", "Low Town", "Orchard Park", "Mill Quarter", "East Side", "High Town", "Bridge End", "Southgate", "Meadows", "Long Acre", "New Town", "Station Quarter", "Upper Hill"]
    /// What a place is: its mark, its colour, and what such places here are called.
    private static let trades: [(symbol: String, tone: RGBA, ink: RGBA, names: [String])] = [
        ("fork.knife", RGBA(0.88, 0.51, 0.28), RGBA(0.98, 0.69, 0.44), ["Night Kitchen", "Noodle House", "Little Diner", "Supper Room", "Soup Counter"]),
        ("music.mic", RGBA(0.91, 0.43, 0.70), RGBA(1.0, 0.58, 0.83), ["Music Hall", "Jazz Cellar", "Song Room"]),
        ("cup.and.saucer.fill", RGBA(0.88, 0.51, 0.28), RGBA(0.98, 0.69, 0.44), ["Late Coffee", "Window Café", "Tea Room"]),
        ("book.fill", RGBA(0.85, 0.71, 0.29), RGBA(0.97, 0.88, 0.46), ["Used Books", "Paper Shop", "Print Room"]),
        ("wineglass.fill", RGBA(0.88, 0.51, 0.28), RGBA(0.98, 0.69, 0.44), ["Rooftop Bar", "Quiet Bar", "Wine Cellar"]),
        ("theatermasks.fill", RGBA(0.91, 0.43, 0.70), RGBA(1.0, 0.58, 0.83), ["Old Cinema", "Small Theater", "Stage Door"]),
        ("birthday.cake.fill", RGBA(0.88, 0.51, 0.28), RGBA(0.98, 0.69, 0.44), ["Morning Bakery", "Cake Shop", "Bread Oven"]),
        ("cart.fill", RGBA(0.85, 0.71, 0.29), RGBA(0.97, 0.88, 0.46), ["Corner Store", "Fruit Market", "Flower Stall"]),
        ("bed.double.fill", RGBA(0.60, 0.44, 0.85), RGBA(0.76, 0.60, 0.98), ["Garden Hotel", "Station Hotel", "Small Hotel"]),
        ("building.columns.fill", RGBA(0.60, 0.64, 0.70), RGBA(0.80, 0.83, 0.88), ["City Library", "Town Hall", "Post Office"]),
        ("tram.fill", RGBA(0.27, 0.56, 0.95), RGBA(0.50, 0.73, 1.0), ["Tram Stop", "Old Station", "Ferry Stop"]),
        ("cross.fill", RGBA(0.90, 0.37, 0.42), RGBA(1.0, 0.52, 0.56), ["City Clinic", "Pharmacy", "Night Nurse"]),
        ("tree.fill", RGBA(0.32, 0.74, 0.42), RGBA(0.50, 0.88, 0.55), ["Rose Garden", "Quiet Park", "Hill Park", "Pond Garden"]),
    ]

    /// Where the names go: once in a while along a street, and by a few of the places.
    private func settle(_ seed: UInt64) {
        let u = unit, w = size.width, h = size.height, gx = xs + [w], gy = ys + [h]
        func fits(_ p: CGPoint, _ s: Street) -> Bool { toWater(p) > 0.045 * u && toBoulevard(p) > 0.085 * u && (s == .avenue || !inPark(p)) }
        for i in xs.indices { let s = kind(i, vertical: true), every = s == .avenue ? 4 : s == .street ? 5 : 9
            for j in ys.indices where (j + i * 3 + 1) % every == 0 && gy[j + 1] - gy[j] > 0.13 * u {
                let p = CGPoint(x: gx[i], y: (gy[j] + gy[j + 1]) / 2)
                if fits(p, s) { plates.append(Plate(at: p, angle: -.pi / 2, road: s, vertical: true, index: i)) }
            }
        }
        for j in ys.indices { let s = kind(j, vertical: false), every = s == .avenue ? 3 : s == .street ? 4 : 6
            for i in xs.indices where (i + j * 2) % every == 0 {
                let p = CGPoint(x: (gx[i] + gx[i + 1]) / 2, y: gy[j])
                if fits(p, s) { plates.append(Plate(at: p, angle: 0, road: s, vertical: false, index: j)) }
            }
        }
        for k in [0.20, 0.52, 0.84] {
            // Clear of the crossings.
            let p = CGPoint(x: w * CGFloat(k), y: h * CGFloat(k))
            if toWater(p) > 0.09 * u { plates.append(Plate(at: p, angle: atan2(h, w), road: .avenue, vertical: false, index: 0)); plates[plates.count - 1].road = nil }
        }
        for i in xs.indices where i % 5 == 2 {
            let x = (gx[i] + gx[i + 1]) / 2, d = 0.04 * u
            if toBoulevard(CGPoint(x: x, y: water(x))) > 0.14 * u { plates.append(Plate(at: CGPoint(x: x, y: water(x)), angle: atan2(water(x + d) - water(x - d), 2 * d), road: nil, vertical: false, index: i, water: true)) }
        }
        var r = LyricsSeed(seed, 41), dealt = [0, 0], called: [Int: Int] = [:]
        for i in xs.indices { for j in ys.indices {
            let warm = busy[i * ys.count + j], pick = r.next(), left = r.next() < 0.5, deep = CGFloat(r.range(0.34, 0.66))
            let b = CGRect(x: gx[i], y: gy[j], width: gx[i + 1] - gx[i], height: gy[j + 1] - gy[j]).insetBy(dx: 0.032 * u, dy: 0.03 * u)
            guard pick < (warm ? 0.36 : 0.16), b.width > 0.13 * u, !windows[i * ys.count + j].isEmpty else { continue }
            let p = CGPoint(x: left ? b.maxX : b.minX, y: b.minY + b.height * deep), end = CGPoint(x: left ? b.maxX - 0.13 * u : b.minX + 0.13 * u, y: p.y)
            if min(toWater(p), toWater(end)) < 0.05 * u || min(toBoulevard(p), toBoulevard(end)) < 0.065 * u { continue }
            // Dealt out in turn, so two of a kind are never neighbours.
            let kind = warm ? dealt[0] * 3 % 8 : 6 + dealt[1] * 5 % 6
            dealt[warm ? 0 : 1] += 1
            places.append(Place(at: p, kind: kind, left: left, pick: called[kind, default: 0])); called[kind, default: 0] += 1
        } }
        for (n, b) in parks.enumerated() where b.width > 0.17 * u {
            let p = CGPoint(x: b.minX + b.width * 0.5 - 0.055 * u, y: b.minY + b.height * 0.74)
            if toWater(p) > 0.05 * u, toBoulevard(CGPoint(x: b.midX, y: p.y)) > 0.10 * u { places.append(Place(at: p, kind: Self.trades.count - 1, left: false, pick: n)) }
        }
    }

    private func name(_ s: Street, vertical: Bool, _ k: Int) -> String {
        let end = s == .avenue ? "Ave" : s == .street ? "St" : vertical ? "Pl" : "Ln"
        guard vertical, k >= 0 else { let n = Self.trees.count, q = vertical ? 13 - k : k; return Self.trees[((q % n) + n) % n] + " " + end }
        // They're counted from the first one, so the numbers go up as the walk goes on.
        let n = k + 1, tail = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(tail) \(s == .lane ? "St" : end)"
    }

    /// Type as a map sets it: with a dark edge round it.
    private func lettering(_ rows: [String], size: CGFloat, weight: NSFont.Weight, color: RGBA, edge: RGBA, kern: CGFloat = 0, align: CGFloat = 0.5, slant: Bool = false, pad: CGSize = .zero, shift: CGFloat = 0, scale: CGFloat, _ more: (CGContext) -> Void = { _ in }) -> (image: CGImage?, size: CGSize) {
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if slant { font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? font }
        let rim = size * 0.20, lead = size * 1.02
        func line(_ s: String, _ halo: Bool) -> CTLine {
            var a: [NSAttributedString.Key: Any] = [.font: font, .kern: kern * size, .foregroundColor: NSColor(cgColor: color.cg) ?? .white]
            if halo { a[.strokeWidth] = 200 * rim / size; a[.strokeColor] = NSColor(cgColor: edge.cg) ?? .black }
            return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: a))
        }
        let fills = rows.map { line($0, false) }, wide = fills.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) - kern * size }, most = wide.max() ?? 0
        let full = CGSize(width: most + 2 * rim + pad.width, height: max(CGFloat(rows.count) * lead + 2 * rim, pad.height))
        return (PhoneKit.picture(full, scale) { c in
            c.setLineJoin(.round)
            for halo in [true, false] { for (i, s) in rows.enumerated() {
                c.textPosition = CGPoint(x: shift + rim + (most - wide[i]) * align, y: full.height / 2 + (CGFloat(rows.count) / 2 - CGFloat(i) - 0.5) * lead - size * 0.35)
                CTLineDraw(halo ? line(s, true) : fills[i], c)
            } }
            more(c)
        }, full)
    }
    /// A symbol in one colour, drawn straight into a picture (from any thread).
    static func stamp(_ c: CGContext, _ name: String, _ r: CGRect, _ color: RGBA) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: r.height * 0.8, weight: .semibold).applying(.init(paletteColors: [NSColor(cgColor: color.cg) ?? .black]))) else { return }
        let k = min(r.width / max(image.size.width, 1), r.height / max(image.size.height, 1), 1), size = CGSize(width: image.size.width * k, height: image.size.height * k)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: CGRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
    }
    /// The names on a tile, made before it comes into view.
    func letter(_ x: Int, _ y: Int, scale: CGFloat) {
        for p in plates { _ = plate(p, x, y, scale: scale) }
        for p in places { _ = sign(p, x, y, scale: scale) }
    }
    private func sprite(_ key: String, _ make: () -> Sprite) -> Sprite {
        if let s = door.withLock({ made[key] }) { return s }
        let s = make()
        door.withLock { made[key] = s }
        return s
    }

    /// A street's name in one of the tiles: the same street has one name all along.
    func plate(_ p: Plate, _ x: Int, _ y: Int, scale: CGFloat) -> Sprite {
        let u = unit
        if p.water {
            return sprite("water") { let s = lettering([Self.waters[0]], size: 0.0175 * u, weight: .medium, color: RGBA(0.40, 0.59, 0.95), edge: Tone.sea, kern: 0.03, slant: true, scale: scale); return Sprite(image: s.image, size: s.size, anchor: CGPoint(x: s.size.width / 2, y: s.size.height / 2)) }
        }
        guard let road = p.road else {
            let n = Self.boulevards.count
            return street(Self.boulevards[(((y - x) % n) + n) % n] + " Blvd", 0.0190 * u, scale)
        }
        return street(name(road, vertical: p.vertical, p.index + (p.vertical ? x * xs.count : y * ys.count)), (road == .avenue ? 0.0172 : road == .street ? 0.0158 : 0.0138) * u, scale)
    }
    private func street(_ name: String, _ size: CGFloat, _ scale: CGFloat) -> Sprite {
        sprite("\(name)|\(Int(size * 10))") {
            let s = lettering([name.uppercased()], size: size, weight: .bold, color: RGBA(0.87, 0.90, 0.95), edge: RGBA(0.155, 0.185, 0.240), kern: 0.055, scale: scale)
            return Sprite(image: s.image, size: s.size, anchor: CGPoint(x: s.size.width / 2, y: s.size.height / 2))
        }
    }

    /// A place: its marker, and its name beside it in the marker's colour.
    func sign(_ p: Place, _ x: Int, _ y: Int, scale: CGFloat) -> Sprite {
        let u = unit, trade = Self.trades[p.kind], n = trade.names.count, name = trade.names[(((p.pick + x * 3 + y * 5) % n) + n) % n]
        return sprite("\(name)|\(p.left)") {
            let words = name.split(separator: " ").map(String.init), d = 0.0285 * u, rim = 0.0045 * u, gap = 0.0035 * u
            let s = lettering(name.count > 10 ? words : [name], size: 0.0182 * u, weight: .semibold, color: trade.ink, edge: Tone.edge, align: p.left ? 1 : 0, pad: CGSize(width: d + 2 * rim + gap, height: d + 2 * rim), shift: p.left ? 0 : d + 2 * rim + gap, scale: scale * 1.15) { c in
                let full = CGSize(width: CGFloat(c.width) / (scale * 1.15), height: CGFloat(c.height) / (scale * 1.15)), mid = CGPoint(x: p.left ? full.width - rim - d / 2 : rim + d / 2, y: full.height / 2), disc = CGRect(x: mid.x - d / 2, y: mid.y - d / 2, width: d, height: d)
                c.setFillColor(Tone.edge.cg); c.fillEllipse(in: disc.insetBy(dx: -0.0022 * u, dy: -0.0022 * u))
                c.saveGState(); c.addEllipse(in: disc); c.clip()
                if let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [trade.tone.mixed(trade.ink, 0.65).cg, trade.tone.mixed(.black, 0.06).cg] as CFArray, locations: nil) { c.drawLinearGradient(fall, start: CGPoint(x: 0, y: disc.maxY), end: CGPoint(x: 0, y: disc.minY), options: []) }
                c.restoreGState()
                let box = d * 0.66
                Self.stamp(c, trade.symbol, CGRect(x: mid.x - box / 2, y: mid.y - box / 2, width: box, height: box), trade.tone.mixed(.black, 0.78))
            }
            return Sprite(image: s.image, size: s.size, anchor: CGPoint(x: p.left ? s.size.width - rim - d / 2 : rim + d / 2, y: s.size.height / 2))
        }
    }

    /// What can be named from far up, best first: places in the picture (from its middle), with a number for what may be named only once.
    func overview(_ eye: CGPoint, zoom z: CGFloat, view: CGSize, tilt: CGFloat, scale: CGFloat, seed: UInt64) -> [(at: CGPoint, angle: CGFloat, sprite: Sprite)] {
        var out: [(at: CGPoint, angle: CGFloat, sprite: Sprite)] = [], r = LyricsSeed(seed, 51)
        let u = unit, cols = max(Int(view.width / (0.40 * u)), 2), rows = max(Int(view.height / (0.25 * u)), 2), first = Int(r.next() * Double(Self.quarters.count))
        for k in 0..<(cols * rows) {
            let q = (k * 7 + 3) % (cols * rows), shift = CGPoint(x: r.range(-0.12, 0.12), y: r.range(-0.12, 0.12))
            let at = CGPoint(x: (CGFloat(q % cols) + 0.5 + shift.x) / CGFloat(cols) * view.width - view.width / 2, y: (CGFloat(q / cols) + 0.5 + shift.y) / CGFloat(rows) * view.height - view.height / 2)
            if k >= Self.quarters.count { break }
            // Nobody lives on the river.
            let c = cos(tilt), s = sin(tilt), x = (at.x * c + at.y * s) / z + eye.x, y = (at.y * c - at.x * s) / z + eye.y
            if abs(bend(x, eye, z, view, tilt) - y) * z < max(river.half * z, 0.021 * u) + 0.045 * u { continue }
            let name = Self.quarters[(first + k) % Self.quarters.count]
            out.append((at, 0, sprite("quarter " + name) { let s = lettering(name.count > 10 ? name.uppercased().split(separator: " ").map(String.init) : [name.uppercased()], size: 0.0215 * u, weight: .bold, color: RGBA(0.90, 0.92, 0.95), edge: RGBA(0.16, 0.20, 0.27), kern: 0.02, scale: scale); return Sprite(image: s.image, size: s.size, anchor: .zero) }))
        }
        var named: Set<String> = []
        let c = cos(tilt), s = sin(tilt), reach = CGPoint(x: (view.width * c + view.height * s) / 2 / z, y: (view.height * c + view.width * s) / 2 / z)
        for vertical in [true, false] {
            let mid = vertical ? eye.x : eye.y, far = vertical ? reach.x : reach.y, list = numbered(from: mid - far, to: mid + far, vertical: vertical).filter { $0.1 == .avenue }
            let step = max(Int((0.16 * u / ((vertical ? size.width / CGFloat(xs.count) * 3 : size.height / CGFloat(ys.count) * 4) * z)).rounded(.up)), 1)
            for (n, a) in list.enumerated() where n % step == 0 {
                let called = name(.avenue, vertical: vertical, a.2)
                guard named.insert(called).inserted else { continue }
                let other = CGFloat(r.range(-0.36, 0.36)) * (vertical ? view.height : view.width) / z, p = vertical ? CGPoint(x: a.0 - eye.x, y: other) : CGPoint(x: other, y: a.0 - eye.y)
                out.append((CGPoint(x: (p.x * c - p.y * s) * z, y: (p.x * s + p.y * c) * z), vertical ? tilt - .pi / 2 : tilt, street(called, 0.0150 * u, scale)))
            }
        }
        return out
    }

    // MARK: From far up

    /// The city from far up: the same avenues, as many as can be told apart, its parks and its one river, and some of its lights.
    func atlas(_ eye: CGPoint, zoom z: CGFloat, view: CGSize, tilt: CGFloat, scale: CGFloat, seed: UInt64) -> CGImage? {
        let u = unit, ct = cos(tilt), st = sin(tilt), half = CGSize(width: (view.width * ct + view.height * st) / 2, height: (view.height * ct + view.width * st) / 2)
        let r = CGRect(x: eye.x - half.width / z, y: eye.y - half.height / z, width: 2 * half.width / z, height: 2 * half.height / z)
        return PhoneKit.picture(view, scale) { c in
            // Lower down there's more of the land's own colour, and its houses.
            let low = LyricsEase.smooth(Double((z - 0.12) / 0.16)), land = RGBA(0.200, 0.262, 0.354).mixed(RGBA(0.220, 0.296, 0.390), low), warm = RGBA(0.262, 0.264, 0.420).mixed(RGBA(0.258, 0.274, 0.408), low)
            c.setFillColor(land.cg); c.fill(CGRect(origin: .zero, size: view))
            c.translateBy(x: view.width / 2, y: view.height / 2); c.rotate(by: tilt); c.translateBy(x: -half.width, y: -half.height)
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - r.minX) * z, y: (p.y - r.minY) * z) }
            let x0 = Int((r.minX / size.width).rounded(.down)), x1 = Int((r.maxX / size.width).rounded(.down)), y0 = Int((r.minY / size.height).rounded(.down)), y1 = Int((r.maxY / size.height).rounded(.down))
            func everyTile(_ body: (Int, Int) -> Void) {
                for q in x0...x1 { for t in y0...y1 {
                    c.saveGState()
                    let o = at(CGPoint(x: CGFloat(q) * size.width, y: CGFloat(t) * size.height))
                    c.translateBy(x: o.x, y: o.y); c.scaleBy(x: z, y: z)
                    body(q, t)
                    c.restoreGState()
                } }
            }
            // Its lively quarters.
            let blocks = xs.indices.flatMap { i in ys.indices.compactMap { j -> CGRect? in
                busy[i * ys.count + j] ? CGRect(x: xs[i], y: ys[j], width: (i + 1 < xs.count ? xs[i + 1] : size.width) - xs[i], height: (j + 1 < ys.count ? ys[j + 1] : size.height) - ys[j]) : nil
            } }
            var s = LyricsSeed(seed, 77)
            c.setFillColor(warm.cg)
            if z > 0.14 { everyTile { _, _ in c.fill(blocks) } } else {
                // From higher up they're patches of the town, no two alike.
                for _ in 0..<26 {
                    let p = CGPoint(x: 2 * half.width * CGFloat(s.next()), y: 2 * half.height * CGFloat(s.next()))
                    c.fill((0..<7).map { _ in let w = CGFloat(s.range(0.02, 0.08)) * u, h = CGFloat(s.range(0.02, 0.07)) * u; return CGRect(x: p.x + CGFloat(s.range(-0.07, 0.07)) * u - w / 2, y: p.y + CGFloat(s.range(-0.06, 0.06)) * u - h / 2, width: w, height: h) })
                }
            }
            if z > 0.17 {
                let a = 0.75 * LyricsEase.smooth(Double((z - 0.15) / 0.10))
                everyTile { _, _ in
                    c.setFillColor(RGBA(0.262, 0.358, 0.474, a).cg); c.fill(houses.plain)
                    c.setFillColor(RGBA(0.330, 0.308, 0.440, a).cg); c.fill(houses.warm)
                }
            }
            // Streets, as far as they can be told apart; every few avenues a wider one.
            func roads(_ v: [CGFloat], _ width: CGFloat, _ color: RGBA, vertical: Bool) {
                c.setFillColor(color.cg)
                c.fill(v.map { let q = ($0 - (vertical ? r.minX : r.minY)) * z - width / 2; return vertical ? CGRect(x: q, y: 0, width: width, height: 2 * half.height) : CGRect(x: 0, y: q, width: 2 * half.width, height: width) })
            }
            let small = RGBA(0.345, 0.410, 0.490), broad = RGBA(0.440, 0.506, 0.604), main = RGBA(0.500, 0.576, 0.690)
            func net(vertical: Bool, minor: Bool) {
                let lines = streets(from: vertical ? r.minX : r.minY, to: vertical ? r.maxX : r.maxY, vertical: vertical)
                let pace = (vertical ? size.width / CGFloat(xs.count) : size.height / CGFloat(ys.count)) * z, avenue = pace * (vertical ? 3 : 4)
                let fine = LyricsEase.smooth(Double((pace - 0.009 * u) / (0.030 * u))), mid = LyricsEase.smooth(Double((avenue - 0.010 * u) / (0.045 * u)))
                if minor {
                    if fine > 0 { for s in [Street.lane, .street] { roads(lines.filter { $0.1 == s }.map(\.0), max((s == .lane ? 0.011 : 0.014) * u * z, 0.0014 * u), RGBA(small.r, small.g, small.b, fine), vertical: vertical) } }
                    return
                }
                let wide = lines.filter { $0.1 == .avenue }.map(\.0), step = max(Int((0.125 * u / avenue).rounded(.up)), 1)
                if mid > 0 { roads(wide, max(0.0205 * u * z, 0.0018 * u), RGBA(broad.r, broad.g, broad.b, mid), vertical: vertical) }
                // Counted from the city's own corner, so the same ones are wide at every height.
                let period = (vertical ? size.width : size.height) / CGFloat(max((vertical ? wideCount.x : wideCount.y), 1))
                roads(wide.filter { ((Int(($0 / period).rounded()) % step) + step) % step == 0 }, max(0.0230 * u * z, 0.0042 * u), step > 1 ? main : broad, vertical: vertical)
            }
            net(vertical: true, minor: true); net(vertical: false, minor: true)
            net(vertical: false, minor: false)
            // The parks, fewer of them the farther up.
            c.setFillColor(RGBA(0.047, 0.330, 0.345).cg)
            for q in x0...x1 { for t in y0...y1 { for (k, b) in parks.enumerated() {
                var pick = LyricsSeed(seed, 7 * (q * 131 + t * 17) + k)
                if Double(z) < 0.2, pick.next() > Double(z) / 0.2 * 0.8 + 0.1 { continue }
                let grow = max(1, 0.10 / z) - 1, o = at(CGPoint(x: b.minX + CGFloat(q) * size.width, y: b.minY + CGFloat(t) * size.height)), box = CGRect(origin: o, size: CGSize(width: b.width * z, height: b.height * z)).insetBy(dx: -b.width * z * min(grow, 1.4) / 2, dy: -b.height * z * min(grow, 1.4) / 2)
                let k = min(0.004 * u, box.width / 2, box.height / 2)
                c.addPath(CGPath(roundedRect: box, cornerWidth: k, cornerHeight: k, transform: nil)); c.fillPath()
            } } }
            // The river: the one nearest the walk, with slower bends from higher up.
            let flow = CGMutablePath(), wide = max(2 * river.half * z, 0.042 * u)
            for k in 0...110 {
                let x = r.minX + r.width * CGFloat(k) / 110, q = at(CGPoint(x: x, y: bend(x, eye, z, view, tilt)))
                if k == 0 { flow.move(to: q) } else { flow.addLine(to: q) }
            }
            c.setLineJoin(.round)
            for (k, color) in [(1.0, Tone.sea), (0.50, Tone.sea.mixed(RGBA(0.12, 0.23, 0.52), 0.35))] { c.addPath(flow); c.setStrokeColor(color.cg); c.setLineWidth(wide * CGFloat(k)); c.strokePath() }
            net(vertical: true, minor: false)
            // The boulevards, corner to corner.
            let tall = size.height * z, stride = max(Int((0.55 * u / tall).rounded(.up)), 1), ease = size.height / size.width
            c.setStrokeColor(main.cg); c.setLineWidth(max(0.030 * z, 0.0050) * u); c.setLineCap(.butt)
            for t in (y0 - x1 - 2)...(y1 - x0 + 2) where ((t % stride) + stride) % stride == 0 {
                c.move(to: at(CGPoint(x: r.minX, y: r.minX * ease + CGFloat(t) * size.height))); c.addLine(to: at(CGPoint(x: r.maxX, y: r.maxX * ease + CGFloat(t) * size.height)))
            }
            c.strokePath()
            // Places still open, down there.
            for _ in 0..<420 {
                let x = 2 * half.width * CGFloat(s.next()), y = 2 * half.height * CGFloat(s.next())
                let p = CGPoint(x: x, y: y), d = CGFloat(s.range(0.0020, 0.0036)) * u, tone = Tone.lights[s.next() < 0.7 ? 0 : 1]
                c.setFillColor(RGBA(tone.r, tone.g, tone.b, s.range(0.25, 0.85)).cg); c.fillEllipse(in: CGRect(x: p.x, y: p.y, width: d, height: d))
            }
        }
    }
    /// Where the river runs as seen from far up.
    private func bend(_ x: CGFloat, _ eye: CGPoint, _ z: CGFloat, _ view: CGSize, _ tilt: CGFloat) -> CGFloat {
        let half = (view.width * cos(tilt) + view.height * sin(tilt)) / 2 / z, f = Double((x - eye.x + half) / (2 * half)), u = unit
        let own = water(x), broad = river.y + 0.16 * u / z * CGFloat(sin(f * 5.2 + river.phase)) + 0.05 * u / z * CGFloat(sin(f * 12 + 2 * river.phase))
        return own + (broad - own) * CGFloat(LyricsEase.smooth(Double((0.26 - z) / 0.12))) + CGFloat(row(eye)) * size.height
    }
    private var wideCount: (x: Int, y: Int) { (wide.x.filter { $0 }.count, wide.y.filter { $0 }.count) }
}
