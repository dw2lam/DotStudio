//  MenuBarMenu.swift — the DotStudio menu-bar item: shown whenever menu-bar mode is on
//  (AppPresence), a live wallpaper plays or lyrics windows are on. One menu, top to bottom:
//
//      [music — MenuBarMusicSlot, MusicSlots.swift]
//      Screensaver: <what plays now>          Play as Screensaver ▸ (Scenes / Looks)
//        (several displays, some with a style of their own: "<display>: <style>" per display)
//        | Screensaver: Not installed / Not selected   Set Up Screensaver… (the main window)
//      ───
//      Wallpaper: <style> | Off  (+ status)   ✓ Same as Screensaver, Set as Wallpaper ▸, Pause, Stop
//                                             | Set “X” as Wallpaper, Same as Screensaver, Set as Wallpaper ▸
//      ───
//      Lyrics ▸ pinned styles, All Styles ▸, On the Screensaver / Lock Screen / Desktop, Float Above Windows,
//               Keep Screen Awake, Text Size ▸, Displays ▸ (several displays)
//      ───
//      Open DotStudio · Settings… · Check for Updates…
//      ───
//      Quit DotStudio
//
//  Every action that shows a window goes through AppPresence, which brings the Dock icon
//  back and activates first.

import AppKit
import SwiftUI

struct DotStudioMenu: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: UpdateController

    var body: some View {
        let _ = Perf.body("DotStudioMenu")
        MenuBarMusicSlot()      // the track + Play/Pause, Previous, Next while a song shows (MusicSlots.swift)
        DisplaysMenuItems()     // a new display's card / "Switched to <setup>" (DisplaysSettingsConnect.swift)
        ScreensaverMenu()
        Divider()
        WallpaperMenu()
        Divider()
        LyricsMenu()
        Divider()
        Button("Open DotStudio") { AppPresence.shared.showMainWindow() }
        Button("Settings…") { AppPresence.shared.showSettings() }
            .keyboardShortcut(",")
        Button(updateTitle) { AppPresence.shared.checkForUpdates(updates) }
            .disabled(!updates.canCheck && !isUpdateReady)
        Divider()
        Button("Quit DotStudio") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var isUpdateReady: Bool {
        if case .readyToInstall = updates.state { return true } else { return false }
    }

    private var updateTitle: String { isUpdateReady ? "Restart to Update" : "Check for Updates…" }
}

/// The screensaver's line: what plays right now, and quick picks that — like "Play as
/// Screensaver" everywhere in the app — make one style the whole lineup (the night style, if
/// any, stays; App/Destinations.swift). So the check marks the style that plays alone; while
/// several rotate none is checked, and the submenu says a pick replaces the rotation.
/// While the screensaver isn't installed or chosen in System Settings, the line says so and
/// leads to the main window's setup strip instead (picking a style there would seem to do nothing).
struct ScreensaverMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var roster = DisplayRoster.shared

    var body: some View {
        let _ = Perf.body("ScreensaverMenu")
        switch model.setupStatus {
        case .ready:
            let lineup = model.screensaverLineup
            let now = model.nowPlayingID.flatMap(model.preset)?.name ?? "—"
            let pins = model.screensaverPins
            if roster.displays.contains(where: { pins[$0.key] != nil }) {
                // Some displays play a style of their own: one line per display.
                Text("Screensaver")
                ForEach(roster.displays) { d in
                    let style = pins[d.key].flatMap { model.preset($0.presetID) }?.name ?? now
                    Text("\(menuName(d.name, limit: 24)): \(menuName(style, limit: 26))")
                }
            } else {
                Text("Screensaver: \(menuName(now))")
            }
            if lineup.rotates {
                Text("Rotating \(lineup.playlist.count) styles")
            }
            if !model.library.presets.isEmpty {
                MenuBarStylePicker(title: "Play as Screensaver", presets: model.library.presets,
                                   note: lineup.rotates ? "Plays only the style you pick, instead of rotating" : nil,
                                   isChosen: { !lineup.rotates && lineup.playlist.first == $0 },
                                   choose: { model.playAsScreensaver($0) })
            }
        case .notInstalled, .notChosen:
            Text(model.setupStatus == .notInstalled ? "Screensaver: Not installed" : "Screensaver: Not selected")
            Button("Set Up Screensaver\u{2026}") { AppPresence.shared.showMainWindow() }
        }
    }
}

