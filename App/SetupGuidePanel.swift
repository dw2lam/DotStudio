//  SetupGuidePanel.swift — the setup guide's floating panel (SetupGuide.swift): opens beside
//  System Settings and stays in front of it. SetupGuideChecklist.swift lays out what's in it.

import SwiftUI
import AppKit

// MARK: - The floating guide panel

/// The guide panel's root: publishes \.console from the saved appearance (Appearance.effective,
/// as ContentView) and tells the panel when it changes, so an open guide follows Settings ›
/// General › Appearance.
private struct SetupGuidePanelAppearance<Content: View>: View {
    @AppStorage(Appearance.key) private var appearance: Appearance = Appearance.defaultChoice
    var onConsole: (Bool) -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        let console = Appearance.effective(saved: appearance) == .console
        content()
            .environment(\.console, console)
            .onChange(of: console) { _, on in onConsole(on) }
    }
}

extension Appearance {
    /// The saved choice (Settings › General › Appearance), read outside a view.
    static var saved: Appearance {
        UserDefaults.standard.string(forKey: key).flatMap(Appearance.init) ?? Appearance.defaultChoice
    }
}

/// Help ▸ Set Up Screensaver…, the Screensaver card's "Show Me How" and Settings › General's
/// "Run Setup Again": the guide in a small panel that floats, so it stays visible beside
/// System Settings while the user follows it.
@MainActor
final class SetupGuidePanel: NSObject, NSWindowDelegate {
    static let shared = SetupGuidePanel()
    private weak var model: AppModel?
    private var panel: NSPanel?

    /// The panel's content size at the default text size (it grows with the text).
    static let size = CGSize(width: 420, height: 820)

    func attach(model: AppModel) { self.model = model }

    /// - display: a display key (a new display's "Set Up", Settings › Displays): the panel opens
    ///   on that display, where System Settings will open beside it.
    func show(model: AppModel? = nil, on display: String? = nil) {
        guard !OffscreenCapture.isActive else { return }
        if let model { self.model = model }
        guard let model = self.model else { return }
        let target = display.flatMap { key in NSScreen.screens.first { DisplayIdentity.key($0) == key } }
        if let panel {
            if let target { move(panel, to: target) }
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let guide = SetupGuideModel.shared
        guide.onStatusChange = { [weak model] _ in model?.refreshSetupStatus() }
        // Its own root (not under ContentView): it reads Settings › General › Appearance itself,
        // and follows a change while it's open.
        let root = SetupGuidePanelAppearance(onConsole: { [weak self] in self?.paintChrome(console: $0) }) {
            SetupGuidePanelView(guide: guide,
                                onOpenSettings: { [weak self] in self?.moveBesideSettings() },
                                onDone: { [weak self] in self?.close() })
        }
            .environmentObject(model)
            .adaptiveLayout()
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow],
                        backing: .buffered, defer: false)
        p.title = "Set Up Screensaver"
        p.isFloatingPanel = true            // stays above System Settings while the user follows it
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        p.contentViewController = NSHostingController(rootView: root)
        if Appearance.effective(saved: Appearance.saved) == .console { paintChrome(console: true, panel: p) }
        p.setContentSize(Self.size)
        p.contentMinSize = CGSize(width: 400, height: 560)
        p.delegate = self
        p.center()
        // Small displays: never taller than the visible area (the guide scrolls inside), so
        // Done at its foot stays reachable.
        if let vf = (p.screen ?? NSScreen.main)?.visibleFrame {
            p.setFrame(clamped(p.frame, in: vf, minimum: minimumFrameSize(p)), display: false)
        }
        if let target { move(p, to: target) }
        panel = p
        let coach = SetupCoach.shared
        coach.log = { [weak model] in model?.store.debug("coach", $0) }
        coach.install = { [weak model] in model?.installScreensaver() }
        coach.onSettingsFrame = { [weak self] in self?.dock(besideSettingsAX: $0) }
        // A target under this panel shows the picture instead of a ring nobody can click.
        coach.panelFrame = { [weak self] in
            guard let p = self?.panel, p.isVisible, !p.isMiniaturized else { return nil }
            return p.frame
        }
        docked = false
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var docked = false

