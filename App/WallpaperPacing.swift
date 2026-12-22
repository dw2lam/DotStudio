//  WallpaperPacing.swift — when the live wallpaper's styles need frames.

import Foundation

/// When a style needs frames. Pure functions of (style, settings, wall clock).
enum WallpaperPacing {
    enum Profile: Equatable {
        /// Nothing in the style changes over time: one frame, redrawn only on edits.
        case still
        /// Continuous motion.
        case motion
        /// A clock: one frame per second, plus smooth animation for `burst` seconds after
        /// every `period` boundary (60 = each minute, 1 = each second).
        case clock(period: Double, burst: Double)
    }

    /// What the frame loop should do next.
    enum Plan: Equatable {
        case none                          // hold the last frame; no wake-ups
        case continuous(fps: Double)       // display-link paced
        case after(TimeInterval)           // one frame after this delay (clock ticks)

        /// Frames follow each other continuously (a crossfade can play out).
        var isContinuous: Bool { if case .continuous = self { return true } else { return false } }
    }

    static func profile(for preset: Preset, source: SourceSpec) -> Profile {
        let enabled = preset.effects.filter(\.enabled)
        guard let first = enabled.first else {
            // The source alone: a still picture, or a gradient that doesn't drift (Settings ›
            // Displays' colour, DisplayStill) never changes.
            return source.kind == .image || (source.kind == .gradient && source.gradientDrift == 0) ? .still : .motion
        }
        func on(_ key: String) -> Bool { (first.params[key] ?? 0) > 0.5 }
        switch first.kind {
        case .flipClock:  return .clock(period: on("seconds") ? 1 : 60, burst: 0.8)   // flaps fall for 0.75 s
        case .typeClock:  return .clock(period: on("seconds") ? 1 : 60, burst: on("seconds") ? 0.45 : 0.65)
        case .wordClock:  return .clock(period: 60, burst: 0)                     // no transition animation
        // the seconds hand sweeps; without it the hands and the light creep slowly enough for 1 fps
        case .dialClock:  return on("seconds") ? .motion : .clock(period: 1, burst: 0)
        // StandBy: a changing figure rolls for 0.6 s (eased out: done to the eye by ~0.45 s); its
        // seconds line eases for 0.35 s each second. The burn-in drift is slow enough for 1 fps.
        case .standbyClock: return .clock(period: on("seconds") ? 1 : 60, burst: on("seconds") ? 0.45 : 0.65)
        // Minimal: the minute cross-fades for 1.1 s; small seconds fade for 0.35 s
        case .minimalClock: return .clock(period: on("seconds") ? 1 : 60, burst: on("seconds") ? 0.4 : 1.15)
        // Chronometer: the seconds hand sweeps (Seconds: 0 Sweep, 1 Off); without it, 1 fps
        case .watchClock: return (first.params["seconds"] ?? 0) < 0.5 ? .motion : .clock(period: 1, burst: 0)
        default: break
        }
        if first.kind.isScene { return .motion }
        // A Look on a still photo with time-free effects never changes: draw once.
        if source.kind == .image, !enabled.contains(where: \.kind.isTimeDriven) { return .still }
        return .motion
    }

    /// - fps: the target rate (settings, preset cap and battery already applied).
    /// - still: hot Mac / battery freeze. Motion stops; a clock turns over once a minute.
    static func plan(_ profile: Profile, fps: Double, still: Bool, now: Date = Date()) -> Plan {
        let wall = now.timeIntervalSince1970
        func untilBoundary(_ period: Double) -> TimeInterval {
            period - wall.truncatingRemainder(dividingBy: period) + 0.004   // just after it
        }
        switch profile {
        case .still:
            return .none
        case .motion:
            return still ? .none : .continuous(fps: fps)
        case .clock(let period, let burst):
            if still { return .after(untilBoundary(period >= 60 ? 60 : 1)) }
            if burst > 0, wall.truncatingRemainder(dividingBy: period) < burst { return .continuous(fps: fps) }
            return .after(untilBoundary(1))
        }
    }

    /// A held style's profile: a clock whose seconds hand sweeps (it runs as motion) turns over
    /// once a minute like every other clock, so a hold never leaves the wrong time up. The scene
    /// clocks people made (Custom Scenes that read the clock) likewise.
    static func held(_ profile: Profile, for preset: Preset) -> Profile {
        guard profile == .motion else { return profile }
        let first = preset.effects.first(where: \.enabled)?.kind
        guard first == .dialClock || first == .watchClock || preset.customUses("clock") else { return profile }
        return .clock(period: 60, burst: 0)
    }

    /// Whether a still of the style goes stale with the time of day: a clock, the live weather,
    /// or a scene following the real sun (MetalRenderer.fillLiveSky). The lock-screen picture
    /// re-renders these every 15 minutes; anything else only when it changes.
    static func changesWithTimeOfDay(_ preset: Preset) -> Bool {
        if WeatherLink.followsLive(preset) { return true }
        return preset.effects.contains { inst in
            guard inst.enabled else { return false }
            switch inst.kind {
            case .flipClock, .typeClock, .wordClock, .dialClock, .standbyClock, .minimalClock, .watchClock:
                return true
            case .oceanHorizon, .shallows, .pleats, .dichroic, .sandGarden:
                return (inst.params["live"] ?? 0) > 0.5
            case .windowLight:
                return (inst.params["follow"] ?? 1) > 0.5
            case .meadow:
                return (inst.params["live"] ?? 1) > 0.5
            case .waddle:
                return (inst.params["night"] ?? 1) > 0.5
            default:
                return false
            }
        }
    }

    /// The rate a style steps its own time at (Shared/FramePacing.swift, which the saver uses too).
    static func steppedFPS(_ preset: Preset) -> Double? { FramePacing.steppedFPS(preset) }

    /// The display-link rate for `target` fps on a `refresh` Hz display: FramePacing.rate, the
    /// rule the screensaver follows too (a stepped style drawn so its steps land evenly).
    static func rate(target: Double, step: Double?, refresh: Double) -> Double {
        FramePacing.rate(target: target, step: step, refresh: refresh)
    }

    /// The exact divisor of `refresh` closest to `target` (FramePacing.divisorRate).
    static func divisorRate(target: Double, refresh: Double) -> Double {
        FramePacing.divisorRate(target: target, refresh: refresh)
    }
}

extension EffectKind {
    /// Effects whose output changes with time even on a still source (grain, glitches,
    /// scanline roll…). Conservative: anything not known to be static counts as moving.
    var isTimeDriven: Bool {
        switch self {
        // Audited against Shaders.metal: these cases never read the time uniform.
        case .pixelate, .blockify, .dither, .halftone, .dots, .threshold, .posterize, .phosphor,
             .scanlines, .vignette, .edge, .crosshatch, .contour, .voronoi, .ascii, .pixelSort,
             .chromaticShift, .bloom, .hexMosaic, .mirror, .gameboy, .neonEdges, .fisheye,
             .toon, .thermal, .truchet, .ledPanel, .nes8bit, .adjust:
            return false
        default:
            return true
        }
    }
}
