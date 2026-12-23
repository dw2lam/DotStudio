//  MenuState.swift — what the menu bar menu says is playing where. Read by the menu itself
//  (MenuBarMenu.swift, WallpaperMenu.swift) and by the remote (App/Remote), so NotchTune shows what
//  the menu would.

import Foundation

/// One connected display and the style it shows.
struct DisplayPlays: Identifiable {
    let display: DisplayInfo
    let style: UUID?
    var id: String { display.key }

    /// "<display>: <style>", short enough for a menu.
    func menuLine(_ model: AppModel) -> String {
        let name = menuName(display.name, limit: 24)
        return "\(name): \(menuName(model.styleName(style), limit: 26))"
    }
}

extension WallpaperController {
    /// On, and showing what the screensaver shows ("Same as Screensaver").
    var isInStep: Bool { isActive && followsScreensaver }
}

extension AppModel {
    /// A style's name; a dash for none.
    func styleName(_ id: UUID?) -> String { id.flatMap(preset)?.name ?? "—" }

    /// What each display's screensaver shows, when some connected display plays a style of its own;
    /// empty otherwise (one line says it all).
    func screensaverByDisplay(_ roster: DisplayRoster) -> [DisplayPlays] {
        let pins = screensaverPins
        guard roster.displays.contains(where: { pins[$0.key] != nil }) else { return [] }
        let now = nowPlayingID
        return roster.displays.map { DisplayPlays(display: $0, style: pins[$0.key]?.presetID ?? now) }
    }

    /// What the desktop shows: the shared pick — or, with every connected display on a style of
    /// its own (one display, pinned), that style.
    func wallpaperShown(_ wallpaper: WallpaperController, _ roster: DisplayRoster) -> UUID? {
        wallpaperLineup(wallpaper, roster).wallpaperNow ?? wallpaper.currentPreset?.id
    }

    /// What each display's wallpaper shows, when some display plays a style of its own (the
    /// wallpaper's own, or — in step — the screensaver's); empty otherwise.
    func wallpaperByDisplay(_ wallpaper: WallpaperController, _ roster: DisplayRoster) -> [DisplayPlays] {
        let synced = wallpaper.isInStep
        let pins = synced ? screensaverPins : wallpaper.settings.displayStyles
        guard roster.isMulti || roster.hasPin(pins, alive: { preset($0) != nil }) else { return [] }
        let lineup = wallpaperLineup(wallpaper, roster)
        guard !(synced ? lineup.screensaverPinned : lineup.wallpaperPinned).isEmpty else { return [] }
        return roster.displays.map { DisplayPlays(display: $0, style: lineup.wallpaper[$0.key]) }
    }

    /// What "Set “X” as Wallpaper" starts: the style it played last, else what the screensaver plays.
    func wallpaperToStart(_ wallpaper: WallpaperController) -> Preset? {
        wallpaper.settings.presetID.flatMap(preset)
            ?? library.activeID.flatMap(preset)
            ?? library.presets.first
    }

    private func wallpaperLineup(_ wallpaper: WallpaperController, _ roster: DisplayRoster) -> DisplayLineup {
        DisplayLineup(model: self, displays: roster.displays, wallpaperShared: wallpaper.currentPreset?.id,
                      wallpaperPins: wallpaper.settings.displayStyles, synced: wallpaper.isInStep)
    }
}
