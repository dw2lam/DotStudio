//  SpanArrangeEditor.swift — Settings › Displays while the desk plays One picture (#5), in both
//  looks. The arrangement itself is edited on the map (DisplayMap.swift); here are the rows
//  under it:
//
//    • the picture: Style (flagged when it can't span exactly), Span (what it covers: Both ·
//      Screensaver · Wallpaper — SpanGroup.covers), Fill, Bezel gap. (Which member carries
//      music is in the Music section with the rest of music's placement.)
//    • the display picked on the map: Part of the picture (a picture keeps two displays at
//      least) and, for a member, its size (flagged when it's estimated: missing or implausible
//      EDID; a hand size can go back to what the display reports). Then the display's own rows
//      for what the span doesn't draw there: a display left out of the picture, all of them (it
//      can be off, a colour, an image or its own style beside the span); a member of a span
//      covering one surface, the other surface's (DisplayOwnRows).
//
//  Plus the pieces both use: MMField, and the alignment lines on the real displays
//  (SpanAlignmentWindows: borderless, click-through, cut by the solver so they continue across
//  the bezels) that show while the map edits the picture.

import AppKit
import SwiftUI

// MARK: - The picture

struct PictureSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    @Environment(\.consoleSettings) private var console
    let group: SpanGroup
    let setup: DisplaySetup

    private func set(_ change: @escaping (inout SpanGroup) -> Void) {
        let id = group.id
        Motion.run { center.updateSpan(id, change) }
    }

    var body: some View {
        Section {
            LabeledContent {
                SettingsPopUp(title: "Style", selection: Binding(get: { group.style }, set: { v in set { $0.style = v } }),
                              options: styleOptions)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Style")
                    if let flag = spanFlag {
                        Text(flag).settingsText(.caption)
                            .foregroundStyle(console ? ConsoleInk.signalInk : Color.orange).lineLimit(1)
                    }
                }
            }
            SettingsValueRow("Span", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "Span", selection: Binding(get: { group.covers }, set: { v in set { $0.covers = v } }),
                                      options: [("Both", SpanGroup.Covers.both), ("Screensaver", .screensaver),
                                                ("Wallpaper", .wallpaper)], fills: true)
            }
            SettingsValueRow("Fill", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "Fill", selection: Binding(get: { group.fill }, set: { v in set { $0.fill = v } }),
                                      options: [("Fill", SpanGroup.Fill.fill), ("Fit", .fit), ("Stretch", .stretch)], fills: true)
            }
            LabeledContent("Bezel gap") {
                MMField(title: "Bezel gap", value: group.bezelMM, range: 0...500) { v in set { $0.bezelMM = v } }
            }
        } header: {
            SettingsHeader("Span Across")
        }
    }

    /// A short flag when the style can't span exactly (else nothing).
    private var spanFlag: String? {
        let style = group.style.flatMap(model.preset) ?? WallpaperController.shared.currentPreset
        guard let style else { return nil }
        switch MetalRenderer.spanSupport(style) {
        case .exact: return nil
        case .approximate: return "Spans approximately"
        case .perDisplay: return "Plays on each display"
        }
    }

    private var styleOptions: [(title: String, value: UUID?)] {
        let shared = WallpaperController.shared.currentPreset?.name
        let first = shared.map { "Uses the default (\(menuName($0, limit: 24)))" } ?? "Uses the default"
        return [(first, nil)] + model.library.presets.map { (menuName($0.name), UUID?.some($0.id)) }
    }
}

// MARK: - The display picked on the map

struct PictureDisplaySection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @ObservedObject private var wallpaper = WallpaperController.shared
    @Environment(\.consoleSettings) private var console
    let display: DisplayInfo
    let number: Int
    let group: SpanGroup
    let setup: DisplaySetup
    /// The display's own settings (DisplayOwnRows shows those the span leaves to it).
    let own: DisplayOverrides

    private var member: SpanMember? { group.members.first { $0.key == display.key } }
    private var hand: CGSize? { member?.sizeMM }

    private func setSize(_ size: CGSize?) {
        let key = display.key, id = group.id
        Motion.run {
            center.updateSpan(id) { g in
                guard let i = g.members.firstIndex(where: { $0.key == key }) else { return }
                g.members[i].sizeMM = size
            }
        }
    }

    var body: some View {
        let layout = SpanGeometry.solve(group, displays: center.spanDisplays)
        let m = layout?.member(display.key)
        let inPicture = member != nil
        // A picture keeps two displays: the last two can't leave it here.
        let canLeave = !inPicture || group.members.count > 2
        Section {
            Toggle(isOn: Binding(get: { inPicture }, set: { v in
                let key = display.key, id = group.id
                Motion.run { center.setInPicture(key, v, group: id) }
            })) {
                Text("Part of the picture")
            }
            .formSwitchSize()
            .disabled(!canLeave)
            if let m {
                LabeledContent {
                    HStack(spacing: Space.xxs) {
                        MMField(title: "Width", value: Double(m.rectMM.width), range: 20...5000, unit: nil) { v in
                            setSize(CGSize(width: v, height: Double(m.rectMM.height)))
                        }
                        Text("×").foregroundStyle(.secondary)
                        MMField(title: "Height", value: Double(m.rectMM.height), range: 20...5000) { v in
                            setSize(CGSize(width: Double(m.rectMM.width), height: v))
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Size")
                        if m.estimatedSize {
                            Text("Size estimated").settingsText(.caption)
                                .foregroundStyle(console ? ConsoleInk.signalInk : Color.orange).lineLimit(1)
                        } else if hand != nil {
                            Button { setSize(nil) } label: { Text("Use the size it reports").settingsText(.caption) }
                                .buttonStyle(.plain)
                                .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                                .lineLimit(1)
                        }
                    }
                }
            }
            ownRows(inPicture: inPicture)
        } header: {
            DisplayHeader(number: number, name: display.name) {
                if !own.isEmpty { ResetAllButton(key: display.key) }
            }
        }
    }

    /// Its own rows for what no span draws on it: everything when it's left out of the picture;
    /// for a member, the surface the span doesn't cover, under a quiet line saying what it does.
    @ViewBuilder
    private func ownRows(inPicture: Bool) -> some View {
        // (The span on the map is the one it's in, when it's in one: setup.span(containing:).)
        let g = setup.span(containing: display.key)
        if !inPicture && g == nil {
            DisplayOwnRows(key: display.key, overrides: own)
        } else if let g, g.covers != .both {
            let free: DisplaySurface = g.covers == .wallpaper ? .screensaver : .wallpaper
            if free == .screensaver || wallpaper.settings.enabled {
                Text(g.covers == .wallpaper ? "The span covers its wallpaper" : "The span covers its screensaver")
                    .settingsText(.caption)
                    .foregroundStyle(.secondary)
                DisplayOwnRows(key: display.key, overrides: own, surfaces: [free])
            }
        }
    }
}

/// A section header for one display: its Identify number and name, and what's at its end.
struct DisplayHeader<Trailing: View>: View {
    let number: Int?
    let name: String
    var detail: String?
    @ViewBuilder var trailing: () -> Trailing

    init(number: Int?, name: String, detail: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.number = number
        self.name = name
        self.detail = detail
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            if let number { DisplayNumberBadge(number: number) }
            SettingsHeader(name)
                .lineLimit(1)
                .layoutPriority(1)
            if let detail {
                Text(detail).settingsText(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            trailing()
        }
    }
}

extension DisplayHeader where Trailing == EmptyView {
    init(number: Int?, name: String, detail: String? = nil) {
        self.init(number: number, name: name, detail: detail) { EmptyView() }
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
