//  LyricsSceneZoom.swift — the Zoom Blur style: a ride into the cover (LyricScene has the rules,
//  LyricsSceneCover what the cover styles share).

import AppKit
import QuartzCore

/// The cover's middle in focus and everything past it rushing outward: a ride. It starts from the whole cover, in focus
/// and at rest; each word lands out of the depth and nudges the picture forward, and a finished line flies past. A held
/// note streams light for as long as it lasts, the chorus goes faster and closer, and in a break the rush slows until the
/// whole cover is in focus again, then sets off just ahead of the next line.
final class ZoomLyricScene: CoverLyricScene {
    private let base = CALayer(), focus = CALayer(), clear = CALayer()
    private var streaks: [CALayer] = [], blaze: [CALayer] = []
    private var title: CALayer?
    private var count: (dots: LyricsCountIn, pool: CALayer, shaded: Double)?
    /// Words' times, how hard each pushes (less when they tumble over each other), and the pushes before it.
    private let beats: [Double], push: [Double], before: [Double]
    /// The rush's speed (laps of the streaks a second) every `step` seconds from `setOff`, and how far it has gone by then.
    private var speeds: [Double] = [], miles: [Double] = []
    private static let step = 0.1, setOff = -2.0
    private let side: CGFloat
    /// The point everything rushes out of: a little above the middle, the words under it.
    private static let eye = CGPoint(x: 0.5, y: 0.575)
    private let focal: CGPoint
    private var hush: CGImage!, light: [Double] = []

    init(track: LyricsTrack, context: LyricSceneContext) {
        beats = track.lines.flatMap { $0.words.map(\.start) }.sorted()
        var p: [Double] = [], sum: [Double] = [0]
        for i in beats.indices {
            p.append(i == 0 ? 1 : 0.15 + 0.85 * LyricsEase.clamp((beats[i] - beats[i - 1]) / 0.3))
            sum.append(sum[i] + p[i])
        }
        push = p; before = sum
        let stage = Self.stage(context).size
        side = 1.22 * min(stage.width, stage.height)
        focal = CGPoint(x: stage.width * Self.eye.x, y: stage.height * Self.eye.y)
        super.init(track: track, context: context, clipped: true)
        let all = CGRect(origin: .zero, size: size)
        let rush = art.rushing(size, side: side, at: Self.eye, ink, blaze: feel.choruses.isEmpty || still ? nil : [ink.now, ink.high])
        hush = rush.hush
        light = CoverArt.brightness(hush)
        view.backgroundColor = RGBA.black.cg
        func add(_ l: CALayer, _ i: CGImage) {
            l.contents = i
            l.bounds = all; l.anchorPoint = Self.eye; l.position = focal                // grows out of the focal point
            view.addSublayer(l)
        }
        add(base, rush.base)
        streaks = still ? [] : [CALayer(), CALayer()]
        for s in streaks { add(s, rush.streaks) }
        if let b = rush.blaze { blaze = [CALayer(), CALayer()]; for s in blaze { add(s, b) } }
        let middle = CGRect(x: focal.x - side / 2, y: focal.y - side / 2, width: side, height: side)
        focus.contents = art.focus(pixels: side * context.scale)
        clear.contents = art.open(pixels: side * context.scale, across: side < size.width, down: middle.minY > 0 || middle.maxY < size.height)
        for l in [focus, clear] { l.frame = middle; view.addSublayer(l) }
        view.addSublayer(plain(ink.shade, all, opacity: min(dim * 0.6, 0.12)))
        view.addSublayer(picture(CoverArt.vignette, all, opacity: 0.26))
        if !context.overDesktop, (spans.first?.start ?? 0) >= 2 {
            let box = CALayer()
            box.frame = all
            let top = 0.34 * size.height
            box.addSublayer(bed(CGRect(x: size.width / 2 - 0.22 * u, y: top - 0.155 * u, width: 0.44 * u, height: 0.11 * u)))
            box.addSublayer(titleBlock(top: top))
            view.addSublayer(box)
            title = box
        }
        if feel.rests.contains(where: { !$0.isLast }) {
            let at = CGPoint(x: size.width / 2, y: max(0.20 * size.height, safe.minY + 0.10 * u))
            let c = countIn(at: at, over: art.range(CGRect(x: (at.x - middle.minX) / side - 0.06, y: (at.y - middle.minY) / side - 0.02, width: 0.12, height: 0.04)))
            view.addSublayer(c.pool); view.addSublayer(c.dots.layer)
            count = c
        }
        view.addSublayer(type)
        if !still { chart() }
    }

