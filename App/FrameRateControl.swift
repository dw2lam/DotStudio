//  FrameRateControl.swift — Power Saving's frame rate: its mode, and the slider its range is dragged on.

import SwiftUI

/// A power source's frame rate: Forced / Dynamic / Reactive, and one range to drag — the limit
/// on the right handle; for Dynamic and Reactive the lowest it eases to on the left, with the
/// span between filled. The figure above says the range and how far it can drop, as a share.
struct FrameRateControl: View {
    let source: PowerSource
    @Binding var mode: WallpaperSettings.FPSMode
    @Binding var limit: Int
    /// nil: the default, two rungs under the limit (it follows the limit until dragged).
    @Binding var floor: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let stops = WallpaperBudget.ladder.reversed().map { Int($0) }     // 15 … 120

    private var adaptive: Bool { mode != .forced }
    private var upper: Int { Self.index(limit) }
    private var lower: Int {
        let f = floor ?? Int(WallpaperBudget.defaultFloor(Double(limit)))
        return min(Self.index(f), max(upper - 1, 0))
    }
    private var low: Int { Self.stops[lower] }
    private var mid: Int { Int(WallpaperBudget.adapt(Double(limit), level: .moderate, floor: Double(low))) }

    static func index(_ fps: Int) -> Int { stops.lastIndex { $0 <= fps } ?? 0 }

    private var explain: String {
        switch mode {
        case .forced:
            return "Always \(limit) fps — or less, if a style asks for less."
        case .dynamic:
            return mid > low ? "\(limit) fps while your Mac is quiet, \(mid) while it's busy, \(low) when it's very busy."
                             : "\(limit) fps while your Mac is quiet, \(low) while it's busy."
        case .reactive:
            return "\(limit) fps while you're watching, \(mid) while you work in another app\(mid > low ? ", \(low) if your Mac is also very busy" : "")."
        }
    }

    @Environment(\.consoleSettings) private var console

    /// Console: Forced / Dynamic / Reactive as keys (in the module's header, as the design).
    static func modeKeys(source: PowerSource, mode: Binding<WallpaperSettings.FPSMode>) -> some View {
        ModeKeys(source: source, mode: mode)
    }

    private struct ModeKeys: View {
        let source: PowerSource
        @Binding var mode: WallpaperSettings.FPSMode
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            ConsoleSegments(title: "\(source.title) frame rate mode",
                            selection: $mode.animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion)),
                            options: WallpaperSettings.FPSMode.allCases.map { ($0.title, $0) })
        }
    }

    var body: some View {
        if console { consoleBody } else { classicBody }
    }

    /// Console: the big readout ("40–120 fps", how far it eases down), the range in a well,
    /// the sentence. The mode keys sit in the module's header.
    private var consoleBody: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xxs) {
                Text(adaptive ? "\(low)–\(limit)" : "\(limit)")
                    .textRole(.readoutLarge).monospacedDigit()
                    .foregroundStyle(ConsoleInk.ink)
                    .contentTransition(.numericText())
                Text("fps").textRole(.consoleValue).foregroundStyle(ConsoleInk.legend)
                Spacer(minLength: Space.s)
                if adaptive {
                    Text("eases down to \(Int((Double(low) / Double(limit) * 100).rounded()))%")
                        .textRole(.legend).foregroundStyle(ConsoleInk.legend)
                        .contentTransition(.numericText())
                        .transition(.opacity)
                }
            }
            .accessibilityElement(children: .combine)
            RateRangeSlider(count: Self.stops.count, labels: Self.stops.map(String.init), tint: ConsoleInk.green,
                            upper: Binding(get: { upper }, set: { i in
                                limit = Self.stops[i]
                                if let f = floor, Self.index(f) >= i { floor = i > 0 ? Self.stops[i - 1] : nil }
                            }),
                            lower: adaptive ? Binding(get: { lower }, set: { floor = Self.stops[$0] }) : nil)
                .accessibilityLabel("\(source.title) frame rate")
            Text(explain).textRole(.consoleBodySmall).foregroundStyle(ConsoleInk.legend)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: limit)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: floor)
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: mode)
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .center) {
                Text("Frame rate").textRole(.bodyEmphasis)
                Spacer(minLength: Space.m)
                Picker("Frame rate mode", selection: $mode.animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion))) {
                    ForEach(WallpaperSettings.FPSMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(adaptive ? "\(low)–\(limit)" : "\(limit)")
                    .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("fps").textRole(.bodyEmphasis).foregroundStyle(.secondary)
                Spacer(minLength: Space.s)
                if adaptive {
                    Text("eases down to \(Int((Double(low) / Double(limit) * 100).rounded()))%")
                        .textRole(.callout).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .transition(.opacity)
                }
            }
            RateRangeSlider(count: Self.stops.count, labels: Self.stops.map(String.init), tint: source.tint,
                            upper: Binding(get: { upper }, set: { i in
                                limit = Self.stops[i]
                                // an explicit floor never sits at or above the limit
                                if let f = floor, Self.index(f) >= i { floor = i > 0 ? Self.stops[i - 1] : nil }
                            }),
                            lower: adaptive ? Binding(get: { lower }, set: { floor = Self.stops[$0] }) : nil)
                .accessibilityLabel("\(source.title) frame rate")
            Text(explain).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(.vertical, Space.xs)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: limit)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: floor)
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: mode)
    }
}

