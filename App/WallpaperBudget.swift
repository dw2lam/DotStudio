//  WallpaperBudget.swift — what power allows the live wallpaper: frame rate, resolution, holding still.

import QuartzCore

/// What power allows the frame loop, beyond the hard pauses: frame rate, resolution and
/// whether motion holds. Pure functions of (settings, power, style), so tools/perf measures
/// exactly the policy the controller runs.
enum WallpaperBudget {
    /// Efficient on battery: frames per second for continuous motion — an exact divisor of
    /// 60 and 120 Hz (every frame held for 3 or 6 refreshes), two-thirds of Balanced's 30.
    static let efficientFPS = 20.0
    /// Efficient on battery: the fraction of Quality's pixels per point drawn (0.36× the
    /// pixels). The compositor upscales it; the dot styles size their patterns by frame
    /// height, so nothing changes scale — it only softens.
    static let efficientScale: CGFloat = 0.6

    /// Frames per second asked of the display links (each then lands on an exact divisor of its
    /// refresh — divisorRate). Power Saving sets the limit; the style picks a rate under it:
    /// - the limit: plugged in, Power Saving's frame rate (Library.frameRate, `universal`; an
    ///   unset one is 120); on battery,
    ///   On Battery's (WallpaperSettings.batteryTopFPS);
    /// - `presetFPS`: the style's own rate, 0 for Auto (= the limit) — never above the limit;
    /// - `slowed` (another app in front, set to Slow Down): no more than Efficient's 20;
    /// - `level`: Dynamic / Reactive stepping down toward the floor (`adapt`).
    static func fps(_ settings: WallpaperSettings, presetFPS: Int, onBattery: Bool, slowed: Bool = false,
                    universal: Int? = nil, level: ActivityLevel = .quiet) -> Double {
        var f = limitFPS(settings, onBattery: onBattery, universal: universal)
        if presetFPS > 0 { f = min(f, Double(presetFPS)) }
        if slowed { f = min(f, efficientFPS) }
        return adapt(f, level: level, floor: settings.fpsFloor(onBattery: onBattery).map(Double.init))
    }

    /// This power source's frame rate limit (Power Saving).
    static func limitFPS(_ settings: WallpaperSettings, onBattery: Bool, universal: Int?) -> Double {
        if onBattery { return Double(settings.batteryTopFPS) }
        if let u = universal, u > 0 { return Double(u) }
        return 120      // unset (a new library): the same 120 Power Saving shows and the saver uses
    }

    /// The rate Dynamic / Reactive land on at `level`: quiet, the top; moderate, one rung down
    /// (not under the floor); busy, the floor. The floor defaults to two rungs down.
    static func adapt(_ top: Double, level: ActivityLevel, floor: Double?) -> Double {
        guard level != .quiet else { return top }
        let low = min(top, floor ?? defaultFloor(top))
        return level == .busy ? low : max(low, stepDown(top, 1))
    }

    /// Dynamic / Reactive's lowest rate when the user hasn't set one: two rungs under the top.
    static func defaultFloor(_ top: Double) -> Double { stepDown(top, 2) }

    /// The rates a limit can be set to, and Dynamic and Reactive step through: every exact divisor of 120 Hz from 120 down
    /// to 15 (on 60 Hz, divisorRate lands each on 60 / 30 / 20 / 15). 90 isn't one — on a
    /// 120 Hz screen it would hold frames for 1, 1, 2 refreshes, a visible judder — so a
    /// step down from 120 is 60, two is 40.
    static let ladder: [Double] = [120, 60, 40, 30, 24, 20, 15]

    /// `f` moved `steps` rungs down the ladder (never below 15, never above `f`); a rate under
    /// 15 (a clock's 1 fps) stays as it is.
    static func stepDown(_ f: Double, _ steps: Int) -> Double {
        guard steps > 0, let i = ladder.firstIndex(where: { $0 <= f + 0.01 }) else { return f }
        // off the ladder (a style's own 50): the rung under it is already one step down
        let on = abs(ladder[i] - f) < 0.01
        return min(f, ladder[min(i + steps - (on ? 0 : 1), ladder.count - 1)])
    }

