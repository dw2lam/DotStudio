//  WallpaperSettings.swift — what the user picked for the live wallpaper (wallpaper.json).

import Foundation

/// What the user picked for the live wallpaper. App-only (the saver never reads it);
/// stored as wallpaper.json next to library.json, so a dev/test run with
/// DOTSTUDIO_STORE_DIR never touches the real app's choice.
struct WallpaperSettings: Codable, Equatable {
    enum FrameRate: Int, Codable, CaseIterable, Identifiable {
        /// 30 fps — an exact divisor of 60 and 120 Hz, so it's even on every common display.
        case balanced = 30
        /// The display's own refresh: 120 on ProMotion, 60 on most externals.
        case smooth = 120
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .balanced: return "Balanced · 30 fps"
            case .smooth: return "Smooth · display rate"
            }
        }
    }

    enum Quality: String, Codable, CaseIterable, Identifiable {
        case full, balanced, efficient          // same order as the screensaver's Quality picker
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        /// Rendered pixels per point, capped at the display's own density. Efficient is
        /// standard (non-Retina) resolution: a quarter of the pixels on a Retina display.
        func pixelsPerPoint(backing: CGFloat) -> CGFloat {
            switch self {
            case .efficient: return min(1.0, backing)
            case .balanced: return min(1.5, backing)
            case .full: return backing
            }
        }
    }

    /// What the wallpaper does while the Mac runs on battery (Settings › Live Wallpaper › On Battery).
    enum BatteryMode: String, Codable, CaseIterable, Identifiable {
        /// As on power, but never above 30 fps.
        case full
        /// 20 fps (or the style's own lower rate) at 0.6× the resolution Quality picks.
        case efficient
        /// Hold a still frame; a clock still turns over each minute.
        case still
        var id: String { rawValue }
        var title: String { self == .still ? "Pause" : rawValue.capitalized }
    }

    /// While another app is in front (not full screen — a covered desktop always pauses):
    /// keep playing, or hold the frame (Settings › Live Wallpaper › Power Saving).
    enum OtherAppMode: String, Codable, CaseIterable, Identifiable {
        /// Plays as usual. `efficient`: slows to Efficient's 20 fps at lower resolution
        /// (like On Battery › Efficient). `pause`: holds the frame.
        case keepPlaying, efficient, pause
        var id: String { rawValue }
        var title: String {
            switch self {
            case .keepPlaying: return "Keep Playing"
            case .efficient: return "Slow Down"
            case .pause: return "Pause"
            }
        }
    }

    /// How the frame rate behaves on one power source (Settings › Power Saving).
    enum FPSMode: String, Codable, CaseIterable, Identifiable {
        /// Always the frame rate set above.
        case forced
        /// Follows how hard the Mac is working (CPU and GPU): a step down while it's moderately
        /// busy (120 → 60), two while it's very busy (→ 40), back up when it settles.
        case dynamic
        /// Follows you: a step down while you type, click or scroll in another app (two if the
        /// Mac is also very busy), full rate again a few seconds after you stop.
        case reactive
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    var enabled = false
    var presetID: UUID?
    var frameRate: FrameRate = .balanced
    var quality: Quality = .balanced
    /// On battery: Efficient unless the user picks Full or Still.
    var batteryMode: BatteryMode = .efficient
    /// Another app in front, plugged in / on battery: keep playing unless the user picks Pause.
    var otherAppPluggedIn: OtherAppMode = .keepPlaying
    var otherAppOnBattery: OtherAppMode = .keepPlaying
    /// Frame Rate Mode, plugged in / on battery: Forced (the set rate) unless the user picks
    /// Dynamic or Reactive.
    var fpsModePluggedIn: FPSMode = .forced
    var fpsModeOnBattery: FPSMode = .forced
    func fpsMode(onBattery: Bool) -> FPSMode { onBattery ? fpsModeOnBattery : fpsModePluggedIn }
    /// On battery, the frame rate limit (Settings › Power Saving › On Battery); nil = what it
    /// was before it could be set — 20 for Efficient, 30 otherwise. (Plugged in, the limit is
    /// Library.frameRate, shared with the screensaver.)
    var batteryFPS: Int?
    var batteryTopFPS: Int { batteryFPS ?? (batteryMode == .efficient ? 20 : 30) }
    /// Dynamic / Reactive: the lowest they step down to, plugged in / on battery; nil = two
    /// rungs under the limit (WallpaperBudget.defaultFloor).
    var fpsFloorPluggedIn: Int?
    var fpsFloorOnBattery: Int?
    func fpsFloor(onBattery: Bool) -> Int? { onBattery ? fpsFloorOnBattery : fpsFloorPluggedIn }
    /// Dynamic or Reactive on either power source: the activity sampler has to run.
    var adaptsFrameRate: Bool { fpsModePluggedIn != .forced || fpsModeOnBattery != .forced }
    /// "Match Screensaver": show whatever the screensaver would (Playback.effectivePreset —
    /// rotation, night style) on the shared wall-clock time base, instead
    /// of `presetID`. See WallpaperController.setFollowsScreensaver(_:).
    var followsScreensaver = false
    /// "Use as lock & login screen picture" (opt-in): a still of the wallpaper becomes the
    /// desktop picture macOS shows there (LockScreenPicture).
    var lockScreen = false
    /// Each screen's own desktop picture from before DotStudio set a still (keyed by display
    /// UUID; a display's further pictures by DesktopStills.nextKey), put back where a still isn't
    /// wanted (DesktopStills). Kept after a restore: desktop pictures are per Space, and a Space
    /// still showing our still gets its own back when it becomes active.
    var savedDesktopPictures: [String: SavedDesktopPicture] = [:]
    /// A style of its own on some displays (keyed by display UUID — Shared/DisplayPins.swift);
    /// the rest play `presetID`. Ignored while following the screensaver, where each display
    /// plays the screensaver's pick for that display (WallpaperPick).
    var displayStyles: [String: DisplayPin] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, presetID, frameRate, quality, batteryMode, followsScreensaver
        case otherAppPluggedIn, otherAppOnBattery, fpsModePluggedIn, fpsModeOnBattery
        case batteryFPS, fpsFloorPluggedIn, fpsFloorOnBattery
        case lockScreen, savedDesktopPictures, displayStyles
        /// The 1.4 on/off "Freeze on battery": read when `batteryMode` is missing (on → Still,
        /// off → Efficient), and still written (on ⇔ Still) so an older build reading this
        /// file keeps holding a frame for someone who asked for that.
        case freezeOnBattery
    }

    // Tolerant decoding: a field added later must not reset the user's choice.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        presetID = try? c.decode(UUID.self, forKey: .presetID)
        frameRate = (try? c.decode(FrameRate.self, forKey: .frameRate)) ?? .balanced
        quality = (try? c.decode(Quality.self, forKey: .quality)) ?? .balanced
        if let mode = try? c.decode(BatteryMode.self, forKey: .batteryMode) {
            batteryMode = mode
        } else {
            let froze = (try? c.decode(Bool.self, forKey: .freezeOnBattery)) ?? false
            batteryMode = froze ? .still : .efficient
        }
        followsScreensaver = (try? c.decode(Bool.self, forKey: .followsScreensaver)) ?? false
        otherAppPluggedIn = (try? c.decode(OtherAppMode.self, forKey: .otherAppPluggedIn)) ?? .keepPlaying
        otherAppOnBattery = (try? c.decode(OtherAppMode.self, forKey: .otherAppOnBattery)) ?? .keepPlaying
        fpsModePluggedIn = (try? c.decode(FPSMode.self, forKey: .fpsModePluggedIn)) ?? .forced
        fpsModeOnBattery = (try? c.decode(FPSMode.self, forKey: .fpsModeOnBattery)) ?? .forced
        func rate(_ k: CodingKeys) -> Int? { (try? c.decode(Int.self, forKey: k)).flatMap { (1...240).contains($0) ? $0 : nil } }
        batteryFPS = rate(.batteryFPS)
        fpsFloorPluggedIn = rate(.fpsFloorPluggedIn)
        fpsFloorOnBattery = rate(.fpsFloorOnBattery)
        lockScreen = (try? c.decode(Bool.self, forKey: .lockScreen)) ?? false
        savedDesktopPictures = (try? c.decode([String: SavedDesktopPicture].self, forKey: .savedDesktopPictures)) ?? [:]
        displayStyles = (try? c.decode([String: DisplayPin].self, forKey: .displayStyles)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(presetID, forKey: .presetID)
        try c.encode(frameRate, forKey: .frameRate)
        try c.encode(quality, forKey: .quality)
        try c.encode(batteryMode, forKey: .batteryMode)
        try c.encode(batteryMode == .still, forKey: .freezeOnBattery)
        try c.encode(followsScreensaver, forKey: .followsScreensaver)
        try c.encode(otherAppPluggedIn, forKey: .otherAppPluggedIn)
        try c.encode(otherAppOnBattery, forKey: .otherAppOnBattery)
        try c.encode(fpsModePluggedIn, forKey: .fpsModePluggedIn)
        try c.encode(fpsModeOnBattery, forKey: .fpsModeOnBattery)
        try c.encodeIfPresent(batteryFPS, forKey: .batteryFPS)
        try c.encodeIfPresent(fpsFloorPluggedIn, forKey: .fpsFloorPluggedIn)
        try c.encodeIfPresent(fpsFloorOnBattery, forKey: .fpsFloorOnBattery)
        try c.encode(lockScreen, forKey: .lockScreen)
        if !savedDesktopPictures.isEmpty { try c.encode(savedDesktopPictures, forKey: .savedDesktopPictures) }
        if !displayStyles.isEmpty { try c.encode(displayStyles, forKey: .displayStyles) }
    }

    static func load(from url: URL) -> WallpaperSettings {
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(WallpaperSettings.self, from: data) else { return WallpaperSettings() }
        return s
    }

    /// Before anything is written over it: a file that is there but says nothing (damaged, or not
    /// readable) is copied beside itself first, since the desktop pictures to put back are on record
    /// only in it. False = it couldn't be, and must be left alone.
    static func keepIfUnread(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return true }
        if let data = try? Data(contentsOf: url), (try? JSONDecoder().decode(WallpaperSettings.self, from: data)) != nil { return true }
        let copy = url.appendingPathExtension("backup-\(Int(Date().timeIntervalSince1970))")
        return (try? fm.copyItem(at: url, to: copy)) != nil
    }

    /// Returns whether it is on disk (a full disk, a folder that can't be written).
    @discardableResult
    func save(to url: URL) -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

