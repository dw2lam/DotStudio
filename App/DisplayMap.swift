//  DisplayMap.swift — the map at the top of Settings › Displays (issues #7 and #5), in both looks.
//
//  Every connected display drawn to scale as a tile — its physical size (SpanGeometry), the
//  macOS arrangement as the starting layout — labelled with its Identify number and name; the
//  displays DotStudio remembers but that aren't connected sit under it, dimmed. Clicking a tile
//  (or a remembered one) selects that display: its rows show under the map. Identify is on the
//  map.
//
//  While the desk plays One picture the map IS the arrangement editor: the picture's displays
//  are where they sit on the desk (their hand placement, SpanGroup.members), dragged with
//  snapping to touching edges and aligned tops / bottoms / centres (plus the bezel gap); the
//  displays left out are dimmed where macOS puts them. "Reset to macOS Arrangement" is on the
//  map too, and the real displays show alignment lines while the map is up in this mode
//  (DisplaySetupCenter.openArrangement), following every drag before it's saved.

import AppKit
import SwiftUI

/// What the map draws: each connected display as a rect on one desk (mm), and — while the desk
/// plays One picture — how that desk maps to the picture group's own canvas.
struct DisplayMapModel: Equatable {
    struct Tile: Equatable {
        var key: String
        /// On the map's desk (mm, y down, the top-left of the bounding box at 0,0).
        var rect: CGRect
        /// In the picture group (One picture).
        var member: Bool
        /// Its size is a guess (no or implausible EDID size): only flagged for the picture.
        var estimated: Bool
    }

    var tiles: [Tile] = []
    var canvas: CGSize = .zero
    /// The picture group shown (One picture), and its layout on its own canvas.
    var group: SpanGroup?
    var groupLayout: SpanLayout?
    /// Map position = group canvas position + `offset`.
    var offset: CGPoint = .zero

    func tile(_ key: String) -> Tile? { tiles.first { $0.key == key } }

    /// Lay the connected displays out. `group`: the picture group to show (its members placed as
    /// the picture places them; the others where macOS puts them beside them).
    static func make(displays: [SpanDisplay], group: SpanGroup?) -> DisplayMapModel {
        var out = DisplayMapModel()
        guard !displays.isEmpty else { return out }
        var all: SpanLayout?
        if let group, let gl = SpanGeometry.solve(group, displays: displays) {
            // The members fixed where the picture has them; everyone else placed from macOS.
            let pseudo = SpanGroup(members: displays.map { d in
                guard let m = gl.member(d.key) else { return SpanMember(key: d.key, name: d.name) }
                return SpanMember(key: d.key, name: d.name, originMM: m.rectMM.origin, sizeMM: m.rectMM.size, rotation: m.rotation)
            }, bezelMM: max(group.bezelMM, 12))
            all = SpanGeometry.solve(pseudo, displays: displays, minimumMembers: 1)
            out.group = group
            out.groupLayout = gl
            if let all, let first = gl.members.first, let mapped = all.member(first.key) {
                out.offset = CGPoint(x: mapped.rectMM.minX - first.rectMM.minX, y: mapped.rectMM.minY - first.rectMM.minY)
            }
        }
        if all == nil {
            // A small gap so neighbouring tiles read as separate panels.
            let plain = SpanGroup(members: displays.map { SpanMember(key: $0.key, name: $0.name) }, bezelMM: 12)
            all = SpanGeometry.solve(plain, displays: displays, minimumMembers: 1)
        }
        guard let all else { return out }
        out.canvas = all.canvasMM
        out.tiles = all.members.map { m in
            let gm = out.groupLayout?.member(m.key)
            return Tile(key: m.key, rect: m.rectMM, member: gm != nil, estimated: gm?.estimatedSize ?? m.estimatedSize)
        }
        return out
    }
}