    /// How far this power source's Frame Rate Mode steps down right now: Forced never;
    /// Dynamic by the Mac's load; Reactive one step while you're using another app (two if the
    /// Mac is also very busy — to the floor), none while you're not.
    static func level(_ settings: WallpaperSettings, _ s: WallpaperPowerMonitor.State) -> ActivityLevel {
        switch settings.fpsMode(onBattery: s.onBattery) {
        case .forced: return .quiet
        case .dynamic: return s.load
        case .reactive: return s.userActive ? max(.moderate, s.load) : .quiet
        }
    }

    /// A note for the menu and the Wallpaper card while Dynamic or Reactive has stepped down.
    static func adaptiveStatus(_ settings: WallpaperSettings, _ s: WallpaperPowerMonitor.State) -> String? {
        guard level(settings, s) != .quiet else { return nil }
        return settings.fpsMode(onBattery: s.onBattery) == .reactive ? "Reactive — you're using another app"
                                                                    : "Dynamic — your Mac is busy"
    }

    /// Multiplier on Quality's pixels per point. Below 1 only for Efficient on battery, and only
    /// while the style moves continuously: a clock that draws once a second keeps crisp
    /// figures (its few frames cost next to nothing either way).
    static func renderScale(_ settings: WallpaperSettings, onBattery: Bool, profile: WallpaperPacing.Profile,
                            slowed: Bool = false) -> CGFloat {
        guard profile == .motion, slowed || (onBattery && settings.batteryMode == .efficient) else { return 1 }
        return efficientScale
    }

    /// A display's drawable and the filter the compositor upscales it with: its points × Quality's
    /// pixels per point × `budget` (renderScale), then the style's own soft hint and the pixel cap
    /// (Shared/RenderScale.swift: the smallest wins — a soft scene or a 6K display draws fewer pixels).
    /// Whole-number upscales of Quality alone stay crisp with nearest; anything the hint or the cap
    /// shrank, or a fractional factor, upscales linearly.
    static func drawable(points: CGSize, backing: CGFloat, quality: WallpaperSettings.Quality, budget: CGFloat = 1,
                         style: RenderScale.Style = .native) -> (size: CGSize, filter: CALayerContentsFilter) {
        let q = quality.pixelsPerPoint(backing: backing)
        let native = Double(points.width * backing) * Double(points.height * backing)
        let (s, smooth) = RenderScale.scale(style, base: Double(q / max(backing, 0.01)), budget: Double(budget),
                                            nativePixels: native)
        let ppp = q * CGFloat(s)
        let size = CGSize(width: max((points.width * ppp).rounded(), 1), height: max((points.height * ppp).rounded(), 1))
        let factor = backing / ppp
        return (size, !smooth && abs(factor - factor.rounded()) < 0.01 ? .nearest : .linear)
    }

    /// Another app is in front and this power source's Another App Focused is Slow Down.
    static func slowed(_ settings: WallpaperSettings, _ s: WallpaperPowerMonitor.State) -> Bool {
        s.otherAppFront && (s.onBattery ? settings.otherAppOnBattery : settings.otherAppPluggedIn) == .efficient
    }

    /// Why motion holds on its last frame (a clock still turns over once a minute).
    static func stillReason(_ settings: WallpaperSettings, _ s: WallpaperPowerMonitor.State) -> String? {
        if s.lowPowerMode { return "Still — Low Power Mode" }
        if s.thermalHot { return "Still — Mac is running hot" }
        if s.onBattery && settings.batteryMode == .still { return "Paused — on battery" }
        if s.otherAppFront, (s.onBattery ? settings.otherAppOnBattery : settings.otherAppPluggedIn) == .pause {
            return "Paused — another app in front"
        }
        return nil
    }

    /// A note for the menu and the Wallpaper card while it plays reduced on battery.
    static func batteryStatus(_ settings: WallpaperSettings, onBattery: Bool, slowed: Bool = false) -> String? {
        if slowed { return "Slowed — another app in front" }
        guard onBattery else { return nil }
        switch settings.batteryMode {
        case .efficient: return "Efficient — on battery"
        case .full: return nil
        case .still: return nil      // stillReason says it
        }
    }
}
