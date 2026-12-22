//  LyricsSceneRoam.swift — the Close-Up style: a camera over the cover (LyricScene has the rules,
//  LyricsSceneCover what the cover styles share).

import AppKit
import QuartzCore

/// A camera over the cover. In a verse it glides: each line has its own close-up and its own quiet place in it, the words
/// set on the picture itself, one of them large. It pushes in for as long as a note is held. A chorus is cut, not
/// glided: a wide shot on its first word, a new one with each line, the words across the whole of it. In a break it travels
/// slowly over the cover from end to end; the card with the song's name is for the start and the finish.
final class RoamLyricScene: CoverLyricScene {
    /// A slow shot from one end of the picture to the other (and back, if there's time).
    private struct Travel { var from: CGPoint, to: CGPoint, seconds: Double, lead: Double }
    /// A framing: where the camera is (the picture's unit square), how close, its tilt, the point of the
    /// stage it's aimed through, and the slow drift it keeps once there.
    private struct Pose {
        var c: CGPoint, zoom: CGFloat, tilt: CGFloat = 0, aim: CGPoint
        var drift = CGPoint.zero, creep: CGFloat = 0, whole: CGFloat = 0
        var travel: Travel? = nil
        func at(_ x: Double) -> Pose {                                     // x seconds after arriving
            let k = CGFloat(tanh(x / 7))
            var p = self
            if let v = travel {
                let s = max(x + v.lead, 0) / v.seconds * .pi, a = CGFloat(0.5 - 0.5 * cos(s * 0.94)), b = CGFloat(0.5 - 0.5 * cos(s))
                p.c = CGPoint(x: v.from.x + (v.to.x - v.from.x) * a, y: v.from.y + (v.to.y - v.from.y) * b)
                p.zoom *= CGFloat(1 + 0.07 * sin(s * 0.5))
                return p
            }
            p.c.x += drift.x * k; p.c.y += drift.y * k; p.zoom *= 1 + creep * k; p.tilt += creep * 0.22 * k
            return p
        }
        func to(_ o: Pose, _ k: CGFloat) -> Pose {
            func m(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
            return Pose(c: CGPoint(x: m(c.x, o.c.x), y: m(c.y, o.c.y)), zoom: zoom * pow(o.zoom / zoom, k), tilt: m(tilt, o.tilt),
                        aim: CGPoint(x: m(aim.x, o.aim.x), y: m(aim.y, o.aim.y)), whole: m(whole, o.whole))
        }
    }
    /// `lines`: those sung in this framing. `cut`: the camera doesn't travel there.
    private struct Stop { var depart: Double, arrive: Double, pose: Pose, lines: Range<Int> = 0..<0, cut = false }
    /// A corner (or side, or the middle) of the stage: −1 low, 0 between, 1 high.
    private struct Place { var align: CoverLine.Align, level: Int }

    private var stops: [Stop] = []
    /// Each line's framing and place in it.
    private var lines: [(pose: Pose, place: Place, fit: CGFloat)] = []
    /// When the camera sets off from each line.
    private var leaves: [Double] = []
    private let world = CALayer(), beds = CALayer(), bloom = CALayer(), veil = CALayer()
    private var title: CALayer?
    /// A count-in for each break, by the line it ends with: where the travelling picture leaves it the quietest place.
    private var counts: [Int: (dots: LyricsCountIn, pool: CALayer, shaded: Double)] = [:]
    /// The picture's side at zoom 1: it fills the stage.
    private let side: CGFloat
    private var gel: CGImage!