/// The map: the tiles, Identify (and Reset to macOS Arrangement in One picture) on it, and the
/// remembered displays under it.
struct DisplayMap: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.consoleSettings) private var console
    @ScaledLength(relativeTo: .body) private var mapHeight: CGFloat = 196
    let setup: DisplaySetup?
    /// The selected display (connected or remembered).
    let selected: String?
    /// The picture group shown while the desk plays One picture.
    let group: SpanGroup?

    var body: some View {
        let displays = center.spanDisplays
        let map = DisplayMapModel.make(displays: displays, group: group)
        VStack(alignment: .leading, spacing: Space.s) {
            DisplayMapCanvas(map: map, selected: selected, picture: group != nil, setup: setup)
                .frame(height: mapHeight + (console ? 12 : 0))
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Display map")
            let away = center.remembered
            if !away.isEmpty {
                FlowLayout(spacing: Space.xs, lineSpacing: Space.xs) {
                    Text("Not connected")
                        .settingsText(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, Space.xxs)
                    ForEach(away) { d in
                        RememberedChip(display: d, selected: d.key == selected)
                    }
                }
            }
        }
        .padding(.vertical, Space.xxs)
        .onAppear { arrange() }
        .onChange(of: group) { _, _ in arrange() }
        .onDisappear { center.closeArrangement() }
    }

    /// Alignment lines on the real displays while the map edits the picture.
    private func arrange() {
        if let group {
            center.openArrangement(group.id)
            center.showArrangement(group)
        } else {
            center.closeArrangement()
        }
    }
}

/// A remembered display under the map: dimmed, selectable.
private struct RememberedChip: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    let display: KnownDisplay
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: console ? 3 : 6, style: .continuous)
        Button { Motion.run { center.select(display.key) } } label: {
            HStack(spacing: Space.xxs) {
                Text(display.name ?? "Display").lineLimit(1)
                if !display.own.isEmpty { OwnSettingsDot() }
            }
            .settingsText(.caption)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, 3)
            .background(shape.fill(selected ? (console ? ConsoleInk.surfaceHigh : Color.accentColor.opacity(0.18))
                                            : (console ? ConsoleInk.surface : Color.secondary.opacity(0.1))))
            .overlay(shape.strokeBorder(selected ? (console ? ConsoleInk.signal : Color.accentColor) : Color.clear, lineWidth: 1.5))
            .opacity(selected ? 1 : 0.6)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help("Not connected — its own settings come back when it's plugged in")
        .accessibilityLabel("\(display.name ?? "Display"), not connected")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The small dot that says "this has settings of its own".
struct OwnSettingsDot: View {
    @Environment(\.consoleSettings) private var console
    var body: some View {
        Circle()
            .fill(console ? ConsoleInk.signal : Color.accentColor)
            .frame(width: 6, height: 6)
            .accessibilityLabel("Has settings of its own")
    }
}

