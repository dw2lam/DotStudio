//  LyricsSceneSky.swift — the lyrics style where the words are the sky's clouds (LyricScene has the
//  rules, LyricsScenePicture what the family shares). A calm sky in the cover's colours goes from early
//  light to dusk over the song. Each word gathers out of mist as it's sung, lit from inside, and when its
//  line is over it thins, drifts off and stays as a cloud. The clouds are painted once, as pictures
//  (SkyPaint); after that everything only moves and fades. Main thread only.

import AppKit
import QuartzCore

private typealias E = LyricsEase

private extension CALayer {
    /// Opacity in whole 8-bit steps, so a settled layer isn't touched again.
    func veil(_ v: Double) {
        let o = Float((E.clamp(v) * 255).rounded() / 255)
        if opacity != o { opacity = o }
        if isHidden != (o == 0) { isHidden = o == 0 }
    }
    func move(_ x: CGFloat, _ y: CGFloat) { let p = CGPoint(x: x, y: y); if position != p { position = p } }
    func show(_ i: CGImage?) { if (contents as! CGImage?) !== i { contents = i } }
}

final class SkyLyricScene: PictureScene {
    /// A word, from the back: the deeper sky it stands against, the light inside it, its mist, and itself.
    private final class Word {
        let deep = CALayer(), light = CALayer(), mist = CALayer(), breath = CALayer(), clear: CALayer, sung: Sung?
        let voice: LyricsFeel.Voice, home: CGPoint, wide: CGFloat, sway: Double
        init(clear: CALayer, sung: Sung?, voice: LyricsFeel.Voice, home: CGPoint, wide: CGFloat, sway: Double) {
            self.clear = clear; self.sung = sung; self.voice = voice; self.home = home; self.wide = wide; self.sway = sway
        }
    }

    private final class Line: PictureLine {
        var words: [Word] = []
        /// Over the desktop: the piece of sky it brings with it.
        var cloud: CALayer?
        /// The words' box, about the line's middle.
        var box = CGRect.zero, rtl = false
    }

    /// A cloud bank that goes round and round: two copies of one picture, in two lights.
    private final class Bank {
        let layer = CALayer(), copies = (0..<4).map { _ in CALayer() }, glow = (0..<2).map { _ in CALayer() }
        var pictures: [CGImage?] = [], width: CGFloat = 1, speed: CGFloat = 0, start: CGFloat = 0
        /// Where it lies, and how far it sinks as the sky opens and rises in a break.
        var foot: CGFloat = 0, sinks: CGFloat = 0, rises: CGFloat = 0
    }

    /// Where a line's cloud ends up.
    private struct Rest { var from: CGPoint, to: CGPoint, near: CGPoint, wide: CGFloat, wider: CGFloat, shape: Int, flip: Bool, drift: CGFloat }

    private let light: SkyPaint.Light
    private let lines = CALayer(), clouds = CALayer()
    private lazy var window = LineWindow<Line>(host: lines, count: track.lines.count) { [unowned self] in self.make($0) }
    /// When each line starts to thin.
    private var leave: [Double] = []
    private let end: Double

    private var skies: [CALayer] = [], air: [CGImage?] = [], banks: [Bank] = []
    private let sun = CALayer(), rays = CALayer()
    private var stars: [(layer: CALayer, phase: Double, strong: Double)] = [], birds: [(layer: CAShapeLayer, at: CGPoint, beat: Double)] = []
    private let flock = CALayer()
    private var shapes: [SkyPaint.Mask] = [], tints: [Int: CGImage] = [:], puffs: [CGImage?] = []
    private var wisps: [CALayer] = []
    private var title: Line?, artist: CALayer?, dots: LyricsCountIn?, nest: CALayer?
    /// How many lines' clouds stay in the sky.
    private static let kept = 9

    private var size: CGSize { context.size }

