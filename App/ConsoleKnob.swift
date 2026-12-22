//  ConsoleKnob.swift — the Console appearance's knob: a rotary dial that is a real slider
//  (turned by drag, scroll, keys or a typed value), and the AppKit view that gives it the
//  mouse inside a list. What's being turned shows through ConsoleTouch (Console.swift).

import SwiftUI
import AppKit

// MARK: - Knob

/// A rotary knob that is a slider (a hardware encoder): 270° of travel printed as a scale of
/// 11 tick dots (those the value has passed darken), a coloured dot at the default, a
/// keycap-like cap — its colour, a lit top edge and a skirt under it, as the Stitch keys —
/// with a pointer line; the value in mono above (click to type an exact value) and the
/// legend in mono caps below.
///
/// Turn it by dragging up/down (the full range in 180 pt; ⌥ for a tenth of that, which can be
/// pressed or let go mid-drag), by scrolling over it, or with the arrow keys once focused
/// (⌥ fine). Double-click, ⌫ or VoiceOver's "Reset to default" action resets it.
///
/// The trackpad ticks (`.alignment`) each time the value crosses a twelfth of its range, like
/// an encoder's detents. The default has a detent of its own: a drag or a trackpad swipe
/// settles into it and has to push through to leave; a discrete step (arrow key, VoiceOver, a
/// mouse-wheel notch) is never held there, but one that would jump over the default stops on
/// it once. Typed values and resets are exact. The trackpad gives a firmer tick
/// (`.levelChange`) as the value lands on the default or a fast turn passes it, never while
/// it sits there.
struct ConsoleKnob: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    let defaultValue: Double
    /// Index into ConsoleInk.knobs.
    let colorIndex: Int
    let format: (Double) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    /// The dial's square (scale, cap and pointer): 64 pt at the default text size.
    @ScaledLength(relativeTo: .body) private var size: CGFloat = 64
    @ScaledLength(relativeTo: .callout) private var fieldWidth: CGFloat = 110
    /// The hand is on the knob (the mouse is down on it). Set by the dial's AppKit mouse
    /// catcher (KnobScroll), not a SwiftUI gesture — see its hitTest.
    @State private var dragging = false
    /// A drag's running value before the detent and the step, so slow and ⌥-fine moves add up.
    @State private var dragRaw: Double?
    /// A trackpad swipe's running value since it began over the knob (momentum included).
    @State private var swipeRaw: Double?
    @State private var hovering = false
    @State private var editing = false
    @State private var typed = ""
    @FocusState private var focused: Bool

    private var cap: Int { colorIndex % ConsoleInk.knobs.count }
    private var color: Color { ConsoleInk.knobs[cap] }
    private var isWhite: Bool { cap == 2 }
    private var span: Double { max(range.upperBound - range.lowerBound, 1e-9) }
    private var fraction: Double { min(max((value - range.lowerBound) / span, 0), 1) }
    private static let sweep = 270.0
    /// The printed scale's dots, start to end.
    private static let ticks = 11
    /// Haptic detents per full turn (one each twelfth of the range).
    private static let detents = 12.0

    var body: some View {
        VStack(spacing: Space.xxs) {
            readout

            dial
                .frame(width: size, height: size)
                .contentShape(Circle())
                // Drag, click, double-click and scroll: an AppKit view over the dial takes the
                // left mouse and scrolls itself (in a List, SwiftUI's gestures lose the mouse
                // to the row's reorder drag).
                .overlay(KnobScroll(enabled: isEnabled, engaged: dragging, turn: scrolled).accessibilityHidden(true))
                .onHover { hovering = $0 }
                .sliderKeys(label: label, value: format(value), defaultValue: format(defaultValue), focused: $focused,
                            nudge: nudge, reset: reset)
                .help("\(label) — drag up or down, scroll, or use the arrow keys (⌥ for fine). Double-click or ⌫ to reset.")

            // The legend gets the knob's whole column and wraps onto a second line at a space
            // (CURTAIN HEIGHT), at the user's text size — never shrunk below it. Its longest
            // word sets the knob's minimum width, so a word is never split: the dial grid
            // (ConsoleDialGrid) takes fewer columns rather than break BRIGHTNESS or MISREGISTRATION.
            ZStack {
                Text(longestWord).textRole(.legend).fixedSize().hidden().accessibilityHidden(true)
                Text(label)
                    .textRole(.legend)
                    .foregroundStyle(ConsoleInk.legend)
                    .multilineTextAlignment(.center)
                    .truncating(label, lines: 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
        .onDisappear { dragging = false; endDrag() }
    }

    private var longestWord: String {
        label.components(separatedBy: " ").max { $0.count < $1.count } ?? label
    }

    private var readout: some View {
        Button { typed = format(value); editing = true } label: {
            Text(format(value))
                .textRole(.readout)
                .foregroundStyle(ConsoleInk.ink)
                .lineLimit(1)
                .padding(.horizontal, Space.xxs + 2).padding(.vertical, 1)
                .frame(minWidth: size * 0.8)
                .consoleWell(cornerRadius: 2)
                .contentTransition(.numericText())
        }
        .buttonStyle(.plain)
        .help("Type an exact value")
        .accessibilityLabel("Type a value for \(label)")
        .accessibilityValue(format(value))
        .popover(isPresented: $editing, arrowEdge: .top) {
            TextField(label, text: $typed)
                .textRole(.readout)
                .textFieldStyle(.roundedBorder)
                .frame(width: fieldWidth)
                .padding(Space.s)
                // a number it can't read keeps the field open instead of dropping the entry
                .onSubmit { if commitTyped() { editing = false } }
        }
    }

    // MARK: Drawing

    /// The dial, all drawn in its `size` square around one centre: the printed scale (11 dots
    /// on a 270° arc, open at the bottom), the default's coloured dot on it, and the cap — a
    /// round key on a skirt with a pointer line. Angles: 0° points straight up; the scale runs
    /// from −135° (the minimum) to +135° (the maximum).
    private var dial: some View {
        let def = min(max((defaultValue - range.lowerBound) / span, 0), 1)
        let angle = { (f: Double) in Angle.degrees(-Self.sweep / 2 + Self.sweep * f) }
        let ring = size / 2 - size * 0.045           // the scale's radius
        let dot = max(size * 0.04, 2)                 // a tick dot
        let capD = size * 0.62                        // the cap's diameter
        let skirt = max(size * 0.09, 3)               // how much of its side shows under it (taller knob, 2026-11-26)
        let lit = hovering || dragging || focused
        return ZStack {
            // the printed scale: dots the value has passed darken
            ForEach(0..<Self.ticks, id: \.self) { i in
                let f = Double(i) / Double(Self.ticks - 1)
                Circle()
                    .fill(f <= fraction + 1e-6 ? ConsoleInk.knobTickLit : ConsoleInk.knobTick)
                    .frame(width: dot, height: dot)
                    .offset(y: -ring)
                    .rotationEffect(angle(f))
            }
            // the default's dot, a size up, in the cap's colour (with a hairline so the white
            // and the bright caps' dots hold an edge on either panel)
            Circle()
                .fill(ConsoleInk.knobMarks[cap])
                .overlay(Circle().strokeBorder(ConsoleInk.panel.opacity(0.9), lineWidth: 0.75))
                .frame(width: dot * 2.1, height: dot * 2.1)
                .offset(y: -ring)
                .rotationEffect(angle(def))
                .accessibilityHidden(true)

            // The knob, as the hardware's (owner, 2026-11-26): a machined aluminium body —
            // its side under it, a spun face whose sheen stays put while the knob turns, a
            // knurled edge — with a coloured cap set into the top, the pointer on the cap and
            // an engraved index on the metal.
            let press = dragging ? skirt * 0.5 : 0
            let insetD = capD * 0.78                  // the cap: mostly colour, a metal ring round it
            // the body's side: darker metal, and the soft drop shadow
            Circle()
                .fill(LinearGradient(colors: [ConsoleInk.metalSide.opacity(0.9), ConsoleInk.metalSide],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: capD, height: capD)
                .offset(y: dragging ? skirt * 0.5 : skirt)
                .shadow(color: .black.opacity(dragging ? 0.18 : 0.26), radius: dragging ? 2 : 4, y: dragging ? 1 : 3)
            // the spun face: a conic sheen (two bright lobes, fixed to the light, not the knob)
            Circle()
                .fill(AngularGradient(stops: [
                    .init(color: ConsoleInk.metalLight, location: 0.00),
                    .init(color: ConsoleInk.metalMid, location: 0.12),
                    .init(color: ConsoleInk.metalDark, location: 0.25),
                    .init(color: ConsoleInk.metalMid, location: 0.38),
                    .init(color: ConsoleInk.metalLight, location: 0.50),
                    .init(color: ConsoleInk.metalMid, location: 0.62),
                    .init(color: ConsoleInk.metalDark, location: 0.75),
                    .init(color: ConsoleInk.metalMid, location: 0.88),
                    .init(color: ConsoleInk.metalLight, location: 1.00),
                ], center: .center, angle: .degrees(-60)))
                // a top light and a lower shade over the spin, so it reads as a domed top
                .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.10)],
                                                      startPoint: .top, endPoint: .bottom)))
                // the knurled edge: fine ridges round the rim
                .overlay(
                    ForEach(0..<48, id: \.self) { i in
                        Rectangle()
                            .fill(Color.black.opacity(0.16))
                            .frame(width: 0.6, height: capD * 0.07)
                            .offset(y: -capD / 2 + capD * 0.035)
                            .rotationEffect(.degrees(Double(i) * 7.5))
                    }
                )
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.1)],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                .overlay(Circle().strokeBorder(lit && isEnabled ? ConsoleInk.signal : Color.black.opacity(0.28),
                                               lineWidth: lit && isEnabled ? 1.25 : 0.5))
                .frame(width: capD, height: capD)
                .offset(y: press)
            // the engraved index on the metal, turning with the knob
            Capsule()
                .fill(Color.black.opacity(0.55))
                .frame(width: max(size * 0.03, 1.5), height: max((capD - insetD) / 2 - 1.5, 1.5))
                .offset(y: -(insetD / 2 + (capD - insetD) / 4))
                .rotationEffect(angle(fraction))
                .offset(y: press)
            // the coloured cap set into the top: a shallow recess round it, lit from above
            Circle()
                .fill(color)
                .overlay(Circle().fill(LinearGradient(stops: [
                    .init(color: .white.opacity(isWhite ? 0.5 : 0.3), location: 0),
                    .init(color: .white.opacity(0), location: 0.6),
                    .init(color: .black.opacity(isWhite ? 0.05 : 0.1), location: 1),
                ], startPoint: .top, endPoint: .bottom)))
                .overlay(Circle().strokeBorder(isWhite ? ConsoleInk.whiteKnobRim.opacity(0.7) : Color.black.opacity(0.18), lineWidth: 0.75))
                .frame(width: insetD, height: insetD)
                .background(Circle().fill(Color.black.opacity(0.22)).frame(width: insetD + 2, height: insetD + 2).offset(y: -0.5))
                .offset(y: press)
            // the pointer: a short line on the cap, from its middle toward its edge
            Capsule()
                .fill(ConsoleInk.knobPointers[cap])
                .frame(width: max(size * 0.04, 2), height: insetD * 0.38)
                .offset(y: -insetD * 0.24)
                .rotationEffect(angle(fraction))
                .offset(y: press)
            if focused {
                Circle().strokeBorder(ConsoleInk.signal, lineWidth: 1.5)
                    .frame(width: capD + 6, height: capD + 6)
            }
        }
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: dragging)
        .animation(Motion.pick(Motion.brief, reduceMotion: reduceMotion), value: lit)
    }

    // MARK: Turning

    /// How a change arrives — it decides what the default's detent does with it.
    private enum Turn {
        /// Accumulating motion (a drag, a trackpad swipe): the detent is a sticky band around
        /// the default that the running value settles into and has to push through to leave.
        case sweep
        /// One discrete step (arrow key, VoiceOver, a mouse-wheel notch): never held at the
        /// default, but a step that would jump over it stops on it, once.
        case step
        /// An exact value (typed, a reset): written as given, on the step grid.
        case exact
    }

    /// The hand let go (or the drag was cancelled, or the knob went away mid-drag).
    private func endDrag() {
        guard dragRaw != nil else { return }
        dragRaw = nil
        ConsoleTouch.shared.release()
    }

    private func nudge(_ dir: Double, fine: Bool) {
        guard isEnabled else { return }
        let s = step > 0 ? step : span / 100
        set(value + dir * (fine && step == 0 ? s / 10 : s), .step)
        ConsoleTouch.shared.release()
    }

    private func reset() {
        guard isEnabled else { return }
        // the pointer swings back (a cut under Reduce Motion)
        withAnimation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion)) { set(defaultValue, .exact) }
        ConsoleTouch.shared.release()   // show it, then let go
    }

    /// From the scroll view over the dial. Every handled event touches and then releases,
    /// so the preview's tag stays up while the scroll goes on and clears 0.9 s after the last
    /// event, however the scroll ends.
    private func scrolled(_ e: KnobScroll.Event) {
        switch e {
        case .begin:
            swipeRaw = value
            return
        case let .swipe(d, fine):
            let raw = min(max((swipeRaw ?? value) + d * span / (fine ? 2400 : 240), range.lowerBound), range.upperBound)
            swipeRaw = raw
            set(raw, .sweep)
        case let .notch(d, fine):
            set(value + d * span / (fine ? 2400 : 240), .step)
        case .press:
            guard isEnabled else { return }
            focused = true
            dragging = true
            dragRaw = value
            return
        case let .drag(d, fine):
            guard dragging else { return }
            // each event's own movement at the moment's sensitivity (180 pt = the full range;
            // ⌥ ten times finer): pressing ⌥ mid-drag changes the speed, never the value.
            let raw = min(max((dragRaw ?? value) + d * span / (fine ? 1800 : 180), range.lowerBound), range.upperBound)
            dragRaw = raw
            set(raw, .sweep)
            return
        case .release:
            dragging = false
            endDrag()
            return
        case .doubleClick:
            reset()
            return
        }
        ConsoleTouch.shared.release()
    }

    /// Clamp, snap to the step, apply the default's detent for this kind of turn, tick on
    /// landing, publish the touch.
    private func set(_ v: Double, _ turn: Turn) {
        guard v.isFinite else { return }   // NaN gets through the clamp, can't be saved, and traps in detent()
        var n = min(max(v, range.lowerBound), range.upperBound)
        if step > 0 { n = min(max((n / step).rounded() * step, range.lowerBound), range.upperBound) }
        // a hair off the default is on it (1% steps add up to 0.5000000000000001, not 0.5)
        let noise = span * 1e-9
        if abs(n - defaultValue) <= noise { n = defaultValue }
        let from = value
        let fromDefault = abs(from - defaultValue) <= noise
        let across = !fromDefault && (from - defaultValue) * (n - defaultValue) < 0   // one side to the other
        switch turn {
        case .sweep: if abs(n - defaultValue) < span * 0.015 { n = defaultValue }
        case .step: if across { n = defaultValue }
        case .exact: break
        }
        // the default's detent: a firm tick once as the value lands on it — slowly or not — or
        // as a fast turn passes straight over it; never again while it sits there. Otherwise a
        // light tick each time the value crosses into another twelfth of the range.
        if (!fromDefault && n == defaultValue) || (turn == .sweep && across && n != defaultValue) {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        } else if turn != .exact, detent(from) != detent(n) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if n != from { value = n }
        ConsoleTouch.shared.touch(.init(label: label, value: format(n), colorIndex: colorIndex))
    }

    /// Which twelfth of the range `v` is in (the top end counts with the last one).
    private func detent(_ v: Double) -> Int {
        min(Int(((v - range.lowerBound) / span * Self.detents).rounded(.down)), Int(Self.detents) - 1)
    }

    /// The typed value, read in the unit the readout shows: on a "40%" readout a bare 25 is
    /// 25 %, on a "13°" readout it is 25°, otherwise the setting's own number. An explicit % or
    /// ° says so itself. Exact — no detent. Return on the untouched readout changes nothing.
    /// False when the text isn't a (finite) number.
    private func commitTyped() -> Bool {
        let shown = format(value)
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != shown else { return true }
        let percent = text.hasSuffix("%") || (!text.hasSuffix("°") && shown.hasSuffix("%"))
        let degrees = !percent && (text.hasSuffix("°") || shown.hasSuffix("°"))
        let number = text.trimmingCharacters(in: CharacterSet(charactersIn: "%°").union(.whitespaces))
        guard var n = Double(number) ?? Self.localNumber.number(from: number)?.doubleValue,
              n.isFinite else { return false }   // "nan" and "inf" parse too
        if percent { n /= 100 } else if degrees { n = n * .pi / 180 }
        set(n, .exact)
        ConsoleTouch.shared.release()
        return true
    }

    /// "0,5" where the decimal separator is a comma.
    private static let localNumber: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()
}