/// Lyrics: the style, where they show (the screensaver; LyricsWindows' lock screen and desktop),
/// and how big.
struct LyricsMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var roster = DisplayRoster.shared

    private var lyrics: LyricsSpec { model.library.musicSettings.lyricsSettings }

    private func edit(_ change: (inout LyricsSpec) -> Void) {
        var m = model.library.musicSettings
        var l = m.lyricsSettings
        change(&l)
        m.lyrics = l
        model.library.music = m
    }

    var body: some View {
        let _ = Perf.body("LyricsMenu")
        let l = lyrics
        Menu("Lyrics") {
            ForEach(l.pinnedStyles) { style($0) }
            Menu("All Styles") {
                ForEach(LyricsStyle.Family.allCases, id: \.self) { f in
                    Section(f.rawValue) {
                        ForEach(LyricsStyle.allCases.filter { $0.family == f }) { style($0) }
                    }
                }
            }
            Divider()
            Toggle("On the Screensaver", isOn: Binding(get: { model.library.musicSettings.show == .lyrics },
                                                       set: { model.setLyricsOnScreensaver($0) }))
            Toggle("On the Lock Screen", isOn: Binding(get: { l.showsOnLockScreen && LyricsWindows.lockScreenSupported },
                                                              set: { on in edit { $0.onLockScreen = on } }))
                .disabled(!LyricsWindows.lockScreenSupported)
            Toggle("On the Desktop", isOn: Binding(get: { l.showsWhileUnlocked }, set: { on in edit { $0.whileUnlocked = on } }))
            Toggle("Float Above Windows", isOn: Binding(get: { l.showsWhileUnlocked && l.floatsOverWindows },
                                                        set: { on in edit { $0.overWindows = on ? true : nil } }))
                .disabled(!l.showsWhileUnlocked)
            Toggle("Keep Screen Awake", isOn: Binding(get: { l.keepsAwake }, set: { on in edit { $0.keepAwake = on } }))
                .disabled(!l.usesWindows)
            Divider()
            Menu("Text Size") {
                Button("Smaller") { edit { LyricsMenuEdits.resize(&$0, by: -LyricsMenuEdits.step) } }
                    .disabled(l.scale <= LyricsSpec.sizes.lowerBound)
                Button("Larger") { edit { LyricsMenuEdits.resize(&$0, by: LyricsMenuEdits.step) } }
                    .disabled(l.scale >= LyricsSpec.sizes.upperBound)
                Divider()
                Button("Reset") { edit { $0.size = nil } }
                    .disabled(l.scale == 1)
            }
            if roster.isMulti {
                Menu("Displays") {
                    ForEach(roster.displays) { d in
                        Toggle(menuName(d.name), isOn: Binding(get: { l.shows(onDisplay: d.key) },
                                                               set: { on in edit { LyricsMenuEdits.show(&$0, on, display: d.key) } }))
                    }
                }
                .disabled(!l.usesWindows)
            }
        }
    }

    private func style(_ s: LyricsStyle) -> some View {
        Toggle(s.label, isOn: Binding(get: { lyrics.stylePreference == s }, set: { _ in edit { $0.style = s } }))
    }
}

/// A submenu of styles: an optional note, then Scenes and Looks, each under its own header,
/// the chosen one checked.
struct MenuBarStylePicker: View {
    let title: String
    let presets: [Preset]
    var note: String? = nil
    let isChosen: (UUID) -> Bool
    let choose: (UUID) -> Void

    var body: some View {
        Menu(title) {
            if let note { Text(note) }
            section("Scenes", presets.filter(\.isScene))
            section("Looks", presets.filter { !$0.isScene })
        }
    }

    @ViewBuilder private func section(_ header: String, _ list: [Preset]) -> some View {
        if !list.isEmpty {
            Section(header) {
                ForEach(list) { p in
                    Toggle(menuName(p.name), isOn: Binding(get: { isChosen(p.id) },
                                                           set: { _ in choose(p.id) }))
                }
            }
        }
    }
}

