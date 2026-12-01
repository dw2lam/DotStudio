//  SpanArrangeEditor.swift — Settings › Displays' span groups (#5), in both looks.
//
//    • "Span Across…" (DisplaysSettingsSection): one picture across two or more connected
//      displays — a menu of the combinations.
//    • A section per span group: its displays, style, Music On (the member that carries music's
//      foreground; Automatic = macOS's main display), Fill, Bezel Gap, Also Span the Screensaver,
//      Arrange…, Unlink (every member back to the default).
//    • Arrange…: the arrangement editor, inline. A canvas with each member as its physical-size
//      panel (the Identify Displays numbers), dragged to where it sits on the desk — snapping to
//      touching edges and aligned tops / bottoms / centres; a size row per display (flagged when
//      its size is estimated: missing or implausible EDID); Reset to the macOS Arrangement.
//      While it's open the real displays show alignment lines (SpanAlignmentWindows: borderless,
//      click-through, cut by the solver so they continue across the bezels), and the live
//      wallpaper follows every drag before anything is saved (WallpaperController.previewSpan).

import AppKit
import SwiftUI

// MARK: - Span Across…

/// The combinations of connected displays that can be spanned, as a menu.
struct SpanAcrossMenu: View {
    @ObservedObject private var roster = DisplayRoster.shared
    @ObservedObject private var center = DisplaySetupCenter.shared

