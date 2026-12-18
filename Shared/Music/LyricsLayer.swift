//  LyricsLayer.swift — hosts the lyrics style on screen inside MusicOverlayLayer: builds the
//  scene for the song, the screen and the settings, poses it at the song's time, and cross-fades
//  when any of them changes. Before the first line (and while lyrics are looked up) it shows the
//  song's title and artist. Main thread only.

import AppKit
import QuartzCore

final class LyricsLayer: CALayer {
    struct Key: Equatable {
        var song: String
        var style: LyricsStyle
        var context: LyricSceneContext
        /// nil while they're being looked up.
        var track: LyricsTrack?
    }

    private var key: Key?
    private var scene: LyricScene?
    private var intro: CALayer?
    /// The whole arrangement: cross-faded as one.
    private var content: CALayer?
    private var state: MusicState?
    private var lastT = Double.nan

    static let fadeSeconds = 0.6
    /// The title leaves this long before the first word.
    private static let introLead = 0.9

    override init() { super.init() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    override func action(forKey event: String) -> CAAction? { NSNull() }

    var isShowing: Bool { content != nil }
    /// Words move: the host should call `frame(now:)` every refresh.
    var wantsFrames: Bool { content != nil && state?.isPlaying == true }

    func show(_ k: Key, state: MusicState, now: Date, animated: Bool) {
        self.state = state
        if k != key {
            let old = content
            key = k
            lastT = .nan
            let c = CALayer()
            c.frame = CGRect(origin: .zero, size: k.context.size)
            let intro = Self.intro(k.context)
            c.addSublayer(intro)
            self.intro = intro
            scene = k.track.map { LyricScene.make(k.style, track: $0, context: k.context) }
            if let s = scene { c.addSublayer(s.root) }
            addSublayer(c)
            content = c
            if animated { Self.fade(c, in: true) }
            if let old { if animated { Self.fade(old, in: false) } else { old.removeFromSuperlayer() } }
        }
        frame(now: now)
    }

    func hide(animated: Bool) {
        guard let old = content else { return }
        key = nil; scene = nil; intro = nil; content = nil; state = nil
        if animated { Self.fade(old, in: false) } else { old.removeFromSuperlayer() }
    }

    /// Pose the scene for the song's time at `now`.
    func frame(now: Date) {
        guard let state, let key else { return }
        render(at: state.elapsed(at: now) + (state.lyricsOffset ?? 0), key: key)
    }

    private func render(at t: Double, key: Key) {
        guard t != lastT else { return }
        lastT = t
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let first = key.track?.lines.first?.start ?? .infinity
        // No time for a title when the words come at once.
        let o = first < 2 ? 0 : 1 - LyricsEase.smooth(LyricsEase.ramp(t, from: first - Self.introLead, 0.6))
        if let intro, Double(intro.opacity) != o { intro.opacity = Float(o); intro.isHidden = o <= 0 }
        scene?.render(at: t)
    }

    private static func fade(_ l: CALayer, in appearing: Bool) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = appearing ? 0 : (l.presentation()?.opacity ?? 1)
        a.toValue = appearing ? 1 : 0
        a.duration = fadeSeconds
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        l.opacity = appearing ? 1 : 0
        CATransaction.begin()
        if !appearing { CATransaction.setCompletionBlock { l.removeFromSuperlayer() } }
        l.add(a, forKey: "fade")
        CATransaction.commit()
    }

    /// The song's title and artist, centred.
    private static func intro(_ c: LyricSceneContext) -> CALayer {
        let box = CALayer()
        box.frame = CGRect(origin: .zero, size: c.size)
        func line(_ s: String, size: CGFloat, weight: NSFont.Weight, color: RGBA, y: CGFloat) {
            guard !s.isEmpty else { return }
            let o = LyricsText.outline(s, font: LyricsText.font(c.font, size: size, weight: weight))
            let l = LyricsText.layer(o, color: color, scale: c.scale)
            let k = min(1, c.safe.width * 0.86 / max(o.width, 1))
            l.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            l.position = CGPoint(x: c.safe.midX, y: y)
            box.addSublayer(l)
        }
        let u = c.unit
        line(c.title, size: 0.062 * u, weight: .semibold, color: c.colors.text, y: c.safe.midY + 0.028 * u)
        line(c.artist, size: 0.032 * u, weight: .regular, color: c.colors.secondary, y: c.safe.midY - 0.040 * u)
        return box
    }
}