extension WallpaperSettings {
    /// The fields an assistant's requests and a style's deletion change (Shared/AI/LibraryOps.swift
    /// decides them, for the app and dotstudio-mcp alike).
    var choice: WallpaperChoice {
        get { WallpaperChoice(enabled: enabled, presetID: presetID, followsScreensaver: followsScreensaver, displayStyles: displayStyles) }
        set {
            enabled = newValue.enabled
            presetID = newValue.presetID
            followsScreensaver = newValue.followsScreensaver
            displayStyles = newValue.displayStyles
        }
    }
}

/// A screen's desktop picture as macOS had it (NSWorkspace.desktopImageURL + desktopImageOptions).
struct SavedDesktopPicture: Codable, Equatable {
    /// The file URL (absoluteString).
    var url: String
    /// NSImageScaling raw value.
    var scaling: Int?
    var allowClipping: Bool?
    /// sRGB red, green, blue, alpha.
    var fillColor: [Double]?

    /// The same picture shown the same way. (A colour macOS hands back can be off in the last digits.)
    func isSame(as o: SavedDesktopPicture) -> Bool {
        guard url == o.url, scaling == o.scaling, allowClipping == o.allowClipping else { return false }
        let a = fillColor ?? [], b = o.fillColor ?? []
        return a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.002 }
    }
}