    var body: some View {
        let numbers = Dictionary(roster.displays.enumerated().map { ($1.key, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        Menu {
            ForEach(Array(center.spanCandidates.enumerated()), id: \.offset) { _, combo in
                Button(title(combo, numbers)) {
                    Motion.run {
                        if let id = center.createSpan(combo.map(\.key)) { center.openArrangement(id) }
                    }
                }
            }
        } label: {
            RoleButtonTitle(title: "Span Across…")
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Play one picture across several displays, sized by their real size")
    }

    private func title(_ combo: [DisplayInfo], _ numbers: [String: Int]) -> String {
        if combo.count == roster.displays.count, combo.count > 2 { return "All \(combo.count) Displays" }
        return combo.map { "\(numbers[$0.key] ?? 0) \($0.shortName)" }.joined(separator: " + ")
    }
}

// MARK: - A span group

struct SpanGroupSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    @Environment(\.consoleSettings) private var console
    let group: SpanGroup
    let setup: DisplaySetup

    private func set(_ change: @escaping (inout SpanGroup) -> Void) {
        let id = group.id
        Motion.run { center.updateSpan(id, change) }
    }

    private func name(_ key: String) -> String {
        roster.display(key)?.name ?? setup.names[key] ?? group.members.first { $0.key == key }?.name ?? "Display"
    }

    var body: some View {
        let displays = center.spanDisplays
        let layout = SpanGeometry.solve(group, displays: displays)
        let arranging = center.arranging == group.id
        Section {
            LabeledContent("Displays") {
                Text(group.members.map { name($0.key) }.joined(separator: " + "))
                    .settingsText(.body).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
            }
            LabeledContent("Style") {
                SettingsPopUp(title: "Style", selection: Binding(get: { group.style }, set: { v in set { $0.style = v } }),
                              options: styleOptions)
            }
            LabeledContent("Music on") {
                SettingsPopUp(title: "Music on",
                              selection: Binding(get: { group.musicDisplay }, set: { v in set { $0.musicDisplay = v } }),
                              options: musicOptions(displays))
            }
            SettingsValueRow("Fill", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "Fill", selection: Binding(get: { group.fill }, set: { v in set { $0.fill = v } }),
                                      options: [("Fill", SpanGroup.Fill.fill), ("Fit", .fit), ("Stretch", .stretch)], fills: true)
            }
            LabeledContent("Bezel gap") {
                MMField(title: "Bezel gap", value: group.bezelMM, range: 0...500) { v in set { $0.bezelMM = v } }
            }
            Toggle(isOn: Binding(get: { group.screensaver }, set: { v in set { $0.screensaver = v } })) {
                Text("Also span the screensaver")
            }
            .formSwitchSize()
            if arranging, let layout {
                SpanArrangementEditor(group: group, layout: layout, displays: displays)
            }
            HStack(spacing: Space.s) {
                if arranging {
                    // (Not "Done": that's the Settings sheet's own button, and its Return key.)
                    Button(scaled: "Finish Arranging") { Motion.run { center.closeArrangement() } }
                        .help("Hide the alignment lines; the arrangement is already saved")
                } else {
                    Button(scaled: "Arrange…") { Motion.run { center.openArrangement(group.id) } }
                        .disabled(layout == nil)
                        .help("Line the displays up as they sit on your desk, with alignment lines on the displays")
                }
                Spacer(minLength: Space.xs)
                Button(scaled: "Unlink") { Motion.run { center.unlinkSpan(group.id) } }
                    .help("Each display goes back to the same as the others")
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                SettingsHeader("Span")
                ForEach(group.members, id: \.key) { m in
                    if let i = roster.displays.firstIndex(where: { $0.key == m.key }) { DisplayNumberBadge(number: i + 1) }
                }
            }
        } footer: {
            SettingsNote(footer(layout))
        }
        .onDisappear { if center.arranging == group.id { center.closeArrangement() } }
    }

    private var styleOptions: [(title: String, value: UUID?)] {
        let shared = WallpaperController.shared.currentPreset?.name
        let first = shared.map { "Same as Default (\(menuName($0, limit: 24)))" } ?? "Same as Default"
        return [(first, nil)] + model.library.presets.map { (menuName($0.name), UUID?.some($0.id)) }
    }

    private func musicOptions(_ displays: [SpanDisplay]) -> [(title: String, value: String?)] {
        var auto = group
        auto.musicDisplay = nil
        let autoKey = SpanGeometry.solve(auto, displays: displays)?.musicKey
        let autoTitle = autoKey.map { "Automatic (\(menuName(name($0), limit: 22)))" } ?? "Automatic"
        return [(autoTitle, nil)] + group.members.map { (menuName(name($0.key), limit: 30), String?.some($0.key)) }
    }

    /// What the span does now: how the style spans, what's missing, sizes to check.
    private func footer(_ layout: SpanLayout?) -> String {
        var parts: [String] = []
        guard let layout else {
            return "Fewer than two of these displays are connected: each plays on its own until they're back."
        }
        parts.append("One picture across these displays, sized by their real size.")
        if !layout.missing.isEmpty { parts.append("\(layout.missing.count) not connected: the picture spans the rest.") }
        let style = group.style.flatMap(model.preset) ?? WallpaperController.shared.currentPreset
        if let style {
            switch MetalRenderer.spanSupport(style) {
            case .exact: break
            case .approximate: parts.append("\(style.name) spans approximately: its dither or warp is worked out per display.")
            case .perDisplay: parts.append("\(style.name) plays on each display on its own: Custom Scenes and films can't span.")
            }
        }
        let estimated = layout.members.filter(\.estimatedSize)
        if !estimated.isEmpty {
            parts.append("Measure \(estimated.map { name($0.key) }.joined(separator: " and ")): \(estimated.count == 1 ? "its" : "their") size is a guess.")
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - The arrangement editor

struct SpanArrangementEditor: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let group: SpanGroup
    let layout: SpanLayout
    let displays: [SpanDisplay]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SpanArrangeCanvas(group: group, layout: layout)
                .frame(height: 190)
                .frame(maxWidth: .infinity)
                .clipped()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Arrangement")
            Text("Drag each display to where it sits on your desk. The lines on the displays should run straight across.")
                .settingsText(.caption).foregroundStyle(.secondary).wrapping()
        }
        .padding(.vertical, Space.xxs)
        ForEach(layout.members, id: \.key) { m in
            SpanMemberSizeRow(group: group, member: m, display: displays.first { $0.key == m.key },
                              number: (roster.displays.firstIndex { $0.key == m.key } ?? -1) + 1)
        }
        LabeledContent("Arrangement") {
            Button(scaled: "Reset to macOS Arrangement") {
                let id = group.id
                Motion.run { center.updateSpan(id) { $0 = SpanArrange.reset($0) } }
            }
            .disabled(!group.members.contains { $0.originMM != nil })
            .help("Place the displays as System Settings › Displays arranges them")
        }
    }
}

/// The desk: each member as its physical-size panel; drag to move, with snapping.
private struct SpanArrangeCanvas: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.consoleSettings) private var console
    let group: SpanGroup
    let layout: SpanLayout

    @State private var dragKey: String?
    @State private var snap: SpanArrange.Snap?

