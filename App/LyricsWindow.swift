//  LyricsWindow.swift — one display's lyrics window, of any of the three kinds (LyricsWindows.swift): how
//  it's set up, where it sits, the shadow and the backdrop, and its fades.

import AppKit
import QuartzCore

final class LyricsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Where it's put, not where AppKit would move it (below the menu bar).
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class LyricsWindow {
    static let fadeSeconds = 0.6

    let mode: LyricsWindowsPolicy.Mode
    let panel: LyricsPanel
    let view: MusicOverlayView
    /// Lock screen: holds the words' view, clipped to `lockStage`.
    let stage: NSView
    /// Around it: casts the wide shadow, which a clipping view can't.
    let shaded: NSView
    let ground = LyricsGround()
    private var space: LockScreenSpace?

    init(mode: LyricsWindowsPolicy.Mode, screen: NSScreen, space: LockScreenSpace?) {
        self.mode = mode
        self.space = space
        let frame = Self.frame(mode, screen)
        let w = LyricsPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // On every Space; floating, over full-screen apps too (Mission Control hides a transient window).
        w.collectionBehavior = mode == .desktop ? [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            : [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary, mode == .floating ? .transient : .stationary]
        w.ignoresMouseEvents = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isFloatingPanel = mode != .desktop
        // Desktop: just over the live wallpaper, below the desktop's icons. Else above normal
        // windows, below the Dock and the menu bar.
        w.level = mode == .desktop ? Self.desktopLevel : .floating
        w.becomesKeyOnlyIfNeeded = true
        w.hidesOnDeactivate = false
        w.canHide = false
        w.isExcludedFromWindowsMenu = true
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.animationBehavior = .none
        w.tabbingMode = .disallowed
        w.title = "DotStudio Lyrics"
        w.alphaValue = 0

        let box = NSView(frame: CGRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        let host = NSView(frame: box.bounds)
        host.autoresizingMask = [.width, .height]
        host.layer = mode == .floating ? Self.scrim() : ground      // layer-hosting: it fills the view
        host.wantsLayer = true
        if mode == .lockScreen { ground.letThrough() }
        box.addSubview(host)
        let v = MusicOverlayView(frame: box.bounds)
        v.overlay.ambientMotion = false
        v.overlay.overDesktop = true
        v.overlay.drawsGround = false
        // The lock screen hides the display link's window from AppKit at times.
        v.timerBacksLink = mode == .lockScreen
        // (Over the lock screen a window is reported covered though it shows.)
        if mode != .lockScreen {
            v.isCovered = { [weak w] in w.map { $0.isVisible && !$0.occlusionState.contains(.visible) } ?? false }
        }
        let clip = NSView(frame: box.bounds)
        clip.wantsLayer = true
        clip.layer?.masksToBounds = mode == .lockScreen
        clip.addSubview(v)
        let around = NSView(frame: box.bounds)
        around.autoresizingMask = [.width, .height]
        around.wantsLayer = true
        around.addSubview(clip)
        box.addSubview(around)
        w.contentView = box
        w.setFrame(frame, display: false)
        panel = w
        view = v
        stage = clip
        shaded = around
        shade(true)
        place(screen)
    }

    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

    /// The words' own soft shadow: what they're read by over a desktop or the lock screen's
    /// picture. Off with a backdrop behind them.
    private var isShaded = false
    private func shade(_ on: Bool) {
        guard on != isShaded else { return }
        isShaded = on
        let h = panel.frame.height
        // Floating, whatever is under the words has to give way to them; a wallpaper asks for less.
        let k: CGFloat = mode == .floating ? 1 : Self.quiet
        Self.shade(view.overlay, Self.edge, height: h)
        view.overlay.shadowOpacity = on ? Float(k) * Self.shadeOpacity : 0
        let wide = NSShadow()               // the same, round the whole of it, by AppKit's own route
        wide.shadowColor = NSColor(white: 0, alpha: k * CGFloat(Self.shadeOpacity))
        wide.shadowBlurRadius = Self.halo * h
        wide.shadowOffset = .zero
        shaded.shadow = on ? wide : nil
    }

    static func frame(_ mode: LyricsWindowsPolicy.Mode, _ s: NSScreen) -> CGRect {
        mode == .floating ? clearFrame(s) : s.frame
    }

    private static func clearFrame(_ s: NSScreen) -> CGRect {
        LyricsWindowsPolicy.floatingFrame(screen: s.frame, visible: s.visibleFrame, notch: max(s.safeAreaInsets.top, 0))
    }

    /// Follow the display: moved, resized, the Dock elsewhere.
    func place(_ screen: NSScreen) {
        let f = Self.frame(mode, screen)
        if panel.frame != f { panel.setFrame(f, display: false) }
        let all = CGRect(origin: .zero, size: f.size)
        let s = mode == .lockScreen ? LyricsWindowsPolicy.lockStage(f.size) : all
        if stage.frame != s { stage.frame = s }
        // The whole window's size whatever the stage shows of it: type and layout go by it.
        let v = all.offsetBy(dx: -s.minX, dy: -s.minY)
        if view.frame != v { view.frame = v }
        switch mode {
        case .lockScreen: view.overlay.safeInsets = LyricsWindowsPolicy.lockInsets(height: f.height)
        case .desktop:
            let c = Self.clearFrame(screen)
            view.overlay.safeInsets = .init(top: f.maxY - c.maxY, left: c.minX - f.minX, bottom: c.minY - f.minY, right: f.maxX - c.maxX)
        case .floating: break
        }
    }

    /// `canvas`: this display's part of lyrics that span (nil: all of them are here).
    func update(_ music: MusicSnapshot, settings: MusicSpec, canvas: LyricsCanvas? = nil, fps: Float, animated: Bool) {
        if view.maxFrameRate != fps { view.maxFrameRate = fps }
        let l = settings.lyricsSettings, behind = LyricsWindowsPolicy.ground(mode, l)
        ground.span = canvas
        view.overlay.lyricsCanvas = canvas
        ground.set(behind, art: music.artwork, animated: animated)
        shade(behind == .none)
        view.overlay.overDesktop = !LyricsWindowsPolicy.fillsScreen(mode, l)
        view.overlay.update(mode: .lyrics, music: music, settings: settings, animated: animated)
    }

    func open() {
        panel.orderFrontRegardless()        // never activates; still invisible
        space?.take(panel)
        fade(to: 1) {}
    }

    func close(fading: Bool, _ done: @escaping () -> Void = {}) {
        guard fading, panel.isVisible else { remove(); done(); return }
        fade(to: 0) { [self] in remove(); done() }
    }

    private func remove() {
        panel.orderOut(nil)
        panel.contentView = nil             // the frame driver stops with its window
        panel.close()
        space = nil
    }

    private func fade(to a: CGFloat, _ done: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = Self.fadeSeconds
            c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = a
        }, completionHandler: done)
    }

    /// The soft dark edge around whatever is drawn, words and cards alike, and nothing elsewhere:
    /// a close one that outlines the letters and a wide one that beds the line. Radii are shares of
    /// the window's height. (White type on a white page reads at over 4.5:1 — the selftest.)
    static let edge: CGFloat = 0.003, halo: CGFloat = 0.012, shadeOpacity: Float = 1
    /// Its strength on the desktop and the lock screen.
    static let quiet: CGFloat = 0.42

    static func shade(_ l: CALayer, _ radius: CGFloat, height: CGFloat) {
        l.shadowColor = CGColor(gray: 0, alpha: 1)
        l.shadowOpacity = shadeOpacity
        l.shadowRadius = radius * height
        l.shadowOffset = .zero
    }

    // MARK: Backdrops — still pictures: nothing to redraw as the words move.

    static let scrimOpacity = 0.10

    /// Black, even across the middle and feathered to nothing at the window's edges.
    private static func scrim() -> CALayer {
        let l = CALayer()
        l.contents = scrimImage
        l.contentsGravity = .resize
        l.magnificationFilter = .linear
        return l
    }

    static let scrimImage: CGImage? = {
        let w = 160, h = 100, feather = 30.0
        var px = [UInt8](repeating: 0, count: w * h * 4)
        func edge(_ i: Int, _ n: Int) -> Double { LyricsEase.smooth(Double(min(i, n - 1 - i)) / feather) }
        for y in 0..<h {
            for x in 0..<w { px[(y * w + x) * 4 + 3] = UInt8((edge(x, w) * edge(y, h) * scrimOpacity * 255).rounded()) }
        }
        return CGDataProvider(data: Data(px) as CFData).flatMap {
            CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }()
}