    init(track: LyricsTrack, context: LyricSceneContext) {
        end = max(track.lines.last?.words.last?.end ?? 1, 1)
        light = SkyPaint.Light(context.colors)
        super.init(track: Self.apart(track), context: context, lead: 0.62)
        for i in self.track.lines.indices {
            let sung = feel.voice(i, self.track.lines[i].words.count - 1).end
            // (Lines that run on: the first words go just before the next line's first is sung where they were.)
            leave.append(i + 1 < enter.count ? max(min(sung + 1.5, enter[i + 1] - 0.10, self.track.lines[i + 1].words[0].start - 0.50), self.track.lines[i].words.last!.start + 0.2) : sung + 1.6)
        }
        if !context.overDesktop { paint() }
        for l in [clouds, lines] { l.frame = root.bounds; root.addSublayer(l) }
        if !context.overDesktop { front() }
        shapes = SkyPaint.lone(seed: context.seed, low: context.overDesktop)
        puffs = (0..<3).map { SkyPaint.wisp(light.cloud(0.5).lit, seed: context.seed &+ UInt64($0)) }
        wisps = (0..<Self.kept).map { _ in let l = CALayer(); l.isHidden = true; clouds.addSublayer(l); return l }
        open()
        count()
    }

    // MARK: The sky