    /// Fit the canvas (with a margin for dragging) into the view.
    private func scale(_ size: CGSize) -> (k: CGFloat, offset: CGPoint) {
        let pad: CGFloat = 14
        let w = max(layout.canvasMM.width, 1), h = max(layout.canvasMM.height, 1)
        let k = min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h)
        return (k, CGPoint(x: (size.width - w * k) / 2, y: (size.height - h * k) / 2))
    }

    private func rect(_ m: SpanLayout.Member) -> CGRect {
        if m.key == dragKey, let s = snap { return CGRect(origin: s.origin, size: m.rectMM.size) }
        return m.rectMM
    }

    var body: some View {
        GeometryReader { geo in
            let fit = scale(geo.size)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: console ? 4 : 8, style: .continuous)
                    .fill(console ? ConsoleInk.well : Color.secondary.opacity(0.08))
                ForEach(layout.members, id: \.key) { m in
                    panel(m, fit: fit)
                }
                guides(fit: fit)
            }
        }
    }

    private func panel(_ m: SpanLayout.Member, fit: (k: CGFloat, offset: CGPoint)) -> some View {
        let r = rect(m)
        let w = r.width * fit.k, h = r.height * fit.k
        let number = (roster.displays.firstIndex { $0.key == m.key } ?? -1) + 1
        let dragging = dragKey == m.key
        let shape = RoundedRectangle(cornerRadius: console ? 2 : 4, style: .continuous)
        return VStack(spacing: 2) {
            Text("\(number)").textRole(.headline).monospacedDigit()
            if h > 44 {
                Text("\(Int(m.rectMM.width.rounded())) × \(Int(m.rectMM.height.rounded())) mm")
                    .textRole(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
            if m.estimatedSize, h > 58 {
                Text("Size estimated").textRole(.caption2).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(console ? ConsoleInk.signalInk : Color.orange)
            }
        }
        .padding(2)
        .frame(width: max(w, 1), height: max(h, 1))
        .background(shape.fill(console ? (dragging ? ConsoleInk.surfaceHigh : ConsoleInk.surface)
                                       : (dragging ? Color.accentColor.opacity(0.28) : Color.accentColor.opacity(0.16))))
        .overlay(shape.strokeBorder(m.estimatedSize ? (console ? ConsoleInk.signal : Color.orange)
                                                    : (console ? ConsoleInk.outline : Color.accentColor.opacity(0.7)),
                                    style: StrokeStyle(lineWidth: 1.2, dash: m.estimatedSize ? [4, 3] : [])))
        .offset(x: fit.offset.x + r.minX * fit.k, y: fit.offset.y + r.minY * fit.k)
        .gesture(drag(m, k: fit.k))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Display \(number)\(m.estimatedSize ? ", size estimated" : "")")
    }

    private func drag(_ m: SpanLayout.Member, k: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                dragKey = m.key
                let o = CGPoint(x: m.rectMM.minX + v.translation.width / max(k, 1e-6),
                                y: m.rectMM.minY + v.translation.height / max(k, 1e-6))
                let others = layout.members.filter { $0.key != m.key }.map(\.rectMM)
                let s = SpanArrange.snap(o, size: m.rectMM.size, others: others, bezelMM: CGFloat(group.bezelMM),
                                         toleranceMM: 8 / max(k, 1e-6))
                snap = s
                center.previewArrangement(SpanArrange.moved(group, layout: layout, key: m.key, to: s.origin))
            }
            .onEnded { _ in
                let moved = snap.map { SpanArrange.moved(group, layout: layout, key: m.key, to: $0.origin) }
                dragKey = nil
                snap = nil
                if let moved { center.updateSpan(group.id) { $0 = moved } }
            }
    }

    @ViewBuilder
    private func guides(fit: (k: CGFloat, offset: CGPoint)) -> some View {
        if let s = snap {
            let color: Color = console ? ConsoleInk.signal : Color.accentColor
            if let x = s.x {
                Rectangle().fill(color).frame(width: 1, height: layout.canvasMM.height * fit.k + 20)
                    .offset(x: fit.offset.x + x * fit.k, y: fit.offset.y - 10)
            }
            if let y = s.y {
                Rectangle().fill(color).frame(width: layout.canvasMM.width * fit.k + 20, height: 1)
                    .offset(x: fit.offset.x - 10, y: fit.offset.y + y * fit.k)
            }
        }
    }
}

