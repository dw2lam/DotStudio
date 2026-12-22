//  AppSettingsApply.swift — AppSettings: a checked patch applied to the files.

import Foundation

extension AppSettings {
    // MARK: Apply (on the files: dotstudio-mcp while the app isn't running, and its stand-in app)

    /// Apply validated changes. `importMedia` copies a file into the library's media folder and
    /// returns its stored name (SharedStore.importMedia).
    static func apply(_ changes: [Change], to s: inout State, importMedia: (URL) throws -> String) throws {
        for c in changes { try apply(c, to: &s, importMedia: importMedia) }
        // Library.syncTimeBase mirrors "a wallpaper is matching the screensaver" (the app keeps it
        // so too, at launch and on every wallpaper change).
        let on = s.wallpaper["enabled"]?.boolValue == true && s.wallpaper["followsScreensaver"]?.boolValue == true
        s.library.syncTimeBase = on ? true : nil
    }

    private static func apply(_ c: Change, to s: inout State, importMedia: (URL) throws -> String) throws {
        let v = c.value
        if let pk = c.def.prefKey { s.prefs[pk] = v.boolValue; return }
        var lib = s.library
        defer { s.library = lib }
        if c.def.group == "display" || c.def.key == "displays.mode" || c.def.key == "displays.music" || c.def.key.hasPrefix(SpanEdit.prefix) {
            try applyDisplay(c, lib: &lib, state: &s, importMedia: importMedia)
            return
        }
        func rotation(_ f: (inout RotationSpec) -> Void) { var r = lib.rotation ?? RotationSpec(); f(&r); lib.rotation = r }
        func music(_ f: (inout MusicSpec) -> Void) { var m = lib.musicSettings; f(&m); lib.music = m }
        func lyrics(_ f: (inout LyricsSpec) -> Void) { music { var l = $0.lyricsSettings; f(&l); $0.lyrics = l } }
        switch c.def.key {
        case "screensaver.changeEveryMinutes": rotation { $0.intervalMinutes = v.doubleValue ?? 5 }
        case "screensaver.shuffle": rotation { $0.shuffle = v.boolValue ?? false }
        case "screensaver.crossfadeSeconds": rotation { $0.transitionSeconds = v.doubleValue ?? 1.5 }
        case "screensaver.quality": lib.renderScale = renderScale(v.stringValue)
        case "power.frameRate": lib.frameRate = v.stringValue.flatMap { Int($0) } ?? 120
        case "music.show": music { $0.setDisplay(MusicSpec.Display(rawValue: v.stringValue ?? "") ?? .corner) }
        case "music.corner": music { $0.cardCorner = MusicSpec.Corner(rawValue: v.stringValue ?? "") }
        case "music.size": music { $0.cardSize = MusicSpec.CardSize(rawValue: v.stringValue ?? "") }
        case "music.layout": music { $0.fullLayout = MusicSpec.FullLayout(rawValue: v.stringValue ?? "") }
        case "music.behind": music { $0.fullBackdrop = MusicSpec.Backdrop(rawValue: v.stringValue ?? "") }
        case "music.lyrics.style": lyrics { $0.style = LyricsStyle(rawValue: v.stringValue ?? "") }
        case "music.lyrics.behind": lyrics { $0.backdrop = LyricsSpec.Backdrop(rawValue: v.stringValue ?? "") }
        case "music.lyrics.font": lyrics { $0.font = LyricsFont(rawValue: v.stringValue ?? "") }
        case "music.lyrics.size": lyrics { $0.size = v.doubleValue }
        case "music.lyrics.icons": lyrics { $0.icons = v.boolValue }
        case "music.lyrics.matchCover": lyrics { $0.matchCover = v.boolValue }
        case "music.lyrics.onLockScreen": lyrics { $0.onLockScreen = v.boolValue }
        case "music.lyrics.whileUnlocked": lyrics { $0.whileUnlocked = v.boolValue }
        case "music.lyrics.overWindows": lyrics { $0.overWindows = v.boolValue }
        case "music.lyrics.windowBehind": lyrics { $0.windowBackdrop = LyricsSpec.WindowBackdrop(rawValue: v.stringValue ?? "") }
        case "music.lyrics.keepAwake": lyrics { $0.keepAwake = v.boolValue }
        case "music.lyrics.hiddenDisplays":
            let keys = strings(v), known = Set(connected(s).map(\.key) + (lib.knownDisplays ?? []).map(\.key)
                                               + (lib.musicSettings.lyricsSettings.hiddenDisplays ?? []))
            if let bad = keys.first(where: { !known.contains($0) }) {
                throw SettingsError("“\(bad)” isn't connected or remembered (list_displays for keys) — nothing was changed")
            }
            lyrics { $0.hiddenDisplays = keys.isEmpty ? nil : keys }
        case "music.lyrics.pinned":
            let styles = strings(v).compactMap { LyricsStyle(rawValue: $0) }
            lyrics { $0.pinned = styles.isEmpty ? nil : styles }
        case "music.lyrics.textColor": lyrics { $0.text = rgba(hex: v.stringValue) }
        case "music.lyrics.highlightColor": lyrics { $0.highlight = rgba(hex: v.stringValue) }
        case "music.lyrics.secondaryColor": lyrics { $0.secondary = rgba(hex: v.stringValue) }
        case "music.onWallpaper": music { $0.cardOnWallpaper = v.boolValue }
        case "music.keepPausedSongMinutes": music { $0.lingerMinutes = v.doubleValue }
        case "music.source": music { $0.source = MusicSpec.SourcePreference(rawValue: v.stringValue ?? "") }
        case "weather.location":
            // The app also restarts (or stops) its IP lookup (AppModel.setLocation).
            if let p = place(v) { lib.setManualLocation(p) } else { lib.setAutomaticLocation() }
        case "wallpaper.on":
            if v.boolValue == true {
                s.wallpaper["enabled"] = .bool(true)
                if s.wallpaper["followsScreensaver"]?.boolValue != true {
                    // WallpaperController.setEnabled(true): the last style, else the screensaver's.
                    let id = existing(s.wallpaper["presetID"]?.stringValue, lib) ?? lib.activeID ?? lib.presets.first?.id
                    if let id { s.wallpaper["presetID"] = .string(id.uuidString) }
                }
            } else {
                s.wallpaper["enabled"] = .bool(false)
            }
        case "wallpaper.sameAsScreensaver":
            if v.boolValue == true {
                s.wallpaper["followsScreensaver"] = .bool(true)
                s.wallpaper["enabled"] = .bool(true)
            } else {
                // Leaving it keeps a style on screen: the chosen one, else what plays now.
                if existing(s.wallpaper["presetID"]?.stringValue, lib) == nil, !lib.presets.isEmpty {
                    // (the lineup's pick: a When rule playing now is a passing overlay, not a choice)
                    s.wallpaper["presetID"] = .string(Playback.effectivePreset(in: lib, now: Date(), live: nil).id.uuidString)
                }
                s.wallpaper["followsScreensaver"] = .bool(false)
            }
        case "wallpaper.style":
            s.wallpaper["presetID"] = v
            if s.wallpaper["enabled"]?.boolValue == true { s.wallpaper["followsScreensaver"] = .bool(false) }
        case "wallpaper.frameRate": s.wallpaper["frameRate"] = .integer(v.stringValue == "smooth" ? 120 : 30)
        case "wallpaper.quality": s.wallpaper["quality"] = v
        case "wallpaper.onBattery":
            s.wallpaper["batteryMode"] = v
            s.wallpaper["freezeOnBattery"] = .bool(v.stringValue == "still")   // what a 1.4 build reads
        case "wallpaper.otherAppPluggedIn": s.wallpaper["otherAppPluggedIn"] = v
        case "wallpaper.otherAppOnBattery": s.wallpaper["otherAppOnBattery"] = v
        case "wallpaper.fpsModePluggedIn": s.wallpaper["fpsModePluggedIn"] = v
        case "wallpaper.fpsModeOnBattery": s.wallpaper["fpsModeOnBattery"] = v
        case "wallpaper.batteryFrameRate", "wallpaper.lowestFrameRatePluggedIn", "wallpaper.lowestFrameRateOnBattery":
            let field = ["wallpaper.batteryFrameRate": "batteryFPS", "wallpaper.lowestFrameRatePluggedIn": "fpsFloorPluggedIn",
                         "wallpaper.lowestFrameRateOnBattery": "fpsFloorOnBattery"][c.def.key]!
            if let n = v.stringValue.flatMap({ Int($0) }) { s.wallpaper[field] = .integer(Int64(n)) } else { s.wallpaper[field] = nil }
        case "wallpaper.lockScreenPicture": s.wallpaper["lockScreen"] = v
        case "displays.whenNewDisplayConnects":
            lib.updateDisplayPrefs {
                $0.newDisplay = DisplayPrefs.NewDisplay(rawValue: v.stringValue ?? "") ?? .ask
                if $0.newDisplay != .ask { $0.pending = [:] }
            }
        case "source.kind": lib.source.kind = SourceKind(rawValue: v.stringValue ?? "") ?? .collection
        case "source.photos":
            lib.source.kind = .collection
            if case .array(let items) = v {
                lib.source.mediaFilenames = try items.compactMap(\.stringValue).map { try importMedia(URL(fileURLWithPath: $0)) }
            } else {
                lib.source.mediaFilenames = nil
            }
        case "source.mediaFile":
            guard let p = v.stringValue else { return }
            lib.source.mediaFilename = try importMedia(URL(fileURLWithPath: p))
            lib.source.kind = mediaKind(p) == "video" ? .video : .image
        case "source.secondsEach": lib.source.slideSeconds = v.doubleValue
        case "source.panAndZoom": lib.source.motion = v.doubleValue
        case "source.gradientFrom": lib.source.colorA = rgba(v) ?? lib.source.colorA
        case "source.gradientTo": lib.source.colorB = rgba(v) ?? lib.source.colorB
        case "source.gradientAngle": lib.source.gradientAngle = v.doubleValue ?? lib.source.gradientAngle
        case "source.gradientDrift": lib.source.gradientDrift = v.doubleValue ?? lib.source.gradientDrift
        case "source.scaling": lib.source.fillMode = fillMode(v.stringValue)
        default:
            throw SettingsError("\(c.def.key) can only be changed while DotStudio is running — ask the user to open DotStudio, then try again.")
        }
    }

    /// A validated weather.location value → the user's place (nil = "auto").
    static func place(_ v: JSONValue) -> NamedPlace? {
        guard case .object(let o) = v, let lat = o["lat"]?.doubleValue, let lon = o["lon"]?.doubleValue else { return nil }
        return NamedPlace(name: o["name"]?.stringValue ?? NamedPlace.coordinateName(lat, lon), lat: lat, lon: lon)
    }

    static func existing(_ id: String?, _ lib: Library) -> UUID? {
        guard let id = id.flatMap(UUID.init), lib.presets.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    static func renderScale(_ name: String?) -> Double? {
        switch name { case "balanced": return 0.75; case "efficient": return 0.5; default: return nil }
    }

    static func fillMode(_ name: String?) -> Int { name == "fit" ? 0 : name == "stretch" ? 2 : 1 }

    static func rgba(_ v: JSONValue) -> RGBA? {
        guard case .object(let o) = v, let r = o["r"]?.doubleValue, let g = o["g"]?.doubleValue, let b = o["b"]?.doubleValue else { return nil }
        return RGBA(r, g, b, o["a"]?.doubleValue ?? 1)
    }
}
