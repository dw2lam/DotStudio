//  WallpaperSettingsSection.swift — Settings › Live Wallpaper and Settings › Power Saving.

import SwiftUI

struct WallpaperSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperController.shared
    @ObservedObject private var notch = MenuHold.shared
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    @ScaledLength(relativeTo: .body) private var popUpMaxWidth: CGFloat = SettingsMetrics.popUpMaxWidth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.consoleSettings) private var console

    /// The Live Wallpaper pane (what plays) or the Power Saving pane (how it saves power).
    enum Part { case wallpaper, power }
    var part: Part = .wallpaper

    var body: some View {
        switch part {
        case .wallpaper: wallpaperSection
        case .power:
            if console { consolePowerSections } else { powerSections }
        }
    }

    // MARK: Console power

    // The owner's Stitch design: PRESET over three big keys (CUSTOM ACTIVE when nothing
    // matches), then each power source as a module — its icon square, name and a mono line of
    // what it's set to, the Forced / Dynamic / Reactive keys, the big fps readout, the range in
    // a well, the sentence, and the "another app is focused" cards — and the automatic pauses.
    // Same settings, words and demos as Classic; both power sources (the design drew only one).
    @ViewBuilder private var consolePowerSections: some View {
        let current = PowerPreset.matching(wallpaper.settings, model.library)
        Section {
            PowerPresetPicker(current: current) { preset in
                preset.apply(wallpaper: wallpaper, model: model)
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                SettingsHeader("Preset")
                Spacer(minLength: Space.s)
                if current == nil {
                    Text("Custom active").textRole(.legend).foregroundStyle(ConsoleInk.signalInk)
                }
            }
        }
        .consoleModuleSection()

        Section {
            ConsoleModule {
                ConsoleModuleHeader(symbol: PowerSource.pluggedIn.symbol, fill: PowerSource.pluggedIn.consoleTint,
                                    title: PowerSource.pluggedIn.title, summary: sourceSummary(onBattery: false)) {
                    FrameRateControl.modeKeys(source: .pluggedIn, mode: setting(\.fpsModePluggedIn))
                }
                FrameRateControl(source: .pluggedIn,
                                 mode: setting(\.fpsModePluggedIn),
                                 limit: Binding(get: { model.library.frameRate ?? 120 },
                                                set: { v in PowerPreset.setFrameRate(v, wallpaper: wallpaper, model: model) }),
                                 floor: setting(\.fpsFloorPluggedIn))
                ConsoleHairline()
                otherAppRow(\.otherAppPluggedIn)
            }
        } footer: {
            SettingsNote("The plugged-in limit is the screensaver's too. Each style plays at its own frame rate (Customize › Frame rate) up to the limit — Auto plays at the limit, or at a slow scene's natural 30 or 60 fps.")
        }
        .consoleModuleSection()

        Section {
            ConsoleModule {
                let still = wallpaper.settings.batteryMode == .still
                ConsoleModuleHeader(symbol: PowerSource.battery.symbol, fill: PowerSource.battery.consoleTint,
                                    title: PowerSource.battery.title, summary: sourceSummary(onBattery: true)) {
                    if !still { FrameRateControl.modeKeys(source: .battery, mode: setting(\.fpsModeOnBattery)) }
                }
                OptionCards(title: "Playback",
                            options: WallpaperSettings.BatteryMode.allCases.map {
                                .init(label: $0.title, value: $0, scene: .battery($0), explain: Self.batteryExplain($0))
                            },
                            selection: Binding(get: { wallpaper.settings.batteryMode },
                                               set: { v in wallpaper.update { $0.batteryMode = v } }))
                if !still {
                    FrameRateControl(source: .battery,
                                     mode: setting(\.fpsModeOnBattery),
                                     limit: Binding(get: { wallpaper.settings.batteryTopFPS },
                                                    set: { v in wallpaper.update { $0.batteryFPS = v } }),
                                     floor: setting(\.fpsFloorOnBattery))
                        .transition(.opacity)
                }
                ConsoleHairline()
                otherAppRow(\.otherAppOnBattery)
            }
        } footer: {
            SettingsNote("The screensaver keeps its own battery saving: at most 24 fps at lower resolution.")
        }
        .consoleModuleSection()

        Section {
            ConsoleModule {
                OptionCards(title: "Always", options: [
                                .init(label: "Full-screen app", value: 0, scene: .covered),
                                .init(label: "Low Power Mode", value: 1, scene: .lowPower)],
                            selection: .constant(0), fixed: true)
            }
        } header: {
            SettingsHeader("Automatically")
        } footer: {
            SettingsNote("Pauses when a full-screen app or windows cover the desktop, the screen locks or sleeps, or the screensaver runs. Holds still in Low Power Mode or when your Mac runs hot. A paused clock still turns over each minute.")
        }
        .consoleModuleSection()
    }

    private var wallpaperSection: some View {
        Section {
            Toggle("Use a style as your desktop wallpaper", isOn: Binding(
                get: { wallpaper.isActive },
                set: { wallpaper.setEnabled($0) }))
                .formSwitchSize()
            // The screensaver's lineup instead of a style of its own (turning it on starts the
            // wallpaper); persisted in wallpaper.json, with Library.syncTimeBase for the saver.
            Toggle("Same as Screensaver", isOn: Binding(
                get: { wallpaper.isActive && wallpaper.followsScreensaver },
                set: { wallpaper.setFollowsScreensaver($0) }))
                .formSwitchSize()
            LabeledContent("Style") {
                if wallpaper.followsScreensaver && wallpaper.isActive {
                    // What the desktop shows right now; it changes with the screensaver.
                    let now = wallpaper.currentPreset?.name ?? "—"
                    Text(menuName(now))
                        .settingsText(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: popUpMaxWidth, alignment: .trailing)
                        .help("Same as Screensaver — now \(now)")
                } else {
                    stylePicker
                        .frame(maxWidth: popUpMaxWidth, alignment: .trailing)   // a long name truncates, never squeezes "Style"
                        .help(wallpaper.settings.presetID.flatMap(model.preset)?.name ?? "None")
                }
            }
            SettingsValueRow("Quality", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "Quality", selection: Binding(
                    get: { wallpaper.settings.quality },
                    set: { v in wallpaper.update { $0.quality = v } }),
                    options: WallpaperSettings.Quality.allCases.map { ($0.title, $0) },
                    fills: true)
            }
            // A still of the wallpaper as the desktop picture macOS shows when locked (LockScreenPicture).
            Toggle("Use as lock & login screen picture", isOn: Binding(
                get: { wallpaper.settings.lockScreen },
                set: { wallpaper.setLockScreen($0) }))
                .formSwitchSize()
        } header: {
            SettingsHeader("Live Wallpaper")
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                SettingsNote("Plays while DotStudio is open — closing the window keeps it running\(notch.isAway ? "" : " from the menu bar"). Same as Screensaver plays exactly what the screensaver shows, in step.")
                SettingsNote("Balanced quality draws at three-quarter resolution on Retina displays. The lock-screen picture updates when your Mac locks; turning it off restores your own picture.")
            }
        }

    }

    // Power saving the way Wallpaper Engine lays it out: a preset on top that sets everything,
    // then each power source in its own section (a coloured header tells them apart) with its
    // frame rate — a limit, and for Dynamic / Reactive the lowest it eases to, dragged on one
    // range — and its situations as rows of option cards.
    @ViewBuilder private var powerSections: some View {
        Section {
            PowerPresetPicker(current: PowerPreset.matching(wallpaper.settings, model.library)) { preset in
                preset.apply(wallpaper: wallpaper, model: model)
            }
        } header: {
            powerHeader("Preset", symbol: "slider.horizontal.3")
        }

        Section {
            FrameRateControl(source: .pluggedIn,
                             mode: setting(\.fpsModePluggedIn),
                             limit: Binding(get: { model.library.frameRate ?? 120 },
                                            set: { v in PowerPreset.setFrameRate(v, wallpaper: wallpaper, model: model) }),
                             floor: setting(\.fpsFloorPluggedIn))
            otherAppRow(\.otherAppPluggedIn)
        } header: {
            PowerSourceHeader(source: .pluggedIn, summary: sourceSummary(onBattery: false))
        } footer: {
            SettingsNote("The plugged-in limit is the screensaver's too. Each style plays at its own frame rate (Customize › Frame rate) up to the limit — Auto plays at the limit, or at a slow scene's natural 30 or 60 fps.")
        }

        Section {
            OptionCards(title: "Playback",
                        options: WallpaperSettings.BatteryMode.allCases.map {
                            .init(label: $0.title, value: $0, scene: .battery($0), explain: Self.batteryExplain($0))
                        },
                        selection: Binding(get: { wallpaper.settings.batteryMode },
                                           set: { v in wallpaper.update { $0.batteryMode = v } }))
            if wallpaper.settings.batteryMode != .still {
                FrameRateControl(source: .battery,
                                 mode: setting(\.fpsModeOnBattery),
                                 limit: Binding(get: { wallpaper.settings.batteryTopFPS },
                                                set: { v in wallpaper.update { $0.batteryFPS = v } }),
                                 floor: setting(\.fpsFloorOnBattery))
                    .transition(.opacity)
            }
            otherAppRow(\.otherAppOnBattery)
        } header: {
            PowerSourceHeader(source: .battery, summary: sourceSummary(onBattery: true))
        } footer: {
            SettingsNote("The screensaver keeps its own battery saving: at most 24 fps at lower resolution.")
        }

        Section {
            OptionCards(title: "Always", options: [
                            .init(label: "Full-screen app", value: 0, scene: .covered),
                            .init(label: "Low Power Mode", value: 1, scene: .lowPower)],
                        selection: .constant(0), fixed: true)
        } header: {
            powerHeader("Automatically", symbol: "leaf")
        } footer: {
            SettingsNote("Pauses when a full-screen app or windows cover the desktop, the screen locks or sleeps, or the screensaver runs. Holds still in Low Power Mode or when your Mac runs hot. A paused clock still turns over each minute.")
        }
    }

    /// A wallpaper setting as a binding (writes go through WallpaperController.update).
    private func setting<T>(_ key: WritableKeyPath<WallpaperSettings, T>) -> Binding<T> {
        Binding(get: { wallpaper.settings[keyPath: key] }, set: { v in wallpaper.update { $0[keyPath: key] = v } })
    }

    /// The header's one line: "Up to 120 fps · Dynamic" (on battery, "Paused" when it is).
    private func sourceSummary(onBattery: Bool) -> String {
        let w = wallpaper.settings
        if onBattery && w.batteryMode == .still { return "Paused" }
        let limit = onBattery ? w.batteryTopFPS : (model.library.frameRate ?? 120)
        let mode = w.fpsMode(onBattery: onBattery)
        let low = Int(WallpaperBudget.adapt(Double(limit), level: .busy, floor: w.fpsFloor(onBattery: onBattery).map(Double.init)))
        let rate = mode == .forced || low >= limit ? "\(limit) fps" : "\(low)–\(limit) fps"
        return "\(rate) · \(mode.title)" + (onBattery && w.batteryMode == .efficient ? " · lower resolution" : "")
    }

    private static func batteryExplain(_ m: WallpaperSettings.BatteryMode) -> String {
        switch m {
        case .full: return "plays at full resolution, at the frame rate below."
        case .efficient: return "draws at lower resolution — about a third of the pixels — at the frame rate below."
        case .still: return "holds one frame until you plug in."
        }
    }

    /// Another app in front (not full screen): keep playing, slow down, or pause — per power
    /// source, as WallpaperSettings.OtherAppMode.
    private func otherAppRow(_ key: WritableKeyPath<WallpaperSettings, WallpaperSettings.OtherAppMode>) -> some View {
        OptionCards(title: "Another app is focused",
                    options: WallpaperSettings.OtherAppMode.allCases.map { m in
                        .init(label: m.title, value: m, scene: .otherApp(m), explain: {
                            switch m {
                            case .keepPlaying: return "the wallpaper plays on behind your windows."
                            case .efficient: return "drops to 20 fps at lower resolution until you click the desktop."
                            case .pause: return "holds the frame until you click the desktop or come back to DotStudio."
                            }
                        }())
                    },
                    selection: Binding(get: { wallpaper.settings[keyPath: key] },
                                       set: { v in wallpaper.update { $0[keyPath: key] = v } }))
    }

    private func powerHeader(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).settingsText(.headline)
    }

    private var styleSelection: Binding<UUID?> {
        Binding(get: { wallpaper.settings.presetID },
                set: { newID in
                    guard let id = newID else { return }
                    if wallpaper.isActive { wallpaper.use(id) } else { wallpaper.update { $0.presetID = id } }
                })
    }

    /// "None" (while nothing is chosen), then every style.
    private var styleOptions: [(title: String, value: UUID?)] {
        (wallpaper.settings.presetID.flatMap(model.preset) == nil ? [("None", nil)] : [])
            + model.library.presets.map { (menuName($0.name), UUID?.some($0.id)) }
    }

    @ViewBuilder private var styleChoices: some View {
        ForEach(Array(styleOptions.enumerated()), id: \.offset) { _, o in Text(o.title).tag(o.value) }
    }

    /// The stock pop-up while its 13-pt title matches the row labels; from .xxLarge (where the
    /// segmented pickers switch to role-sized titles too) a pull-down whose title follows the
    /// text size, with the same checkmarked list inside.
    @ViewBuilder private var stylePicker: some View {
        if console {
            // Console: a key showing the style; the same list as the Retro dropdown.
            ConsoleMenuButton(title: "Style") {
                MenuEntry.choices(styleOptions, selection: styleSelection)
            } label: {
                HStack(spacing: Space.xs) {
                    Text(menuName(wallpaper.settings.presetID.flatMap(model.preset)?.name ?? "None"))
                        .textRole(.consoleBody)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ConsoleInk.legend)
                }
            }
            .buttonStyle(.keycap)
            .fixedSize()
        } else if typeSize < SettingsMetrics.scaledControlsFrom {
            Picker("Style", selection: styleSelection) { styleChoices }
                .labelsHidden()
        } else {
            Menu {
                Picker("Style", selection: styleSelection) { styleChoices }
                    .pickerStyle(.inline)
                    .labelsHidden()
            } label: {
                Text(menuName(wallpaper.settings.presetID.flatMap(model.preset)?.name ?? "None"))
                    .textRole(.body)
                    .lineLimit(1)
            }
            .menuStyle(.button)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
