//  SettingsView.swift — rarely-touched, library-wide settings (⌘,).
//  What plays (playlist, night style, wallpaper) lives in the main window's
//  destination cards; this is how the app runs (General), setup, transitions,
//  performance, and updates.

import SwiftUI

/// The Settings window's panes, in sidebar order — grouped like System Settings.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, screensaver, wallpaper, displays, power, music, liveData, ai, updates
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .screensaver: return "Screensaver"
        case .wallpaper: return "Live Wallpaper"
        case .displays: return "Displays"
        case .power: return "Power Saving"
        case .music: return "Music"
        case .liveData: return "Weather & Signals"
        case .ai: return "AI"
        case .updates: return "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .screensaver: return "sparkles.tv.fill"
        case .wallpaper: return "photo.on.rectangle.angled"
        case .displays: return "display.2"
        case .power: return "bolt.fill"
        case .music: return "music.note"
        case .liveData: return "cloud.sun.fill"
        case .ai: return "sparkle"
        case .updates: return "arrow.down.circle.fill"
        }
    }

    /// Sidebar sections, as in a stock Settings window.
    enum Group: CaseIterable {
        case dotstudio, extras, app
        var title: String {
            switch self {
            case .dotstudio: return "DotStudio"
            case .extras: return "Extras"
            case .app: return "App"
            }
        }
        var panes: [SettingsPane] {
            switch self {
            case .dotstudio:
                // Displays: with more than one display, or while any display has settings of
                // its own (DisplaysSettingsView.swift).
                return [.general, .screensaver, .wallpaper] + (SettingsPane.showsDisplays ? [.displays] : []) + [.power]
            case .extras: return [.music, .liveData, .ai]
            case .app: return [.updates]
            }
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .screensaver: return .indigo
        case .wallpaper: return .teal
        case .displays: return .cyan
        case .power: return .green
        case .music: return .pink
        case .liveData: return .orange
        case .ai: return .purple
        case .updates: return .blue
        }
    }
}

extension SettingsPane {
    /// Settings › Displays is always in the sidebar.
    static var showsDisplays: Bool {
        // Always (owner, 2026-12-01): spanning should be discoverable with one display too — the
        // pane shows what One picture is and that it needs a second display.
        return true
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: UpdateController
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .body) private var consoleSidebarWidth: CGFloat = 220

    @ScaledLength(relativeTo: .caption) private var valueWidth: CGFloat = SettingsMetrics.valueWidth
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    @ScaledLength(relativeTo: .title2) private var iconBox: CGFloat = SettingsMetrics.iconBox

    private var pane: SettingsPane { model.settingsPane ?? .general }

    /// A sheet on the main window, laid out like a stock macOS Settings window (as NotchTune's):
    /// a sidebar list grouped into sections, the chosen pane's grouped Form beside it, and Done
    /// in the toolbar (or Esc).
    var body: some View {
        Group {
            if console { consoleBody } else { classicBody }
        }
        .onAppear {
            model.refreshSetupStatus()
            updates.refreshStatus()
        }
    }

    // MARK: Console

    /// Console (the owner's Stitch design): the sidebar on the surface colour with mono-caps
    /// group legends and the chosen pane as an orange key; the pane on the panel; Done as an
    /// orange key in a bar along the bottom (Esc too). Still the same sheet.
    private var consoleBody: some View {
        HStack(spacing: 0) {
            ConsoleSettingsSidebar(selection: pane) { model.settingsPane = $0 }
                // grows with the text, to a point (names wrap onto a second line past it)
                .frame(width: min(consoleSidebarWidth, 264))
                .frame(maxHeight: .infinity, alignment: .top)
                .background(ConsoleInk.surface)
            ConsoleHairline(vertical: true)
            VStack(spacing: 0) {
                detail(pane)
                ConsoleHairline()
                HStack {
                    Spacer()
                    Button { model.settingsPane = nil } label: {
                        Text("Done").textRole(.consoleKey)
                    }
                    .buttonStyle(.keycap(.signal, padding: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)))
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ConsoleInk.panel)
        }
        .background(ConsoleInk.panel)
        .foregroundStyle(ConsoleInk.ink, ConsoleInk.legend)
    }

    // MARK: Classic