    private func paint() {
        let s = size, seed = context.seed
        air = (0..<3).map { SkyPaint.air(light, key: $0, seed: seed) }
        skies = (0..<2).map { _ in let l = CALayer(); l.frame = root.bounds; root.addSublayer(l); return l }

        var r = LyricsSeed(seed, 71)
        for _ in 0..<26 {
            let l = CALayer(), d = CGFloat(r.range(0.0045, 0.0095)) * u
            l.contents = SkyPaint.dot; l.bounds = CGRect(x: 0, y: 0, width: 2 * d, height: 2 * d)
            l.position = CGPoint(x: CGFloat(r.next()) * s.width, y: s.height * (1 - 0.42 * CGFloat(pow(r.next(), 1.2))))
            l.isHidden = true
            root.addSublayer(l)
            stars.append((l, r.range(0, 6.28), r.range(0.45, 1)))
        }

        sun.contents = SkyPaint.glow(light.sun); sun.bounds = CGRect(x: 0, y: 0, width: 1.7 * u, height: 1.7 * u)
        rays.contents = SkyPaint.rays(light.sun, seed: seed); rays.bounds = CGRect(x: 0, y: 0, width: 2.2 * u, height: 2.2 * u)
        rays.isHidden = true
        root.addSublayer(sun); root.addSublayer(rays)

        // Three depths. The nearest lies in front of the words' clouds.
        let tall = min(s.height, 1.35 * u), wide = max(s.width * 1.02, 1.7 * u), px = min(620, 2400 / Double(wide / u))
        let plan: [(high: CGFloat, heaps: Double, top: Float, puff: Float, speed: CGFloat, foot: CGFloat)] = [
            (0.42, 2.6, 0.70, 0.165, 0.0020, 0), (0.36, 2.0, 0.60, 0.240, 0.0042, -0.02), (0.40, 1.3, 0.56, 0.290, 0.0085, -0.135)]
        var masks = [SkyPaint.Mask?](repeating: nil, count: 3)
        masks.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: 3) { k in
                let p = plan[k]
                out[k] = SkyPaint.bank(max(Int(Double(wide / u) * px), 2), max(Int(Double(p.high) * px), 2), seed: seed &+ UInt64(k) &* 977, heaps: max(Int(Double(wide / u) * p.heaps), 2), top: p.top, puff: p.puff, bed: k == 0 ? 3 : 1)
            }
        }
        for (k, p) in plan.enumerated() {
            let b = Bank(), m = masks[k]!, w = wide * CGFloat(m.w) / CGFloat(m.w - m.lap), h = p.high * tall
            b.pictures = (0..<3).map { SkyPaint.tint(m, light.cloud(Double($0) / 2, depth: k), [0.82, 0.94, 1][k]) }
            b.width = wide; b.speed = p.speed * u; b.start = CGFloat(r.next()) * wide
            b.foot = p.foot * tall; b.sinks = [0.020, 0.040, 0.060][k] * tall; b.rises = [0.012, 0.026, 0.045][k] * tall
            let rim = SkyPaint.rim(m, light.sun)
            for l in b.copies + b.glow { l.bounds = CGRect(x: 0, y: 0, width: w, height: h); l.anchorPoint = .zero; b.layer.addSublayer(l) }
            for l in b.glow { l.contents = rim; l.isHidden = true }
            banks.append(b)
        }
        for b in banks.prefix(2) { root.addSublayer(b.layer) }

        flock.isHidden = true
        root.addSublayer(flock)
        for i in 0..<7 {
            let l = CAShapeLayer(), k = CGFloat(r.range(0.0125, 0.0180)) * u, side: CGFloat = i % 2 == 0 ? 1 : -1, row = CGFloat((i + 1) / 2)
            l.path = SkyPaint.bird(k); l.fillColor = nil; l.lineWidth = 0.15 * k; l.lineCap = .round; l.lineJoin = .round
            l.strokeColor = light.bird.cg; l.contentsScale = context.scale
            flock.addSublayer(l)
            birds.append((l, CGPoint(x: -row * CGFloat(r.range(0.040, 0.056)) * u, y: side * row * CGFloat(r.range(0.018, 0.030)) * u), r.range(0, 6.28)))
        }
    }

    private func front() { root.addSublayer(banks[2].layer) }

    // MARK: Words

    /// Words set in rows about a middle at zero.
    private func set(_ texts: [String], _ voices: [LyricsFeel.Voice], heavy: [CGFloat], size start: CGFloat, width: CGFloat, height: CGFloat, hot: RGBA, seed n: Int, into line: Line) {
        var em = start, set: [Lettering] = [], rows: [Range<Int>] = [], gap: CGFloat = 0
        for _ in 0..<24 {
            set = texts.indices.map { type(texts[$0], size: em * heavy[$0], width: width) }
            gap = 0.27 * em
            let ws = set.map(\.width), long = ws.reduce(0, +) + gap * CGFloat(ws.count - 1)
            rows = Self.rows(ws, space: gap, rows: max(Int((long / width).rounded(.up)), 1))
            if rows.contains(where: { $0.reduce(-gap) { $0 + ws[$1] + gap } > width }) { rows = Self.rows(ws, space: gap, rows: rows.count + 1) }
            if CGFloat(rows.count) * 1.16 * em * heavy.max()! <= height { break }
            em *= 0.93
        }
        let rtl = Self.isRTL(texts.joined(separator: " ")), lead = 1.16 * em * min(heavy.max()!, 1.25)
        var r = LyricsSeed(context.seed, n), box = CGRect.null
        for (j, row) in rows.enumerated() {
            let total = row.reduce(-gap) { $0 + set[$1].width + gap }
            var x = -total / 2
            // Over two displays the row leaves a space where they meet.
            let split = context.isWide && total > 0.46 * context.safe.width && across < 4.4 ? seam(row, set, gap, total) : nil
            if split != nil { x -= 0.05 * u }
            for k in rtl ? Array(row.reversed()) : Array(row) {
                if k == split { x += 0.10 * u }
                let w = set[k], y = (CGFloat(rows.count - 1) / 2 - CGFloat(j)) * lead - 0.30 * em
                let made = word(w, voices[k], hot: hot, home: CGPoint(x: x + w.width / 2, y: y), sway: r.range(0, 6.28))
                line.words.append(made)
                box = box.union(CGRect(x: x, y: y - w.outline.descent, width: w.width, height: w.height))
                x += w.width + gap
            }
        }
        line.rtl = rtl
        line.words.sort { $0.voice.start < $1.voice.start }
        line.box = box
        // (each layer of them under every word's letters, not only its own)
        for part in [\Word.breath, \Word.deep, \Word.light, \Word.mist, \Word.clear] { for w in line.words { line.layer.addSublayer(w[keyPath: part]) } }
    }

    private var across: CGFloat { context.safe.width / max(context.safe.height, 1) }

    private func seam(_ row: Range<Int>, _ set: [Lettering], _ gap: CGFloat, _ total: CGFloat) -> Int? {
        var x = -total / 2, best: (Int, CGFloat)?
        for k in row { if k > row.lowerBound, abs(x) < best?.1 ?? .infinity { best = (k, abs(x)) }; x += set[k].width + gap }
        return best?.0
    }

    private func word(_ w: Lettering, _ v: LyricsFeel.Voice, hot: RGBA, home: CGPoint, sway: Double) -> Word {
        let glyphs = w.text.unicodeScalars.contains { $0.value > 0x2000 && $0.properties.isEmoji }
        let base = CAShapeLayer(), sung: Sung?, box = CGRect(x: 0, y: -w.outline.descent, width: w.width, height: w.height)
        base.bounds = box; base.contentsScale = context.scale
        if glyphs {
            base.path = w.outline.path; base.fillColor = light.text.cg
            if let e = Self.emoji(w.text, font: w.font, scale: context.scale) { base.addSublayer(e) }
            sung = nil
        } else {
            let parts = v.end - v.start > 0.42 ? LyricsText.letters(w.text, font: w.font) : []
            if parts.count > 1, parts.count < 24 {
                sung = Sung(base, parts.map { p in
                    let l = CAShapeLayer(), b = p.path.boundingBoxOfPath.insetBy(dx: -1, dy: -1)
                    l.bounds = b; l.position = CGPoint(x: b.midX, y: b.midY); l.path = p.path; l.contentsScale = context.scale
                    base.addSublayer(l)
                    return Tinted(l, cold: light.text, hot: hot)
                }, voice: v)
            } else {
                base.path = w.outline.path
                sung = Sung(base, [Tinted(base, cold: light.text, hot: hot)], voice: v)
            }
        }
        let out = Word(clear: base, sung: sung, voice: v, home: home, wide: w.width, sway: sway)
        let em = min(w.height, 0.16 * u)
        func soft(_ l: CALayer, _ r: CGFloat, _ c: RGBA, gain: Double) {
            guard let b = SkyPaint.blur(w.outline.path, box: box, radius: r, color: c, gain: gain) else { return }
            l.contents = b.image; l.bounds = b.box
            l.anchorPoint = CGPoint(x: (box.midX - b.box.minX) / b.box.width, y: (box.midY - b.box.minY) / b.box.height)
        }
        soft(out.mist, 0.085 * em, light.text, gain: 1.15)
        soft(out.deep, context.overDesktop ? 0.11 * em : 0.24 * em, light.deep, gain: context.overDesktop ? 1.9 : 1.35)
        soft(out.light, 0.30 * em, hot, gain: 2.1)
        out.breath.contents = puffs[Int(sway * 10) % 3]; out.breath.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        for l in [out.deep, out.light, out.mist, out.breath, base] { l.isHidden = true }
        return out
    }

    private func hotter(_ i: Int) -> RGBA { light.reads(hot(i)) }

    /// How much of the width a line may take, and where its middle is.
    private var measure: CGFloat { context.overDesktop ? min(context.safe.width * 0.92, (context.isWide ? 2.4 : 1.20) * u) : context.isWide ? min(context.safe.width * 0.90, 3.2 * u) : min(context.safe.width * 0.94, 1.36 * u) }

    private func make(_ i: Int) -> Line {
        let l = Line(), ws = track.lines[i].words, loud: CGFloat = feel.chorus[i] ? 1.10 : 1
        set(ws.map(\.text), ws.indices.map { feel.voice(i, $0) }, heavy: weights(i), size: (context.isWide ? 0.140 : 0.122) * u * context.typeScale * loud,
            width: measure, height: min(context.safe.height * 0.46, 0.62 * u), hot: hotter(i), seed: 300 + i, into: l)
        if context.overDesktop {
            let c = CALayer()
            c.contents = shelter(i % shapes.count)
            // (the picture's cloud is its middle: this much bigger puts the words inside it)
            c.bounds = CGRect(x: 0, y: 0, width: l.box.width * 1.34 + 0.28 * u, height: l.box.height * 1.75 + 0.22 * u)
            c.isHidden = true
            l.layer.insertSublayer(c, at: 0)
            l.cloud = c
        }
        return l
    }

    private func shelter(_ shape: Int) -> CGImage? {
        tints[shape] ?? { let p = SkyPaint.tint(shapes[shape], light.shelter, 1); tints[shape] = p; return p }()
    }

    /// The middle of line `i`: a little to one side of the last one, and never where two displays meet.
    private func middle(_ i: Int, _ box: CGRect) -> CGPoint {
        let safe = context.safe, half = max(-box.minX, box.maxX)
        var r = LyricsSeed(context.seed, 900 + i)
        let y = safe.minY + safe.height * (context.overDesktop ? 0.54 : 0.585) + CGFloat(r.range(-0.022, 0.022)) * u
        if context.isWide, across < 4.4, box.width <= 0.46 * safe.width { return CGPoint(x: safe.minX + safe.width * ((i / 2) % 2 == 0 ? 0.25 : 0.75), y: y) }
        let room = max(safe.width / 2 - half - 0.03 * u, 0)
        return CGPoint(x: safe.midX + min(room, 0.13 * u) * CGFloat(r.range(-1, 1)), y: y)
    }

    // MARK: The title

    private func open() {
        guard !context.overDesktop, let first = track.lines.first?.words.first?.start, first >= 2 else { return }
        let words = context.title.split(whereSeparator: \.isWhitespace).map(String.init), l = Line(), x = context.isWide && across < 4.4 ? context.safe.minX + context.safe.width / 4 : context.safe.midX
        let wide = context.isWide && across < 4.4 ? context.safe.width * 0.40 : measure * 0.94
        let step = min(0.22, (first - 1.4) / Double(max(words.count, 1)) * 0.6)
        if !words.isEmpty {
            let voices = words.indices.map { LyricsFeel.Voice(start: 0.45 + step * Double($0), end: 0.70 + step * Double($0), held: 0) }
            set(words, voices, heavy: words.map { _ in 1 }, size: 0.112 * u, width: wide, height: 0.40 * u, hot: light.text, seed: 299, into: l)
        }
        l.layer.position = CGPoint(x: x, y: context.safe.minY + context.safe.height * 0.60)
        root.addSublayer(l.layer)
        title = l
        if !context.artist.isEmpty {
            let a = type(context.artist, size: 0.038 * u, width: wide, weight: .medium), t = LyricsText.layer(a.outline, color: light.quiet, scale: context.scale)
            t.position = CGPoint(x: 0, y: l.box.isNull ? 0 : l.box.minY - 0.045 * u)
            l.layer.addSublayer(t)
            artist = t
        }
    }

    private func count() {
        guard !feel.rests.isEmpty || title != nil && track.lines[0].start >= LyricsFeel.longEnough else { return }
        let d = LyricsCountIn(radius: 0.0085 * u, color: light.reads(colors.highlight), track: light.dim, scale: context.scale, still: still)
        if context.overDesktop {            // the count-in on a small cloud, as the lines are
            let c = CALayer()
            c.contents = shelter(1); c.bounds = CGRect(x: 0, y: 0, width: 0.50 * u, height: 0.20 * u)
            root.addSublayer(c)
            nest = c
        }
        root.addSublayer(d.layer)
        dots = d
    }

    // MARK: Time

    /// The sun, a little, through a chorus: slower in and out than the words, so nothing jolts.
    private func opening(_ t: Double) -> Double {
        var k = 0.0
        for c in feel.choruses where t > c.start - 1.4 && t < c.end + 4 {
            k = max(k, E.smooth(E.ramp(t, from: c.start - 1.2, 3.2)) * (1 - E.smooth(E.ramp(t, from: c.end - 0.2, 4))))
        }
        return k
    }

    /// The held note of the moment.
    private func holding(_ t: Double) -> Double {
        guard let i = onStage(t) else { return 0 }
        var k = 0.0
        for j in max(i - 1, 0)...i { for w in track.lines[j].words.indices { k = max(k, hold(j, w, t)) } }
        return k
    }

    override func render(at t: Double) {
        let now = onStage(t) ?? -1
        window.keep(max(now - 2, 0), now + 1)
        let part = E.clamp(t / end), opened = opening(t), held = holding(t)
        // The song's first seconds aren't a break, whatever comes before the first word.
        let quiet = feel.calm(at: t, after: 1.0, rise: still ? 0.6 : 3.0, fall: still ? 0.5 : 2.0, lead: 0.3)
        if !skies.isEmpty { pose(sky: t, part, opened, held, quiet) }
        pose(clouds: t, now, part, quiet)
        for (i, l) in window.live { pose(l, i, t) }
        pose(title: t)
        if let d = dots, title == nil || t >= (track.lines.first?.start ?? 0) - 0.5 {
            d.layer.move(context.isWide && across < 4.4 ? context.safe.minX + context.safe.width / 4 : context.safe.midX, context.safe.minY + context.safe.height * 0.565)
            let r = feel.rest(at: t)
            d.pose(r, at: t, after: 1.8)
            if let c = nest {
                let end = r.map { $0.end } ?? 0
                c.move(d.layer.position.x, d.layer.position.y + 0.012 * u)
                c.veil(r.map { end.isFinite ? 0.56 * E.smooth(E.ramp(t, from: $0.start + 1.6, 0.9)) * (1 - E.smooth(E.ramp(t, from: end - 0.5, 0.45))) : 0 } ?? 0)
            }
        }
    }

    private func pose(sky t: Double, _ part: Double, _ opened: Double, _ held: Double, _ quiet: Double) {
        // Early light, then day, then dusk: never more than two of them at once.
        let x = min(part * 2, 1.9999), key = Int(x), k = E.smooth(x - Double(key))
        for (j, l) in skies.enumerated() { l.show(air[min(key + j, 2)]) }
        skies[1].veil(k)
        let s = size, tall = min(s.height, 1.35 * u)
        let high = tall * CGFloat(0.30 + 0.10 * sin(.pi * part) - 0.05 * part), side = s.width * (context.isWide ? 0.62 : 0.74)
        sun.move(side, high); rays.move(side, high)
        let g = CGFloat(still ? 1 : 0.92 + 0.16 * opened + 0.05 * held)
        sun.size(g, g)
        sun.veil(0.42 + 0.46 * opened + 0.10 * held)
        rays.veil(0.55 * opened * (still ? 1 : 0.88 + 0.12 * sin(t * 0.5)))
        for b in banks {
            var x = still ? b.start : (b.start + b.speed * CGFloat(t)).truncatingRemainder(dividingBy: b.width)
            if x < 0 { x += b.width }
            b.layer.move(x - b.width, b.foot - b.sinks * CGFloat(still ? 0 : opened) + b.rises * CGFloat(still ? 0 : quiet))
            for j in 0..<2 { for c in 0..<2 {
                let l = b.copies[j * 2 + c]
                l.move(CGFloat(c) * b.width, 0); l.show(b.pictures[min(key + j, 2)])
                l.veil(j == 0 ? 1 : k)
            } }
            for (c, l) in b.glow.enumerated() { l.move(CGFloat(c) * b.width, 0); l.veil(0.62 * opened + 0.22 * held) }
        }
        let night = light.pale ? 0 : E.smooth((part - 0.55) / 0.4)
        for s in stars { s.layer.veil(night * s.strong * (0.38 + 0.62 * quiet) * (still ? 0.8 : 0.72 + 0.28 * sin(t * 0.9 + s.phase))) }
        pose(birds: t, quiet)
    }

    /// A few birds, far off, across the first half of a break.
    private func pose(birds t: Double, _ quiet: Double) {
        guard let r = feel.rest(at: t), t > r.start + 0.8 else { if !flock.isHidden { flock.isHidden = true }; return }
        let long = r.end.isFinite ? min(max(r.end - r.start - 1.2, 5), 16) : 18, k = E.ramp(t, from: r.start + 0.8, long)
        flock.veil(0.85 * E.smooth(k / 0.14) * (1 - E.smooth((k - 0.80) / 0.20)) * (r.end.isFinite ? 1 - E.smooth(E.ramp(t, from: r.end - 1.4, 1)) : 1))
        guard !flock.isHidden else { return }
        let x = still ? 0.62 : 0.12 + 0.70 * k
        let up: Double = 0.70 + 0.10 * (still ? 0.6 : k)
        flock.move(size.width * CGFloat(x), size.height * CGFloat(up))
        for b in birds {
            // A few beats, then a glide.
            let c = still ? 0.8 : t * 0.9 + b.beat, beating = E.smooth(sin(c) * 1.6 + 0.5), flap = still ? 0.8 : 0.72 + 0.42 * beating * sin(t * 9 + b.beat * 3)
            let bob: CGFloat = still ? 0 : CGFloat(sin(t * 0.7 + b.beat)) * 0.004 * u
            b.layer.move(b.at.x, b.at.y + bob)
            b.layer.size(1, CGFloat(flap))
        }
    }

    /// What becomes of a line: a cloud that leaves from where it was sung and stays.
    private func rest(_ i: Int) -> Rest {
        var r = LyricsSeed(context.seed, 5000 + i)
        let safe = context.safe, s = size, box = widths[i] ?? { let l = window.live[i] ?? make(i); widths[i] = l.box; return l.box }()
        let from = middle(i, box), upper = i % 3 != 2
        // Round and round the sky by the golden ratio, so neighbours in time aren't neighbours in place.
        let n = Double(upper ? i - i / 3 : i / 3), x = (n * 0.618034 + r.range(-0.02, 0.02) + Double(context.seed % 97) / 97 + (upper ? 0 : 0.3)).truncatingRemainder(dividingBy: 1)
        let y = upper ? 0.80 + 0.145 * (n * 0.5 + r.range(0, 0.42)).truncatingRemainder(dividingBy: 1) : r.range(0.33, 0.40)
        let wide = CGFloat(r.range(0.26, 0.44)) * u
        return Rest(from: from, to: CGPoint(x: s.width * CGFloat(0.02 + 0.96 * x), y: s.height * CGFloat(y)), near: CGPoint(x: s.width * CGFloat(0.06 + 0.88 * x), y: s.height * CGFloat(upper ? r.range(0.62, 0.90) : r.range(0.36, 0.52))),
                    wide: min(max(box.width * 1.12, 0.34 * u), 1.5 * u), wider: wide, shape: min(Int(r.next() * Double(shapes.count)), shapes.count - 1), flip: r.next() < 0.5, drift: safe.width * 0.0006)
    }
    private var widths: [Int: CGRect] = [:], places: [Int: Rest] = [:]

    private func pose(clouds t: Double, _ now: Int, _ part: Double, _ quiet: Double) {
        guard !context.overDesktop else { return }
        for (slot, l) in wisps.enumerated() {
            // The line this one belongs to: the latest whose number falls on it.
            let i = now - ((now - slot) % Self.kept + Self.kept) % Self.kept
            guard now >= 0, i >= 0, t > leave[i] + 0.1 else { l.veil(0); continue }
            let p = places[i] ?? { let p = rest(i); places[i] = p; return p }(), since = t - leave[i]
            let go = still ? 1 : E.smooth(E.ramp(since, from: 0.25, 7.5)), old = age(i, t, over: 2.5) / Double(Self.kept - 1)
            l.show(cloud(p.shape, at: leave[i] / end))
            let wide = p.wide + (p.wider - p.wide) * CGFloat(go), m = shapes[p.shape], high = wide * CGFloat(m.h) / CGFloat(m.w), d = CGRect(x: 0, y: 0, width: wide, height: high)
            if l.bounds != d { l.bounds = d }
            l.size(p.flip ? -1 : 1, 1)
            let near = CGFloat(still ? 0 : quiet), to = CGPoint(x: p.to.x + (p.near.x - p.to.x) * near + p.drift * CGFloat(still ? 0 : since), y: p.to.y + (p.near.y - p.to.y) * near)
            l.move(p.from.x + (to.x - p.from.x) * CGFloat(go), p.from.y + 0.02 * u + (to.y - p.from.y) * CGFloat(go))
            // Thin while there are words to read, whole in a break.
            l.veil((0.30 + 0.45 * go) * (0.80 + 0.20 * quiet) * E.smooth(E.ramp(since, from: 0.1, still ? 0.6 : 1.8)) * (1 - E.smooth((old - 0.72) / 0.28)))
        }
    }

    private func cloud(_ shape: Int, at part: Double) -> CGImage? {
        let step = Int((E.clamp(part) * 6).rounded()), key = shape * 16 + step
        if let i = tints[key] { return i }
        let i = SkyPaint.tint(shapes[shape], light.cloud(Double(step) / 6), 0.95)
        tints[key] = i
        return i
    }

    private func pose(title t: Double) {
        guard let l = title, let first = track.lines.first?.start else { return }
        let gone = first - 0.9
        if t > gone + 1.2 { if !l.layer.isHidden { l.layer.isHidden = true } } else {
            if l.layer.isHidden { l.layer.isHidden = false }
            for (k, w) in l.words.enumerated() { pose(w, k, t, from: 0.05, leave: gone + 0.035 * Double(k), over: 0.9) }
            artist?.veil(E.smooth(E.ramp(t, from: 0.9, 0.9)) * (1 - E.smooth(E.ramp(t, from: gone, 0.5))))
        }
        if let d = dots, t < first - 0.5 {
            d.layer.move(l.layer.position.x, l.layer.position.y + (l.box.isNull ? 0 : l.box.minY) - 0.135 * u)
            d.pose(first >= LyricsFeel.longEnough ? LyricsFeel.Rest(start: 0, end: gone + 0.35, next: 0) : nil, at: t, after: min(1.6, first * 0.25))
        }
    }

    private func pose(_ l: Line, _ i: Int, _ t: Double) {
        let c = middle(i, l.box)
        l.layer.move(c.x, c.y)
        for (k, w) in l.words.enumerated() {
            // It goes from the side it's read from, every row at once: the next line's first word lands there.
            let along = Double((w.home.x - l.box.minX) / max(l.box.width, 1)), late = still ? 0 : 0.36 * min(max(l.rtl ? 1 - along : along, 0), 1)
            pose(w, k, t, from: enter[i], leave: leave[i] + late, over: still ? 0.5 : 0.80, line: i, middle: c)
        }
        if let s = l.cloud {
            let come = E.smooth(E.ramp(t, from: enter[i] - 0.1, 0.8)), go = E.smooth(E.ramp(t, from: leave[i], 1.3)), wide = CGFloat(still ? 1 : 0.92 + 0.08 * come + 0.10 * go)
            s.move(still ? 0 : (0.10 * CGFloat(go) + 0.004 * CGFloat(t - enter[i])) * u, l.box.midY + 0.05 * l.box.height + 0.016 * u + (still ? 0 : 0.10 * u * CGFloat(go)))
            s.size(wide, wide)
            s.veil(0.56 * come * (1 - go))
        }
    }

    /// Mist where it will be, then the word clears as it's sung; at the end it thins and lifts away.
    private func pose(_ w: Word, _ k: Int, _ t: Double, from: Double, leave: Double, over: Double, line: Int? = nil, middle: CGPoint = .zero) {
        let v = w.voice, stagger = 0.035 * Double(min(k, 8))
        let gather = E.smooth(E.ramp(t, from: k == 0 ? min(from, v.start - 0.30) : min(from + 0.30 + stagger, v.start - 0.30), 0.6)), clear = E.smooth(E.ramp(t, from: v.start - 0.14, 0.38))
        let out = E.ramp(t, from: leave, over), thin = E.smooth(out)
        guard gather > 0, out < 1 else { for l in [w.deep, w.light, w.mist, w.clear, w.breath] { l.veil(0) }; return }
        let h = line.map { heat(t, $0, k) } ?? 0, swell = line.map { hold($0, k, t) } ?? 0
        w.clear.veil(clear * (1 - E.smooth(out * 2.1)))
        w.sung?.pose(h, t)
        let turning = 4 * clear * (1 - clear)               // from mist to word
        w.mist.veil((0.24 * gather * (1 - clear) + 0.34 * turning + (0.26 + 0.20 * h) * clear + 0.30 * E.smooth(out * 2.4)) * (1 - thin))
        w.deep.veil((context.overDesktop ? 0.85 : 0.50) * max(clear, 0.35 * gather) * (1 - E.smooth(out * 1.5)))
        w.light.veil((0.46 * h * clear + 0.50 * swell) * (1 - thin) * (light.pale ? 0.5 : 1))
        let bob = still ? 0 : CGFloat(sin(t * 0.7 - Double(w.home.x / u) * 3.4)) * 0.0052 * u, wander = still ? 0 : CGFloat(sin(t * 0.41 + w.sway)) * 0.0022 * u
        let x = w.home.x + wander + (still ? 0 : 0.06 * u * CGFloat(thin)), rise = still ? 0 : (-0.026 * CGFloat(1 - gather) - 0.010 * CGFloat(1 - clear) + 0.155 * CGFloat(E.smooth(out * 1.3))) * u
        let y = w.home.y + bob + rise + (w.clear.bounds.midY)
        let grown = CGFloat(still ? 1 : 1 + 0.035 * swell), haze = CGFloat(still ? 1 : 1 + 0.06 * (1 - clear))
        w.clear.move(x, y); w.clear.size(grown, grown)
        for l in [w.deep, w.mist, w.light] { l.move(x, y) }
        w.deep.size(grown, grown)
        let broad: Double = still ? 1 : 1 + 0.26 * thin, high: Double = still ? 1 : 1 + 0.10 * thin
        w.mist.size(grown * haze * CGFloat(broad), grown * haze * CGFloat(high))
        w.light.size(CGFloat(still ? 1 : 1 + 0.16 * swell), CGFloat(still ? 1 : 1 + 0.30 * swell))
        // The breath it's sung on: a wisp that sinks to the bank.
        guard line != nil, !context.overDesktop, !still else { w.breath.veil(0); return }
        let b = E.ramp(t, from: v.start - 0.05, 3.4)
        w.breath.veil(0.24 * E.smooth(b / 0.22) * (1 - E.smooth((b - 0.22) / 0.78)) * (1 - thin))
        guard !w.breath.isHidden else { return }
        let wide = max(w.wide * 1.25, 0.20 * u) * CGFloat(0.8 + 0.5 * b), down = CGFloat(b * b * 0.6 + b * 0.4)
        w.breath.move(x + 0.05 * u * CGFloat(b), y - 0.03 * u - (middle.y - 0.30 * min(size.height, 1.35 * u)) * 0.8 * down)
        w.breath.size(w.sway < .pi ? wide : -wide, wide * 0.42)
    }
}
