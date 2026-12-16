//  RenderScale.swift — how many pixels and frames a style needs: what keeps the live wallpaper
//  (and the screensaver) cheap on big, fast, multi-display desks without a visible change.
//
//  Three per-style traits, decided per scene from renders (tools/gallery at 3008×1692 against the
//  same frame rendered smaller and upscaled bilinearly, as the compositor does; frame pairs 1/30 s
//  apart for motion — the evidence is in the commit that added this file):
//    • soft     — a scene with no pixel-sized detail renders at a fraction of the display's
//                 resolution and is upscaled (`EffectKind.softRenderScale`).
//    • native   — text, logos, clock figures, the penguin: never drawn under the display's own
//                 resolution by the pixel cap (`keepsNativeResolution`).
//    • motion   — a slow drift needs fewer frames: Auto plays it at its natural rate
//                 (`naturalFPS`), never above Power Saving's limit; a style's own rate still wins.
//  And one per-display rule: no display draws more than `pixelCap` pixels a frame of a moving
//  scene (a 4K frame). A "looks like 3008×1692" HiDPI mode on a 4K panel asks for 6016×3384 =
//  20 MP that the panel scales down to its 8.3 MP anyway; a real 5K/6K panel gets a 4K frame
//  upscaled (0.75 / 0.64 per axis). The renders are per-display and only ever smaller.

import CoreGraphics

extension EffectKind {
    /// The fraction of the display's resolution (per axis) a soft scene renders at with no visible
    /// difference; 1 = every pixel. Checked at 2× zoom against a full-resolution render:
    ///   0.5  — Lava Lamp, Soap Film (Oil Slick), Mesh Gradient with its grain off: pure colour
    ///          fields, no edges (mean |Δ| ≤ 1.0 of 255, p99 ≤ 11);
    ///   0.75 — Currents/Solar Wind, Liquid Chrome, Pleats, Dichroic, Shallows: soft fields with a
    ///          few thin rims or hairlines that 0.5 visibly softens and 0.75 doesn't (mean |Δ| ≤ 0.85,
    ///          p99 ≤ 5).
    /// Not soft: Silk (its fibre striations are pixel-sized — gone even at 0.75), Aurora and every
    /// starfield (stars are drawn in pixels: they swell), grain (Mesh Gradient's own, Film's) and
    /// everything with lines, type or dots.
    func softRenderScale(_ inst: EffectInstance) -> Double {
        switch self {
        case .lavaLamp, .soapFilm: return 0.5
        case .meshGradient: return inst.g("grain") < 0.005 ? 0.5 : 1   // grain is pixel-sized
        case .flowLines, .liquidChrome, .pleats, .dichroic, .shallows: return 0.75
        default: return 1
        }
    }

    /// The picture is type, a logo, clock figures or a character: always every pixel the display
    /// has (the pixel cap leaves it alone; its frames are cheap or few).
    var keepsNativeResolution: Bool {
        switch self {
        case .bounce, .waddle, .nowPlaying,
             .flipClock, .typeClock, .wordClock, .dialClock, .standbyClock, .minimalClock, .watchClock:
            return true
        default:
            return false
        }
    }

    /// The frame rate Auto plays this scene at, at its default speed (nil = Power Saving's limit).
    /// Measured motion — the 90th-percentile block displacement between frames 1/30 s apart at
    /// 3008 px wide:
    ///   30 — Mesh Gradient, Aurora, Lava Lamp, Soap Film, Pleats, Dichroic, Topography: under
    ///        5 px a 30 fps frame (≤ 150 px/s) — slow drifts that 30 fps shows as smoothly as 120;
    ///   60 — Currents (10 px), Liquid Chrome (9), Silk (7), Shallows (6), Black Hole (6):
    ///        faster streams that judder at 30 on a big display;
    ///   nil — Bounce (a hard-edged logo at ~250 px/s), starfields, grids, ribbons, snow, clocks.
    var naturalFPS: Double? {
        switch self {
        case .meshGradient, .aurora, .lavaLamp, .soapFilm, .pleats, .dichroic, .topography: return 30
        case .flowLines, .liquidChrome, .silk, .shallows, .blackhole: return 60
        default: return nil
        }
    }
}

