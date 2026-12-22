//  MusicOverlayGroup.swift — one arrangement of MusicOverlayLayer on screen: its type, artwork, progress
//  and marquee, ticked in place, and how it comes and goes. Where they go is in MusicOverlayLayouts.swift.

import AppKit
import QuartzCore

/// Every layer of one arrangement (mode + track + size). Rebuilt on structural changes,
/// ticked in place otherwise. Coordinates: layout is computed top-left (y down) and placed
/// into Core Animation's bottom-left space by `place`.
final class MusicOverlayGroup: CALayer {
    let W: CGFloat, H: CGFloat, u: CGFloat
    let scale: CGFloat
    private let reduceMotion: Bool
    private let ambient: Bool
    private let mode: MusicOverlayLayer.Mode

    private var artFace: CALayer?
    private var fill: CALayer?
    private var barRect: CGRect = .zero
    private var timeStyle: MusicTextStyle?
    private var elapsedLayer: CALayer?
    private var remainingLayer: CALayer?
    private var timesTop: CGFloat = 0
    /// The paused indicator and where it goes: after the elapsed time, or at a fixed spot.
    private var pauseGlyph: MusicPauseGlyph?
    private var glyphFollowsElapsed = false
    private var elapsedWidth: CGFloat = 0
    private var lastSecond = Int.min
    private var lastPlaying: Bool?
    private var lastFill: CGFloat = -1
    private let display: MusicDisplay
    let notch: CGFloat
    /// Increase Contrast: the secondary lines at a higher opacity (typeSet, buildCover).
    let contrast: Bool
    /// Where the text and artwork landed (MusicOverlayLayer.debugRects).
    var debugRects: [(kind: String, rect: CGRect)] = []

    /// A line too long for its column scrolls (a marquee) only with motion allowed; otherwise
    /// it takes one more line (MusicText.fit).
    var marquee: Bool { !reduceMotion && ambient }

    init(_ d: MusicDisplay, bounds: CGRect, insets: MusicOverlayLayer.Insets, scale: CGFloat, reduceMotion: Bool,
         ambient: Bool, cardSize: MusicSpec.CardSize = .medium, trueScale: Bool = false, notch: CGFloat = 0,
         contrast: Bool = false) {
        self.ambient = ambient
        self.notch = notch
        self.contrast = contrast
        W = bounds.width; H = bounds.height
        u = MusicGeometry.unit(bounds.size)
        self.scale = scale
        self.reduceMotion = reduceMotion
        mode = d.mode
        display = d
        super.init()
        frame = bounds
        contentsScale = scale
        switch d.mode {
        case .full(let o):
            switch o.layout {
            case .album: buildAlbum(d, o, insets)
            case .stage: buildStage(d, o, insets)
            case .cover: buildCover(d, o, insets)
            }
        case .card(let corner):
            buildCorner(d, corner, insets, size: cardSize, trueScale: trueScale)
        case .hidden, .lyrics:
            break
        }
    }

    override init(layer: Any) {
        let g = layer as? MusicOverlayGroup
        W = g?.W ?? 0; H = g?.H ?? 0; u = g?.u ?? 1; scale = g?.scale ?? 2
        reduceMotion = g?.reduceMotion ?? false; ambient = g?.ambient ?? false; mode = g?.mode ?? .hidden
        display = g?.display ?? MusicDisplay(mode: .hidden, music: .empty)
        notch = g?.notch ?? 0
        contrast = g?.contrast ?? false
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    private var isFull: Bool { if case .full = mode { return true } else { return false } }

    // MARK: Placement helpers

    private func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

    /// Top-left rect → Core Animation frame, snapped to device pixels.
    func place(_ l: CALayer, _ r: CGRect, in parent: CALayer? = nil) {
        let x = snap(r.minX), y = snap(H - r.maxY)
        l.frame = CGRect(x: x, y: y, width: snap(r.maxX) - x, height: snap(H - r.minY) - y)
        l.contentsScale = scale
        (parent ?? self).addSublayer(l)
    }

    /// Add a fitted block (MusicText.fit) whose box starts at (x, top) in a column `width`
    /// wide; returns its box height (0 when empty). A last line that overflows scrolls.
    @discardableResult
    func addBlock(_ b: MusicTextBlock, x: CGFloat, top: CGFloat, width: CGFloat) -> CGFloat {
        guard !b.isEmpty else { return 0 }
        let n = b.lines.count
        let still = b.overflows ? b.slice(0..<(n - 1)) : b
        if !still.isEmpty, let l = textLayer(still, x: x, top: top, width: width) {
            addSublayer(l)
            let inkW = still.lineWidths.max() ?? 0
            let ix = still.style.alignment == .center ? x + (width - inkW) / 2
                : still.style.alignment == .right ? x + width - inkW : x
            debugRects.append(("text", CGRect(x: ix, y: top, width: inkW, height: still.height)))
        }
        if b.overflows {
            addMarquee(b.slice((n - 1)..<n), x: x, top: top + CGFloat(n - 1) * b.lineStep, width: width)
        }
        return b.height
    }

    // MARK: Marquee

    /// The marquee's timing: it rests `hold` seconds at each end and eases between them at
    /// about `speed` × its size per second — slow enough to read along (2.5…14 s a way).
    private static let marqueeHold: Double = 2.6
    private static let marqueeSpeed: CGFloat = 1.4
    private static let marqueeRate = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)

