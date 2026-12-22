//  AppSettingsRead.swift — AppSettings: what the settings are kept in (State), and every setting's
//  value now, as get_settings gives it.

import Foundation

extension AppSettings {
    // MARK: State

    /// Everything the stored settings come from. The app fills it from its live objects;
    /// dotstudio-mcp from the files.
    struct State {
        var library: Library
        /// wallpaper.json as loose JSON (WallpaperSettings' keys).
        var wallpaper: [String: JSONValue]
        /// AppPrefs values (missing = the setting's default).
        var prefs: [String: Bool]
        var ai: AISettings
        /// The store, for what reads Custom Scene packages (weather.inUse); nil = only the
        /// manifests already read.
        var store: URL? = nil
        /// The displays connected now (the per-display settings belong to their setup); empty =
        /// the most recently used setup's.
        var displays: [DisplayEntry] = []
    }

    // MARK: Read

    /// The current value of every stored setting (system / app-only ones are the caller's).
    static func read(_ s: State) -> [String: JSONValue] {
        var o: [String: JSONValue] = [:]
        let lib = s.library
        func name(_ id: UUID) -> JSONValue {
            .object(["id": .string(id.uuidString), "name": .string(lib.presets.first { $0.id == id }?.name ?? "(deleted style)")])
        }
        for (k, def) in prefKeys {
            if let d = all.first(where: { $0.prefKey == k }) { o[d.key] = .bool(s.prefs[k] ?? def) }
        }
        let rot = lib.rotation ?? RotationSpec()
        o["screensaver.changeEveryMinutes"] = .number(rot.intervalMinutes)
        o["screensaver.shuffle"] = .bool(rot.shuffle)
        o["screensaver.crossfadeSeconds"] = .number(rot.transitionSeconds)
        o["screensaver.quality"] = .string(qualityName(lib.renderScale))
        o["power.frameRate"] = .string(String(lib.frameRate ?? 120))
        let lineup = lib.screensaverLineup
        o["screensaver.playlist"] = .array(lineup.playlist.map(name))
        o["screensaver.night"] = lineup.night.map(name) ?? .null
        o["screensaver.perDisplay"] = .object((lib.displayStyles ?? [:]).mapValues { pin in
            .object(["display": .string(pin.name ?? "?"), "style": name(pin.presetID)])
        })

        let m = lib.musicSettings
        o["music.show"] = .string(m.displayMode.rawValue)
        o["music.corner"] = .string(m.corner.rawValue)
        o["music.size"] = .string(m.cardSizePreference.rawValue)
        o["music.layout"] = .string(m.layout.rawValue)
        o["music.behind"] = .string(m.backdrop.rawValue)
        let ly = m.lyricsSettings, own = ly.ownColors
        o["music.lyrics.style"] = .string(ly.stylePreference.rawValue)
        o["music.lyrics.behind"] = .string(ly.backdropPreference.rawValue)
        o["music.lyrics.font"] = .string(ly.fontPreference.rawValue)
        o["music.lyrics.size"] = .number(ly.scale)
        o["music.lyrics.icons"] = .bool(ly.showsIcons)
        o["music.lyrics.matchCover"] = .bool(ly.matchesCover)
        o["music.lyrics.onLockScreen"] = .bool(ly.showsOnLockScreen)
        o["music.lyrics.whileUnlocked"] = .bool(ly.showsWhileUnlocked)
        o["music.lyrics.overWindows"] = .bool(ly.floatsOverWindows)
        o["music.lyrics.windowBehind"] = .string(ly.windowBackdropPreference.rawValue)
        o["music.lyrics.keepAwake"] = .bool(ly.keepsAwake)
        o["music.lyrics.hiddenDisplays"] = .array((ly.hiddenDisplays ?? []).map { .string($0) })
        o["music.lyrics.pinned"] = .array(LyricsStyle.allCases.filter(ly.pinnedStyles.contains).map { .string($0.rawValue) })
        o["music.lyrics.textColor"] = .string(hex(own.text))
        o["music.lyrics.highlightColor"] = .string(hex(own.highlight))
        o["music.lyrics.secondaryColor"] = .string(hex(own.secondary))
        o["music.onWallpaper"] = .bool(m.drawsOnWallpaper)
        o["music.keepPausedSongMinutes"] = .number(m.linger)
        o["music.source"] = .string(m.sourcePreference.rawValue)

        o["weather.location"] = location(lib)
        o["weather.inUse"] = .bool(WeatherLink.needed(by: lib, store: s.store))

        let w = s.wallpaper
        let enabled = w["enabled"]?.boolValue ?? false
        let follows = w["followsScreensaver"]?.boolValue ?? false
        o["wallpaper.on"] = .bool(enabled)
        o["wallpaper.sameAsScreensaver"] = .bool(enabled && follows)
        o["wallpaper.style"] = w["presetID"]?.stringValue.flatMap(UUID.init).map(name) ?? .null
        o["wallpaper.frameRate"] = .string((w["frameRate"]?.doubleValue ?? 30) > 30 ? "smooth" : "balanced")
        o["wallpaper.quality"] = .string(["full", "balanced", "efficient"].first { $0 == w["quality"]?.stringValue } ?? "balanced")
        let battery = w["batteryMode"]?.stringValue ?? ((w["freezeOnBattery"]?.boolValue ?? false) ? "still" : "efficient")
        o["wallpaper.onBattery"] = .string(["efficient", "full", "still"].contains(battery) ? battery : "efficient")
        for k in ["otherAppPluggedIn", "otherAppOnBattery"] {
            let v = w[k]?.stringValue ?? ""
            o["wallpaper." + k] = .string(["efficient", "pause"].contains(v) ? v : "keepPlaying")
        }
        func rate(_ k: String) -> JSONValue {
            guard let n = w[k]?.doubleValue, n >= 1 else { return .string("auto") }
            return .string(String(Int(n)))
        }
        o["wallpaper.batteryFrameRate"] = rate("batteryFPS")
        o["wallpaper.lowestFrameRatePluggedIn"] = rate("fpsFloorPluggedIn")
        o["wallpaper.lowestFrameRateOnBattery"] = rate("fpsFloorOnBattery")
        for k in ["fpsModePluggedIn", "fpsModeOnBattery"] {
            let v = w[k]?.stringValue ?? ""
            o["wallpaper." + k] = .string(["dynamic", "reactive"].contains(v) ? v : "forced")
        }
        o["wallpaper.lockScreenPicture"] = .bool(w["lockScreen"]?.boolValue ?? false)
        var wpins: [String: JSONValue] = [:]
        if case .object(let pins)? = w["displayStyles"] {
            for (k, v) in pins {
                guard case .object(let p) = v, let id = p["presetID"]?.stringValue.flatMap(UUID.init) else { continue }
                wpins[k] = .object(["display": p["name"] ?? .string("?"), "style": name(id)])
            }
        }
        o["wallpaper.perDisplay"] = .object(wpins)

        readDisplays(s, into: &o, name: name)

        let src = lib.source
        o["source.kind"] = .string(src.kind.rawValue)
        o["source.photos"] = (src.mediaFilenames ?? []).isEmpty ? .string("builtIn")
            : .object(["yourPhotos": .integer(Int64(src.mediaFilenames?.count ?? 0))])
        o["source.mediaFile"] = src.mediaFilename.map { .string($0) } ?? .null
        o["source.secondsEach"] = .number(src.slideInterval)
        o["source.panAndZoom"] = .number(src.motionAmount)
        o["source.gradientFrom"] = color(src.colorA)
        o["source.gradientTo"] = color(src.colorB)
        o["source.gradientAngle"] = .number(src.gradientAngle)
        o["source.gradientDrift"] = .number(src.gradientDrift)
        o["source.scaling"] = .string(scalingName(src.fillMode))

        o["ai.allowPlaybackChanges"] = .bool(s.ai.allowPlaybackChanges)
        o["ai.showNotices"] = .bool(s.ai.showNotices)
        o["ai.allowSignals"] = .bool(s.ai.allowSignals)
        o["system.textSize"] = .string("follows macOS")
        return o
    }

