//  SetupCoachOverlay.swift — the setup coach's window (SetupCoach.swift): a transparent panel
//  above System Settings that can't be clicked. SetupCoachViews.swift draws what's in it.

import AppKit
import SwiftUI

// MARK: - The overlay window

/// Above System Settings, never in the way: transparent, click-through, never key or main,
/// never activates DotStudio, on every Space, out of the window cycle.
final class CoachOverlayWindow: NSPanel {
    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        title = "DotStudio Setup Coach"
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The overlay's hosting view: no hit-testing at all, so nothing in it can catch a click even
/// if the window ever stopped ignoring mouse events.
final class CoachHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override var acceptsFirstResponder: Bool { false }
}

/// What the overlay draws (view space: top-left of the overlay's screen, points).
final class CoachOverlayModel: ObservableObject {
    @Published var ring: CGRect?
    @Published var kind: CoachTargetKind = .control
    @Published var callout = ""
    @Published var step = 1
    @Published var celebrate = false
}

@MainActor
final class CoachOverlay {
    private let window = CoachOverlayWindow()
    private let model = CoachOverlayModel()
    private var screenAX: CGRect?

    init() {
        let host = CoachHostingView(rootView: CoachMarkView(model: model).adaptiveLayout())
        host.sizingOptions = []
        window.contentView = host
    }

    /// Shows the ring around `ringAX` (AX global) on the screen that holds it.
    func show(ringAX: CGRect, kind: CoachTargetKind, callout: String, step: Int, celebrate: Bool) {
        let screens = NSScreen.screens
        guard let main = screens.first else { hide(); return }
        let mainH = main.frame.height
        let center = CGPoint(x: ringAX.midX, y: ringAX.midY)
        let best = screens.first { CoachGeometry.flip($0.frame, mainHeight: mainH).contains(center) }
            ?? screens.max { a, b in
                let fa = CoachGeometry.flip(a.frame, mainHeight: mainH).intersection(ringAX)
                let fb = CoachGeometry.flip(b.frame, mainHeight: mainH).intersection(ringAX)
                return (fa.isNull ? 0 : fa.width * fa.height) < (fb.isNull ? 0 : fb.width * fb.height)
            }
        guard let screen = best else { hide(); return }
        let ax = CoachGeometry.flip(screen.frame, mainHeight: mainH)
        if screenAX != ax || !window.isVisible {
            screenAX = ax
            window.setFrame(screen.frame, display: false)
        }
        let local = ringAX.offsetBy(dx: -ax.minX, dy: -ax.minY)
        if model.ring != local { model.ring = local }
        if model.kind != kind { model.kind = kind }
        if model.callout != callout { model.callout = callout }
        if model.step != step { model.step = step }
        if model.celebrate != celebrate { model.celebrate = celebrate }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func hide() {
        model.ring = nil
        if window.isVisible { window.orderOut(nil) }
    }

    func close() {
        hide()
        window.close()
    }
}