/// The menu-bar icon: DotStudio's dot grid as a template symbol — filled while a live
/// wallpaper is playing, outlined otherwise. Also hands AppPresence (and the wallpaper
/// controller) SwiftUI's openWindow / openSettings, so the menu can open windows after
/// the main window was closed or never opened (login launch).
struct DotStudioMenuLabel: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var wallpaper = WallpaperController.shared
    @AppStorage(MenuBarIcon.key) private var icon: MenuBarIcon = .standard

    var body: some View {
        let _ = Perf.body("DotStudioMenuLabel")
        let live = wallpaper.isActive && !wallpaper.userPaused
        Image(nsImage: icon.menuBarImage(live: live))
            .accessibilityLabel("DotStudio")
            .accessibilityValue(live ? "Live wallpaper playing" : "")
            .onAppear {
                let open = { openWindow(id: DotStudioApp.mainWindowID) }
                AppPresence.shared.register(openMainWindow: open)
                WallpaperController.shared.registerOpenMainWindow(open)
            }
    }
}

/// The menu-bar item's icon, chosen in Settings › General. Each has a quiet outline form and
/// a filled one shown while a live wallpaper plays.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case hexagons, dots, bigDots, screen, night, horizon, frame, sparkles

    static let key = "menuBarIcon"
    static let standard: MenuBarIcon = .hexagons

    var id: String { rawValue }

    var name: String {
        switch self {
        case .hexagons: return "Hexagons"
        case .dots: return "Dot Grid"
        case .bigDots: return "Four Dots"
        case .screen: return "Screen"
        case .night: return "Night Sky"
        case .horizon: return "Horizon"
        case .frame: return "Picture Frame"
        case .sparkles: return "Sparkles"
        }
    }

    func symbol(live: Bool) -> String {
        switch self {
        case .hexagons: return live ? "circle.hexagongrid.fill" : "circle.hexagongrid"
        case .dots: return live ? "circle.grid.3x3.fill" : "circle.grid.3x3"
        case .bigDots: return live ? "circle.grid.2x2.fill" : "circle.grid.2x2"
        case .screen: return live ? "sparkles.tv.fill" : "sparkles.tv"
        case .night: return live ? "moon.stars.fill" : "moon.stars"
        case .horizon: return live ? "sun.horizon.fill" : "sun.horizon"
        case .frame: return "photo.artframe"   // the round .circle.fill form read as a different, smaller icon
        case .sparkles: return "sparkles"
        }
    }

    // MARK: The menu-bar image

    /// The box every icon sits in (points). Symbols differ a lot in natural size — Sparkles is
    /// small, Screen wide, the round Picture Frame big — so drawn as plain symbols they sat at
    /// different scales and shifted sideways as the filled form came and went. Here each is
    /// drawn into the same box, sized to the system's own menu-bar icons (~16 pt tall).
    static let box = CGSize(width: 20, height: 16)
    private static let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
    private static var cache: [String: NSImage] = [:]

    /// A template image for the status item: the symbol scaled to fit `box`, the outline and filled
    /// forms at the SAME scale (so playing/stopped never changes its size), centred.
    func menuBarImage(live: Bool) -> NSImage {
        let key = "\(rawValue).\(live)"
        if let img = Self.cache[key] { return img }
        let names = [symbol(live: false), symbol(live: true)]
        let symbols = names.compactMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: "DotStudio")?.withSymbolConfiguration(Self.config)
        }
        guard let this = NSImage(systemSymbolName: symbol(live: live), accessibilityDescription: "DotStudio")?
            .withSymbolConfiguration(Self.config) else { return NSImage() }
        // One scale for both forms: the larger of the two fits the box.
        let w = symbols.map(\.size.width).max() ?? this.size.width
        let h = symbols.map(\.size.height).max() ?? this.size.height
        let box = Self.box
        let s = min(box.width / max(w, 1), box.height / max(h, 1), 1.15)
        let size = CGSize(width: this.size.width * s, height: this.size.height * s)
        let img = NSImage(size: box, flipped: false) { _ in
            let r = CGRect(x: ((box.width - size.width) / 2).rounded(),
                           y: ((box.height - size.height) / 2).rounded(),
                           width: size.width, height: size.height)
            this.draw(in: r)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "DotStudio"
        Self.cache[key] = img
        return img
    }
}
