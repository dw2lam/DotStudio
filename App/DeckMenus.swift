//  DeckMenus.swift — the destination cards' menus as items (MenuEntry): playlist, night, styles,
//  displays, and what the screensaver and the wallpaper show while music plays.

import SwiftUI

/// The decks' menus, built once as items (MenuEntry, ConsoleMenu.swift) and shown by their
/// keys — natively in Classic, as the Retro dropdown in Retro — and by UIShots' captures.
enum DeckMenus {
    /// Playlist: Edit Playlist…, then — while it rotates — Change Every and Shuffle.
    @MenuBuilder
    static func playlist(_ model: AppModel, lineup: ScreensaverLineup, edit: @escaping () -> Void) -> [MenuEntry] {
        MenuEntry.button("Edit Playlist\u{2026}", edit)
        if lineup.rotates {
            MenuEntry.section("Change Every") {
                intervalOptions(model).map { m in
                    MenuEntry.button(intervalLabel(m, short: false), checked: m == model.rotation.intervalMinutes) {
                        model.setRotationInterval(m)
                    }
                }
            }
            MenuEntry.toggle("Shuffle", isOn: model.rotation.shuffle) { model.setShuffle($0) }
        } else {
            MenuEntry.note("Add styles to rotate between them")
        }
    }

    /// Night: Off, then every style.
    @MenuBuilder
    static func night(_ model: AppModel, current: UUID?) -> [MenuEntry] {
        MenuEntry.button("Off", checked: current == nil) { Motion.run { model.setNightEnabled(false) } }
        MenuEntry.divider
        StyleMenu.entries(model, current: current) { id in model.setNight(id) }
    }

    /// The Screensaver deck's Displays menu (DisplayStyles.swift).
    static func screensaverDisplays(_ model: AppModel, displays: [DisplayInfo]) -> [MenuEntry] {
        DisplayStylesMenu.entries(model, displays: displays, pins: model.library.displayStyles ?? [:],
                                  set: { id, d in model.setScreensaverStyle(id, on: d) },
                                  clearAll: { model.clearScreensaverPins() })
    }

    /// The Wallpaper deck's Style menu: Same as Screensaver, then every style.
    @MenuBuilder
    static func wallpaperStyle(_ model: AppModel, synced: Bool, current: UUID?,
                               sync: @escaping () -> Void, pick: @escaping (UUID) -> Void) -> [MenuEntry] {
        MenuEntry.button("Same as Screensaver", checked: synced, symbol: "link", sync)
        MenuEntry.divider
        StyleMenu.entries(model, current: synced ? nil : current, onPick: pick)
    }

    /// The Wallpaper deck's Displays menu. Synced, it's the screensaver's per-display styles
    /// (what each display's wallpaper shows): "Same on All" and "Same as Other Displays" clear
    /// those; picking a style gives that display a wallpaper of its own (and ends sync, the
    /// others keeping what they show — WallpaperController.setDisplayStyle).
    static func wallpaperDisplays(_ model: AppModel, slot: WallpaperSlot, displays: [DisplayInfo], synced: Bool) -> [MenuEntry] {
        DisplayStylesMenu.entries(model, displays: displays, pins: synced ? model.screensaverPins : slot.pins,
                                  note: synced ? "Following the screensaver on each display" : nil,
                                  set: { id, d in
                                      if synced && id == nil { model.setScreensaverStyle(nil, on: d) } else { slot.set(id, on: d) }
                                  },
                                  clearAll: { synced ? model.clearScreensaverPins() : slot.clearPins() })
    }

    static func intervalOptions(_ model: AppModel) -> [Double] {
        var opts: [Double] = [1, 5, 15, 30, 60]
        let cur = model.rotation.intervalMinutes
        if !opts.contains(cur) { opts.append(cur); opts.sort() }
        return opts
    }

    static func intervalLabel(_ m: Double, short: Bool) -> String {
        if m >= 60, m.truncatingRemainder(dividingBy: 60) == 0 {
            return m == 60 ? (short ? "1 hr" : "Hour") : "\(Int(m / 60)) \(short ? "hr" : "Hours")"
        }
        if m < 1 { return "\(Int(m * 60)) sec" }
        return m == 1 ? (short ? "1 min" : "Minute") : "\(Int(m)) min"
    }
}

// MARK: - Show what's playing