/// The desk: the tiles in a well, scaled to fit, with the map's buttons along its bottom edge.
private struct DisplayMapCanvas: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.consoleSettings) private var console
    let map: DisplayMapModel
    let selected: String?
    let picture: Bool
    let setup: DisplaySetup?

    @State private var dragKey: String?
    /// The dragged tile's origin in the GROUP's canvas (snapped), and what it snapped to.
    @State private var snap: SpanArrange.Snap?

    /// Room along the bottom for the map's buttons.
    @ScaledLength(relativeTo: .body) private var strip: CGFloat = 30
    /// Console keys are taller than Classic's small buttons.
    private var buttonRoom: CGFloat { console ? strip + 12 : strip }

    private struct Fit { var k: CGFloat; var offset: CGPoint }

    private func fit(_ size: CGSize) -> Fit {
        let pad: CGFloat = 14
        let w = max(map.canvas.width, 1), h = max(map.canvas.height, 1)
        let availW = max(size.width - 2 * pad, 1), availH = max(size.height - 2 * pad - buttonRoom, 1)
        let k = max(min(availW / w, availH / h), 0.0001)
        return Fit(k: k, offset: CGPoint(x: (size.width - w * k) / 2, y: pad + (availH - h * k) / 2))
    }

    /// A tile's rect on the map (mm), the dragged one where it's being dropped.
    private func rect(_ t: DisplayMapModel.Tile) -> CGRect {
        if t.key == dragKey, let s = snap {
            return CGRect(origin: CGPoint(x: s.origin.x + map.offset.x, y: s.origin.y + map.offset.y), size: t.rect.size)
        }
        return t.rect
    }

    var body: some View {
        GeometryReader { geo in
            let f = fit(geo.size)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: console ? 4 : 10, style: .continuous)
                    .fill(console ? ConsoleInk.well : Color.secondary.opacity(0.08))
                ForEach(map.tiles, id: \.key) { t in tile(t, fit: f) }
                guides(fit: f)
                buttons
                    .frame(width: geo.size.width - 2 * Space.xs, height: buttonRoom, alignment: .bottomTrailing)
                    .offset(x: Space.xs, y: geo.size.height - buttonRoom - Space.xs)
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: Space.xs) {
            if picture, let g = map.group {
                Button(scaled: "Reset to macOS Arrangement") {
                    let id = g.id
                    Motion.run { center.updateSpan(id) { $0 = SpanArrange.reset($0) } }
                }
                .disabled(!g.members.contains { $0.originMM != nil })
                .help("Place the displays as System Settings › Displays arranges them")
            }
            if roster.displays.count > 1 {
                Button(scaled: "Identify") { center.identify() }
                    .help("Shows each display's number on it for a few seconds")
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private func number(_ key: String) -> Int { (roster.displays.firstIndex { $0.key == key } ?? -1) + 1 }

    private func tile(_ t: DisplayMapModel.Tile, fit f: Fit) -> some View {
        let r = rect(t)
        let w = max(r.width * f.k - 3, 1), h = max(r.height * f.k - 3, 1)
        // (Same on all has no rows for one display: nothing shows as picked.)
        let isSelected = t.key == selected && setup?.play != .same
        let out = picture && !t.member
        let name = roster.display(t.key)?.name ?? "Display"
        // Own settings in effect here (Different on each, or beside / under a span on what it
        // doesn't cover): the dot, and a mark for a surface that's Off, a colour or an image.
        let own = setup.map { $0.ownSettingsApply && !center.effectiveOwn(t.key, in: $0).isEmpty } ?? false
        let marks = setup.map { s in TileMark.marks(DisplaySurface.allCases.map { center.content(t.key, in: s, surface: $0) }) } ?? []
        let shape = RoundedRectangle(cornerRadius: console ? 3 : 6, style: .continuous)
        let fill: Color = console ? (isSelected ? ConsoleInk.surfaceHigh : ConsoleInk.surface)
                                  : (isSelected ? Color.accentColor.opacity(0.30) : Color.accentColor.opacity(0.13))
        let stroke: Color = isSelected ? (console ? ConsoleInk.signal : Color.accentColor)
                                       : (console ? ConsoleInk.outline : Color.accentColor.opacity(0.55))
        return DisplayTileFace(number: number(t.key), name: name, own: own, marks: marks,
                               estimated: picture && t.member && t.estimated, height: h)
            .frame(width: w, height: h)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: out ? [4, 3] : [])))
            .opacity(out ? 0.5 : 1)
            .contentShape(shape)
            .offset(x: f.offset.x + r.minX * f.k + 1.5, y: f.offset.y + r.minY * f.k + 1.5)
            .onTapGesture { Motion.run { center.select(t.key) } }
            .gesture(drag(t, k: f.k), including: picture && t.member ? .all : .subviews)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Display \(number(t.key)), \(name)\(out ? ", not in the picture" : "")"
                                + (picture && t.member && t.estimated ? ", size estimated" : "")
                                + marks.map { ", " + $0.spoken }.joined())
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { center.select(t.key) }
    }

    private func drag(_ t: DisplayMapModel.Tile, k: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                guard let g = map.group, let gl = map.groupLayout, let m = gl.member(t.key) else { return }
                if dragKey != t.key {
                    dragKey = t.key
                    center.select(t.key)
                }
                let o = CGPoint(x: m.rectMM.minX + v.translation.width / k, y: m.rectMM.minY + v.translation.height / k)
                let others = gl.members.filter { $0.key != t.key }.map(\.rectMM)
                let s = SpanArrange.snap(o, size: m.rectMM.size, others: others, bezelMM: CGFloat(g.bezelMM),
                                         toleranceMM: 8 / k)
                snap = s
                center.previewArrangement(SpanArrange.moved(g, layout: gl, key: t.key, to: s.origin))
            }
            .onEnded { _ in
                let moved: SpanGroup? = {
                    guard let g = map.group, let gl = map.groupLayout, let s = snap else { return nil }
                    return SpanArrange.moved(g, layout: gl, key: t.key, to: s.origin)
                }()
                dragKey = nil
                snap = nil
                if let moved { center.updateSpan(moved.id) { $0 = moved } }
            }
    }

    @ViewBuilder
    private func guides(fit f: Fit) -> some View {
        if let s = snap {
            let color: Color = console ? ConsoleInk.signal : Color.accentColor
            if let x = s.x {
                Rectangle().fill(color).frame(width: 1, height: map.canvas.height * f.k + 16)
                    .offset(x: f.offset.x + (x + map.offset.x) * f.k, y: f.offset.y - 8)
            }
            if let y = s.y {
                Rectangle().fill(color).frame(width: map.canvas.width * f.k + 16, height: 1)
                    .offset(x: f.offset.x - 8, y: f.offset.y + (y + map.offset.y) * f.k)
            }
        }
    }
}