    static func qualityName(_ scale: Double?) -> String {
        guard let s = scale, s < 1 else { return "full" }
        if abs(s - 0.75) < 0.01 { return "balanced" }
        if abs(s - 0.5) < 0.01 { return "efficient" }
        return "custom (\(fmt(s)))"
    }

    static func scalingName(_ fill: Int) -> String { fill == 0 ? "fit" : fill == 2 ? "stretch" : "fill" }

    /// ~0.1° (about 10 km) — what WeatherService sends Open-Meteo, and all an assistant is told.
    static func roundedCoordinate(_ d: Double) -> Double { (d * 10).rounded() / 10 }

    /// weather.location as read: {mode, name, lat, lon}, coordinates rounded (null while unknown).
    static func location(_ lib: Library) -> JSONValue {
        func num(_ d: Double?) -> JSONValue { d.map { .number(roundedCoordinate($0)) } ?? .null }
        return .object(["mode": .string(lib.usesManualLocation ? "manual" : "auto"),
                        "name": lib.locationPlaceName.map { .string($0) } ?? .null,
                        "lat": num(lib.locationLat), "lon": num(lib.locationLon)])
    }

    /// The longest place name kept.
    static let maxPlaceName = 80

    static func color(_ c: RGBA) -> JSONValue {
        .object(["r": .number(c.r), "g": .number(c.g), "b": .number(c.b), "a": .number(c.a)])
    }

    /// "#rrggbb".
    static func hex(_ c: RGBA) -> String {
        func b(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", b(c.r), b(c.g), b(c.b))
    }

    static func strings(_ v: JSONValue) -> [String] {
        guard case .array(let a) = v else { return [] }
        return a.compactMap(\.stringValue)
    }

    static func rgba(hex: String?) -> RGBA? {
        hex.flatMap { DisplayContent.color($0).rgb }.map { RGBA($0.r, $0.g, $0.b) }
    }
}

extension LyricsSpec {
    /// The three colours the owner picks while the cover isn't matched (each the standard one
    /// until it's changed).
    var ownColors: LyricsColors {
        var off = self
        off.matchCover = false
        return off.colors(palette: [])
    }
}
