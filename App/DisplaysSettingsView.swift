//  DisplaysSettingsView.swift — Settings › Displays (issues #7 and #5), in both looks.
//
//    1. The display map (DisplayMap.swift): every connected display to scale, numbered as
//       Identify shows them; remembered displays that aren't connected under it, dimmed. A click
//       selects a display.
//    2. One question: how the displays play — Same on all · Each its own · One picture — and
//       only that choice's rows under it:
//         • Same on all: nothing more;
//         • Each its own: the selected display's own settings, each "Uses the default" until
//           it's changed (a dot and Reset when it is). They belong to the display: stored once
//           per display (Library.knownDisplays) and back on any desk it's plugged into;
//         • One picture: the map edits the arrangement; the picture's rows and the selected
//           display's (Part of the picture, its size) — SpanArrangeEditor.swift.
//       A remembered display that isn't connected shows its own settings (and Forget) whatever
//       the desk plays.
//    3. Setups: when a new display connects, and every saved combination (renamable, Delete).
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
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth

    /// The display whose rows show: the one picked on the map (connected or remembered), else
    /// the first connected one.
    private var selectedKey: String? {
        if let s = center.selected, roster.display(s) != nil || model.library.knownDisplay(s) != nil { return s }
        return roster.displays.first?.key
    }

    private func number(_ key: String) -> Int? { roster.displays.firstIndex { $0.key == key }.map { $0 + 1 } }

    var body: some View {
        let setup = center.current
        let play = setup?.play ?? .same
        let sel = selectedKey
        let group = play == .picture ? (sel.flatMap { setup?.span(containing: $0) } ?? setup?.spans.first) : nil
        Section {
            DisplayMap(setup: setup, selected: sel, group: group)
            if setup != nil {
                SettingsValueRow("How they play", valueWidth: segmentWidth) {
                    ScaledSegmentedPicker(title: "How they play",
                                          selection: Binding(get: { play }, set: { p in
                                              // Span across needs a second display: with one, the
                                              // choice stays put and the preview below says why
                                              guard p != .picture || roster.displays.count > 1 else { return }
                                              Motion.run { center.setPlay(p) }
                                          }),
                                          options: playOptions, fills: true)
                }
            }
        } header: {
            SettingsHeader("Displays", beta: true)
        }
        .consoleModuleSection()
        if roster.displays.count < 2 {
            OnePictureTeaser()
                .consoleModuleSection()
        }

        if let sel, roster.display(sel) == nil, let known = model.library.knownDisplay(sel) {
            DisplayOwnSettingsSection(key: sel, number: nil, name: known.name ?? "Display", connected: false,
                                      overrides: known.own)
        } else if let setup, let sel, let d = roster.display(sel) {
            switch play {
            case .same:
                EmptyView()
            case .each:
                DisplayOwnSettingsSection(key: d.key, number: number(d.key), name: d.name, connected: true,
                                          overrides: model.library.ownSettings(d.key))
            case .picture:
                if let group {
                    PictureSection(group: group, setup: setup)
                    PictureDisplaySection(display: d, number: number(d.key) ?? 0, group: group, setup: setup)
                }
            }
        }

        SetupsSection(current: setup)
    }

    /// Named for what each does (owner, 2026-12-01: "Same on all" read as one screen; span must be
    /// an explicit choice). Span across is always offered; with one display it explains instead.
    private var playOptions: [(title: String, value: DisplaySetup.Play)] {
        [("Same on each", .same), ("Different on each", .each), ("Span across", .picture)]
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

/// A row's title with the dot and Reset while it's changed.
private struct OverrideLabel: View {
    let title: String
    let overridden: Bool
    let reset: () -> Void
    @Environment(\.consoleSettings) private var console

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(title).lineLimit(1)
            if overridden {
                OwnSettingsDot()
                Button(action: reset) {
                    Text("Reset").settingsText(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                .help("Back to the default")
            }
        }
    }
}

/// One display's own settings (Each its own, or a remembered display): each "Uses the default"
/// until it's changed.
private struct DisplayOwnSettingsSection: View {
    @State private var confirmForget = false
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperController.shared
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    let key: String
    let number: Int?
    let name: String
    let connected: Bool
    let overrides: DisplayOverrides

    private func set(_ change: @escaping (inout DisplayOverrides) -> Void) {
        let k = key
        Motion.run { center.setOverride(k, change) }
    }

    var body: some View {
        let o = overrides
        let w = wallpaper.settings
        Section {
            LabeledContent {
                SettingsPopUp(title: "Screensaver", selection: Binding(get: { o.screensaverStyle },
                                                                       set: { v in set { $0.screensaverStyle = v } }),
                              options: styleOptions(defaultName: nil))
            } label: {
                OverrideLabel(title: "Screensaver", overridden: o.screensaverStyle != nil) { set { $0.screensaverStyle = nil } }
            }
            if w.enabled {
                Toggle(isOn: Binding(get: { o.wallpaperOn ?? true },
                                     set: { v in set { $0.wallpaperOn = v ? nil : false } })) {
                    OverrideLabel(title: "Live wallpaper", overridden: o.wallpaperOn != nil) { set { $0.wallpaperOn = nil } }
                }
                .formSwitchSize()
                if o.wallpaperOn ?? true {
                    wallpaperRows(o, w)
                }
            }
        } header: {
            DisplayHeader(number: number, name: name, detail: connected ? nil : "Not connected") {
                HStack(spacing: Space.s) {
                    if !o.isEmpty {
                        Button { Motion.run { center.reset(key) } } label: { Text("Reset All").settingsText(.caption) }
                            .buttonStyle(.plain)
                            .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                            .fixedSize()
                    }
                    if !connected {
                        Button { confirmForget = true } label: { Text("Forget").settingsText(.caption) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red)
                            .fixedSize()
                            .help("Forget this display and its settings")
                            .confirmationDialog("Forget \(name)?", isPresented: $confirmForget) {
                                Button("Forget", role: .destructive) { Motion.run { center.forget(key) } }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Its own settings are removed. If you plug it in again it starts with the default.")
                            }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func wallpaperRows(_ o: DisplayOverrides, _ w: WallpaperSettings) -> some View {
        if !w.followsScreensaver {
            LabeledContent {
                SettingsPopUp(title: "Wallpaper", selection: Binding(get: { o.wallpaperStyle },
                                                                     set: { v in set { $0.wallpaperStyle = v } }),
                              options: styleOptions(defaultName: wallpaper.currentPreset?.name))
            } label: {
                OverrideLabel(title: "Wallpaper", overridden: o.wallpaperStyle != nil) { set { $0.wallpaperStyle = nil } }
            }
        }
        LabeledContent {
            SettingsPopUp(title: "Frame rate", selection: Binding(get: { o.frameRateLimit },
                                                                  set: { v in set { $0.frameRateLimit = v } }),
                          options: frameRateOptions)
        } label: {
            OverrideLabel(title: "Frame rate", overridden: o.frameRateLimit != nil) { set { $0.frameRateLimit = nil } }
        }
        LabeledContent {
            SettingsPopUp(title: "Quality", selection: Binding(get: { o.quality }, set: { v in set { $0.quality = v } }),
                          options: [("Uses the default (\(w.quality.title))", String?.none)]
                            + WallpaperSettings.Quality.allCases.map { ($0.title, String?.some($0.rawValue)) })
        } label: {
            OverrideLabel(title: "Quality", overridden: o.quality != nil) { set { $0.quality = nil } }
        }
        LabeledContent {
            SettingsPopUp(title: "Music", selection: Binding(get: { o.music }, set: { v in set { $0.music = v } }),
                          options: [("Uses the default (\(defaultMusic))", MusicSpec.Display?.none)]
                            + MusicSpec.Display.allCases.map { ($0.label, MusicSpec.Display?.some($0)) })
        } label: {
            OverrideLabel(title: "Music", overridden: o.music != nil) { set { $0.music = nil } }
        }
        Toggle(isOn: Binding(get: { o.lockPicture ?? w.lockScreen },
                             set: { v in set { $0.lockPicture = v == w.lockScreen ? nil : v } })) {
            OverrideLabel(title: "Lock screen picture", overridden: o.lockPicture != nil) { set { $0.lockPicture = nil } }
        }
        .formSwitchSize()
    }

    /// "Uses the default", then every style.
    private func styleOptions(defaultName: String?) -> [(title: String, value: UUID?)] {
        [(defaultName.map { "Uses the default (\(menuName($0, limit: 24)))" } ?? "Uses the default", nil)]
            + model.library.presets.map { (menuName($0.name), UUID?.some($0.id)) }
    }

    private var defaultMusic: String {
        let ms = model.library.musicSettings
        return ms.drawsOnWallpaper ? ms.displayMode.label : "Off"
    }

    /// Uses the default, the display's own rate, then every exact divisor under it.
    private var frameRateOptions: [(title: String, value: Double?)] {
        let refresh = DisplayRefresh.rate(key)
        let limit = model.library.frameRate ?? 120
        var out: [(String, Double?)] = [("Uses the default (\(min(limit, Int(refresh))) fps)", nil),
                                        ("Display Rate (\(Int(refresh)) fps)", 0)]
        for f in WallpaperBudget.ladder where f < refresh - 0.5 { out.append(("\(Int(f)) fps", f)) }
        return out
    }
}

enum DisplayRefresh {
    /// A connected display's refresh rate (60 for one that isn't a real screen: shots, demos,
    /// a remembered display).
    static func rate(_ key: String) -> Double {
        let s = NSScreen.screens.first { DisplayIdentity.key($0) == key }
        return Double(s?.maximumFramesPerSecond ?? 60)
    }
}

/// When a new display connects, and every saved combination of displays.
private struct SetupsSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    let current: DisplaySetup?

    var body: some View {
        Section {
            LabeledContent("When a new display connects") {
                SettingsPopUp(title: "When a new display connects",
                              selection: Binding(get: { center.newDisplayPolicy }, set: { center.setNewDisplayPolicy($0) }),
                              options: [("Ask", DisplayPrefs.NewDisplay.ask), ("Use Same as Others", .same),
                                        ("Do Nothing", .nothing)])
            }
            ForEach(center.setups) { s in SetupRow(setup: s, isCurrent: s.id == current?.id) }
        } header: {
            SettingsHeader("Setups")
        }
    }
}

/// One saved setup: its name (editable), what it is, Delete.
private struct SetupRow: View {
    @State private var confirmDelete = false
    @ObservedObject private var center = DisplaySetupCenter.shared
    let setup: DisplaySetup
    let isCurrent: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $text, prompt: Text(setup.autoName))
                    .textFieldStyle(.plain)
                    .labelsHidden()          // the name itself, at the row's start (not a "Name" row)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, f in if !f { commit() } }
                    .accessibilityLabel("Setup name")
                Text(detail).settingsText(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isCurrent {
                Button { confirmDelete = true } label: { Text("Delete").settingsText(.caption) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .help("Forget this setup")
                    .confirmationDialog("Delete “\(setup.name ?? setup.autoName)”?", isPresented: $confirmDelete) {
                        Button("Delete", role: .destructive) { Motion.run { center.delete(setup.id) } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Its arrangement and picture are removed. The displays keep their own settings.")
                    }
            }
        }
        .onAppear { text = setup.name ?? "" }
        .onChange(of: setup.name) { _, n in if !focused { text = n ?? "" } }
    }

    private var detail: String {
        let n = setup.displays.count
        let how: String
        switch setup.play {
        case .same: how = "Same on each"
        case .each: how = "Different on each"
        case .picture: how = "Span across"
        }
        let what = "\(n) display\(n == 1 ? "" : "s") · \(how)"
        return isCurrent ? "In use · " + what : what
    }

    private func commit() {
        guard text != (setup.name ?? "") else { return }
        center.rename(setup.id, to: text)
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