    init(track: LyricsTrack, context: LyricSceneContext) {
        let s = Self.stage(context).size
        side = max(s.width, s.height)
        super.init(track: track, context: context, clipped: true)
        let all = CGRect(origin: .zero, size: size)
        gel = art.gel(ink)
        view.backgroundColor = RGBA.black.cg
        view.addSublayer(picture(art.ground(size), all.insetBy(dx: -2, dy: -2)))
        let r = art.range(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.5))
        view.addSublayer(plain(ink.shade, all, opacity: max(ink.cover((r.lo, r.hi * 0.94)), 0.34)))
        let flat = CGRect(x: 0, y: 0, width: side, height: side)
        for l in [world, beds, type] { l.bounds = flat; l.anchorPoint = .zero; l.position = .zero }
        let shadow = shadowLayer()
        shadow.frame = Self.shadowFrame(flat)
        world.addSublayer(shadow)
        let face = picture(art.crisp(for: side * context.scale * 1.3), flat)
        face.cornerRadius = 0.024 * side; face.masksToBounds = true
        world.addSublayer(face)
        bloom.contents = art.bloom; bloom.frame = flat; bloom.isHidden = true
        world.addSublayer(bloom)
        view.addSublayer(world)
        view.addSublayer(plain(ink.shade, all, opacity: 0.40 * dim))
        view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.26))
        view.addSublayer(beds)
        view.addSublayer(type)
        veil.contents = art.ground(size); veil.frame = all; veil.isHidden = true
        if still { view.addSublayer(veil) }
        let whole = card(0.56)
        let b = titleBlock(top: whole.minY)
        view.addSublayer(b); title = b
        plan(whole)
    }

    // MARK: Planning

    private func half(_ zoom: CGFloat, _ tilt: CGFloat) -> CGSize {
        let w = size.width / side / zoom / 2, h = size.height / side / zoom / 2, c = abs(cos(tilt)), s = abs(sin(tilt))
        return CGSize(width: w * c + h * s, height: w * s + h * c)
    }

    /// The camera kept off the picture's edge.
    private func kept(_ c: CGPoint, _ zoom: CGFloat, _ tilt: CGFloat) -> CGPoint {
        let h = half(zoom, tilt)
        func k(_ v: CGFloat, _ e: CGFloat) -> CGFloat { e >= 0.5 ? 0.5 : min(max(v, e), 1 - e) }
        return CGPoint(x: k(c.x, h.width), y: k(c.y, h.height))
    }

    private var tall: Bool { size.width < size.height }
    private var places: [Place] {
        tall ? [Place(align: .left, level: -1), Place(align: .left, level: 1), Place(align: .right, level: -1), Place(align: .right, level: 1), Place(align: .center, level: 0)]
             : [Place(align: .left, level: 0), Place(align: .right, level: 0), Place(align: .left, level: -1), Place(align: .right, level: -1), Place(align: .left, level: 1), Place(align: .right, level: 1)]
    }
    /// The chorus's: the words run nearly the width of the stage.
    private var wides: [Place] {
        [Place(align: .left, level: -1), Place(align: .right, level: -1), Place(align: .left, level: 1), Place(align: .right, level: 1), Place(align: .center, level: 0)]
    }

    /// A block of this size, in its place on the stage.
    private func stand(_ s: CGSize, _ p: Place) -> CGRect {
        let r = safe.insetBy(dx: 0.022 * u, dy: 0.014 * u)
        return CGRect(x: p.align == .left ? r.minX : p.align == .right ? r.maxX - s.width : r.midX - s.width / 2,
                      y: p.level < 0 ? r.minY + 0.036 * u : p.level > 0 ? r.maxY - s.height : r.midY - s.height / 2, width: s.width, height: s.height)
    }

    /// How a line is set: one word large — the longest held, or else the last — and the rest small about it.
    private func hand(_ i: Int) -> (setting: CoverSetting, target: CGFloat, room: CGSize, rows: Int) {
        let words = track.lines[i].words, n = words.count, loud = feel.chorus[i], v = feel.voices[i], big = max(context.typeScale, 1)
        var key = n - 1
        if let k = v.indices.max(by: { v[$0].held < v[$1].held }), v[k].held > 0.3 { key = k } else if n > 2, words[key].text.count < 3 {
            key = words.indices.max { words[$0].text.count < words[$1].text.count } ?? key
        }
        let long = length(i), target = (long <= 1 ? 0.27 : long == 2 ? 0.155 : long <= 5 ? 0.118 : long <= 9 ? 0.104 : 0.086) * u * context.typeScale * (loud ? 1.38 : 1)
        let room = CGSize(width: tall ? 0.94 * safe.width : loud ? min(0.95 * safe.width, 1.9 * u) : min(0.60 * safe.width, 1.05 * u),
                          height: safe.height * min((tall ? 0.40 : loud ? 0.66 : 0.58) * (tall ? 1 : big), 0.9))
        return (.poster(key), target, room, long > 9 ? 5 : 4)
    }

    private func plan(_ card: CGRect) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let whole = Pose(c: CGPoint(x: 0.5, y: 0.5), zoom: card.width / side, aim: CGPoint(x: card.midX, y: card.midY), creep: 0.03, whole: 1)
        let most = art.detail.max() ?? 1, busy = CoverArt.Sums(art.detail.map { let d = $0 / max(most, 0.02); return 0.5 * d + 0.8 * LyricsEase.smooth((d - 0.12) / 0.4) })
        // What the picture would have to give up for words there.
        let glare = CoverArt.Sums(art.luma.map { LyricsEase.smooth(ink.cover(($0, $0)) / 0.3) })
        // No closer than the picture can bear.
        let near = min(max(4.4 * CGFloat(art.px) / (side * context.scale), 1.24), 1.85)
        stops = [Stop(depart: -.infinity, arrive: spans.first.map { min($0.start, 0) } ?? 0, pose: whole)]
        var last = -1, sinceBig = 2, recent: [CGPoint] = [], shot = 0
        for i in spans.indices {
            var r = LyricsSeed(context.seed, i &* 131 &+ 17)
            let s = spans[i], gap = i > 0 ? s.start - spans[i - 1].end : .infinity, loud = feel.chorus[i]
            let how = hand(i), words = track.lines[i].words.count
            func measure(_ fit: CGFloat) -> CGSize {
                CoverLine.measure(track.lines[i], voices: feel.voices[i], font: context.font, weight: .bold, setting: how.setting, target: how.target * fit, room: how.room, rows: how.rows)
            }
            let block = measure(1)
            // Long without words: over the whole of it, slowly, from the end that's nearer to the other.
            if i > 0, gap >= LyricsFeel.longEnough {
                let go = max(spans[i - 1].end + 1.0, stops[stops.count - 1].arrive + 0.2), last = stops[stops.count - 1].pose, zoom = min(1.30, near), h = half(zoom * 1.0, 0)
                let ends = [0, 1].map { x in CGPoint(x: x == 0 ? h.width + 0.01 : 0.99 - h.width, y: last.c.y < 0.5 ? h.height + 0.01 : 0.99 - h.height) }
                let from = ends[abs(ends[0].x - last.c.x) <= abs(ends[1].x - last.c.x) ? 0 : 1]
                stops.append(Stop(depart: go, arrive: go + 2.6, pose: Pose(c: from, zoom: zoom, aim: middle, travel: still ? nil : Travel(from: from, to: CGPoint(x: 1 - from.x, y: 1 - from.y), seconds: min(max(s.start - go - 1.2, 3.5), 14), lead: 2.2))))
                let shot = stops[stops.count - 1], seen = still ? [0.0] : stride(from: 0, to: max(s.start - go - 3.2, 0.1), by: 0.7).map { $0 }
                func lit(_ v: CGPoint) -> (lo: Double, hi: Double) {
                    seen.reduce((1, 0)) { m, t in
                        let r = art.range(patch(CGRect(x: v.x - 0.07 * u, y: v.y - 0.02 * u, width: 0.14 * u, height: 0.04 * u), shot.pose.at(t)))
                        return (min(m.0, r.lo), max(m.1, r.hi))
                    }
                }
                let y = safe.minY + 0.07 * u, inset = 0.075 * u
                let spots = [safe.midX, safe.minX + inset, safe.maxX - inset].map { let p = CGPoint(x: $0, y: y); return (at: p, lit: lit(p)) }
                let c = spots.first { ink.dark && $0.lit.lo > 0.56 } ?? spots.min { ink.cover($0.lit) + 0.0001 < ink.cover($1.lit) }!
                let count = countIn(at: c.at, over: c.lit)
                view.addSublayer(count.pool); view.addSublayer(count.dots.layer)
                counts[i] = count
            }
            let from = stops[stops.count - 1], next = i + 1 < spans.count ? spans[i + 1].start : .infinity
            func stay() {                                                  // no time to go anywhere: set the line here
                let free = (loud ? wides : places).indices.filter { $0 != last }, all = loud ? wides : places
                func cost(_ n: Int) -> Double { let b = patch(stand(block, all[n]), from.pose); return busy.mean(b) + glare.mean(b) * 3 }
                last = free.min { cost($0) < cost($1) } ?? 0
                stops[stops.count - 1].lines = (stops[stops.count - 1].lines.isEmpty ? i : stops[stops.count - 1].lines.lowerBound)..<i + 1
                lines.append((from.pose, all[last], 1))
            }
            var depart: Double, arrive: Double, reach = 1.0
            let cut = loud && !still && from.pose.whole == 0
            if cut {
                guard s.start - from.arrive > 1.9 || !from.cut, next - s.start > 0.9 else { stay(); continue }
                depart = max(s.start - 0.05, from.arrive); arrive = depart
            } else {
                // Not before the last line has been sung, if it can wait.
                let sung = i > 0 ? min(max(spans[i - 1].last + 0.26, min(spans[i - 1].end + 0.1, s.start - 0.5)), s.start) : -.infinity
                let wish = max(s.start - (from.pose.whole > 0 || from.pose.travel != nil ? 1.5 : 0.95), sung)
                depart = i == 0 && s.start < 1.3 ? -10 : max(min(wish, s.start - 0.15), from.arrive + 0.1)
                let late = i > 0 && depart > s.start - 0.34
                if late, depart > s.start - 0.05 || next - s.start < 0.9 { stay(); continue }
                arrive = late ? depart + 0.5 : max(s.start + 0.14, depart + 0.62)
                reach = late ? 0.32 : LyricsEase.clamp((arrive - depart) / 0.95)
            }
            shot = loud && i > 0 && feel.chorus[i - 1] ? shot + 1 : 0
            // (a song with a chorus keeps its wide shots for it, but for a word or two alone)
            let big = !loud && sinceBig >= 3 && (words <= 2 || feel.choruses.isEmpty && (gap > 2.4 && gap < .infinity || sinceBig >= 7))
            sinceBig = big ? 0 : sinceBig + 1
            let spots = loud ? wides : big ? [Place(align: .center, level: 0), Place(align: .center, level: -1), Place(align: .center, level: 1)] + places : places
            var best = -Double.infinity, pose = whole, spot = 0
            for _ in 0..<(big ? 8 : 32) {
                let zoom = big ? CGFloat(r.range(1.04, 1.10)) : loud ? (shot == 0 ? 1.05 : min(CGFloat(r.range(1.06, 1.30)), near)) : min(CGFloat(r.range(1.26, 1.85)), near)
                let tilt = still ? 0 : CGFloat(r.range(0.008, big || loud ? 0.014 : 0.032) * (r.next() < 0.5 ? -1 : 1))
                let h = half(zoom, tilt), m: CGFloat = 0.022
                func pick(_ e: CGFloat) -> CGFloat { e + m >= 0.5 ? 0.5 : CGFloat(r.range(Double(e + m), Double(1 - e - m))) }
                let p = Pose(c: CGPoint(x: pick(h.width), y: pick(h.height)), zoom: zoom, tilt: tilt, aim: middle,
                             drift: still ? .zero : CGPoint(x: CGFloat(r.range(-0.016, 0.016)), y: CGFloat(r.range(-0.012, 0.012))), creep: still ? 0 : loud ? 0.06 : 0.035)
                let sees = busy.mean(CGRect(x: p.c.x - h.width * 0.8, y: p.c.y - h.height * 0.8, width: h.width * 1.6, height: h.height * 1.6))
                var far = 0.0
                if from.pose.whole == 0 {
                    let d = Double(hypot(p.c.x - from.pose.c.x, p.c.y - from.pose.c.y))
                    far = d < 0.12 ? -0.5 : cut ? 0 : -max(d - 0.42 * reach, 0) * 3
                }
                for (n, q) in recent.suffix(3).enumerated() where hypot(p.c.x - q.x, p.c.y - q.y) < 0.25 { far -= 0.24 * Double(n + 1) }
                for (n, at) in spots.enumerated() {
                    // Where the picture is quiet, and dark enough for type (light enough, for dark) as it is.
                    let block = stand(block, at), b = patch(block, p)
                    let lost = glare.mean(patch(block.insetBy(dx: -0.07 * u, dy: -0.07 * u), p))
                    let cost = busy.mean(b) * 2.15 + lost * 9 + 1.2 * LyricsEase.smooth(lost / 0.03) + (big ? (n > 2 ? 0.25 : 0) : n == last ? 0.30 : 0)
                    let score = sees * 1.3 + far + r.next() * 0.10 - cost
                    if score > best { best = score; pose = p; spot = n }
                }
            }
            last = big ? -1 : spot
            recent.append(pose.c)
            stops.append(Stop(depart: depart, arrive: arrive, pose: pose, lines: i..<i + 1, cut: cut))
            // A little smaller, if that keeps it off the brightest part of the picture.
            func over(_ fit: CGFloat) -> Double { glare.mean(patch(stand(fit == 1 ? block : measure(fit), spots[spot]).insetBy(dx: -0.02 * u, dy: -0.02 * u), pose)) }
            let much = over(1), fit = much > 0.004 ? [0.92, 0.84, 0.76].first { over($0) < much * 0.15 } ?? 1 : 1
            lines.append((pose, spots[spot], fit))
        }
        leaves = spans.map { s in stops.first { $0.depart > s.start }?.depart ?? .infinity }
        if let l = spans.last {
            let go = max(l.end + 1.9, stops[stops.count - 1].arrive + 0.2)
            stops.append(Stop(depart: go, arrive: go + 3, pose: whole))
        }
    }

    /// A point of the stage, on the picture (its own points) as `p` frames it.
    private func onPicture(_ v: CGPoint, _ p: Pose) -> CGPoint {
        let c = kept(p.c, p.zoom, p.tilt), d = CGPoint(x: (v.x - p.aim.x) / p.zoom, y: (v.y - p.aim.y) / p.zoom)
        return CGPoint(x: c.x * side + d.x * cos(p.tilt) + d.y * sin(p.tilt), y: c.y * side - d.x * sin(p.tilt) + d.y * cos(p.tilt))
    }

    /// Where line `i` sits on the picture. It rides along with it, but no further than the edge of the safe area: there it
    /// waits, and the picture goes on behind it.
    private func seat(_ l: CoverLine, _ i: Int) -> CGPoint {
        let (pose, place, _) = lines[i], at = stand(l.size, place), home = onPicture(CGPoint(x: at.midX, y: at.midY), pose)
        let m = type.affineTransform(), c = home.applying(m), k = hypot(m.a, m.b) / pose.zoom, turn = abs(atan2(m.b, m.a) - pose.tilt)
        let w = (l.size.width + l.size.height * turn) * k / 2, h = (l.size.height + l.size.width * turn) * k / 2
        let p = CGPoint(x: 2 * w > safe.width ? safe.midX : min(max(c.x, safe.minX + w), safe.maxX - w), y: 2 * h > safe.height ? safe.midY : min(max(c.y, safe.minY + h), safe.maxY - h))
        return p == c ? home : p.applying(m.inverted())
    }

    /// The part of the picture (its unit square) under `r`.
    private func patch(_ r: CGRect, _ p: Pose) -> CGRect {
        let a = onPicture(CGPoint(x: r.midX, y: r.midY), p), w = r.width / p.zoom / side, h = r.height / p.zoom / side
        return CGRect(x: a.x / side - w / 2, y: a.y / side - h / 2, width: w, height: h)
    }

    // MARK: Lines

    override func compose(_ i: Int) -> CoverLine {
        let (pose, place, fit) = lines[i], how = hand(i)
        let l = CoverLine(track.lines[i], voices: feel.voices[i], font: context.font, setting: how.setting, target: how.target * fit, room: how.room, rows: how.rows,
                          align: place.align, next: ink.sung.withAlpha(0.30), now: now(i), scale: context.scale * pose.zoom)
        let at = stand(l.size, place)
        l.block.setAffineTransform(CGAffineTransform(rotationAngle: -pose.tilt).scaledBy(x: 1 / pose.zoom, y: 1 / pose.zoom))
        // A held word takes its light from the picture: each letter the colour of what the camera sees above or below it.
        let seen = half(pose.zoom, pose.tilt), c = kept(pose.c, pose.zoom, pose.tilt), own = now(i)
        for w in l.words where w.voice.held > 0.3 {
            w.inks = { [art, ink] n in
                art.strip(CGRect(x: c.x - seen.width, y: c.y - seen.height, width: 2 * seen.width, height: 2 * seen.height), n).map { c in
                    let top = max(c.r, c.g, c.b, 0.05)
                    return ink.reading(RGBA(c.r / top, c.g / top, c.b / top).mixed(own, 0.35))
                }
            }
        }
        // The picture just under them, printed deeper: under those words it's too bright or too busy for, as far as it is.
        var under = CGRect.null, need = 0.0
        for w in l.words {
            let h = w.layer.bounds.height * w.k, b = patch(CGRect(x: at.minX + w.at.x - w.width / 2, y: at.minY + w.at.y - h / 2, width: w.width, height: h), pose), r = art.range(b)
            let n = LyricsEase.smooth(max(ink.cover(r) * 2.2, (r.hi - r.lo) * 2.8))
            if n > 0.12 { under = under.union(b); need = max(need, n) }
        }
        if under.isNull { under = patch(at, pose) }
        let r = art.range(under), bright = glare(art.over(under, art.luma)), busy = art.over(under, art.detail)
        let lights = LyricsEase.smooth(busy.reduce(0, +) / Double(max(busy.count, 1)) / max(art.detail.max() ?? 1, 0.02) * 4)
        let i = patch(gel, CGSize(width: 1, height: 1), around: under.insetBy(dx: -0.02 * u / side, dy: -0.01 * u / side), soft: (0.08 + 0.12 * (1 - lights) + 0.30 * bright) * u / pose.zoom / side,
                      shade: 0.55 * lights * LyricsEase.smooth((r.hi - r.lo) * 1.7) * (1 - bright))
        let bed = picture(i.image, CGRect(x: i.frame.minX * side, y: i.frame.minY * side, width: i.frame.width * side, height: i.frame.height * side))
        l.shade = (bed, need)
        return l
    }

    override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        // Gone before the glide (or the cut) carries them off.
        let off = i < leaves.count ? leaves[i] : .infinity, cut = i + 1 < spans.count && stops.contains { $0.cut && $0.depart == off }
        let gone = 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: min(spans[i].leave, cut ? off - 0.24 : off), cut ? 0.22 : 0.34))
        fade(l.shade!.layer, min(presence(i, at: t, over: 0.25), gone) * l.shade!.opacity)
        fade(l.block, gone)
        let seat = seat(l, i)
        if l.block.position != seat { l.block.position = seat }
        for w in l.words {
            let x = t - w.start + 0.08, held = still ? 0 : w.voice.swell(t)
            fade(w.layer, LyricsEase.smooth(LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.16)))
            guard x > 0 else { continue }
            l.light(w, at: t, ink)
            guard !still else { continue }
            let k = CGFloat(LyricsEase.spring(x, response: 0.46, damping: 0.82))
            w.pose(CGPoint(x: w.at.x, y: w.at.y - (1 - k) * 0.05 * u), scale: (0.92 + 0.08 * k) * w.grown(0.03 * CGFloat(held)))
        }
    }

    // MARK: Each frame

    /// How much closer the camera has come over the notes held in this framing: it keeps coming while they last, and stays.
    private func pushed(_ s: Stop, at t: Double) -> CGFloat {
        var k = 0.0
        for i in s.lines { for v in feel.voices[i] where v.held > 0.15 && t > v.start {
            let d = v.end - v.start, x = min(t - v.start, d + 0.6)
            k += v.held * 0.040 * min(d, 5) * LyricsEase.smooth(x / (d + 0.6))
        } }
        return CGFloat(1 + min(k, 0.24))
    }

    override func render(at t: Double) {
        renderFrame(at: t)
        var lo = 0, hi = stops.count
        while lo < hi { let m = (lo + hi) / 2; if stops[m].depart <= t { lo = m + 1 } else { hi = m } }
        let s = stops[max(lo - 1, 0)]
        func framed(_ s: Stop) -> Pose { still ? s.pose : s.pose.at(t - s.arrive) }
        var p = framed(s), x = 1.0, push = still ? 1 : pushed(s, at: t)
        if lo > 1, !s.cut {
            let from = stops[lo - 2], a = framed(from)
            x = LyricsEase.clamp((t - s.depart) / max(s.arrive - s.depart, 0.01))
            let k = x * x * x * (x * (6 * x - 15) + 10)
            if still { p = k < 0.5 ? a : p; x = k } else {
                let travel = Double(hypot(p.c.x - a.c.x, p.c.y - a.c.y))
                p = a.to(p, CGFloat(k))
                push = pushed(from, at: t) + (push - pushed(from, at: t)) * CGFloat(k)
                // Up and over, when it's far.
                if s.pose.whole + from.pose.whole == 0 { p.zoom = max(p.zoom * CGFloat(1 - 0.45 * travel * sin(k * .pi)), min(p.zoom, 1.04)) }
            }
        }
        if still { fade(veil, 1 - abs(2 * x - 1)) }
        if let title { fade(title, LyricsEase.smooth((Double(p.whole) - 0.7) / 0.3)) }
        func seen(_ zoom: CGFloat) -> CGAffineTransform {
            let c = kept(p.c, zoom, p.tilt)
            return CGAffineTransform(translationX: p.aim.x, y: p.aim.y).rotated(by: p.tilt).scaledBy(x: zoom, y: zoom).translatedBy(x: -c.x * side, y: -c.y * side)
        }
        // (the words keep their size and their distance as the picture comes on behind them)
        let near = seen(p.zoom * push)
        world.setAffineTransform(near); beds.setAffineTransform(near)
        type.setAffineTransform(push == 1 ? near : seen(p.zoom))
        fade(bloom, (0.42 * feel.lift(at: t) + (still ? 0 : 0.5 * swell(at: t).amount)) * Double(1 - p.whole))
        if !counts.isEmpty {
            let r = feel.rest(at: t)
            for (n, c) in counts {
                c.dots.pose(r?.next == n ? r : nil, at: t)
                fade(c.pool, Double(c.dots.layer.opacity) * c.shaded)
            }
        }
        renderLines(at: t)
    }

    override func staged(_ l: CoverLine, _ on: Bool) {
        if on { beds.addSublayer(l.shade!.layer) } else { l.shade!.layer.removeFromSuperlayer() }
    }
}