/// What a tile marks beside its number: a surface showing a colour (its swatch), an image or
/// nothing (Off) — once per kind, the screensaver's first.
enum TileMark: Hashable {
    case color(String)
    case image
    case off

    static func marks(_ contents: [DisplayContent]) -> [TileMark] {
        var out: [TileMark] = []
        for c in contents {
            let m: TileMark?
            switch c {
            case .color(let hex): m = .color(hex)
            case .image: m = .image
            case .off: m = .off
            case .style: m = nil
            }
            if let m, !out.contains(m) { out.append(m) }
        }
        return out
    }

    var spoken: String {
        switch self {
        case .color: return "a colour"
        case .image: return "an image"
        case .off: return "off"
        }
    }
}

/// One mark, as small as the dot beside it.
private struct TileMarkView: View {
    @Environment(\.consoleSettings) private var console
    @ScaledLength(relativeTo: .caption2) private var size: CGFloat = 9
    let mark: TileMark

    var body: some View {
        switch mark {
        case .color(let hex):
            let rgb = DisplayContent.color(hex).rgb ?? (0, 0, 0)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b))
                .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(console ? ConsoleInk.hairline : Color.primary.opacity(0.35), lineWidth: 1))
                .frame(width: size, height: size)
        case .image:
            Image(systemName: "photo").font(.system(size: size, weight: .semibold))
        case .off:
            Image(systemName: "circle.slash").font(.system(size: size, weight: .semibold))
        }
    }
}

/// A tile's face: the Identify number, the name, and flags — as much as its size allows.
private struct DisplayTileFace: View {
    @Environment(\.consoleSettings) private var console
    let number: Int
    let name: String
    let own: Bool
    var marks: [TileMark] = []
    let estimated: Bool
    let height: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: Space.xxs) {
                Text("\(number)").textRole(.headline).monospacedDigit()
                if own { OwnSettingsDot() }
                ForEach(marks, id: \.self) { TileMarkView(mark: $0) }
            }
            if height > 40 {
                Text(name).textRole(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            if estimated, height > 54 {
                Text("Size estimated").textRole(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(console ? ConsoleInk.signalInk : Color.orange)
            }
        }
        .padding(.horizontal, 3)
        .foregroundStyle(console ? ConsoleInk.ink : Color.primary)
    }
}