enum RenderScale {
    /// The most pixels any display draws a frame of a moving scene with: a 4K frame (3840×2160).
    static let pixelCap: Double = 3840 * 2160
    /// Never below this fraction of the display's resolution, whatever multiplies.
    static let floor: Double = 0.25
    /// Effects that may follow a soft scene and keep it soft (none adds pixel-sized detail).
    private static let softSafe: Set<EffectKind> = [.vignette, .bloom, .adjust]

    /// The style's soft hint (≤ 1): its first effect's, when everything after it keeps it soft.
    static func softHint(_ preset: Preset) -> Double {
        let enabled = preset.effects.filter(\.enabled)
        guard let first = enabled.first, first.kind.isScene else { return 1 }
        guard enabled.dropFirst().allSatisfy({ softSafe.contains($0.kind) }) else { return 1 }
        return first.kind.softRenderScale(first)
    }

    /// Whether the pixel cap applies: a scene (its own picture) that isn't type, a logo or a clock.
    /// A Look keeps every pixel (its dots, lines and glyphs are its point).
    static func capsPixels(_ preset: Preset) -> Bool {
        guard let first = preset.effects.first(where: \.enabled), first.kind.isScene else { return false }
        return !first.kind.keepsNativeResolution
    }

    /// The largest per-axis scale (≤ 1) at which `pixels` drawn pixels stay within the cap.
    static func capScale(pixels: Double) -> Double {
        guard pixels > pixelCap else { return 1 }
        return (pixelCap / pixels).squareRoot()
    }

    /// What a display's style asks of its resolution (an Equatable value its host keeps per display).
    struct Style: Equatable {
        /// The soft hint (≤ 1).
        var hint: Double = 1
        /// The pixel cap applies.
        var caps = false

        static let native = Style()

        /// - moving: the style plays continuously (a held frame — a clock, a still — keeps every
        ///   pixel Quality gives it: it costs nothing either way).
        /// - backdrop: music's Full Screen backdrop is up (its cover and type keep every pixel).
        init(_ preset: Preset?, moving: Bool, backdrop: Bool) {
            guard let preset, moving, !backdrop else { return }
            hint = RenderScale.softHint(preset)
            caps = RenderScale.capsPixels(preset)
        }
        init() {}
    }

    /// A display's render scale for a style, as a multiplier on the pixels per point it would
    /// otherwise draw (`base`: Quality's density, per axis, as a fraction of the display's own;
    /// `budget`: the power budget's multiplier on it, e.g. 0.6 for Efficient on battery):
    ///   min(budget, soft hint) — the hint multiplies Quality, so Balanced and Efficient go further
    ///   than Full — then the pixel cap on what's left; never under `floor` of the display's own
    ///   resolution (nor under what Quality and the budget alone ask for).
    /// - nativePixels: the display's own pixel count (points × backing scale, squared).
    /// Returns the multiplier and whether the upscale should be smooth (linear): the soft hint or the
    /// cap took pixels away, not just Quality's whole-number steps.
    static func scale(_ style: Style, base: Double, budget: Double, nativePixels: Double) -> (scale: Double, smooth: Bool) {
        guard base > 0, style != .native else { return (budget, false) }
        var s = min(budget, style.hint)
        var smooth = s < budget
        if style.caps {
            let k = capScale(pixels: nativePixels * (base * s) * (base * s))
            if k < 1 { s *= k; smooth = true }
        }
        let low = min(budget, floor / base)
        if s < low { s = low }
        return (s, smooth)
    }
}

extension Preset {
    /// Auto's natural rate for this style (nil = the limit): its first effect's, scaled with its
    /// Speed (twice the default speed asks for twice the frames) and rounded up to the frame-rate
    /// ladder's next rung (a divisor of 120 Hz).
    var naturalFPS: Int? {
        guard let first = effects.first(where: \.enabled), first.kind.isScene,
              let base = first.kind.naturalFPS else { return nil }
        let def = first.kind.params.first(where: { $0.key == "speed" })?.def ?? 0
        let ratio = def > 0 ? max(Double(first.g("speed")) / def, 0) : 1
        let want = base * max(ratio, 1)
        let rungs: [Double] = [15, 20, 24, 30, 40, 60, 120]
        guard let rung = rungs.first(where: { $0 >= want - 0.01 }), rung < 120 else { return nil }
        return Int(rung)
    }
}
