//  WallpaperHost.swift — one display's live wallpaper on the main thread: its window, its Metal view and
//  the music above it.

import AppKit
import QuartzCore

/// A desktop-level window that never takes focus or clicks.
final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws into its CAMetalLayer from the render thread; AppKit never asks it to draw.
final class WallpaperMetalView: NSView {
    let metalLayer = CAMetalLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override var isOpaque: Bool { true }
}

/// The window and Metal layer for one display (main thread). The render thread owns
/// the drawing into `metalLayer`; this side only places the window and sizes things.
final class WallpaperHost {
    let displayID: CGDirectDisplayID
    /// The display's stable identity (DisplayIdentity.key): which of its own styles it plays.
    var key: String?
    let token: UInt64
    let device: MTLDevice
    let window: WallpaperWindow
    let view: WallpaperMetalView
    let metalLayer: CAMetalLayer
    /// The window's content: the Metal view, plus the music overlay above it while shown.
    private let container: NSView
    private var overlay: MusicOverlayView?
    var showsLyrics: Bool { overlay?.overlay.mode == .lyrics }
    private var overlayRemovalPending = false

    init(screen: NSScreen, displayID: CGDirectDisplayID, device: MTLDevice, token: UInt64) {
        self.displayID = displayID
        self.device = device
        self.token = token

        let v = WallpaperMetalView(frame: CGRect(origin: .zero, size: screen.frame.size))
        v.autoresizingMask = [.width, .height]
        let layer = v.metalLayer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)   // as MTKView tagged it
        layer.framebufferOnly = true              // never read back: the cheapest drawables
        layer.isOpaque = true
        layer.displaySyncEnabled = true           // present on vsync, no tearing
        layer.presentsWithTransaction = false     // present straight from the render thread
        // Leak-guard learned in the saver: cap the drawable pool (it otherwise grows).
        // 3 = one on screen + the renderer's two in flight.
        layer.maximumDrawableCount = 3
        layer.allowsNextDrawableTimeout = true
        view = v
        metalLayer = layer

        let w = WallpaperWindow(contentRect: screen.frame, styleMask: [.borderless],
                                backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        w.ignoresMouseEvents = true
        w.isOpaque = true
        w.backgroundColor = .black
        w.hasShadow = false
        w.canHide = false                 // ⌘H hides DotStudio's windows, not the desktop
        w.hidesOnDeactivate = false
        w.isExcludedFromWindowsMenu = true
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.animationBehavior = .none
        w.tabbingMode = .disallowed
        w.title = "DotStudio Wallpaper"
        let c = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        c.wantsLayer = true
        c.autoresizingMask = [.width, .height]
        c.addSubview(v)
        container = c
        w.contentView = c
        w.setFrame(screen.frame, display: false)
        window = w

        // Ordered in transparent; the first frame fades it in over the system wallpaper,
        // so it never pops in or flashes black.
        w.alphaValue = 0
        w.orderFront(nil)
    }

    /// The display's refresh rate (120 on ProMotion, 60 on most externals).
    var refreshRate: Double {
        Double((window.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60)
    }

    func follow(_ screen: NSScreen) {
        if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
        overlay?.overlay.safeInsets = Self.insets(screen)
    }

    /// Show what's playing above the Metal view (`.hidden` removes the overlay entirely).
    /// The wallpaper's overlay has no ambient motion: no equalizer bounce, no gliding bar,
    /// so WindowServer recomposites it once a second at most.
    /// `canvas`: this display's part of lyrics that span.
    func setMusic(mode: MusicOverlayLayer.Mode, canvas: LyricsCanvas?, music: MusicSnapshot, settings: MusicSpec, animated: Bool) {
        if mode == .hidden {
            guard let ov = overlay else { return }
            if animated, ov.overlay.isShowing {
                // Let it fade out (in step with the backdrop), then drop the view.
                ov.overlay.update(mode: .hidden, music: music, settings: settings, animated: true)
                overlayRemovalPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + MusicOverlayLayer.fullFadeSeconds + 0.2) { [weak self, weak ov] in
                    guard let self else { return }
                    self.overlayRemovalPending = false
                    guard let ov, self.overlay === ov, !ov.overlay.isShowing else { return }
                    ov.removeFromSuperview()
                    self.overlay = nil
                }
            } else if !overlayRemovalPending {
                ov.removeFromSuperview()
                overlay = nil
            }
            return
        }
        let existed = overlay != nil
        let ov: MusicOverlayView
        if let o = overlay {
            ov = o
        } else {
            ov = MusicOverlayView(frame: container.bounds)
            ov.overlay.ambientMotion = false
            // Under other windows its lyrics rest (the occlusion observer has them caught up).
            ov.isCovered = { [weak window] in window.map { $0.isVisible && !$0.occlusionState.contains(.visible) } ?? false }
            if let screen = window.screen { ov.overlay.safeInsets = Self.insets(screen) }
            container.addSubview(ov, positioned: .above, relativeTo: view)
            overlay = ov
        }
        ov.overlay.lyricsCanvas = canvas
        ov.overlay.update(mode: mode, music: music, settings: settings, animated: animated && existed)
    }

    /// The menu bar and Dock, as insets from the screen edges (points).
    private static func insets(_ screen: NSScreen) -> MusicOverlayLayer.Insets {
        let f = screen.frame, v = screen.visibleFrame
        return MusicOverlayLayer.Insets(top: max(f.maxY - v.maxY, 0), left: max(v.minX - f.minX, 0),
                                        bottom: max(v.minY - f.minY, 0), right: max(f.maxX - v.maxX, 0))
    }

    /// Drawable = display points × Quality's pixel density × `scale` (WallpaperBudget.renderScale:
    /// 0.6 for Efficient on battery), then the style's soft hint and the pixel cap (`style`;
    /// WallpaperBudget.drawable); the compositor upscales it.
    /// Also sets the layer's upscale filter (a compositing property, owned here).
    func surfaceConfig(quality: WallpaperSettings.Quality, scale: CGFloat = 1,
                       style: RenderScale.Style = .native) -> WallpaperSurfaceConfig {
        let backing = window.screen?.backingScaleFactor ?? window.backingScaleFactor
        let d = WallpaperBudget.drawable(points: window.frame.size, backing: backing, quality: quality,
                                         budget: scale, style: style)
        if metalLayer.magnificationFilter != d.filter { metalLayer.magnificationFilter = d.filter }
        return WallpaperSurfaceConfig(drawableSize: d.size, refreshRate: refreshRate)
    }

    func fadeIn() {
        guard window.alphaValue < 1 else { return }
        let w = window
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            w.animator().alphaValue = 1
        }
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}