/// One member's physical size: from EDID, estimated (flagged) or set by hand.
private struct SpanMemberSizeRow: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.consoleSettings) private var console
    let group: SpanGroup
    let member: SpanLayout.Member
    let display: SpanDisplay?
    let number: Int

    private var hand: CGSize? { group.members.first { $0.key == member.key }?.sizeMM }

    private func setSize(_ size: CGSize?) {
        let key = member.key
        Motion.run {
            center.updateSpan(group.id) { g in
                guard let i = g.members.firstIndex(where: { $0.key == key }) else { return }
                g.members[i].sizeMM = size
            }
        }
    }

    var body: some View {
        let size = member.rectMM.size
        LabeledContent {
            HStack(spacing: Space.xxs) {
                MMField(title: "Width", value: Double(size.width), range: 20...5000, unit: nil) { v in
                    setSize(CGSize(width: v, height: Double(size.height)))
                }
                Text("×").foregroundStyle(.secondary)
                MMField(title: "Height", value: Double(size.height), range: 20...5000) { v in
                    setSize(CGSize(width: Double(size.width), height: v))
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Space.xs) {
                    DisplayNumberBadge(number: number)
                    Text(roster.display(member.key)?.name ?? display?.name ?? "Display").lineLimit(1)
                }
                if member.estimatedSize {
                    Text("Size estimated: measure the picture area").settingsText(.caption)
                        .foregroundStyle(console ? ConsoleInk.signalInk : Color.orange).lineLimit(1)
                } else if hand != nil {
                    Button { setSize(nil) } label: { Text("Use the size the display reports").settingsText(.caption) }
                        .buttonStyle(.plain)
                        .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// A millimetre value: a small number field (and its unit), committed on Return or leaving it.
private struct MMField: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var unit: String? = "mm"
    let commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    @ScaledLength(relativeTo: .body) private var width: CGFloat = 52

    var body: some View {
        HStack(spacing: Space.xxs) {
            TextField(title, text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: width)
                .labelsHidden()
                .focused($focused)
                .onSubmit(apply)
                .onChange(of: focused) { _, f in if !f { apply() } }
                .accessibilityLabel("\(title), millimetres")
            if let unit { Text(unit).settingsText(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { text = Self.format(value) }
        .onChange(of: value) { _, v in if !focused { text = Self.format(v) } }
    }

    private static func format(_ v: Double) -> String { String(Int(v.rounded())) }

    private func apply() {
        let s = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(s), v.isFinite else { text = Self.format(value); return }
        let c = min(max(v, range.lowerBound), range.upperBound)
        text = Self.format(c)
        if abs(c - value) >= 0.5 { commit(c) }
    }
}

// MARK: - Alignment lines on the real displays

/// While the arrangement editor is open: one borderless, click-through window per member on its
/// real display, drawing the canvas's grid, diagonals and centre lines cut for that display
/// (SpanAlignment) — continuous across the bezels when the arrangement matches the desk. Never
/// ordered in for offscreen renders (they read `count` / `summary`).
final class SpanAlignmentWindows {
    private var windows: [String: (window: NSWindow, view: SpanAlignmentView)] = [:]

    var count: Int { windows.count }
    var summary: [String: Int] { windows.mapValues { $0.view.lines.count } }

    func show(_ layout: SpanLayout, numbers: [String: Int], names: [String: String]) {
        var seen = Set<String>()
        for screen in NSScreen.screens {
            guard let key = DisplayIdentity.key(screen), layout.member(key) != nil else { continue }
            seen.insert(key)
            let lines = SpanAlignment.lines(layout, key: key)
            let label = "\(numbers[key].map { "\($0)  " } ?? "")\(names[key] ?? "")"
            if let w = windows[key] {
                if w.window.frame != screen.frame { w.window.setFrame(screen.frame, display: false) }
                w.view.update(lines: lines, label: label)
                continue
            }
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            w.level = .floating
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            w.title = "DotStudio Span Alignment"
            let v = SpanAlignmentView(frame: CGRect(origin: .zero, size: screen.frame.size))
            v.update(lines: lines, label: label)
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            if !OffscreenCapture.isActive, !DemoHooks.isActive { w.orderFrontRegardless() }
            windows[key] = (w, v)
        }
        for (k, w) in windows where !seen.contains(k) {
            w.window.orderOut(nil)
            w.window.close()
            windows[k] = nil
        }
    }

    func close() {
        for w in windows.values { w.window.orderOut(nil); w.window.close() }
        windows = [:]
    }
}

/// The lines on one display (shares of it, y down).
final class SpanAlignmentView: NSView {
    private(set) var lines: [SpanAlignment.Line] = []
    private var label = ""

    override var isFlipped: Bool { true }

    func update(lines: [SpanAlignment.Line], label: String) {
        guard lines != self.lines || label != self.label else { return }
        self.lines = lines
        self.label = label
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * b.width, y: p.y * b.height) }
        for pass in 0..<2 {
            for l in lines {
                let path = NSBezierPath()
                path.move(to: pt(l.a))
                path.line(to: pt(l.b))
                if pass == 0 {
                    // A dark halo first, so the lines read on any picture.
                    path.lineWidth = l.major ? 4 : 3
                    NSColor.black.withAlphaComponent(0.35).setStroke()
                } else {
                    path.lineWidth = l.major ? 2 : 1
                    (l.major ? NSColor.systemOrange : NSColor.white.withAlphaComponent(0.7)).setStroke()
                }
                path.stroke()
            }
        }
        let frame = NSBezierPath(rect: b.insetBy(dx: 2, dy: 2))
        frame.lineWidth = 4
        NSColor.systemOrange.withAlphaComponent(0.8).setStroke()
        frame.stroke()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28, weight: .bold), .foregroundColor: NSColor.white,
            .strokeColor: NSColor.black.withAlphaComponent(0.6), .strokeWidth: -2,
        ]
        let s = NSAttributedString(string: label, attributes: attrs)
        let size = s.size()
        s.draw(at: CGPoint(x: (b.width - size.width) / 2, y: b.height * 0.5 + 24))
    }
}
