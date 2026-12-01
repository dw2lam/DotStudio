//  DisplaysSettingsView.swift — Settings › Displays (issue #7), in both looks.
//
//    • Displays: "Same on every display" / "Customise each display", Identify Displays (a big
//      number on each display — the same numbers as here), and when a new display connects.
//    • Customise: a section per connected display — each setting "Same as default" until it's
//      changed; a changed one shows a dot and Reset. Only what changes that display's output:
//      the wallpaper's rows only while the live wallpaper is on.
//    • SPAN SLOT: a display linked into a span group (#5) shows in its group's section (members,
//      Unlink). The arrangement editor plugs in here in the span pass.
//    • Not connected: displays remembered from other setups, dimmed.
//    • Setups: every saved set of displays (named from its displays; renamable; Delete).
//
//  The pane shows while more than one display is connected, or any display has settings of its
//  own (SettingsPane.Group.panes).

import AppKit
import SwiftUI

struct DisplaysSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var roster = DisplayRoster.shared
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var wallpaper = WallpaperController.shared
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    @Environment(\.consoleSettings) private var console

    var body: some View {
        let setup = center.current
        let mode = setup?.mode ?? .same
        Section {
            SettingsValueRow("Displays", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "Displays",
                                      selection: Binding(get: { mode }, set: { center.setMode($0) }),
                                      options: [("Same on Every Display", DisplaySetup.Mode.same),
                                                ("Customise Each", .custom)],
                                      fills: true)
            }
            LabeledContent("When a new display connects") {
                SettingsPopUp(title: "When a new display connects",
                              selection: Binding(get: { center.newDisplayPolicy }, set: { center.setNewDisplayPolicy($0) }),
                              options: [("Ask", DisplayPrefs.NewDisplay.ask), ("Use Same as Others", .same),
                                        ("Do Nothing", .nothing)])
            }
            if roster.isMulti {
                LabeledContent("Which is which") {
                    Button(scaled: "Identify Displays") { center.identify() }
                        .help("Shows each display's number on it for a few seconds")
                }
            }
        } header: {
            SettingsHeader("Displays")
        } footer: {
            SettingsNote(mode == .same
                         ? "Every display plays the same screensaver and wallpaper. A display you plug in later just follows."
                         : "Each display starts the same as the others; change only what should differ. Ask shows a card when DotStudio isn't a new display's screensaver yet.")
        }

        if let setup {
            if mode == .same {
                Section {
                    ForEach(Array(roster.displays.enumerated()), id: \.element.key) { i, d in
                        DisplayNameRow(number: i + 1, display: d, detail: setup.span(containing: d.key) != nil ? "In a span" : "Same as others")
                    }
                } header: {
                    SettingsHeader(setup.title)
                }
            } else {
                ForEach(Array(roster.displays.enumerated()), id: \.element.key) { i, d in
                    if setup.span(containing: d.key) == nil {
                        DisplayOverridesSection(number: i + 1, display: d, overrides: setup.custom[d.key] ?? DisplayOverrides())
                    }
                }
            }
            // SPAN SLOT (#5): one section per span group. The span pass adds the arrangement editor.
            ForEach(setup.spans) { g in SpanGroupSection(group: g, setup: setup) }
        }

        let away = unplugged(setup)
        if !away.isEmpty {
            Section {
                ForEach(away, id: \.key) { a in
                    LabeledContent {
                        Text(a.detail).settingsText(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } label: {
                        Text(a.name).lineLimit(1)
                    }
                    .opacity(0.55)
                }
            } header: {
                SettingsHeader("Not Connected")
            } footer: {
                SettingsNote("Their settings come back when you plug them in again.")
            }
        }

        Section {
            ForEach(center.setups) { s in SetupRow(setup: s, isCurrent: s.id == setup?.id) }
        } header: {
            SettingsHeader("Setups")
        } footer: {
            SettingsNote("DotStudio remembers each set of displays you use. Plugging into one again brings its settings back.")
        }
    }

    /// Displays remembered in other setups that aren't connected now: their own settings, if any.
    private func unplugged(_ current: DisplaySetup?) -> [(key: String, name: String, detail: String)] {
        let connected = Set(roster.displays.map(\.key))
        var out: [String: (name: String, detail: String, seen: Double)] = [:]
        for s in model.library.displaySetups ?? [] {
            for k in s.displays where !connected.contains(k) {
                let n = s.custom[k]?.count ?? 0
                let detail = n > 0 && s.mode == .custom
                    ? "\(n) setting\(n == 1 ? "" : "s") of its own in \(s.title)" : "In \(s.title)"
                if (out[k]?.seen ?? -1) < (s.seen ?? 0) { out[k] = (s.names[k] ?? "Display", detail, s.seen ?? 0) }
            }
        }
        return out.sorted { $0.value.seen > $1.value.seen }.prefix(8).map { ($0.key, $0.value.name, $0.value.detail) }
    }
}

