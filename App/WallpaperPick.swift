//  WallpaperPick.swift — which style each display's live wallpaper plays.

import Foundation

/// What the live wallpaper shows, per display — pure functions of (settings, library, clock),
/// shared by WallpaperController and the self-tests. The picks an edit makes are
/// WallpaperChoice's (Shared/AI/LibraryOps.swift), so dotstudio-mcp makes the same ones.
enum WallpaperPick {
    /// The shared pick (every display without a style of its own): the chosen style — or, while
    /// following the screensaver, what the screensaver's lineup shows now. nil = none (no pick,
    /// or the pick was deleted).
    static func shared(_ settings: WallpaperSettings, _ lib: Library, now: Date = Date(), live: SignalState?) -> Preset? {
        settings.choice.sharedPick(lib, now: now, live: live)
    }

    /// One display's style. Following the screensaver: exactly what the screensaver shows on
    /// that display (its own screensaver style, else the lineup) — the wallpaper's own pins are
    /// kept but unused. Otherwise the display's own wallpaper style while it still exists, else
    /// the shared pick. nil = the wallpaper has nothing to show.
    static func preset(display: String?, _ settings: WallpaperSettings, _ lib: Library, now: Date = Date(), live: SignalState?) -> Preset? {
        if settings.followsScreensaver {
            return lib.presets.isEmpty ? nil : Playback.effectivePreset(in: lib, now: now, display: display, live: live)
        }
        if let display, let id = settings.displayStyles[display]?.presetID,
           let p = lib.presets.first(where: { $0.id == id }) {
            return p
        }
        return shared(settings, lib, now: now, live: live)
    }

    /// Leaving "Same as Screensaver" by giving one display a wallpaper of its own: nothing else on
    /// screen changes. The shared pick becomes what the lineup shows now, every display whose
    /// screensaver has a style of its own keeps it as its wallpaper (replacing wallpaper pins left
    /// from before syncing, which weren't on screen), and then `display` gets `pin`. Pure.
    static func leavingSync(_ settings: WallpaperSettings, _ lib: Library, now: Date = Date(), live: SignalState?,
                            pin: DisplayPin, display: String) -> WallpaperSettings {
        var s = settings
        s.choice = settings.choice.leavingSync(lib, now: now, live: live, pin: pin, display: display)
        return s
    }

    /// The shared pick was just deleted (`lib`: after the delete). While a connected display still
    /// plays a wallpaper of its own, the others move to the screensaver's active style (else to
    /// that surviving style) rather than the whole wallpaper stopping. nil = nothing survives:
    /// stop, as before. Pure.
    static func sharedReplacement(pins: [String: DisplayPin], _ lib: Library, connected: [String]) -> UUID? {
        WallpaperChoice.sharedReplacement(pins: pins, lib, connected: connected)
    }

    /// The pins whose style still exists (WallpaperController drops a deleted style's pins with
    /// it: forgetDisplayStyles).
    static func pruned(_ settings: WallpaperSettings, _ lib: Library) -> WallpaperSettings {
        var s = settings
        s.choice = settings.choice.pruned(lib)
        return s
    }
}

extension WallpaperPick {
    /// The spans as the wallpaper's lyrics cross them: without the displays "Show on" keeps the
    /// words off, the others lay them out among themselves (as LyricsWindows.canvases does for its
    /// windows). One left has them to itself: no plan. A display kept off keeps its own plan.
    static func lyricsSpans(_ plans: [String: SpanHostPlan], lyrics: LyricsSpec, displays: [SpanDisplay]) -> [String: SpanHostPlan] {
        guard lyrics.showsWhileUnlocked, plans.keys.contains(where: { !lyrics.shows(onDisplay: $0) }) else { return plans }
        let here = displays.filter { lyrics.shows(onDisplay: $0.key) }
        var out = plans
        for (key, plan) in plans where lyrics.shows(onDisplay: key) {
            guard let layout = SpanGeometry.solve(plan.group, displays: here) else { out[key] = nil; continue }
            out[key]?.layout = layout
        }
        return out
    }
}
