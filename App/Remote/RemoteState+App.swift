//  RemoteState+App.swift — the state NotchTune shows, read from the same places the menu bar menu reads
//  (MenuBarMenu.swift, WallpaperMenu.swift, DisplaysSettingsConnect.swift, MenuState.swift).

import Foundation

extension RemoteState {
    /// - stamp: a style's (RemoteStamp).
    init(model: AppModel, updates: UpdateController?, stamp: (Preset) -> String) {
        let roster = DisplayRoster.shared
        setup = Self.setup(model.setupStatus)
        styles = model.library.presets.map {
            Style(id: $0.id, name: $0.name, kind: $0.isScene ? "scene" : "look", stamp: stamp($0))
        }
        screensaver = Screensaver(model, roster)
        wallpaper = Wallpaper(model, WallpaperController.shared, roster)
        lyrics = Lyrics(model.library.musicSettings, roster)
        notices = Notice.current(DisplaySetupCenter.shared)
        if let updates { update = Update(canCheck: updates.canCheck, isReady: updates.isReady) }
    }

    private static func setup(_ status: Installer.Status) -> String {
        switch status {
        case .ready: return "ready"
        case .notInstalled: return "notInstalled"
        case .notChosen: return "notChosen"
        }
    }

    /// One line per display, as in the menu; nil when one line says it all.
    fileprivate static func displays(_ lines: [DisplayPlays]) -> [DisplayStyle]? {
        guard !lines.isEmpty else { return nil }
        return lines.compactMap { line in line.style.map { DisplayStyle(name: line.display.name, style: $0) } }
    }
}

extension UpdateController {
    /// Downloaded: "Restart to Update".
    var isReady: Bool { if case .readyToInstall = state { return true } else { return false } }
}

private extension RemoteState.Screensaver {
    init(_ model: AppModel, _ roster: DisplayRoster) {
        let plays = model.screensaverLineup
        now = model.nowPlayingID
        lineup = plays.playlist
        night = plays.night
        displays = RemoteState.displays(model.screensaverByDisplay(roster))
    }
}

private extension RemoteState.Wallpaper {
    init(_ model: AppModel, _ wallpaper: WallpaperController, _ roster: DisplayRoster) {
        isOn = wallpaper.isActive
        guard isOn else {
            style = model.wallpaperToStart(wallpaper)?.id
            return
        }
        style = model.wallpaperShown(wallpaper, roster)
        follows = wallpaper.isInStep
        isPaused = wallpaper.userPaused
        status = wallpaper.statusText
        displays = RemoteState.displays(model.wallpaperByDisplay(wallpaper, roster))
    }
}

private extension RemoteState.Lyrics {
    init(_ music: MusicSpec, _ roster: DisplayRoster) {
        let l = music.lyricsSettings
        let pinned = Set(l.pinnedStyles)
        style = l.stylePreference.rawValue
        styles = LyricsStyle.Family.allCases.flatMap { family in
            LyricsStyle.allCases.filter { $0.family == family }.map {
                RemoteState.LyricsStyleItem(id: $0.rawValue, name: $0.label, family: family.rawValue, isPinned: pinned.contains($0))
            }
        }
        onScreensaver = music.show == .lyrics
        canLockScreen = LyricsWindows.lockScreenSupported
        onLockScreen = l.showsOnLockScreen && canLockScreen
        onDesktop = l.showsWhileUnlocked
        overWindows = l.showsWhileUnlocked && l.floatsOverWindows
        keepsAwake = l.keepsAwake
        size = l.scale
        minSize = LyricsSpec.sizes.lowerBound
        maxSize = LyricsSpec.sizes.upperBound
        step = LyricsMenuEdits.step
        if LyricsMenuEdits.offersDisplays(l, connected: roster.displays.map(\.key)) {
            displays = roster.displays.map { .init(key: $0.key, name: $0.name, isOn: l.shows(onDisplay: $0.key)) }
        }
    }
}

extension RemoteState.Notice {
    static let newDisplayPrefix = "newDisplay:"

    /// The menu's first lines: a new display's card, else "Switched to <setup>" while that's said.
    static func current(_ center: DisplaySetupCenter) -> [Self] {
        if let d = center.newDisplay {
            let buttons = [RemoteState.Button(id: "setUp", title: "Set Up\u{2026}"),
                           RemoteState.Button(id: "sameAsOthers", title: "Use Same as Others"),
                           RemoteState.Button(id: "notNow", title: "Not Now")]
            return [Self(id: newDisplayPrefix + d.key, text: "\(d.name) connected",
                         detail: "DotStudio isn't its screensaver yet", buttons: buttons)]
        }
        if let note = center.switchNote { return [Self(id: "switched:" + note, text: note)] }
        return []
    }
}