/// A stepped slider with one or two handles (`lower` nil: one). Stops are evenly spaced, the
/// span between the handles (or up to the one) is filled in `tint`, and each stop's label sits
/// under it. Drag a handle, or click the track to move the nearer one; arrow keys / VoiceOver
/// adjust each handle. A trackpad tick marks each stop passed.
struct RateRangeSlider: View {
    let count: Int
    let labels: [String]
    let tint: Color
    @Binding var upper: Int
    var lower: Binding<Int>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.consoleSettings) private var console
    @Environment(\.colorScheme) private var scheme
    @State private var dragging: Handle?
    enum Handle { case lower, upper }

    /// Console: a 14 pt-wide keycap thumb, a 10 pt well (the design's stepped hardware track).
    private var knob: CGFloat { console ? 14 : 20 }
    private var knobHeight: CGFloat { console ? 20 : 20 }
    private var track: CGFloat { console ? 10 : 5 }
    @ScaledLength(relativeTo: .caption2) private var labelHeight: CGFloat = 14

    var body: some View {
        VStack(spacing: Space.xs) {
            GeometryReader { geo in
                let w = geo.size.width - knob
                let x = { (i: Int) -> CGFloat in knob / 2 + w * CGFloat(i) / CGFloat(max(count - 1, 1)) }
                let lo = lower?.wrappedValue
                ZStack(alignment: .leading) {
                    if console {
                        // the well, its stops as notches, the range lit green from edge to edge
                        Color.clear.frame(height: track).consoleWell(cornerRadius: 2)
                        ForEach(0..<count, id: \.self) { i in
                            Rectangle().fill(ConsoleInk.hairline).frame(width: 1, height: track - 4)
                                .position(x: x(i), y: knobHeight / 2)
                        }
                        let from = lo == nil ? 0 : x(lo!), to = x(upper)
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tint)
                            .frame(width: max(to - from, track), height: track)
                            .offset(x: from)
                    } else {
                    Capsule().fill(Color.primary.opacity(0.1))
                        .frame(height: track)
                        .padding(.horizontal, knob / 2)
                    ForEach(0..<count, id: \.self) { i in
                        Circle().fill(Color.primary.opacity(0.25)).frame(width: 3, height: 3)
                            .position(x: x(i), y: knob / 2)
                    }
                    let from = x(lo ?? 0), to = x(upper)
                    Capsule().fill(tint.gradient)
                        .frame(width: max(to - from, track), height: track)
                        .offset(x: from - (lo == nil ? knob / 2 : 0))
                        .padding(.leading, lo == nil ? knob / 2 : 0)
                    }
                    // (with the limit at the first stop there is no lower one to drag to)
                    if let lo, upper > 0 { thumb(.lower).position(x: x(lo), y: knobHeight / 2) }
                    thumb(.upper).position(x: x(upper), y: knobHeight / 2)
                }
                .frame(height: knobHeight)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let i = Int(((g.location.x - knob / 2) / max(w, 1) * CGFloat(count - 1)).rounded())
                        let idx = min(max(i, 0), count - 1)
                        if dragging == nil {
                            // the handle nearer the press (ties: the one that can move that way)
                            if let lo, abs(idx - lo) < abs(idx - upper) || (idx < lo) { dragging = .lower }
                            else { dragging = .upper }
                        }
                        move(dragging!, to: idx)
                    }
                    .onEnded { _ in dragging = nil })
            }
            .frame(height: knobHeight)
            GeometryReader { geo in
                let w = geo.size.width - knob
                ForEach(0..<count, id: \.self) { i in
                    let on = i == upper || i == lower?.wrappedValue
                    let inside = i <= upper && i >= (lower?.wrappedValue ?? i)
                    if console {
                        // The design's stops: mono; inside the range green on graphite, bold
                        // ink on the light body (green text there is too faint to read).
                        let lit = inside && (lower != nil || on)
                        Text(labels[i]).textRole(lit ? .consoleMonoStrong : .consoleMono)
                            .foregroundStyle(lit ? (scheme == .dark ? ConsoleInk.green : ConsoleInk.ink) : ConsoleInk.legend)
                            .fixedSize()
                            .position(x: knob / 2 + w * CGFloat(i) / CGFloat(max(count - 1, 1)), y: labelHeight / 2)
                    } else {
                    Text(labels[i]).textRole(.callout)
                        .foregroundStyle(on ? AnyShapeStyle(tint) : inside && lower != nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .fontWeight(on ? .semibold : .regular)
                        .fixedSize()
                        .position(x: knob / 2 + w * CGFloat(i) / CGFloat(max(count - 1, 1)), y: 8)
                    }
                }
            }
            .frame(height: console ? labelHeight : 16)
        }
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: upper)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: lower?.wrappedValue)
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: lower == nil)
    }

    @ViewBuilder private func thumbFace(_ h: Handle) -> some View {
        if console {
            ConsoleThumb(pressed: dragging == h)
                .frame(width: knob, height: knobHeight)
        } else {
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: dragging == h ? 4 : 2, y: 1)
                .frame(width: knob, height: knob)
                .scaleEffect(dragging == h ? 1.12 : 1)
        }
    }

    private func thumb(_ h: Handle) -> some View {
        thumbFace(h)
            .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: dragging)
            .accessibilityElement()
            .accessibilityLabel(h == .upper ? (lower == nil ? "Frame rate" : "Highest") : "Lowest")
            .accessibilityValue("\(labels[h == .upper ? upper : (lower?.wrappedValue ?? 0)]) frames per second")
            .accessibilityAdjustableAction { dir in
                let cur = h == .upper ? upper : (lower?.wrappedValue ?? 0)
                move(h, to: dir == .increment ? cur + 1 : cur - 1)
            }
            .transition(.scale.combined(with: .opacity))
    }

    /// Move a handle, keeping lower < upper: the limit pushes the floor down ahead of it; the
    /// floor stops one under the limit.
    private func move(_ h: Handle, to i: Int) {
        switch h {
        case .upper:
            let lowest = lower == nil ? 0 : min(1, upper)
            let v = min(max(i, lowest), count - 1)
            guard v != upper else { return }
            upper = v
            tick()
        case .lower:
            guard let lower, upper > 0 else { return }
            let v = min(max(i, 0), upper - 1)
            guard v != lower.wrappedValue else { return }
            lower.wrappedValue = v
            tick()
        }
    }

    private func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
}