    /// The scene hushed just around `r`, no deeper than it must be to read.
    private func bed(_ r: CGRect) -> CALayer {
        let lit = art.range(CGRect(x: r.minX / size.width, y: r.minY / size.height, width: r.width / size.width, height: r.height / size.height), light)
        // (over a cover that's pale all round, or the bright sides of a span, it spreads, or it would look like a box)
        let mean = art.luma.reduce(0, +) / Double(art.luma.count), pale = CGFloat(LyricsEase.smooth(((ink.dark ? mean : 1 - mean) - 0.60) / 0.2))
        let i = patch(hush, size, around: r.insetBy(dx: -0.35 * r.width * pale, dy: 0.10 * r.height), soft: (0.17 + 0.20 * max(pale, min(max(size.width / size.height - 2.2, 0), 1))) * u, shade: max(ink.cover(lit), 0.05))
        return picture(i.image, i.frame)
    }

    // MARK: The ride

    /// At rest, the whole cover in focus (0…1): before the song's first line, in a break, and after the last one.
    private func rest(_ t: Double) -> Double {
        let first = spans.first?.start ?? 0
        if t < first { return first < 2.5 ? 0 : 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: first - 1.7, 1.6)) }
        return feel.calm(at: t, after: 0.8, rise: 2.4, fall: 1.7, lead: 0)
    }

    /// Works out the speed over the whole song: a verse cruises, a chorus flies, a held note surges for as long as it's
    /// held, a break slows to nearly nothing and sets off again hard, a moment before its line.
    private func chart() {
        let end = max(spans.last?.end ?? 0, 0) + 8, n = Int((end - Self.setOff) / Self.step) + 1
        speeds = (0..<n).map { i in
            let t = Self.setOff + Double(i) * Self.step, lift = feel.lift(at: t)
            return (0.085 + 0.20 * lift + 0.34 * swell(at: t).amount) * (1 - 0.93 * rest(t))
        }
        let starts = feel.rests.filter { !$0.isLast }.map(\.end) + ((spans.first?.start ?? 0) >= 2.5 ? [spans[0].start] : [])
        for s in starts {
            for i in max(Int((s - 1.0 - Self.setOff) / Self.step), 0)...max(min(Int((s + 1.2 - Self.setOff) / Self.step), n - 1), 0) {
                let x = Self.setOff + Double(i) * Self.step - s
                speeds[i] += 0.62 * (x < 0 ? LyricsEase.smooth(1 + x) : 1 - LyricsEase.smooth(x / 1.2))
            }
        }
        miles = [0]
        for i in 1..<n { miles.append(miles[i - 1] + Self.step * (speeds[i - 1] + speeds[i]) / 2) }
    }

    private func distance(_ t: Double) -> Double {
        let x = (t - Self.setOff) / Self.step
        guard x > 0 else { return x * Self.step * speeds[0] }
        guard x < Double(speeds.count - 1) else { return miles[miles.count - 1] + (x - Double(speeds.count - 1)) * Self.step * speeds[speeds.count - 1] }
        let i = Int(x), f = x - Double(i)
        return miles[i] + Self.step * f * (speeds[i] + (speeds[i + 1] - speeds[i]) * f / 2)
    }

    // MARK: Lines

    override func compose(_ i: Int) -> CoverLine {
        let n = length(i), loud = feel.chorus[i], big = max(context.typeScale, 1)
        // The nearest row is the largest: a word or two on their own could fill the screen, so there's an end to it.
        let most = (n <= 2 ? 0.24 : 0.205) * u * context.typeScale * (loud ? 1.30 : 1)
        let measure = min(safe.width * (loud ? 0.96 : 0.84), (loud ? 1.62 : 1.36) * u) * min(max(context.typeScale, 0.75), 1.15)
        let l = CoverLine(track.lines[i], voices: feel.voices[i], font: context.font, weight: .heavy, setting: .nearing, target: most,
                          room: CGSize(width: min(measure, safe.width * 0.96), height: size.height * min((loud ? 0.40 : 0.32) * big, 0.5)),
                          rows: n <= 3 ? 1 : n <= 6 ? 2 : n <= 11 ? 3 : 4, align: .center, next: ink.sung.withAlpha(0.34), now: now(i), scale: context.scale)
        let y = max((loud ? 0.235 : 0.215) * size.height, safe.minY + 0.02 * u + l.size.height / 2)
        l.block.position = CGPoint(x: safe.midX, y: y)
        l.shade = (bed(CGRect(x: safe.midX - l.size.width / 2, y: y - l.size.height / 2, width: l.size.width, height: l.size.height)), l.words.isEmpty ? 0 : 1)
        l.group.insertSublayer(l.shade!.layer, at: 0)
        return l
    }

    override func prepare(_ l: CoverLine, _ i: Int) {
        if !still, let w = l.words.first(where: { $0.voice.held > 0.3 && $0.beams.isEmpty }) { stream(w, in: l, now(i)) }
    }

    /// Light on its way outward from a held word: the word smeared away from the focal point, once.
    private func stream(_ w: CoverLine.Word, in l: CoverLine, _ color: RGBA) {
        let f = eye(l), reach: CGFloat = 1.9, tall = w.layer.bounds.height * w.k
        let near = CGRect(x: w.at.x - w.width / 2, y: w.at.y - tall / 2, width: w.width, height: tall)
        let far = CGRect(x: f.x + (near.minX - f.x) * reach, y: f.y + (near.minY - f.y) * reach, width: near.width * reach, height: near.height * reach)
        let r = near.union(far), q = 220 / max(r.width, r.height), cw = max(Int(r.width * q), 2), ch = max(Int(r.height * q), 2)
        let g = CoverArt.canvas(cw, ch), b = w.layer.bounds
        g.translateBy(x: (w.at.x - r.minX) * q, y: (w.at.y - r.minY) * q); g.scaleBy(x: w.k * q, y: w.k * q); g.translateBy(x: -b.midX, y: -b.midY)
        // (from the edges of its letters, so there's air between the rays)
        g.setStrokeColor(.white); g.setLineWidth(4); g.addPath(w.layer.path!); g.strokePath()
        let p = g.data!.assumingMemoryBound(to: UInt8.self), row = g.bytesPerRow, n = cw * ch
        let cx = Float((f.x - r.minX) * q) - 0.5, cy = Float(CGFloat(ch) - (f.y - r.minY) * q) - 0.5
        var ink = [Float](unsafeUninitializedCapacity: n) { o, count in for i in 0..<n { o[i] = Float(p[i / cw * row + i % cw * 4 + 3]) / 255 }; count = n }, next = ink
        // Laid over itself a little further out, six times: sixty-four steps, each fainter than the last.
        for j in 1...6 {
            let part = pow(0.5, Float(j)), k = 1 / pow(Float(reach), part), dim = 0.7 * exp(-2.6 * part)
            ink.withUnsafeBufferPointer { a in next.withUnsafeMutableBufferPointer { o in
                for y in 0..<ch {
                    let v = cy + (Float(y) - cy) * k, y0 = Int(v), fy = v - Float(y0)
                    for x in 0..<cw {
                        let u = cx + (Float(x) - cx) * k, x0 = Int(u), fx = u - Float(x0), i = y * cw + x
                        var s: Float = 0
                        if u >= 0, v >= 0, x0 < cw - 1, y0 < ch - 1 {
                            let m = y0 * cw + x0
                            s = (a[m] * (1 - fx) + a[m + 1] * fx) * (1 - fy) + (a[m + cw] * (1 - fx) + a[m + cw + 1] * fx) * fy
                        }
                        o[i] = 0.7 * a[i] + dim * s
                    }
                }
            } }
            swap(&ink, &next)
        }
        // Where they pile up it burns through to white.
        let c = (Float(color.b) * 255, Float(color.g) * 255, Float(color.r) * 255)
        for y in 0..<ch { for x in 0..<cw {
            let v = 1.35 * ink[y * cw + x], o = p + y * row + x * 4
            o[0] = UInt8(min(v * c.0, 255)); o[1] = UInt8(min(v * c.1, 255)); o[2] = UInt8(min(v * c.2, 255)); o[3] = UInt8(min(v * 255, 255))
        } }
        let i = g.makeImage()!
        w.beams = (0..<2).map { _ in
            let s = picture(i, r, opacity: 0)
            s.anchorPoint = CGPoint(x: (f.x - r.minX) / r.width, y: (f.y - r.minY) / r.height); s.position = f; s.isHidden = true
            l.block.insertSublayer(s, at: 0)
            return s
        }
    }

    /// The focal point, in the line's own block.
    private func eye(_ l: CoverLine) -> CGPoint { CGPoint(x: l.size.width / 2, y: l.size.height / 2 + focal.y - l.block.position.y) }

    override func pose(_ l: CoverLine, _ i: Int, at t: Double) {
        let s = spans[i], out = LyricsEase.ramp(t, from: s.leave, Self.leaveSeconds)
        fade(l.shade!.layer, presence(i, at: t) * l.shade!.opacity)
        fade(l.block, 1 - LyricsEase.smooth(out * 1.7))
        let creep = still ? 0 : 0.030 * LyricsEase.ramp(t, from: s.start, max(s.leave - s.start, 1.5))
        // (no further towards us than the safe area has room for)
        let c = l.block.position, half = CGSize(width: max(l.size.width / 2, 1), height: max(l.size.height / 2, 1))
        let fit = min(min(c.x - safe.minX, safe.maxX - c.x) / half.width, min(c.y - safe.minY, safe.maxY - c.y) / half.height) - 1.02
        let k = still ? 1 : 1 + (creep + 0.5 * pow(out, 1.5)) * min(max(Double(fit) / 0.53, 0), 1)
        l.block.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        // Out of the focal point, towards the viewer.
        let from = eye(l)
        for w in l.words {
            let x = t - w.start + 0.12, held = still ? 0 : w.voice.swell(t)
            fade(w.layer, LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.14))
            guard x > 0 else { for b in w.beams { fade(b, 0) }; continue }       // (skipped back to before it)
            l.light(w, at: t, ink, heat: 0.30 * held)
            guard !still else { continue }
            let k = CGFloat(LyricsEase.spring(x, response: 0.44, damping: 0.80)), near = 0.84 + 0.16 * k
            w.pose(CGPoint(x: from.x + (w.at.x - from.x) * near, y: from.y + (w.at.y - from.y) * near), scale: (0.36 + 0.64 * k) * w.grown(0.035 * CGFloat(held)))
            if held > 0, w.voice.held > 0.3, w.beams.isEmpty { stream(w, in: l, now(i)) }
            for (n, b) in w.beams.enumerated() {
                let lap = (t - w.start) * 0.62 + Double(n) * 0.5, f = lap - lap.rounded(.down), a = sin(f * .pi)
                fade(b, held * a * a * 0.85)
                if held > 0 { let k = CGFloat(1 + 0.24 * f); b.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
            }
        }
    }

    // MARK: Each frame

    override func render(at t: Double) {
        renderFrame(at: t)
        if let title { fade(title, 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: (spans.first?.start ?? 0) - 1.0, 0.6))) }
        let rest = rest(t)
        fade(clear, rest)
        fade(focus, rest >= 1 ? 0 : 1)
        if !still {
            // How far in we've come, in laps of the streaks, and the jolt of the last few words.
            var lo = 0, hi = beats.count
            while lo < hi { let m = (lo + hi) / 2; if beats[m] <= t { lo = m + 1 } else { hi = m } }
            var jolt = 0.0, laps = before[lo], j = lo - 1
            while j >= 0, t - beats[j] < 1.2 {
                let x = (t - beats[j])
                laps -= push[j] * (1 - LyricsEase.outCubic(x / 1.2))
                jolt += push[j] * x / 0.12 * exp(1 - x / 0.12)
                j -= 1
            }
            jolt = tanh(jolt * 0.9)
            let lift = feel.lift(at: t), held = swell(at: t).amount
            // Nearer as the song goes on, nearer still in a chorus, and back to see it whole in a break.
            let first = spans.first?.start ?? 0, along = LyricsEase.ramp(t, from: first, max((spans.last?.end ?? 0) - first, 20))
            let near = (0.20 * along + 0.25 * lift + 0.05 * held) * (1 - rest)
            let phase = distance(t) + 0.17 * laps, breath = 0.5 - 0.5 * cos(t * 2 * .pi / 17)
            let turn = CGFloat(0.016 * sin(t * 2 * .pi / 29) * (1 - rest) + 0.022 * lift * sin(t * 2 * .pi / 11)) * min(1, 1.2 * size.height / size.width)
            func grow(_ l: CALayer, _ k: Double) { l.setAffineTransform(CGAffineTransform(rotationAngle: turn).scaledBy(x: CGFloat(k), y: CGFloat(k))) }
            grow(base, 1.05 + 0.05 * breath + 0.11 * jolt + 1.1 * near)
            let go = (1 - rest) * (1 - rest)
            for (n, s) in streaks.enumerated() {
                let lap = phase + Double(n) * 0.5, f = lap - lap.rounded(.down), w = sin(f * .pi)
                fade(s, w * w * min(0.62 + 0.14 * along + 0.24 * jolt + 0.3 * held, 1) * go * (1 - lift))
                grow(s, 1.04 * exp(f * 0.80))
                guard n < blaze.count else { continue }
                fade(blaze[n], w * w * (0.86 + 0.14 * jolt) * go * lift)
                grow(blaze[n], 1.04 * exp(f * 1.05))
            }
            let k = 1 + 0.045 * breath + 0.050 * jolt + near
            grow(focus, k); grow(clear, k)
        }
        if let count {
            let r = feel.rest(at: t)
            count.dots.pose(r, at: t)
            fade(count.pool, Double(count.dots.layer.opacity) * count.shaded)
        }
        renderLines(at: t)
    }
}
