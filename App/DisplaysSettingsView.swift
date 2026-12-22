//  DisplaysSettingsView.swift — Settings › Displays (issues #7, #5 and #9), in both looks.
//
//    1. The display map (DisplayMap.swift): every connected display to scale, numbered as
//       Identify shows them. A click selects a display; ⇧/⌘-click selects several, to span them.
//       Displays that aren't connected aren't shown (owner, #9): their own settings stay with
//       them (Library.knownDisplays) and come back when plugged in.
//    2. The selected display's panel, right under the map (no desk-wide mode first — #9):
//         • its header: the number, the name, Reset All while it has settings of its own;
//         • Screensaver and Wallpaper: Same as Others (the default) · a style · Colour · Image ·
//           Off, each surface separately, with the colour well or the picture under it — for
//           the surfaces its span doesn't cover;
//         • Span: Not Spanned · Span with <a display> · Join Span (Displays 2 + 3) — or, in a
//           span, Spanned with … · Leave Span; then the span's own section (SpanArrangeEditor:
//           Covers, Style, Fill, Bezel gap, its Size; the map arranges it);
//         • More (closed until opened): frame rate, quality, music and the lock screen picture.
//       A display's own settings always apply (Shared/DisplaySetup.swift, "The 1.8 rule"); they
//       belong to the display (Library.knownDisplays) and come back on any desk.
//       Several displays selected: "Span These Displays" instead.
//    3. Music (two displays or more): on every display, or on one (Main / a chosen display) with
//       what the others do meanwhile — DisplaySetup.music. With music on every display and the
//       selected display in a span, which member carries music inside it (SpanGroup.musicDisplay).
//    4. Setups: when a new display connects, and every saved combination (renamable, Delete).
//
//  No prose under the sections (owner, 2026-12): a short inline flag only where something
//  needs action (Size estimated, a style that can't span).
//
//  The pane shows whenever a display other than the built-in has ever been seen
//  (SettingsPane.showsDisplays).

import AppKit
import SwiftUI

struct DisplaysSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var roster = DisplayRoster.shared
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var wallpaper = WallpaperController.shared

    /// The display whose panel shows: the one picked on the map, else the first connected one.
    private var selectedKey: String? {
        if let s = center.selected, roster.display(s) != nil { return s }
        return roster.displays.first?.key
    }

    private func number(_ key: String) -> Int? { roster.displays.firstIndex { $0.key == key }.map { $0 + 1 } }

    var body: some View {
        let setup = center.current
        let sel = selectedKey
        let multi = center.multi.filter { roster.display($0) != nil }
        let group = multi.count < 2 ? sel.flatMap { setup?.span(containing: $0) } : nil
        Section {
            DisplayMap(setup: setup, selected: sel, multi: multi.count >= 2 ? multi : [],
                       group: group ?? setup?.spans.first, editing: group != nil)
        } header: {
            SettingsHeader("Displays", beta: true)
        }
        .consoleModuleSection()

        if multi.count >= 2 {
            SpanTheseSection(keys: multi)
        } else if let setup, let sel, let d = roster.display(sel) {
            DisplayPanel(display: d, number: number(d.key) ?? 1, setup: setup, own: model.library.ownSettings(d.key))
        }
        // One display: what spanning is, for when a second one connects.
        if roster.displays.count < 2 {
            OnePictureTeaser()
                .consoleModuleSection()
        }
        if let setup, roster.displays.count > 1 {
            MusicPlacementSection(setup: setup, group: group)
        }

        SetupsSection(current: setup)
    }
}

/// The selected (connected) display: its own rows and the Span pop-up; the span's section when
/// it's in one; More.
private struct DisplayPanel: View {
    @ObservedObject private var roster = DisplayRoster.shared
    let display: DisplayInfo
    let number: Int
    let setup: DisplaySetup
    let own: DisplayOverrides

    var body: some View {
        let group = setup.span(containing: display.key)
        // Its own rows for what no span draws on it (a member keeps the other surface's).
        let free = DisplaySurface.allCases.filter { !(group?.covers($0) ?? false) }
        Section {
            DisplayOwnRows(key: display.key, overrides: own, surfaces: free)
            if roster.displays.count > 1 {
                SpanRow(key: display.key, setup: setup)
            }
            // (In this section, not one of its own: a header-less section leaves an empty band
            // in Console.)
            DisplayMoreRows(key: display.key, overrides: own)
        } header: {
            DisplayHeader(number: number, name: display.name) {
                if !own.isEmpty { ResetAllButton(key: display.key) }
            }
        }
        if let group {
            SpanSection(group: group, display: display)
        }
    }
}

