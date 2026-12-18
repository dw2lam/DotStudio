//  LyricsPreview.swift — a lyrics style drawn in the app's own chrome, always with the built-in
//  demo verse (LyricsDemo): LyricsPreviewView plays it (Settings › Music's preview), LyricsStills
//  are the style tiles' pictures. Neither touches a player, a file or the network.

import SwiftUI
import AppKit
import QuartzCore

extension LyricsStyle {
    /// The second of the demo verse that shows the style best: a line mostly sung, with enough
    /// before it for the styles that pile lines up. The tiles and the Reduce Motion still hold
    /// it; the preview starts from it.
    var tellingMoment: Double {
        switch self {
        case .drift, .stack: return 7.4
        case .lens: return 4.7
        case .terminal, .branch, .web, .constellation: return 10.7
        case .thread, .payments, .walk, .notices: return 17.2
        }
    }
}

/// What the preview draws.
struct LyricsLook: Equatable {
    var style: LyricsStyle
    var colors = LyricsSpec().colors(palette: LyricsDemo.palette)
    var font = LyricsFont.system
    var typeScale: CGFloat = 1
    var icons = true

    func scene(size: CGSize, scale: CGFloat, reduceMotion: Bool) -> LyricScene {
        let m = 0.05 * MusicGeometry.unit(size)
        return LyricScene.make(style, track: LyricsDemo.track, context: LyricSceneContext(
            size: size, safe: CGRect(origin: .zero, size: size).insetBy(dx: m, dy: m), scale: scale,
            colors: colors, font: font, typeScale: typeScale, icons: icons, reduceMotion: reduceMotion,
            seed: LyricsSeed.of(LyricsDemo.title), title: LyricsDemo.title, artist: LyricsDemo.artist))
    }
}

// MARK: - The preview

/// The demo verse in `look`, over nothing (the backdrop is the caller's). Plays at 30 fps only
/// while it's on screen in the active window; `still` holds the style's telling moment instead.
struct LyricsPreviewView: NSViewRepresentable {
    let look: LyricsLook
    var still = false

    func makeNSView(context: Context) -> LyricsPreviewHost { LyricsPreviewHost(look: look, still: still) }
    func updateNSView(_ v: LyricsPreviewHost, context: Context) { v.set(look: look, still: still) }
    static func dismantleNSView(_ v: LyricsPreviewHost, coordinator: ()) { v.stop() }
}

final class LyricsPreviewHost: NSView {
    private var look: LyricsLook
    private var still: Bool
    private var scene: LyricScene?
    /// Holds the playing scene, and fades at the verse's seam.
    private let stage = CALayer()
    /// Seconds into the verse: it only moves while playing, so a pause never skips.
    private var time: Double
    private var link: CADisplayLink?
    private var lastTick: Double?
    private var observers: [NSObjectProtocol] = []

    static let fps: Float = 30

    init(look: LyricsLook, still: Bool) {
        self.look = look
        self.still = still
        time = look.style.tellingMoment
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        stage.actions = ["sublayers": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    deinit { link?.invalidate(); observers.forEach(NotificationCenter.default.removeObserver) }

    /// Playing right now (its display link runs).
    var isPlaying: Bool { link != nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    func set(look l: LyricsLook, still s: Bool) {
        guard l != look || s != still else { return }
        if l.style != look.style || s { time = l.style.tellingMoment }
        look = l
        still = s
        rebuild()
        sync()
    }

    // MARK: Drawing

    override func layout() {
        super.layout()
        if scene?.context.size != bounds.size { rebuild() }
        sync()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rebuild()
    }

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        scene?.root.removeFromSuperlayer()
        scene = nil
        needsDisplay = true
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        let s = look.scene(size: bounds.size, scale: window?.backingScaleFactor ?? 2, reduceMotion: still)
        scene = s
        if still {
            stage.removeFromSuperlayer()     // `draw` paints the one frame
        } else {
            if stage.superlayer == nil { layer?.addSublayer(stage) }
            stage.frame = bounds
            stage.addSublayer(s.root)
        }
        pose()
    }

    private func pose() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scene?.render(at: time)
        // The verse ends and starts over behind a short dip, not a jump cut.
        let seam = min(LyricsEase.ramp(time, from: 0, 0.3), 1 - LyricsEase.ramp(time, from: LyricsDemo.duration - 0.5, 0.5))
        stage.opacity = still ? 1 : Float(seam)
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard still, let scene, let c = NSGraphicsContext.current?.cgContext else { return }
        scene.root.render(in: c)
    }

    // MARK: Playing

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        stopLink()                  // it belongs to the old window's display
        guard window != nil else { return }
        let watch: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didChangeOcclusionStateNotification, window),
            (NSWindow.didBecomeKeyNotification, nil), (NSWindow.didResignKeyNotification, nil),
            (NSWindow.didBecomeMainNotification, nil), (NSWindow.didResignMainNotification, nil),
            (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil),
            (NSView.boundsDidChangeNotification, enclosingScrollView?.contentView),     // scrolled away
        ]
        enclosingScrollView?.contentView.postsBoundsChangedNotifications = true
        for (name, object) in watch where name != NSView.boundsDidChangeNotification || object != nil {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            })
        }
        rebuild()
        sync()
    }

    /// On screen, in the window being used (Settings is a sheet: its parent stays main, also
    /// while the colour panel is open).
    private var shouldPlay: Bool {
        guard !still, scene != nil, let window, NSApp.isActive, !isHiddenOrHasHiddenAncestor else { return false }
        return window.occlusionState.contains(.visible) && !visibleRect.isEmpty
            && (window.isKeyWindow || window.isMainWindow || window.sheetParent?.isMainWindow == true)
    }

    private func sync() {
        guard shouldPlay else { stopLink(); return }
        guard link == nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: Self.fps, preferred: Self.fps)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        lastTick = nil
    }

    func stop() {
        stopLink()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        // (displays slower to honour the range still get at most 30 a second)
        if let last = lastTick, now - last < 0.9 / Double(Self.fps) { return }
        advance(by: lastTick.map { min(now - $0, 0.1) } ?? 0)
        lastTick = now
    }

    /// Move on by `dt` seconds, looping.
    func advance(by dt: Double) {
        time = (time + dt).truncatingRemainder(dividingBy: LyricsDemo.duration)
        pose()
    }
}

// MARK: - The tiles' pictures

/// Each style's telling moment as a picture, in the demo cover's colours on black. Drawn once
/// per launch, one a turn of the run loop, the first time the tiles show.
final class LyricsStills: ObservableObject {
    static let shared = LyricsStills()
    @Published private(set) var images: [LyricsStyle: CGImage] = [:]
    private var loading = false

    /// Laid out at this size and drawn at `scale` pixels a point: a Settings tile on a 2× display.
    private static let size = CGSize(width: 480, height: 300), scale: CGFloat = 0.8

    func load() {
        guard !loading else { return }
        loading = true
        next()
    }

    private func next() {
        guard let style = LyricsStyle.allCases.first(where: { images[$0] == nil }) else { loading = false; return }
        DispatchQueue.main.async { [self] in
            guard let image = Self.draw(LyricsLook(style: style)) else { loading = false; return }
            images[style] = image
            next()
        }
    }

    static func draw(_ look: LyricsLook) -> CGImage? {
        let s = look.scene(size: size, scale: scale, reduceMotion: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.render(at: look.style.tellingMoment)
        CATransaction.commit()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.scaleBy(x: scale, y: scale)
        s.root.render(in: c)
        return c.makeImage()
    }
}