    private var classicBody: some View {
        NavigationSplitView {
            List(selection: Binding(get: { model.settingsPane }, set: { if let p = $0 { model.settingsPane = p } })) {
                ForEach(SettingsPane.Group.allCases, id: \.self) { group in
                    Section(group.title) {
                        ForEach(group.panes) { p in
                            Label {
                                HStack(spacing: Space.xs) {
                                    Text(p.title)
                                    if p.isBeta { BetaTag() }
                                }
                            } icon: {
                                Image(systemName: p.symbol).foregroundStyle(p.tint)
                            }
                            .tag(p)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            detail(pane)
                .navigationTitle(pane.title)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { model.settingsPane = nil }
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
    }

    private func detail(_ p: SettingsPane) -> some View {
        Form {
            switch p {
            case .general: GeneralSettingsSection()
            case .screensaver:
                setupSection
                performanceSection
                transitionsSection
            case .wallpaper: WallpaperSettingsSection(part: .wallpaper)
            case .displays: DisplaysSettingsSection()   // DisplaysSettingsView.swift
            case .power: WallpaperSettingsSection(part: .power)
            case .music: MusicSettingsSlot()        // MusicSlots.swift
            case .liveData:
                WeatherSettingsSection()            // live weather for the sea scenes
                SignalsSettingsSection()            // live values When rules react to
            case .ai: AISettingsSection()           // assistants via dotstudio-mcp
            case .updates:
                updatesSection
                ReleaseNotesSection()               // every release's notes (ChangelogViews.swift)
            }
        }
        .settingsForm()           // Classic: grouped, role-sized labels, stock control sizes (ConsoleSettingsKit)
        .id(p)                    // each pane scrolls from its top
    }

    // MARK: Setup

    /// The setup card, the same one the floating guide shows (SetupGuideCard.swift): status,
    /// the current step's picture, Open System Settings and Reinstall.
    private var setupSection: some View {
        SetupSettingsSection()
    }

    // MARK: Transitions

    private var transitionsSection: some View {
        Section {
            if console {
                SettingsValueRow("Crossfade", valueWidth: segmentWidth) {
                    ConsoleSlider(title: "Crossfade",
                                  value: Binding(get: { model.rotation.transitionSeconds },
                                                 set: { v in model.updateRotation { $0.transitionSeconds = v } }),
                                  range: 0...3, step: 0.1, detents: [0, 1, 2, 3],
                                  readout: { $0 < 0.05 ? "Off" : String(format: "%.1f s", $0) })
                }
            } else {
            SettingsValueRow("Crossfade", valueWidth: segmentWidth) {
                HStack(spacing: layout.controlGap) {
                    Slider(value: Binding(get: { model.rotation.transitionSeconds },
                                          set: { v in model.updateRotation { $0.transitionSeconds = v } }),
                           in: 0...3)
                        .labelsHidden()   // outside a LabeledContent a Form keeps a label column for it
                        .accessibilityLabel("Crossfade")
                        .accessibilityValue(model.rotation.transitionSeconds < 0.05
                                            ? "Off" : String(format: "%.1f seconds", model.rotation.transitionSeconds))
                    Text(model.rotation.transitionSeconds < 0.05
                         ? "Off" : String(format: "%.1f s", model.rotation.transitionSeconds))
                        .textRole(.value)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: valueWidth, alignment: .trailing)   // a minimum: the readout never truncates
                }
            }
            }
        } header: {
            SettingsHeader("Transitions")
        } footer: {
            SettingsNote("Blend between styles as the playlist moves on, and at sunrise and sunset.")
        }
    }

    // MARK: Performance

    private var performanceSection: some View {
        Section {
            SettingsValueRow("Quality", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "Quality", selection: qualityBinding,
                                      options: [("Full", 1.0), ("Balanced", 0.75), ("Efficient", 0.5)],
                                      fills: true)
            }
        } header: {
            // The screensaver's render scale — distinct from Live Wallpaper › Quality.
            SettingsHeader("Performance")
        } footer: {
            SettingsNote("Balanced and Efficient draw at a lower resolution — much less GPU work and battery on Retina displays. On battery the frame rate also caps automatically.")
        }
    }

    // MARK: Updates

    private var updatesSection: some View {
        Section {
            // One row when it fits; the button drops under the status when it doesn't
            // (a long failure message, large text).
            ReflowStack(rowAlignment: .center, columnAlignment: .trailing, spacing: layout.itemGap) {
                HStack(alignment: .center, spacing: layout.iconGap) {
                    updateIcon
                        .scaledFont { .scaled(.title2, $0) }
                        .frame(width: iconBox, alignment: .leading)   // icon on the Form's leading edge
                    VStack(alignment: .leading, spacing: layout.labelGap) {
                        Text(updateHeadline)
                            .settingsText(.bodyEmphasis)
                            .wrapping()
                        Text(updateDetail)
                            .settingsText(.caption)
                            .foregroundStyle(.secondary)
                            .wrapping()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if console {
                    // Console: an orange key when there's something to install, else a grey one.
                    Button(scaled: updateButtonTitle) { updates.primaryAction() }
                        .buttonStyle(.keycap(isUpdateReady || isUpdateAvailable ? .signal : .plain))
                        .disabled(!updates.canCheck && !isUpdateReady)
                } else {
                    Button(scaled: updateButtonTitle) { updates.primaryAction() }
                        .buttonStyle(.borderedProminent)
                        .tint(isUpdateReady || isUpdateAvailable ? .accentColor : .secondary)
                        .disabled(!updates.canCheck && !isUpdateReady)
                }
            }
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updates.automaticallyChecks },
                set: { updates.automaticallyChecks = $0 }))
                .formSwitchSize()
            Toggle("Download and install updates automatically", isOn: Binding(
                get: { updates.automaticallyInstalls },
                set: { updates.automaticallyInstalls = $0 }))
                .formSwitchSize()
                .disabled(!updates.automaticallyChecks)
        } header: {
            SettingsHeader("Updates")
        } footer: {
            SettingsNote("New versions come from DotStudio's GitHub releases. They download in the background and install the next time you quit — the screensaver updates along with the app.")
        }
    }

    private var isUpdateReady: Bool {
        if case .readyToInstall = updates.state { return true } else { return false }
    }
    private var isUpdateAvailable: Bool {
        if case .available = updates.state { return true } else { return false }
    }

    @ViewBuilder private var updateIcon: some View {
        switch updates.state {
        case .checking, .downloading:
            ProgressView().adaptiveControlSize(.small)
        case .readyToInstall, .available:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(console ? ConsoleInk.signal : Color.accentColor)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(console ? ConsoleInk.amber : .orange)
        case .idle, .upToDate:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(console ? ConsoleInk.green : .green)
        }
    }

    private var updateHeadline: String {
        switch updates.state {
        case .checking: return "Checking for updates…"
        case .downloading(let v): return "Downloading DotStudio \(v)…"
        case .available(let v): return "DotStudio \(v) is available"
        case .readyToInstall(let v): return "DotStudio \(v) is ready to install"
        case .failed: return "Couldn't check for updates"
        case .idle, .upToDate: return "DotStudio \(updates.currentVersion) is up to date"
        }
    }

    private var updateDetail: String {
        switch updates.state {
        case .readyToInstall: return "Restart now, or it installs when you quit."
        case .available: return "You're on \(updates.currentVersion)."
        case .failed(let why): return why
        case .downloading: return "This happens in the background."
        default:
            guard let d = updates.lastChecked else { return "Version \(updates.currentVersion)" }
            let rel = RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date())
            return "Version \(updates.currentVersion) · checked \(rel)"
        }
    }

    private var updateButtonTitle: String {
        switch updates.state {
        case .readyToInstall: return "Restart to Update"
        case .available: return "Update Now"
        default: return "Check Now"
        }
    }


    // MARK: Bindings

    private var qualityBinding: Binding<Double> {
        Binding(get: { model.library.renderScale ?? 1.0 },
                set: { model.library.renderScale = $0 >= 1.0 ? nil : $0; model.save() })
    }
}

// MARK: - Console sidebar

extension SettingsPane {
    /// The sidebar icon's colour in Console (the design: Music orange, Weather amber, AI blue,
    /// Power green; the rest printed in the legend grey).
    var consoleTint: Color {
        switch self {
        case .power: return ConsoleInk.green
        case .music: return ConsoleInk.signal
        case .liveData: return ConsoleInk.amber
        case .ai: return ConsoleInk.blueInk
        default: return ConsoleInk.legend
        }
    }
}

/// Console's Settings sidebar: the groups' mono-caps legends, a row per pane (its icon and
/// name), the chosen pane an orange key. ↑/↓ move between panes once it has focus.
private struct ConsoleSettingsSidebar: View {
    let selection: SettingsPane
    let choose: (SettingsPane) -> Void
    @State private var hovered: SettingsPane?
    @FocusState private var focused: Bool
    @ScaledLength(relativeTo: .body) private var iconWidth: CGFloat = 18
    @ScaledLength(relativeTo: .body) private var iconSize: CGFloat = 13

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                ForEach(SettingsPane.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(group.title)
                            .textRole(.legend)
                            .foregroundStyle(ConsoleInk.legend)
                            .padding(.horizontal, Space.xs)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.panes) { p in row(p) }
                    }
                }
            }
            .padding(Space.s)
        }
        .scrollIndicators(.never)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            let all = SettingsPane.Group.allCases.flatMap(\.panes)
            guard let i = all.firstIndex(of: selection) else { return .ignored }
            let j = press.key == .upArrow ? i - 1 : i + 1
            guard all.indices.contains(j) else { return .handled }
            choose(all[j])
            return .handled
        }
    }

    private func label(_ p: SettingsPane, on: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: p.symbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(on ? ConsoleInk.onSignal : p.consoleTint)
                .frame(width: iconWidth)
            Text(p.title)
                .textRole(on ? .consoleTitle : .consoleBody)
                .foregroundStyle(on ? ConsoleInk.onSignal : hovered == p ? ConsoleInk.ink : ConsoleInk.legend)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if p.isBeta { BetaTag() }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func row(_ p: SettingsPane) -> some View {
        if p == selection {
            Button { choose(p) } label: { label(p, on: true) }
                .buttonStyle(.keycap(.signal, padding: EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)))
                .accessibilityAddTraits(.isSelected)
        } else {
            Button { choose(p) } label: {
                label(p, on: false)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(hovered == p ? ConsoleInk.surfaceHigh : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, ConsoleKeycapStyle.skirt)   // the chosen key's skirt room, so rows don't shift
            .onHover { hovered = $0 ? p : (hovered == p ? nil : hovered) }
        }
    }
}

extension SettingsPane {
    /// Panes marked beta in Settings only (owner, 2026-12-01: Displays — per-display settings and
    /// One picture).
    var isBeta: Bool { self == .displays }
}
