//  LyricsSceneWalkCity.swift — the city Walk crosses: its streets, its river and its names, drawn once
//  (LyricsSceneWalk has the style).

import AppKit
import CoreText

/// Something made in the background while the song plays on, and waited for only if it's needed sooner.
final class Baking<T> {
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

/// A city that isn't anywhere: a grid of uneven streets with an avenue cut across it, a river and
/// some parks. It's drawn once, as a tile whose edges meet, so a walk of any length crosses it.
final class PhoneCity {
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
    struct Sprite { var image: CGImage?; var size: CGSize, anchor: CGPoint }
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