    /// The marquee's mask across its viewport (`vw` wide: the column plus `pad` either side):
    /// gradient stops, and their opacities for a fade on the left `l` and right `r` (0 = hard
    /// edge, 1 = faded) — transparent over the pad, easing in over `fade` inside the column.
    private static func marqueeMask(vw: CGFloat, pad: CGFloat, fade: CGFloat,
                                    l: CGFloat, r: CGFloat) -> (stops: [CGFloat], alphas: [CGFloat]) {
        let a = pad / vw, b = (pad + fade) / vw
        return ([0, a, b, 1 - b, 1 - a, 1], [1 - l, 1 - l, 1, 1, 1 - r, 1 - r])
    }

    /// A line wider than its column, scrolled: it rests at its start (lined up with the lines
    /// above), eases to its end, rests, and eases back — forever, gently, never stepping. The
    /// edge it is scrolling past fades softly; at rest the edge where the line begins or ends
    /// is crisp. In a still it rests at its start (or at MusicOverlayLayer.stillMarqueePose).
    private func addMarquee(_ b: MusicTextBlock, x: CGFloat, top: CGFloat, width: CGFloat) {
        let lineW = ceil(b.lineWidths.first ?? 0)
        guard lineW > 0 else { return }
        let pad = MusicText.pad(b.style)
        let fade = min(b.style.size * 1.2, width * 0.18)
        let d = snap(max(lineW - width, 0))                 // how far it travels
        let view = CGRect(x: x - pad, y: top - pad, width: width + pad * 2, height: b.height + pad * 2)
        debugRects.append(("marquee", CGRect(x: x, y: top, width: width, height: b.height)))
        let vw = snap(view.maxX) - snap(view.minX)
        func ends(_ p: CGFloat) -> (l: CGFloat, r: CGFloat) { d > 0 ? (p > 0 ? 1 : 0, p < 1 ? 1 : 0) : (0, 0) }

        if let pose = MusicOverlayLayer.stillMarqueePose {
            // A still: the frame the live layer shows at this point of its travel, baked.
            let p = min(max(pose, 0), 1)
            let e = ends(p)
            let mask = Self.marqueeMask(vw: vw, pad: pad, fade: fade, l: e.l, r: e.r)
            guard let img = MusicText.marqueeFrame(b, viewport: vw, offset: snap(d * p), stops: mask.stops,
                                                   alphas: mask.alphas, scale: scale) else { return }
            let l = CALayer()
            l.contents = img
            l.contentsGravity = .resize
            place(l, CGRect(x: view.minX, y: view.minY, width: vw, height: CGFloat(img.height) / scale))
            return
        }

        guard let img = MusicText.image(b, boxWidth: lineW, scale: scale) else { return }
        let imgW = CGFloat(img.width) / scale, imgH = CGFloat(img.height) / scale
        let clip = CALayer()
        place(clip, CGRect(x: view.minX, y: view.minY, width: vw, height: imgH))
        let text = CALayer()
        text.contents = img
        text.contentsGravity = .resize
        text.contentsScale = scale
        text.anchorPoint = .zero
        text.bounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)
        text.position = .zero                               // ink starts at the column's edge
        clip.addSublayer(text)
        let mask = CAGradientLayer()
        mask.frame = clip.bounds
        mask.contentsScale = scale
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        func colors(_ l: CGFloat, _ r: CGFloat) -> [CGColor] {
            Self.marqueeMask(vw: vw, pad: pad, fade: fade, l: l, r: r).alphas.map { CGColor(gray: 0, alpha: $0) }
        }
        let rest = Self.marqueeMask(vw: vw, pad: pad, fade: fade, l: 0, r: 1)
        mask.locations = rest.stops.map { NSNumber(value: Double($0)) }
        mask.colors = colors(ends(0).l, ends(0).r)
        clip.mask = mask
        guard d > 0 else { return }

