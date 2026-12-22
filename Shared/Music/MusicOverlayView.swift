//  MusicOverlayView.swift — an AppKit host for MusicOverlayLayer: put it above a Metal
//  view (same frame, autoresizing) and it keeps the layer's size and scale in step with the
//  window (and, filling a notched display, tells it where the camera housing is). Clicks
//  pass straight through.

import AppKit

final class MusicOverlayView: NSView {
    let overlay = MusicOverlayLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Layer-hosting: AppKit never draws into or rearranges the overlay's sublayers.
        layer = overlay
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        autoresizingMask = [.width, .height]
        overlay.frame = bounds
        overlay.framesChanged = { [weak self] in self?.syncFrames() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.frame = bounds
        CATransaction.commit()
        syncNotch()
        overlay.setNeedsLayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncScale()
        stopFrames()                // the link belongs to the old window's display
        syncFrames()
    }

    // MARK: Lyrics' frames

    /// Lyrics move every refresh, whatever the Metal view behind them does (black behind them
    /// holds one frame). The view's own display link drives them — at most 60 a second, 30 on the
    /// live wallpaper — only while a song with lyrics plays in a window.
    private var link: CADisplayLink?
    /// Where the link never fires (a host with no screen of its own), a timer does.
    private var timer: Timer?
    private var linkStarted = 0.0, linkFired = false, linkLast = 0.0
    /// Lyrics' own limit (the app's lyrics windows); nil = 60, or 30 on the live wallpaper.
    var maxFrameRate: Float? { didSet { if maxFrameRate != oldValue { stopFrames(); syncFrames() } } }
    /// The timer also takes over from a link that fired and then went quiet (over the lock
    /// screen). Elsewhere a quiet link means nobody can see the view.
    var timerBacksLink = false
    /// The app's lyrics windows: whether nothing of this can be seen. (The link keeps firing under
    /// other windows.) The words then stop, once it has lasted a moment: a Space switch reports it
    /// mid-swipe too. The next `update` in sight poses them for the present and starts them again.
    var isCovered: (() -> Bool)?
    static let coverGrace = 1.5
    private var coveredSince: Double?
    private var frameRate: Float { maxFrameRate ?? (overlay.ambientMotion ? 60 : 30) }

    private var rests: Bool {
        guard isCovered?() == true else { coveredSince = nil; return false }
        let now = CACurrentMediaTime(), since = coveredSince ?? now
        coveredSince = since
        return now - since > Self.coverGrace
    }

    /// Tools: frames are being drawn.
    var isAnimating: Bool { link != nil || timer != nil }

    private func syncFrames() {
        guard overlay.wantsFrames, window != nil, !rests else { stopFrames(); return }
        if link == nil {
            let fps = frameRate
            let l = displayLink(target: self, selector: #selector(linkFrame))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: fps / 2, maximum: fps, preferred: fps)
            l.add(to: .main, forMode: .common)
            link = l
            linkStarted = CACurrentMediaTime()
            linkFired = false
        } else if !linkFired || timerBacksLink, timer == nil,
                  CACurrentMediaTime() - (linkFired ? linkLast : linkStarted) > 0.7 {
            let t = Timer(timeInterval: 1 / Double(frameRate), repeats: true) { [weak self] _ in self?.frame() }
            t.tolerance = 0.002
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func stopFrames() {
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
    }

    private func frame(now: Date = Date()) {
        if rests { stopFrames() } else { overlay.lyricsFrame(now: now) }
    }

    @objc private func linkFrame(_ l: CADisplayLink) {
        linkFired = true
        linkLast = CACurrentMediaTime()
        if timer != nil { timer?.invalidate(); timer = nil }
        // Posed for when this frame reaches the glass.
        frame(now: Date(timeIntervalSinceNow: max(l.targetTimestamp - CACurrentMediaTime(), 0)))
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncScale()
    }

    private func syncScale() {
        syncNotch()
        let s = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard overlay.contentsScale != s else { return }
        overlay.contentsScale = s
        overlay.setNeedsLayout()
    }

    /// A notched built-in display's camera band, when this view fills that screen (the saver,
    /// the full-screen Preview, the wallpaper) — not in a window or a small preview of it.
    private func syncNotch() {
        var n: CGFloat = 0
        if let w = window, let screen = w.screen {
            let f = w.convertToScreen(convert(bounds, to: nil))
            if abs(f.width - screen.frame.width) < 1, abs(f.height - screen.frame.height) < 1 {
                n = max(screen.safeAreaInsets.top, 0)
            }
        }
        if overlay.notch != n { overlay.notch = n }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        syncNotch()
    }
}