/// A display's number (as Identify Displays shows it on the display) and name.
private struct DisplayNameRow: View {
    let number: Int
    let display: DisplayInfo
    let detail: String

    var body: some View {
        LabeledContent {
            Text(detail).settingsText(.body).foregroundStyle(.secondary).lineLimit(1)
        } label: {
            HStack(spacing: Space.xs) {
                DisplayNumberBadge(number: number)
                Text(display.name).lineLimit(1)
            }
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

/// A row's title with the dot and Reset while it's overridden.
private struct OverrideLabel: View {
    let title: String
    let overridden: Bool
    let reset: () -> Void
    @Environment(\.consoleSettings) private var console

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(title).lineLimit(1)
            if overridden {
                Circle()
                    .fill(console ? ConsoleInk.signal : Color.accentColor)
                    .frame(width: 6, height: 6)
                    .accessibilityLabel("Changed for this display")
                Button(action: reset) {
                    Text("Reset").settingsText(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                .help("Back to the same as the other displays")
            }
        }
    }
}

/// One connected display's own settings (Customise each display).
private struct DisplayOverridesSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperController.shared
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    let number: Int
    let display: DisplayInfo
    let overrides: DisplayOverrides

    private var key: String { display.key }
    private func set(_ change: @escaping (inout DisplayOverrides) -> Void) {
        Motion.run { center.setOverride(key, change) }
    }

    var body: some View {
        let o = overrides
        let w = wallpaper.settings
        let wallpaperUp = w.enabled
        Section {
            LabeledContent {
                SettingsPopUp(title: "Screensaver", selection: Binding(get: { o.screensaverStyle },
                                                                       set: { v in set { $0.screensaverStyle = v } }),
                              options: styleOptions(defaultName: nil))
            } label: {
                OverrideLabel(title: "Screensaver", overridden: o.screensaverStyle != nil) { set { $0.screensaverStyle = nil } }
            }
            if wallpaperUp {
                Toggle(isOn: Binding(get: { o.wallpaperOn ?? true },
                                     set: { v in set { $0.wallpaperOn = v ? nil : false } })) {
                    OverrideLabel(title: "Live wallpaper", overridden: o.wallpaperOn != nil) { set { $0.wallpaperOn = nil } }
                }
                .formSwitchSize()
                if o.wallpaperOn ?? true {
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
                                      options: [("Same as Default (\(w.quality.title))", String?.none)]
                                        + WallpaperSettings.Quality.allCases.map { ($0.title, String?.some($0.rawValue)) })
                    } label: {
                        OverrideLabel(title: "Quality", overridden: o.quality != nil) { set { $0.quality = nil } }
                    }
                    LabeledContent {
                        SettingsPopUp(title: "Music", selection: Binding(get: { o.music }, set: { v in set { $0.music = v } }),
                                      options: [("Same as Default (\(defaultMusic))", MusicSpec.Display?.none)]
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
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                DisplayNumberBadge(number: number)
                SettingsHeader(display.name)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                if !o.isEmpty {
                    Button { Motion.run { center.reset(key) } } label: { Text("Reset All").settingsText(.caption) }
                        .buttonStyle(.plain)
                        .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                        .fixedSize()
                }
            }
        } footer: {
            if !wallpaperUp {
                SettingsNote("Turn on the live wallpaper to set its frame rate, quality, music and lock screen picture for this display.")
            }
        }
    }

    /// "Same as Default", then every style.
    private func styleOptions(defaultName: String?) -> [(title: String, value: UUID?)] {
        [(defaultName.map { "Same as Default (\(menuName($0, limit: 24)))" } ?? "Same as Default", nil)]
            + model.library.presets.map { (menuName($0.name), UUID?.some($0.id)) }
    }

    private var defaultMusic: String {
        let ms = model.library.musicSettings
        return ms.drawsOnWallpaper ? ms.displayMode.label : "Off"
    }

    /// Same as Default, the display's own rate, then every exact divisor under it.
    private var frameRateOptions: [(title: String, value: Double?)] {
        let refresh = DisplayRefresh.rate(key)
        let limit = model.library.frameRate ?? 120
        var out: [(String, Double?)] = [("Same as Default (\(min(limit, Int(refresh))) fps)", nil),
                                        ("Display Rate (\(Int(refresh)) fps)", 0)]
        for f in WallpaperBudget.ladder where f < refresh - 0.5 { out.append(("\(Int(f)) fps", f)) }
        return out
    }
}

enum DisplayRefresh {
    /// A connected display's refresh rate (60 for one that isn't a real screen: shots, demos).
    static func rate(_ key: String) -> Double {
        let s = NSScreen.screens.first { DisplayIdentity.key($0) == key }
        return Double(s?.maximumFramesPerSecond ?? 60)
    }
}

/// SPAN SLOT (#5): a span group — its displays and Unlink. The span pass adds the arrangement
/// editor (sizes, bezels, fill) here.
private struct SpanGroupSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = DisplaySetupCenter.shared
    let group: SpanGroup
    let setup: DisplaySetup

    var body: some View {
        Section {
            LabeledContent("Displays") {
                Text(group.members.map { setup.names[$0.key] ?? $0.name ?? "Display" }.joined(separator: " + "))
                    .settingsText(.body).foregroundStyle(.secondary).lineLimit(2)
            }
            LabeledContent("Style") {
                Text(group.style.flatMap(model.preset)?.name ?? "Same as Default")
                    .settingsText(.body).foregroundStyle(.secondary).lineLimit(1)
            }
            LabeledContent("Linked") {
                Button(scaled: "Unlink") {
                    Motion.run { center.edit { s in for m in group.members { s.removeFromSpan(m.key) } } }
                }
                .help("Each display goes back to the same as the others")
            }
        } header: {
            SettingsHeader("Span")
        } footer: {
            SettingsNote("One picture across these displays. Unlinked, each goes back to the same as the others.")
        }
    }
}

/// One saved setup: its name (editable), what it is, Delete.
private struct SetupRow: View {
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
                Button { Motion.run { center.delete(setup.id) } } label: { Text("Delete").settingsText(.caption) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Forget this setup and its settings")
            }
        }
        .onAppear { text = setup.name ?? "" }
        .onChange(of: setup.name) { _, n in if !focused { text = n ?? "" } }
    }

    private var detail: String {
        let n = setup.displays.count
        let what = "\(n) display\(n == 1 ? "" : "s") · \(setup.mode == .same ? "same on every display" : "customised")"
        return isCurrent ? "In use · " + what : what
    }

    private func commit() {
        guard text != (setup.name ?? "") else { return }
        center.rename(setup.id, to: text)
    }
}