        // Rest · ease to the end · rest · ease back. The fade on the edge being scrolled past
        // comes in over the first part of a move (the ease is slow there) and leaves over its last.
        let hold = Self.marqueeHold
        let travel = min(max(Double(d / (b.style.size * Self.marqueeSpeed)), 2.5), 14)
        let T = 2 * hold + 2 * travel, ramp = travel * 0.18
        let ease = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.55, 1)
        let linear = CAMediaTimingFunction(name: .linear)
        func k(_ t: Double) -> NSNumber { NSNumber(value: t / T) }
        let move = CAKeyframeAnimation(keyPath: "position.x")
        move.values = [0, 0, -d, -d, 0]
        move.keyTimes = [0, k(hold), k(hold + travel), k(2 * hold + travel), 1]
        move.timingFunctions = [linear, ease, linear, ease]
        let edges = CAKeyframeAnimation(keyPath: "colors")
        let s = colors(0, 1), mid = colors(1, 1), e = colors(1, 0)
        edges.values = [s, s, mid, mid, e, e, mid, mid, s]
        edges.keyTimes = [0, k(hold), k(hold + ramp), k(hold + travel - ramp), k(hold + travel),
                          k(2 * hold + travel), k(2 * hold + travel + ramp), k(2 * hold + 2 * travel - ramp), 1]
        for a in [move, edges] as [CAKeyframeAnimation] {
            a.duration = T
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = Self.marqueeRate
        }
        text.add(move, forKey: "marquee")
        mask.add(edges, forKey: "marquee")
    }

    private func textLayer(_ b: MusicTextBlock, x: CGFloat, top: CGFloat, width: CGFloat) -> CALayer? {
        guard !b.isEmpty else { return nil }
        let box = b.style.alignment == .left || b.style.alignment == .right ? ceil(b.width) : width
        guard let img = MusicText.image(b, boxWidth: box, scale: scale) else { return nil }
        let pad = MusicText.pad(b.style)
        let bx = b.style.alignment == .right ? x + width - box : x
        let l = CALayer()
        l.contents = img
        l.contentsGravity = .resize
        // Pixel-exact: the bitmap was rendered at this size, so no resampling blur.
        let r = CGRect(x: bx - pad, y: top - pad, width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let ox = snap(r.minX), oy = snap(H - r.maxY)
        l.frame = CGRect(x: ox, y: oy, width: r.width, height: r.height)
        l.contentsScale = scale
        return l
    }

    private func measure(_ s: String, _ style: MusicTextStyle, width: CGFloat) -> MusicTextBlock {
        MusicText.layout(s, style, width: width)
    }

    static let white = { (a: CGFloat) in CGColor(gray: 1, alpha: a) }

    // MARK: Type

    /// The type of one layout. Titles are Medium (a Display cut at these sizes, with slightly
    /// tighter tracking), Semibold only where a corner title gets small; the artist is
    /// Regular; album and times Regular at reduced opacity (less reduced with Increase
    /// Contrast). Nothing Bold.
    struct TypeSet {
        var title: MusicTextStyle
        var artist: MusicTextStyle
        var album: MusicTextStyle
        var time: MusicTextStyle
    }

    func typeSet(title: CGFloat, artist: CGFloat, album: CGFloat, time: CGFloat,
                         align: CTTextAlignment, titleLines: Int) -> TypeSet {
        let t = MusicTextStyle(size: title, weight: title < 20 ? .semibold : .medium, color: Self.white(0.98),
                               tracking: title >= 28 ? -0.010 : -0.004, maxLines: titleLines, alignment: align,
                               leading: 1.10)
        let ar = MusicTextStyle(size: artist, weight: .regular, color: Self.white(contrast ? 0.94 : 0.82),
                                tracking: -0.002, maxLines: 1, alignment: align)
        let al = MusicTextStyle(size: album, weight: .regular, color: Self.white(contrast ? 0.84 : 0.64),
                                maxLines: 1, alignment: align)
        let tm = MusicTextStyle(size: time, weight: .regular, color: Self.white(contrast ? 0.84 : 0.64),
                                monospacedDigits: true)
        return TypeSet(title: t, artist: ar, album: al, time: tm)
    }

    // MARK: Artwork

    /// Artwork (or MissingCover) at `r`, with a soft two-layer shadow (a faint contact shadow
    /// and a wide, low one); `radius` as a fraction of the side.
    func addArt(_ d: MusicDisplay, _ r: CGRect, radius: CGFloat, shadow: CGFloat) {
        let side = min(r.width, r.height)
        let holder = CALayer()
        place(holder, r)
        // Perspective for the flip lives on the holder, so it vanishes at the art's centre.
        var p = CATransform3DIdentity
        p.m34 = -1 / (side * 3.2)
        holder.sublayerTransform = p

        let face = CALayer()
        face.frame = holder.bounds
        face.contentsScale = scale
        let path = CGPath(roundedRect: face.bounds, cornerWidth: side * radius, cornerHeight: side * radius, transform: nil)
        if shadow > 0 {
            // Wide and soft, on the face itself…
            face.shadowPath = path
            face.shadowColor = CGColor(gray: 0, alpha: 1)
            face.shadowOpacity = Float(0.30 * shadow)
            face.shadowRadius = side * 0.11 * shadow
            face.shadowOffset = CGSize(width: 0, height: -side * 0.035 * shadow)
            // …and a faint contact shadow just under the edge.
            let contact = CALayer()
            contact.frame = face.bounds
            contact.shadowPath = path
            contact.shadowColor = CGColor(gray: 0, alpha: 1)
            contact.shadowOpacity = Float(0.22 * shadow)
            contact.shadowRadius = max(side * 0.018, 1)
            contact.shadowOffset = CGSize(width: 0, height: -max(side * 0.008, 0.5))
            face.addSublayer(contact)
        }
        holder.addSublayer(face)

        let img = CALayer()
        img.frame = face.bounds
        img.contentsScale = scale
        img.cornerRadius = side * radius
        img.cornerCurve = .continuous
        img.masksToBounds = true
        img.contentsGravity = .resizeAspectFill
        img.borderWidth = 1 / scale
        img.borderColor = Self.white(0.08)
        let px = Int((side * scale).rounded())
        if let art = d.art {
            img.contents = MusicArtwork.scaled(art, side: px)
        } else {
            img.contents = MissingCover.image(side: px)
        }
        face.addSublayer(img)
        artFace = face
    }

    // MARK: Progress + paused

    /// The bar (and, with `timesTop`, the elapsed / remaining times under it).
    func addProgress(_ d: MusicDisplay, bar: CGRect, timesTop: CGFloat?, time: MusicTextStyle?,
                             trackAlpha: CGFloat = 0.20) {
        guard d.hasDuration else { return }
        barRect = bar
        let track = CALayer()
        track.backgroundColor = Self.white(trackAlpha)
        track.cornerRadius = bar.height / 2
        place(track, bar)
        let f = CALayer()
        f.backgroundColor = Self.white(0.90)
        f.cornerRadius = bar.height / 2
        f.anchorPoint = CGPoint(x: 0, y: 0.5)
        place(f, bar)
        f.bounds.size.width = 0
        f.position = CGPoint(x: track.frame.minX, y: track.frame.midY)
        fill = f
        if let timesTop, let time {
            self.timesTop = timesTop
            timeStyle = time
        }
    }

    /// The paused glyph, `h` tall: after the elapsed time (`followsElapsed`, re-placed as the
    /// time changes), else with its top-left at `at`.
    func addPauseGlyph(height h: CGFloat, color: CGColor, at: CGPoint, followsElapsed: Bool) {
        let g = MusicPauseGlyph(height: h, color: color, scale: scale)
        g.opacity = 0
        pauseGlyph = g
        glyphFollowsElapsed = followsElapsed
        let ox = snap(at.x), oy = snap(H - at.y - h)
        g.frame = CGRect(x: ox, y: oy, width: g.bounds.width, height: h)
        addSublayer(g)
    }

    /// Next to the elapsed time: on its cap height, a space after it.
    private func placeGlyphAfterElapsed() {
        guard glyphFollowsElapsed, let g = pauseGlyph, let style = timeStyle else { return }
        let f = MusicText.font(style)
        let baseline = timesTop + CTFontGetAscent(f)
        let h = g.bounds.height
        let x = barRect.minX + elapsedWidth + style.size * 0.55
        g.frame = CGRect(x: snap(x), y: snap(H - baseline), width: g.bounds.width, height: h)
    }

    private func updateTimes(_ d: MusicDisplay, now: Date) {
        guard let st = d.state, let style = timeStyle else { return }
        // An estimated position (Apple Music without Automation: counted from when the track
        // was seen) keeps the bar as a rough guide but never claims to-the-second times.
        if st.positionIsApproximate == true {
            elapsedLayer?.removeFromSuperlayer(); remainingLayer?.removeFromSuperlayer()
            elapsedLayer = nil; remainingLayer = nil
            lastSecond = Int.min
            elapsedWidth = -style.size * 0.55          // the glyph starts the row
            placeGlyphAfterElapsed()
            return
        }
        let e = st.elapsed(at: now)
        let sec = Int(saturating: e)
        guard sec != lastSecond else { return }
        lastSecond = sec
        let elapsed = MusicState.timeString(e)
        let remaining = "−" + MusicState.timeString(max((st.duration ?? 0) - Double(sec), 0))
        elapsedLayer?.removeFromSuperlayer(); remainingLayer?.removeFromSuperlayer()
        var l = style; l.alignment = .left
        var r = style; r.alignment = .right
        let eb = measure(elapsed, l, width: barRect.width)
        elapsedWidth = ceil(eb.width)
        elapsedLayer = textLayer(eb, x: barRect.minX, top: timesTop, width: barRect.width)
        remainingLayer = textLayer(measure(remaining, r, width: barRect.width), x: barRect.minX,
                                   top: timesTop, width: barRect.width)
        if let l = elapsedLayer { addSublayer(l) }
        if let l = remainingLayer { addSublayer(l) }
        placeGlyphAfterElapsed()
    }

    // MARK: Tick (in place, about once a second)

    func tick(_ d: MusicDisplay, now: Date, animated: Bool) {
        if d.playing != lastPlaying {
            let first = lastPlaying == nil
            lastPlaying = d.playing
            setPaused(!d.playing, animated: animated && !first)
        }
        if let fill, let st = d.state, let p = st.progress(at: now) {
            let w = (barRect.width * CGFloat(p) * scale).rounded() / scale
            if w != lastFill {
                // Glide between ticks while playing; jump on seeks and first show.
                let glide = animated && ambient && d.playing && lastFill >= 0 && abs(w - lastFill) < barRect.width * 0.05
                if glide {
                    let a = CABasicAnimation(keyPath: "bounds.size.width")
                    a.fromValue = fill.presentation()?.bounds.width ?? lastFill
                    a.toValue = w
                    a.duration = 1.0
                    a.timingFunction = CAMediaTimingFunction(name: .linear)
                    a.preferredFrameRateRange = MusicOverlayLayer.decorationRate
                    fill.add(a, forKey: "glide")
                }
                fill.bounds.size.width = w
                lastFill = w
            }
            updateTimes(d, now: now)
        }
    }

    /// Paused: the bar dims, the pause glyph fades in, and the big artwork settles back a
    /// little, like Apple Music.
    private func setPaused(_ paused: Bool, animated: Bool) {
        func fade(_ l: CALayer?, to v: Float) {
            guard let l else { return }
            let from = l.presentation()?.opacity ?? l.opacity
            l.opacity = v
            guard animated, from != v else { return }
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = from; a.toValue = v
            a.duration = 0.35
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(a, forKey: "paused")
        }
        fade(fill, to: paused ? 0.42 : 1)
        fade(pauseGlyph, to: paused ? 1 : 0)
        guard let face = artFace, case .full(let o) = mode, o.layout != .cover else { return }
        let target: CGFloat = (paused && !reduceMotion) ? 0.93 : 1.0
        let from = (face.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat)
            ?? (face.value(forKeyPath: "transform.scale.x") as? CGFloat) ?? 1
        face.setValue(target, forKeyPath: "transform.scale")
        guard animated, from != target else { return }
        let a = CASpringAnimation(keyPath: "transform.scale")
        a.fromValue = from
        a.toValue = target
        a.damping = 22; a.stiffness = 170; a.mass = 1
        a.duration = a.settlingDuration
        face.add(a, forKey: "pause")
    }

    // MARK: Transitions

    func appear(reduceMotion: Bool) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0; a.toValue = 1
        if isFull {
            // In step with the backdrop easing in behind it: starts once it has softened.
            a.beginTime = CACurrentMediaTime() + MusicOverlayLayer.fullFadeInDelay
            a.fillMode = .backwards
            a.duration = MusicOverlayLayer.fullFadeSeconds - MusicOverlayLayer.fullFadeInDelay
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        } else {
            a.duration = 0.8
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        add(a, forKey: "in")
        if case .card = mode, !reduceMotion {
            let s = CASpringAnimation(keyPath: "transform.scale")
            s.fromValue = 0.97; s.toValue = 1
            s.damping = 20; s.stiffness = 160
            s.duration = s.settlingDuration
            add(s, forKey: "inScale")
        }
    }

    func arriveAsNewTrack(reduceMotion: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0; fade.toValue = 1
        fade.duration = 0.55
        fade.beginTime = CACurrentMediaTime() + 0.18
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(fade, forKey: "in")
        guard !reduceMotion, let face = artFace else { return }
        if case .card = mode {
            // NotchTune-style flip: the new cover swings in from edge-on.
            let flip = CABasicAnimation(keyPath: "transform.rotation.y")
            flip.fromValue = -CGFloat.pi / 2; flip.toValue = 0
            flip.duration = 0.32
            flip.beginTime = CACurrentMediaTime() + 0.22
            flip.fillMode = .backwards
            flip.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.3, 1)
            face.add(flip, forKey: "flip")
        } else {
            let s = CABasicAnimation(keyPath: "transform.scale")
            s.fromValue = 0.965; s.toValue = 1
            s.duration = 0.8
            s.beginTime = CACurrentMediaTime() + 0.18
            s.fillMode = .backwards
            s.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            face.add(s, forKey: "arrive")
        }
    }

    /// Fade out (flip the old cover away on a corner track change), then remove.
    func disappear(trackChange: Bool, reduceMotion: Bool) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.removeFromSuperlayer() }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = presentation()?.opacity ?? 1
        a.toValue = 0
        if trackChange {
            a.duration = 0.45
            a.timingFunction = CAMediaTimingFunction(name: .easeIn)
        } else if isFull {
            // Gone before the backdrop clears, so no type hangs over the returning style.
            a.duration = MusicOverlayLayer.fullFadeOutSeconds
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        } else {
            a.duration = 0.7
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        }
        opacity = 0
        add(a, forKey: "out")
        if trackChange, !reduceMotion, case .card = mode, let face = artFace {
            let flip = CABasicAnimation(keyPath: "transform.rotation.y")
            flip.fromValue = 0; flip.toValue = CGFloat.pi / 2
            flip.duration = 0.22
            flip.fillMode = .forwards
            flip.isRemovedOnCompletion = false
            flip.timingFunction = CAMediaTimingFunction(name: .easeIn)
            face.add(flip, forKey: "flip")
        }
        if case .card = mode, !trackChange, !reduceMotion {
            let s = CABasicAnimation(keyPath: "transform.scale")
            s.fromValue = 1; s.toValue = 0.98
            s.duration = 0.7
            s.fillMode = .forwards
            s.isRemovedOnCompletion = false
            add(s, forKey: "outScale")
        }
        CATransaction.commit()
    }

}

// MARK: - Pause glyph

/// Two short rounded bars: "paused", quietly.
private final class MusicPauseGlyph: CALayer {
    init(height h: CGFloat, color: CGColor, scale: CGFloat) {
        super.init()
        let bw = max(h * 0.30, 1), gap = max(h * 0.28, 1)
        bounds = CGRect(x: 0, y: 0, width: bw * 2 + gap, height: h)
        contentsScale = scale
        for i in 0..<2 {
            let b = CALayer()
            b.backgroundColor = color
            b.cornerRadius = bw * 0.4
            b.frame = CGRect(x: CGFloat(i) * (bw + gap), y: 0, width: bw, height: h)
            b.contentsScale = scale
            addSublayer(b)
        }
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func action(forKey event: String) -> CAAction? { NSNull() }
}