/// Span: whether the display is in a span, and the way in or out — Not Spanned · Span with <a
/// display> · Join Span (Displays 2 + 3); in a span: Spanned with … · Leave Span.
private struct SpanRow: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let key: String
    let setup: DisplaySetup

    private enum Choice: Hashable { case none, with(String), join(UUID), current(UUID) }

    private func number(_ k: String) -> Int { (roster.displays.firstIndex { $0.key == k } ?? -1) + 1 }
    private func name(_ k: String) -> String { roster.display(k)?.name ?? setup.names[k] ?? "Display" }

    /// "LG HDR 4K" for one display, "Displays 2 + 3" for several.
    private func names(_ keys: [String]) -> String {
        keys.count == 1 ? menuName(name(keys[0]), limit: 28)
                        : "Displays " + keys.map { "\(number($0))" }.sorted().joined(separator: " + ")
    }

    var body: some View {
        let g = setup.span(containing: key)
        LabeledContent {
            ContentPopUp(title: "Span", selection: Binding(get: { g.map { .current($0.id) } ?? .none }, set: pick),
                         groups: choices(g))
        } label: {
            Text("Span")
        }
    }

    private func choices(_ g: SpanGroup?) -> [[(title: String, value: Choice)]] {
        if let g {
            let others = g.members.map(\.key).filter { $0 != key }
            return [[("Spanned with \(names(others))", .current(g.id))], [("Leave Span", .none)]]
        }
        var ways: [(title: String, value: Choice)] = []
        for d in roster.displays where d.key != key && setup.span(containing: d.key) == nil {
            ways.append(("Span with \(menuName(d.name, limit: 28))", .with(d.key)))
        }
        for sg in setup.spans {
            ways.append(("Join Span (\(names(sg.members.map(\.key))))", .join(sg.id)))
        }
        return [[("Not Spanned", .none)], ways].filter { !$0.isEmpty }
    }

    private func pick(_ c: Choice) {
        let k = key
        switch c {
        case .current: return
        case .none:
            Motion.run { center.leaveSpan(k) }
        case .with(let other):
            let order = roster.displays.map(\.key)
            let pair = [k, other].sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
            Motion.run { _ = center.createSpan(pair) }
        case .join(let id):
            Motion.run { center.joinSpan(k, id) }
        }
    }
}

/// Several displays selected on the map (⇧/⌘-click): span them.
private struct SpanTheseSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let keys: [String]

    var body: some View {
        let numbers = keys.compactMap { k in roster.displays.firstIndex { $0.key == k }.map { $0 + 1 } }.sorted()
        Section {
            LabeledContent {
                Button(scaled: "Span These Displays") { Motion.run { center.spanSelected() } }
                    .fixedSize()
            } label: {
                HStack(spacing: Space.xxs) {
                    ForEach(numbers, id: \.self) { DisplayNumberBadge(number: $0) }
                }
            }
        } header: {
            SettingsHeader("\(keys.count) Displays Selected")
        }
    }
}

/// The display's number in a small key.
struct DisplayNumberBadge: View {
    let number: Int
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var size: CGFloat = 18

    var body: some View {
        Text("\(number)")
            .textRole(console ? .readout : .captionEmphasis)
            .monospacedDigit()
            .frame(minWidth: size, minHeight: size)
            .background(RoundedRectangle(cornerRadius: console ? 3 : 5, style: .continuous)
                .fill(console ? ConsoleInk.surfaceHigh : Color.secondary.opacity(0.16)))
            .accessibilityLabel("Display \(number)")
    }
}

/// "Reset All": every one of a display's own settings back to the default.
struct ResetAllButton: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    let key: String

    var body: some View {
        Button { Motion.run { center.reset(key) } } label: { Text("Reset All").settingsText(.caption) }
            .buttonStyle(.plain)
            .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
            .fixedSize()
            .help("Every setting of this display back to the same as the others")
    }
}