    /// Centre the panel on another display (clamped to its visible area).
    private func move(_ p: NSPanel, to screen: NSScreen) {
        let vf = screen.visibleFrame
        var f = p.frame
        f.origin = CGPoint(x: vf.midX - f.width / 2, y: vf.midY - f.height / 2)
        p.setFrame(clamped(f, in: vf, minimum: minimumFrameSize(p)), display: false)
    }

    /// Console: the title bar in the panel colour, so it reads as one surface with the content
    /// (Classic: the stock title bar and window colour).
    private func paintChrome(console: Bool, panel: NSPanel? = nil) {
        guard let p = panel ?? self.panel else { return }
        p.titlebarAppearsTransparent = console
        p.backgroundColor = console ? NSColor(ConsoleInk.panel) : .windowBackgroundColor
    }

    /// The smallest the panel's frame gets (its content minimum plus the title bar).
    private func minimumFrameSize(_ panel: NSPanel) -> CGSize {
        panel.frameRect(forContentRect: CGRect(origin: .zero, size: panel.contentMinSize)).size
    }

    /// Never taller than the screen's visible area (the content scrolls inside); on screen.
    private func clamped(_ f: CGRect, in vf: CGRect, minimum: CGSize) -> CGRect {
        var f = f
        f.size.height = max(min(f.height, vf.height), min(minimum.height, vf.height))
        f.size.width = min(f.width, vf.width)
        f.origin.x = min(max(f.minX, vf.minX), vf.maxX - f.width)
        f.origin.y = min(max(f.minY, vf.minY), vf.maxY - f.height)
        return f
    }

    /// The coach found the Settings window (AX global frame): put the guide beside it so it
    /// never covers what the user has to click ("Screen Saver…" and Done are on the window's
    /// right). Tries its current width right then left of the window, then its narrowest width,
    /// and with no room either side, the screen's LEFT edge (over the sidebar, away from those
    /// buttons). Always within the screen's visible height. After the first time, only when the
    /// two overlap — a guide the user moved stays put.
    private func dock(besideSettingsAX ax: CGRect) {
        guard let panel, let main = NSScreen.screens.first else { return }
        let s = CoachGeometry.flip(ax, mainHeight: main.frame.height)
        if docked && !panel.frame.intersects(s) { return }
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: s.midX, y: s.midY)) } ?? panel.screen ?? main
        let vf = screen.visibleFrame
        let minimum = minimumFrameSize(panel)
        let gap = Space.s
        var f = panel.frame
        var placed = false
        for width in [f.width, minimum.width] where !placed {
            if s.maxX + gap + width <= vf.maxX {
                f.size.width = width; f.origin.x = s.maxX + gap; placed = true
            } else if s.minX - gap - width >= vf.minX {
                f.size.width = width; f.origin.x = s.minX - gap - width; placed = true
            }
        }
        if !placed {
            f.size.width = minimum.width
            f.origin.x = vf.minX
        }
        // Top aligned with the Settings window, clamped to the visible area.
        f.origin.y = s.maxY - f.height
        f = clamped(f, in: vf, minimum: minimum)
        docked = true
        guard !f.equalTo(panel.frame) else { return }
        if Motion.reduceMotion { panel.setFrame(f, display: true) } else { panel.animator().setFrame(f, display: true) }
    }

    /// "Open System Settings" without the coach: System Settings opens near the middle of the
    /// screen, its buttons on the right — park the guide, narrowest, at the left edge.
    private func moveBesideSettings() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let minimum = minimumFrameSize(panel)
        var f = panel.frame
        f.size.width = minimum.width
        f.origin = CGPoint(x: vf.minX + Space.s, y: vf.maxY - f.height - Space.s)
        f = clamped(f, in: vf, minimum: minimum)
        if Motion.reduceMotion { panel.setFrame(f, display: true) } else { panel.animator().setFrame(f, display: true) }
    }

    func close() {
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        // The coach reads System Settings only while this guide is open.
        SetupCoach.shared.stop()
        SetupGuideModel.shared.commit()
        panel?.contentViewController = nil
        panel = nil
        model?.refreshSetupStatus()
    }
}