/// The menu's items: Off / Compact / Full Screen / Lyrics, then the current one's options in titled
/// sections. Pickers are written over each option enum's `allCases`, so a new case (a Full
/// Screen layout, a card size) shows up here by itself.
enum MusicDisplayMenu {
    @MenuBuilder
    static func entries(_ model: AppModel) -> [MenuEntry] {
        let spec = model.library.musicSettings
        MusicSpec.Show.allCases.map { s in
            MenuEntry.button(s.label, checked: s == spec.show) { Motion.run { model.setMusicShow(s) } }
        }
        switch spec.show {
        case .lyrics:
            MenuEntry.divider
            lyrics(model)
        case .fullScreen:
            MenuEntry.divider
            MenuEntry.section("Layout") {
                MusicSpec.FullLayout.arrangements.map { l in
                    MenuEntry.button(l.label, checked: l == spec.layout) { model.updateMusic { $0.fullLayout = l } }
                }
            }
            // Cover's artwork is the whole screen: nothing is behind it (as in Settings).
            if spec.layout.usesBackdrop {
                MenuEntry.section("Behind the Music") {
                    MusicSpec.Backdrop.allCases.map { b in
                        MenuEntry.button(b.label, checked: b == spec.backdrop) { model.updateMusic { $0.fullBackdrop = b } }
                    }
                }
            }
        case .corner:
            MenuEntry.divider
            MenuEntry.section("Position") {
                MusicSpec.Corner.allCases.map { c in
                    MenuEntry.button(c.label, checked: c == spec.corner) { model.updateMusic { $0.cardCorner = c } }
                }
            }
            MenuEntry.section("Size") {
                MusicSpec.CardSize.allCases.map { s in
                    MenuEntry.button(s.label, checked: s == spec.cardSizePreference) { model.updateMusic { $0.cardSize = s } }
                }
            }
        case .off:
            [MenuEntry]()
        }
    }

    /// While it shows lyrics: their styles by family in a submenu, and what's behind the words.
    @MenuBuilder
    static func lyrics(_ model: AppModel) -> [MenuEntry] {
        let spec = model.library.musicSettings.lyricsSettings
        MenuEntry.submenu("Lyrics Style") {
            LyricsStyle.Family.allCases.map { family in
                MenuEntry.section(family.rawValue) {
                    LyricsStyle.allCases.filter { $0.family == family }.map { style in
                        MenuEntry.button(style.label, checked: style == spec.stylePreference) { model.updateLyrics { $0.style = style } }
                    }
                }
            }
        }
        // (an Album Art style and Sky are their own background)
        if !spec.stylePreference.isItsOwnBackdrop {
            MenuEntry.section("Behind the Lyrics") {
                LyricsSpec.Backdrop.allCases.map { b in
                    MenuEntry.button(b.label, checked: b == spec.backdropPreference) { model.updateLyrics { $0.backdrop = b } }
                }
            }
        }
    }
}

/// The wallpaper's Music menu: Off, or the song shown the way the screensaver shows it (Corner
/// or Full Screen — one setting for both, so the screensaver's mode's options follow, as on its
/// Music key). Picking a mode while the screensaver's music is off turns it on for both: the
/// wallpaper only ever mirrors it (MusicSpec.drawsOnWallpaper).
enum WallpaperMusicMenu {
    @MenuBuilder
    static func entries(_ model: AppModel) -> [MenuEntry] {
        let spec = model.library.musicSettings
        let on = spec.drawsOnWallpaper
        MenuEntry.button("Off", checked: !on) { model.updateMusic { $0.cardOnWallpaper = false } }
        [MusicSpec.Show.corner, .fullScreen, .lyrics].map { s in
            MenuEntry.button(s.label, checked: on && spec.show == s) {
                Motion.run {
                    if spec.show != s { model.setMusicShow(s) }
                    model.updateMusic { $0.cardOnWallpaper = true }
                }
            }
        }
        if on {
            MenuEntry.divider
            MenuEntry.note("Shown as on the screensaver")
            switch spec.show {
            case .lyrics:
                MusicDisplayMenu.lyrics(model)
            case .fullScreen:
                MenuEntry.section("Layout") {
                    MusicSpec.FullLayout.arrangements.map { l in
                        MenuEntry.button(l.label, checked: l == spec.layout) { model.updateMusic { $0.fullLayout = l } }
                    }
                }
            case .corner:
                MenuEntry.section("Position") {
                    MusicSpec.Corner.allCases.map { c in
                        MenuEntry.button(c.label, checked: c == spec.corner) { model.updateMusic { $0.cardCorner = c } }
                    }
                }
            case .off:
                [MenuEntry]()
            }
        }
    }
}

enum StyleMenu {
    /// Every style as menu items, grouped Scenes / Looks, the current one checkmarked.
    static func entries(_ model: AppModel, current: UUID?, onPick: @escaping (UUID) -> Void) -> [MenuEntry] {
        let scenes = model.library.presets.filter(\.isScene)
        let looks = model.library.presets.filter { !$0.isScene }
        func item(_ p: Preset) -> MenuEntry {
            .button(p.name, checked: p.id == current) { Motion.run { onPick(p.id) } }
        }
        return [.section("Scenes") { scenes.map(item) }, .section("Looks") { looks.map(item) }]
    }
}