/// Where music shows on this desk (DisplaySetup.music, MusicPlacement): on every display, or on
/// one — and what the others do while it plays. With a span playing and music on every display,
/// the span's member that carries it (SpanGroup.musicDisplay): one place for music.
private struct MusicPlacementSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let setup: DisplaySetup
    /// The selected display's span, if any.
    let group: SpanGroup?

    private var placement: MusicPlacement { setup.music ?? MusicPlacement() }

    /// The pop-up's value for a target: "all", "main", or "k:" + a display key.
    private static func token(_ t: MusicPlacement.Target) -> String {
        switch t {
        case .all: return "all"
        case .one(nil): return "main"
        case .one(let k?): return "k:" + k
        }
    }

    private static func target(_ token: String) -> MusicPlacement.Target {
        switch token {
        case "all": return .all
        case "main": return .one(nil)
        default: return .one(String(token.dropFirst(2)))
        }
    }

    var body: some View {
        let p = placement
        Section {
            LabeledContent("Music on") {
                SettingsPopUp(title: "Music on", selection: Binding(get: { Self.token(p.target) }, set: { t in
                    var next = p
                    next.target = Self.target(t)
                    Motion.run { center.setMusic(next) }
                }), options: targetOptions(p))
            }
            if p.target != .all {
                LabeledContent("Other displays") {
                    SettingsPopUp(title: "Other displays", selection: Binding(get: { p.others }, set: { o in
                        var next = p
                        next.others = o
                        Motion.run { center.setMusic(next) }
                    }), options: [("Keep Playing", MusicPlacement.Others.keepPlaying), ("Backdrop Continues", .backdrop),
                                  ("Artwork Spans", .artwork), ("Off", .off)])
                }
            } else if let group, setup.spans.contains(where: { $0.id == group.id }) {
                LabeledContent("In the span") {
                    SettingsPopUp(title: "In the span",
                                  selection: Binding(get: { group.musicDisplay }, set: { v in
                                      let id = group.id
                                      Motion.run { center.updateSpan(id) { $0.musicDisplay = v } }
                                  }),
                                  options: spanOptions(group))
                }
            }
        } header: {
            SettingsHeader("Music")
        }
    }

    private func name(_ key: String) -> String {
        roster.display(key)?.name ?? setup.names[key] ?? "Display"
    }

    private func targetOptions(_ p: MusicPlacement) -> [(title: String, value: String)] {
        var out: [(title: String, value: String)] = [("All Displays", "all"), ("Main Display", "main")]
        out += roster.displays.map { (menuName($0.name, limit: 30), "k:" + $0.key) }
        // A display picked before that isn't connected now still reads as itself.
        if case .one(let k?) = p.target, roster.display(k) == nil { out.append((menuName(name(k), limit: 30), "k:" + k)) }
        return out
    }

    /// Automatic (macOS's main display if it's in the span, else the largest), then each member.
    private func spanOptions(_ group: SpanGroup) -> [(title: String, value: String?)] {
        var auto = group
        auto.musicDisplay = nil
        let autoKey = SpanGeometry.solve(auto, displays: center.spanDisplays)?.musicKey
        let autoTitle = autoKey.map { "Automatic (\(menuName(name($0), limit: 22)))" } ?? "Automatic"
        return [(autoTitle, nil)] + group.members.map { (menuName(name($0.key), limit: 30), String?.some($0.key)) }
    }
}

/// With one display: what One picture is, so it's known before a second display is plugged in —
/// two screens drawn as one picture (a sun setting across the seam), one line, nothing to press.
private struct OnePictureTeaser: View {
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .body) private var height: CGFloat = 92

    var body: some View {
        Section {
            HStack(alignment: .center, spacing: Space.m) {
                picture
                    .frame(width: height * 2.35, height: height)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Span across")
                        .settingsText(console ? .consoleBodySmallEmphasis : .calloutEmphasis)
                    Text("Connect another display to stretch one wallpaper across both, sized to the real screens.")
                        .settingsText(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Space.xxs)
            .accessibilityElement(children: .combine)
        }
    }

    /// Two panels, one sunset: the sun sits across the bezel so it reads as a single image.
    private var picture: some View {
        Canvas { g, size in
            let gap = size.height * 0.07
            let w = (size.width - gap) / 2, h = size.height * 0.82
            let y = (size.height - h) / 2 - size.height * 0.04
            let left = CGRect(x: 0, y: y, width: w, height: h)
            let right = CGRect(x: w + gap, y: y, width: w, height: h)
            let whole = CGRect(x: 0, y: y, width: size.width, height: h)
            let sky = Gradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.45), Color(red: 0.93, green: 0.48, blue: 0.30),
                                        Color(red: 0.99, green: 0.78, blue: 0.45)])
            for panel in [left, right] {
                var c = g
                c.clip(to: Path(roundedRect: panel, cornerRadius: 3))
                c.fill(Path(whole), with: .linearGradient(sky, startPoint: CGPoint(x: 0, y: whole.minY),
                                                          endPoint: CGPoint(x: 0, y: whole.maxY)))
                let sun = CGRect(x: size.width / 2 - h * 0.22, y: whole.minY + h * 0.42, width: h * 0.44, height: h * 0.44)
                c.fill(Path(ellipseIn: sun), with: .color(Color(red: 1, green: 0.93, blue: 0.75)))
                c.fill(Path(CGRect(x: 0, y: whole.minY + h * 0.72, width: size.width, height: h * 0.28)),
                       with: .color(Color(red: 0.12, green: 0.14, blue: 0.24)))
                g.stroke(Path(roundedRect: panel, cornerRadius: 3), with: .color(.primary.opacity(0.35)), lineWidth: 1)
            }
            // stands
            for panel in [left, right] {
                let s = CGRect(x: panel.midX - w * 0.08, y: panel.maxY, width: w * 0.16, height: size.height - panel.maxY)
                g.fill(Path(s), with: .color(.primary.opacity(0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}