// MARK: - Knob scrolling

/// Scrolling over a knob turns it. An AppKit view laid over the dial that answers hit-testing
/// only while a scroll event is being delivered, so clicks, drags, hover and tooltips all reach
/// the SwiftUI knob underneath.
///
/// A scroll is the knob's only when it starts there on purpose: the pointer has moved over the
/// dial (or the hand is on it), and a trackpad swipe began over it. Everything else goes on up
/// the responder chain to the inspector's list, which scrolls as usual: a swipe that began
/// elsewhere and its momentum, a knob that the list's own scroll slid under a still pointer,
/// and any knob of a disabled (hidden) effect.
private struct KnobScroll: NSViewRepresentable {
    enum Event {
        /// A trackpad swipe began over the knob.
        case begin
        /// Part of that swipe or its momentum, in points (up = more).
        case swipe(Double, fine: Bool)
        /// A mouse wheel's notch (or a device without gestures): one discrete step, in points.
        case notch(Double, fine: Bool)
        /// The mouse went down on the dial (a click or the start of a drag).
        case press
        /// A drag's movement since the last one, in points (up = more).
        case drag(Double, fine: Bool)
        /// The mouse came up (the drag, if any, is over).
        case release
        /// A double-click: back to the default.
        case doubleClick
    }

    var enabled: Bool
    /// The hand is on the knob (a drag), so the pointer is where the user put it.
    var engaged: Bool
    var turn: (Event) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }

    func updateNSView(_ v: Catcher, context: Context) {
        v.turn = turn
        v.enabled = enabled
        if engaged { v.arm() }
    }

    static func dismantleNSView(_ v: Catcher, coordinator: ()) { v.turn = nil }

    final class Catcher: NSView {
        var turn: ((Event) -> Void)?
        var enabled = true { didSet { if !enabled { forget() } } }
        /// The pointer was moved onto the dial (not the dial scrolled under a resting pointer).
        private var armed = false
        /// Where the pointer was when the dial came under it.
        private var entry: NSPoint?
        /// A trackpad swipe that began over this knob is in progress…
        private var swiping = false
        /// …and its momentum is still coming.
        private var coasting = false
        private var tracking: NSTrackingArea?

        func arm() { armed = true }

        private func forget() { armed = false; entry = nil; swiping = false; coasting = false }

        /// Tracks the dial's own square. Not `.inVisibleRect`: views don't clip to their bounds
        /// since macOS 14, so this view's visibleRect is its whole list row. Replaced only when
        /// the dial's size changes (a new area would re-enter and disarm).
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            let r = bounds
            guard tracking?.rect != r else { return }
            if let tracking { removeTrackingArea(tracking) }
            let t = NSTrackingArea(rect: r, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                   owner: self, userInfo: nil)
            addTrackingArea(t)
            tracking = t
        }

        /// Scrolls, and the left mouse: a dial lives in the inspector's List, whose rows can be
        /// dragged to reorder (`onMove`) — AppKit gives a mouse-down in a row to the table's
        /// row drag before any SwiftUI drag gesture sees it, so the dial turned like a picture
        /// (owner, 2026-11-26). An AppKit view that takes the mouse itself keeps it, as an
        /// NSSlider does. Right clicks fall through to the knob's context menu.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard enabled else { return nil }
            switch NSApp.currentEvent?.type {
            case .scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp: return super.hitTest(point)
            default: return nil
            }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private var lastY: CGFloat = 0
        override func mouseDown(with e: NSEvent) {
            guard enabled, let turn else { return }
            if e.clickCount == 2 { turn(.doubleClick); return }
            armed = true
            lastY = e.locationInWindow.y
            turn(.press)
        }

        override func mouseDragged(with e: NSEvent) {
            guard enabled, let turn else { return }
            let y = e.locationInWindow.y
            let dy = Double(y - lastY)         // window y grows upward: up = more
            lastY = y
            if dy != 0 { turn(.drag(dy, fine: e.modifierFlags.contains(.option))) }
        }

        override func mouseUp(with e: NSEvent) { turn?(.release) }

        // The tracking area is this view's own: it tells "the pointer moved onto the dial" from
        // "the dial scrolled under the pointer" (the pointer's place in the window didn't change).
        override func mouseEntered(with event: NSEvent) { entry = event.locationInWindow; armed = false }

        override func mouseMoved(with event: NSEvent) {
            let p = event.locationInWindow
            if let entry { if p != entry { armed = true } } else { entry = p }
        }

        override func mouseExited(with event: NSEvent) { forget() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { forget() } else { updateTrackingAreas() }
        }

        override func scrollWheel(with e: NSEvent) {
            guard enabled, let turn else { return pass(e) }
            // a scroll somewhere else on the dial than where it came under the pointer: the
            // pointer has moved since
            if !armed, let entry, e.locationInWindow != entry { armed = true }
            let fine = e.modifierFlags.contains(.option)
            let dy = Double(e.scrollingDeltaY)

            // A mouse wheel's notch: no phases, one step at a time.
            if e.phase.isEmpty && e.momentumPhase.isEmpty {
                guard armed, dy != 0 else { return pass(e) }
                turn(.notch(e.hasPreciseScrollingDeltas ? dy : dy * 8, fine: fine))
                return
            }

            // Momentum: only a swipe of ours carries on.
            if !e.momentumPhase.isEmpty {
                if e.momentumPhase.contains(.began) { coasting = swiping }
                guard coasting else { return pass(e) }
                if dy != 0 { turn(.swipe(dy, fine: fine)) }
                if e.momentumPhase.contains(.ended) || e.momentumPhase.contains(.cancelled) {
                    coasting = false; swiping = false
                }
                return
            }

            // A swipe: ours only if it begins here, after the pointer was moved onto the dial.
            if e.phase.contains(.mayBegin) || e.phase.contains(.began) {
                coasting = false
                swiping = armed
                if swiping { turn(.begin) }
            }
            guard swiping else { return pass(e) }
            if dy != 0 { turn(.swipe(dy, fine: fine)) }
            if e.phase.contains(.cancelled) { swiping = false }
            // (.ended keeps `swiping`, so the momentum that may follow is still the knob's)
        }

        /// Not the knob's: on to the list it sits in.
        private func pass(_ e: NSEvent) { nextResponder?.scrollWheel(with: e) }
    }
}
