//  AppSettings.swift — DotStudio's own settings, for assistants (dotstudio-mcp's get_settings /
//  update_settings): one catalog of every option a user can change in the app — Settings
//  (General, Music, Weather, Screensaver, Live Wallpaper, Transitions, Performance, Updates),
//  the Screensaver card's Playlist menu, the Inspector's Source — plus the read-only state macOS
//  owns (is the screensaver installed and chosen, idle time, login item, text size), with where
//  each lives, its type and allowed values, and a line on what it means.
//
//  Compiled into the app and dotstudio-mcp. The two apply a patch differently:
//    • the app (AIBridgeHost) through its live controllers, so the UI updates at once;
//    • dotstudio-mcp, while the app isn't running, on the files (`apply(_:to:)` here):
//      library.json, wallpaper.json (loose JSON, so fields this build doesn't know survive),
//      and the app's preferences (AppPrefs: the app's defaults domain, or <store>/app-prefs.json
//      under DOTSTUDIO_STORE_DIR — see dotstudio-mcp's PrefsStore).
//  Validation (`validate`) is shared, so both refuse the same things with the same words.
//
//  The pieces: this file (the catalog, the actions), AppSettingsRead.swift (what each is now),
//  AppSettingsValidate.swift (checking a patch), AppSettingsApply.swift (applying it to the files),
//  AppSettingsDisplays.swift (the per-display settings), AppSettingsSpans.swift (span groups).

import Foundation

/// A setting's type, as assistants see it.
enum SettingType: Equatable {
    case bool
    /// One of these strings.
    case choice([String])
    /// A number in min…max.
    case number(min: Double, max: Double)
    /// One of these numbers (a menu in the app).
    case numberChoice([Double])
    /// {"r","g","b","a"?} display sRGB 0…1.
    case color
    /// "#rrggbb" (sRGB, opaque).
    case hex
    /// An array of some of these strings.
    case choices([String])
    /// An array of display keys (list_displays).
    case displayKeys
    /// A style id (dotstudio-mcp resolves names first).
    case style
    /// source.photos: "builtIn", or absolute paths of images to copy into the library.
    case photos
    /// source.mediaFile: an absolute path of an image or a video to copy into the library.
    case mediaFile
    /// weather.location: "auto", or {"name"?, "lat", "lon"} (the user's own place).
    case location
    /// displays.music: {"where": "all"} or {"where": "main" | "<display key>", "others": …}.
    case musicPlacement
    /// Shown, never set (macOS owns it, or only the user may change it).
    case readOnly
}

/// Where a setting is kept.
enum SettingStore: String {
    case library      // library.json
    case wallpaper    // wallpaper.json
    case prefs        // the app's preferences (AppPrefs keys below)
    case app          // the running app only (the login item)
    case ai           // ai-settings.json (the user's own permission: read-only)
    case system       // macOS (read-only)
}

struct SettingDef {
    let key: String
    let label: String
    /// Where the user finds it in DotStudio.
    let place: String
    let meaning: String
    let type: SettingType
    var store: SettingStore
    /// Changes what plays on screen: refused while “Let AI change what plays” is off.
    var gated = false
    /// Read-only: how the user changes it.
    var howToChange: String? = nil
    /// The AppPrefs key (store == .prefs) and its default.
    var prefKey: String? = nil
    var prefDefault = true

    var group: String { String(key.split(separator: ".").first ?? "") }
    var readOnly: Bool { type == .readOnly }
    /// Settable only while DotStudio runs (it registers its own login item).
    var needsApp: Bool { store == .app }

    /// The allowed values in words, for get_settings.
    var allowedJSON: JSONValue {
        switch type {
        case .bool: return .string("true | false")
        case .choice(let c): return .array(c.map { .string($0) })
        case .number(let lo, let hi): return .string("\(AppSettings.fmt(lo))…\(AppSettings.fmt(hi))")
        case .numberChoice(let n): return .array(n.map { .number($0) })
        case .color: return .string("{r, g, b, a?} each 0…1")
        case .hex: return .string("\"#rrggbb\"")
        case .choices(let c): return .object(["arrayOf": .array(c.map { .string($0) })])
        case .displayKeys: return .string("an array of display keys (list_displays)")
        case .style: return .string("a style id or exact name (list_styles)")
        case .photos: return .string("\"builtIn\", or an array of absolute paths to image files (copied into the library)")
        case .mediaFile: return .string("an absolute path to an image or video file (copied into the library)")
        case .location: return .string("\"auto\", or {\"name\"?: text, \"lat\": -90…90, \"lon\": -180…180}")
        case .musicPlacement: return .string(AppSettings.musicPlacementUsage)
        case .readOnly: return .null
        }
    }
}

enum AppSettings {
    static let groups: [(id: String, title: String)] = [
        ("general", "General"),
        ("screensaver", "Screensaver (Playlist, Transitions, Performance)"),
        ("music", "Music"),
        ("weather", "Weather"),
        ("wallpaper", "Live Wallpaper"),
        ("displays", "Displays (per-display settings, saved setups, span groups; display.<key>.<field> sets one display, displays.span.* links displays)"),
        ("source", "Source (what Looks restyle)"),
        ("updates", "Updates"),
        ("ai", "AI (the user's own permissions)"),
        ("system", "macOS (read-only)"),
    ]

    private static let lyricsSection = "Settings ▸ Music ▸ Lyrics"
    private static let lyricsPlace = lyricsSection + " (shown while lyrics are on somewhere)"
    private static let lyricsSource = "Songs' title, artist, album and length are sent to LRCLIB, a free community library, to find the words."
    private static let lyricsOwnLook = "The phone styles ("
        + LyricsStyle.allCases.filter { !$0.takesAppearance }.map(\.rawValue).joined(separator: ", ") + ") keep their own."
    private static let lyricsColorNote = "Used only while music.lyrics.matchCover is false. " + lyricsOwnLook

    /// Every setting, in the app's order.
    static let all: [SettingDef] = [
        // General
        SettingDef(key: "general.menuBarMode", label: "Keep running in the menu bar", place: "Settings ▸ General (also Settings ▸ Music)",
                   meaning: "On: closing the window keeps DotStudio in the menu bar, so the live wallpaper and the music card keep going. Off: closing the window quits (unless a live wallpaper plays).",
                   type: .bool, store: .prefs, prefKey: "menuBarMode"),
        SettingDef(key: "general.hideIconForNotchTune", label: "Hide the menu bar icon while NotchTune is connected",
                   place: "Settings ▸ General (shown while NotchTune is connected)",
                   meaning: "NotchTune, the notch app, can show the menu bar menu's controls. On: DotStudio's menu bar icon is away while it's connected, and back when it isn't. Off: both.",
                   type: .bool, store: .prefs, prefKey: "hideMenuBarIconForNotchTune"),
        SettingDef(key: "general.openAtLogin", label: "Open DotStudio at login", place: "Settings ▸ General",
                   meaning: "DotStudio's own login item: at login it starts quietly in the menu bar (menu-bar mode) or opens its window. Needed for a live wallpaper that's always there.",
                   type: .bool, store: .app),

        // Screensaver: the Playlist menu, Transitions, Performance
        SettingDef(key: "screensaver.changeEveryMinutes", label: "Playlist ▸ Change Every", place: "Main window ▸ Screensaver card ▸ Playlist",
                   meaning: "How often a playlist of 2+ styles moves to the next style, in minutes (stored even with one style, for when there are more).",
                   type: .numberChoice([1, 5, 15, 30, 60]), store: .library, gated: true),
        SettingDef(key: "screensaver.shuffle", label: "Playlist ▸ Shuffle", place: "Main window ▸ Screensaver card ▸ Playlist",
                   meaning: "Play the playlist in a seeded shuffle (every display agrees; nothing repeats until all have shown) instead of in order.",
                   type: .bool, store: .library, gated: true),
        SettingDef(key: "screensaver.crossfadeSeconds", label: "Crossfade", place: "Settings ▸ Transitions",
                   meaning: "Seconds to blend between styles as the playlist changes and at sunrise/sunset; below 0.05 is Off.",
                   type: .number(min: 0, max: 3), store: .library),
        SettingDef(key: "power.frameRate", label: "Frame rate", place: "Settings ▸ Power Saving",
                   meaning: "The plugged-in frame rate LIMIT for the screensaver and the live wallpaper (15–120 fps). Each style plays at its own rate (or Auto = the limit, or a slow scene's natural 30/60 fps) up to it. On battery the wallpaper has its own limit (wallpaper.batteryFrameRate). style (legacy) = 120.",
                   type: .choice(["style", "15", "20", "24", "30", "40", "60", "120"]), store: .library),
        SettingDef(key: "screensaver.quality", label: "Quality", place: "Settings ▸ Screensaver Performance",
                   meaning: "The screensaver's render resolution: full (native Retina), balanced (0.75×), efficient (0.5×) — less GPU memory and battery, same look. On battery it also caps its frame rate by itself.",
                   type: .choice(["full", "balanced", "efficient"]), store: .library),
        SettingDef(key: "screensaver.playlist", label: "Playlist", place: "Main window ▸ Screensaver card",
                   meaning: "The styles the screensaver plays by day (one = just that style; several rotate).",
                   type: .readOnly, store: .library, howToChange: "set_screensaver (mode only / add / remove)"),
        SettingDef(key: "screensaver.night", label: "Night", place: "Main window ▸ Screensaver card",
                   meaning: "A different style after sunset, or none.",
                   type: .readOnly, store: .library, howToChange: "set_screensaver (mode night / dayOnly)"),
        SettingDef(key: "screensaver.perDisplay", label: "Displays", place: "Main window ▸ Screensaver card ▸ Displays",
                   meaning: "Displays that play a style of their own instead of the lineup (display key → style).",
                   type: .readOnly, store: .library, howToChange: "set_screensaver with `display` (list_displays for keys); mode unpin to undo"),

        // Music
        SettingDef(key: "music.show", label: "Show music", place: "Settings ▸ Music (and the Screensaver card's Music menu)",
                   meaning: "While Spotify or Apple Music plays: off, the song as a compact card on the screensaver (\"corner\" — shown as Compact; see music.corner for where), or full screen over it. The app's Lyrics choice is fullScreen with music.layout = lyrics.",
                   type: .choice(["off", "corner", "fullScreen"]), store: .library, gated: true),
        SettingDef(key: "music.corner", label: "Position", place: "Settings ▸ Music (Compact)",
                   meaning: "Where Compact music sits: a corner, the middle of the top or bottom edge, or the centre of the screen.",
                   type: .choice(MusicSpec.Corner.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.size", label: "Size", place: "Settings ▸ Music (Compact)",
                   meaning: "Compact music's size (even Small reads from across a room).",
                   type: .choice(["small", "medium", "large"]), store: .library),
        SettingDef(key: "music.layout", label: "Layout", place: "Settings ▸ Music (Full Screen)",
                   meaning: "Full Screen's arrangement: album (art left, type right), stage (art centred, type below), cover (the artwork fills the screen), lyrics (the words, lit as they're sung, in music.lyrics.style; a song with no lyrics shows as album). With lyrics, the song's title, artist, album and length are sent to LRCLIB, a free community library, to find them.",
                   type: .choice(MusicSpec.FullLayout.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.behind", label: "Behind the music", place: "Settings ▸ Music (Full Screen)",
                   meaning: "What Full Screen draws behind the song: the artwork's living colour fields (albumArt) or your screensaver, blurred and dimmed. Ignored by the cover layout; the lyrics layout has its own (music.lyrics.behind).",
                   type: .choice(["albumArt", "screensaver"]), store: .library),
        SettingDef(key: "music.lyrics.style", label: "Lyrics style", place: lyricsPlace,
                   meaning: "How the words arrive: " + LyricsStyle.allCases.map { "\($0.rawValue) (\($0.label): \($0.detail.prefix(1).lowercased() + $0.detail.dropFirst().dropLast()))" }.joined(separator: "; ") + ".",
                   type: .choice(LyricsStyle.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.lyrics.behind", label: "Behind the lyrics", place: lyricsPlace,
                   meaning: "What's behind the words in the lyrics layout: black, the album cover filling the screen, darkened (cover), the cover blurred away to its colours (albumArt), or your screensaver, blurred and dimmed. Until one is chosen it's black, and albumArt with stack. No effect with the styles that paint the whole screen themselves ("
                       + LyricsStyle.allCases.filter(\.isItsOwnBackdrop).map(\.rawValue).joined(separator: ", ") + ").",
                   type: .choice(LyricsSpec.Backdrop.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.lyrics.font", label: "Font", place: lyricsPlace,
                   meaning: "The words' typeface. " + lyricsOwnLook,
                   type: .choice(LyricsFont.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.lyrics.size", label: "Size", place: lyricsPlace,
                   meaning: "How big the words are, as a multiple of the style's own size (1). Every style.",
                   type: .number(min: LyricsSpec.sizes.lowerBound, max: LyricsSpec.sizes.upperBound), store: .library),
        SettingDef(key: "music.lyrics.icons", label: "Word icons", place: lyricsPlace,
                   meaning: "Small symbols beside words that have one (sun, rain, heart). Only the styles "
                       + LyricsStyle.allCases.filter(\.takesIcons).map(\.rawValue).joined(separator: ", ") + ".",
                   type: .bool, store: .library),
        SettingDef(key: "music.lyrics.matchCover", label: "Match the album cover", place: lyricsPlace,
                   meaning: "Take the words' colours from the song's cover. Off: the three colours below. " + lyricsOwnLook,
                   type: .bool, store: .library),
        SettingDef(key: "music.lyrics.textColor", label: "Lyrics colour", place: lyricsPlace,
                   meaning: "Words already sung. " + lyricsColorNote,
                   type: .hex, store: .library),
        SettingDef(key: "music.lyrics.highlightColor", label: "Highlight colour", place: lyricsPlace,
                   meaning: "The word being sung. " + lyricsColorNote,
                   type: .hex, store: .library),
        SettingDef(key: "music.lyrics.secondaryColor", label: "Secondary colour", place: lyricsPlace,
                   meaning: "Words to come, lines and small type. " + lyricsColorNote,
                   type: .hex, store: .library),
        SettingDef(key: "music.lyrics.onLockScreen", label: "Lyrics on the lock screen", place: lyricsSection,
                   meaning: "Show the words over the lock screen while a song plays, whatever music.show says (DotStudio running). " + lyricsSource,
                   type: .bool, store: .library, gated: true),
        SettingDef(key: "music.lyrics.whileUnlocked", label: "Lyrics on the desktop", place: lyricsSection,
                   meaning: "Show the words on the desktop, behind its icons and every window, while the Mac is unlocked and a song plays, whatever music.show says (DotStudio running). A display whose live wallpaper shows the lyrics already gets none of these. " + lyricsSource,
                   type: .bool, store: .library, gated: true),
        SettingDef(key: "music.lyrics.overWindows", label: "Float above windows", place: lyricsSection,
                   meaning: "Float those words over every window instead of behind them; clicks pass through. Only with music.lyrics.whileUnlocked on.",
                   type: .bool, store: .library, gated: true),
        SettingDef(key: "music.lyrics.windowBehind", label: "Behind them on the lock screen and desktop", place: lyricsSection,
                   meaning: "What's behind the lock screen's and the desktop's lyrics: nothing (none), black, or the album cover filling the screen, darkened (cover; black with the styles that draw the cover themselves). The lock screen's clock and password show through. No effect with music.lyrics.overWindows.",
                   type: .choice(LyricsSpec.WindowBackdrop.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.lyrics.keepAwake", label: "Keep the screen awake while music plays", place: lyricsSection,
                   meaning: "Keep the displays from sleeping while a song plays and the lock-screen, desktop (unless windows cover it) or floating lyrics show. Uses more battery. Only with music.lyrics.onLockScreen or .whileUnlocked on.",
                   type: .bool, store: .library),
        SettingDef(key: "music.lyrics.hiddenDisplays", label: "Displays without lyrics", place: lyricsSection,
                   meaning: "Displays the lock-screen, desktop and floating lyrics stay off, and the live wallpaper's while music.lyrics.whileUnlocked is on (the app shows a switch per display); [] = they show on every one. A display whose own music is off or corner, or that isn't the one displays.music names, has none either. The screensaver's own music per display is displays.music and display.<key>.music.",
                   type: .displayKeys, store: .library),
        SettingDef(key: "music.lyrics.pinned", label: "Keep in the menu bar", place: lyricsSection,
                   meaning: "The lyrics styles pinned to DotStudio's menu-bar menu, to switch from there.",
                   type: .choices(LyricsStyle.allCases.map(\.rawValue)), store: .library),
        SettingDef(key: "music.onWallpaper", label: "Also on the live wallpaper", place: "Settings ▸ Music",
                   meaning: "Show the music on the live wallpaper too (only while Show music isn't off).",
                   type: .bool, store: .library, gated: true),
        SettingDef(key: "music.keepPausedSongMinutes", label: "Keep a paused song for", place: "Settings ▸ Music",
                   meaning: "Minutes a paused song stays on screen before it fades back to the plain style.",
                   type: .numberChoice([1, 5, 15]), store: .library),
        SettingDef(key: "music.source", label: "Source", place: "Settings ▸ Music",
                   meaning: "Which player to follow: auto (whichever plays), spotify, or music (Apple Music).",
                   type: .choice(["auto", "spotify", "music"]), store: .library),

        // Weather
        SettingDef(key: "weather.live", label: "Live weather", place: "Settings ▸ Weather",
                   meaning: "Ocean Horizon, Shallows and Meadow styles with Weather set to Live show the real sky outside (Open-Meteo, at weather.location, every 20 minutes). Off: they stay clear.",
                   type: .bool, store: .prefs, prefKey: "weatherEnabled"),
        SettingDef(key: "weather.location", label: "Location", place: "Settings ▸ Weather ▸ Location",
                   meaning: "Where DotStudio places this Mac: the live weather, the real sun, moon and stars (Follow the Sun), the night style's sunset, Universe's marker and signals that ask for {lat}/{lon}. \"auto\" = approximate, from the internet connection (IP; a VPN can put it in the wrong city); or the user's own place {name?, lat, lon} — then nothing is looked up. Read back as {mode, name, lat, lon}, coordinates rounded to 0.1° (about 10 km). It's the user's location: set it only when they asked.",
                   type: .location, store: .library),
        SettingDef(key: "weather.inUse", label: "Weather in use", place: "—",
                   meaning: "Whether anything reads the live weather now: a style whose Weather menu is Live (Ocean Horizon, Shallows, Meadow), a film scene that follows the weather with its Weather left on Live, or a When rule / scene input on a weather.* signal. DotStudio fetches the weather only while this is true and weather.live is on; a style pinned to a condition never needs it.",
                   type: .readOnly, store: .library,
                   howToChange: "Follows the library: set a style's Weather to Live (update_style), or test weather.* in a When rule (set_rule)."),

        // Live wallpaper
        SettingDef(key: "wallpaper.on", label: "Use a style as your desktop wallpaper", place: "Settings ▸ Live Wallpaper (and the Wallpaper card)",
                   meaning: "DotStudio draws a style behind the desktop icons while it runs. Turning it on plays the last wallpaper style (or the screensaver's).",
                   type: .bool, store: .wallpaper, gated: true),
        SettingDef(key: "wallpaper.sameAsScreensaver", label: "Same as Screensaver", place: "Settings ▸ Live Wallpaper",
                   meaning: "The wallpaper plays exactly what the screensaver shows (playlist, night style, per display), in step. Turning it on also turns the wallpaper on.",
                   type: .bool, store: .wallpaper, gated: true),
        SettingDef(key: "wallpaper.style", label: "Style", place: "Settings ▸ Live Wallpaper",
                   meaning: "The wallpaper's own style (when not Same as Screensaver). Picking one while the wallpaper is off only remembers it. (set_wallpaper does more: per display, turning it on.)",
                   type: .style, store: .wallpaper, gated: true),
        SettingDef(key: "wallpaper.frameRate", label: "Frame Rate", place: "Settings ▸ Live Wallpaper",
                   meaning: "balanced = 30 fps; smooth = the display's own refresh (120 on ProMotion) — more battery.",
                   type: .choice(["balanced", "smooth"]), store: .wallpaper),
        SettingDef(key: "wallpaper.quality", label: "Quality", place: "Settings ▸ Live Wallpaper",
                   meaning: "Render resolution: full (native), balanced (1.5 px per point), efficient (1 px per point). A moving scene never draws more than a 4K frame per display, and soft scenes (Lava Lamp, Currents, Liquid Chrome…) draw smaller still — see read_guide power.",
                   type: .choice(["full", "balanced", "efficient"]), store: .wallpaper),
        SettingDef(key: "wallpaper.onBattery", label: "On Battery", place: "Settings ▸ Live Wallpaper",
                   meaning: "Unplugged: efficient (20 fps, lower resolution), full (as on power, at most 30 fps), or still (pause: hold a frame).",
                   type: .choice(["efficient", "full", "still"]), store: .wallpaper),
        SettingDef(key: "wallpaper.otherAppPluggedIn", label: "Another App Focused (plugged in)", place: "Settings ▸ When Plugged In",
                   meaning: "Plugged in, while an app other than DotStudio or the Finder is in front (not full screen — a covered desktop always pauses): keepPlaying, efficient (slow down: 20 fps, lower resolution), or pause (hold the frame until the desktop or DotStudio is focused again).",
                   type: .choice(["keepPlaying", "efficient", "pause"]), store: .wallpaper),
        SettingDef(key: "wallpaper.otherAppOnBattery", label: "Another App Focused (on battery)", place: "Settings ▸ On Battery",
                   meaning: "On battery, while an app other than DotStudio or the Finder is in front: keepPlaying, efficient (slow down: 20 fps, lower resolution), or pause (hold the frame).",
                   type: .choice(["keepPlaying", "efficient", "pause"]), store: .wallpaper),
        SettingDef(key: "wallpaper.fpsModePluggedIn", label: "Frame Rate Mode (plugged in)", place: "Settings ▸ Power Saving ▸ When Plugged In",
                   meaning: "Plugged in: forced (always the set frame rate), dynamic (steps down the divisor ladder 120 → 60 → 40 while the Mac's CPU or GPU is busy, back up when it settles), or reactive (one step down while the user types, clicks or scrolls in another app, back a few seconds after they stop).",
                   type: .choice(["forced", "dynamic", "reactive"]), store: .wallpaper),
        SettingDef(key: "wallpaper.fpsModeOnBattery", label: "Frame Rate Mode (on battery)", place: "Settings ▸ Power Saving ▸ On Battery",
                   meaning: "On battery: forced, dynamic or reactive, as for plugged in — stepping down from the battery's own cap (30, or 20 when Efficient).",
                   type: .choice(["forced", "dynamic", "reactive"]), store: .wallpaper),
        SettingDef(key: "wallpaper.batteryFrameRate", label: "Frame rate (on battery)", place: "Settings ▸ Power Saving ▸ On Battery",
                   meaning: "The live wallpaper's frame rate limit on battery, 15–120 fps; auto = 20 with Efficient playback, else 30. Styles play at their own rate up to it.",
                   type: .choice(["auto", "15", "20", "24", "30", "40", "60", "120"]), store: .wallpaper),
        SettingDef(key: "wallpaper.lowestFrameRatePluggedIn", label: "Lowest frame rate (plugged in)", place: "Settings ▸ Power Saving ▸ When Plugged In",
                   meaning: "Dynamic / Reactive: the lowest rate they ease down to plugged in (below the limit); auto = two steps under the limit (120 → 40).",
                   type: .choice(["auto", "15", "20", "24", "30", "40", "60", "120"]), store: .wallpaper),
        SettingDef(key: "wallpaper.lowestFrameRateOnBattery", label: "Lowest frame rate (on battery)", place: "Settings ▸ Power Saving ▸ On Battery",
                   meaning: "Dynamic / Reactive: the lowest rate they ease down to on battery; auto = two steps under the battery limit.",
                   type: .choice(["auto", "15", "20", "24", "30", "40", "60", "120"]), store: .wallpaper),
        SettingDef(key: "wallpaper.lockScreenPicture", label: "Use as lock & login screen picture", place: "Settings ▸ Live Wallpaper",
                   meaning: "A still of the wallpaper becomes the desktop picture macOS shows on the lock and login screens; off puts the user's own picture back.",
                   type: .bool, store: .wallpaper, gated: true),
        SettingDef(key: "wallpaper.perDisplay", label: "Displays", place: "Main window ▸ Wallpaper card ▸ Displays",
                   meaning: "Displays whose wallpaper is a style of their own (display key → style).",
                   type: .readOnly, store: .wallpaper, howToChange: "set_wallpaper with `display` (list_displays for keys); mode unpin to undo"),

        // Displays (Settings ▸ Displays; Shared/DisplaySetup.swift)
        SettingDef(key: "displays.mode", label: "How the displays play", place: "Settings ▸ Displays (the display map)",
                   meaning: "How the displays connected now play (their saved setup). A display's own settings (display.<key>.<field>) always apply when it has some — a display with none plays the same as the others — so this reads: picture while a span group plays, custom while a display has settings of its own, else same. Setting it: picture = one picture across the displays (the groups kept from last time, else every connected display; displays.span.* edits them); same = no span (kept for later) and the connected displays' own settings are put aside (kept, not applied), so every display plays the same; custom = no span (kept for later) and settings put aside by same come back. While a picture plays, what no span covers — a display left out, or a surface its group doesn't span (displays.span.<group>.covers) — plays that display's own screensaver / wallpaper: a style, a colour, an image or off.",
                   type: .choice(["same", "custom", "picture"]), store: .library, gated: true),
        SettingDef(key: "displays.music", label: "Music on", place: "Settings ▸ Displays",
                   meaning: "Where music shows on the displays connected now (their saved setup). {\"where\": \"all\"} (the default) = on every display, each with its own Off / Compact / Full Screen where its own settings apply. {\"where\": \"main\" (macOS's main display, else the largest) or a display key, \"others\": …} = music's foreground on that one display, its mode from the music settings or that display's own music; the other displays meanwhile: keepPlaying (their screensaver / wallpaper, no music), backdrop (music's backdrop continues onto them as one picture), artwork (the album art spans across them) or off (black). A display whose own music is off is never touched.",
                   type: .musicPlacement, store: .library, gated: true),
        SettingDef(key: "displays.whenNewDisplayConnects", label: "When a new display connects", place: "Settings ▸ Displays",
                   meaning: "ask = a quiet card when a display DotStudio hasn't seen connects and DotStudio isn't its screensaver yet (Set Up / Use Same as Others / Not Now); same = it just plays what the others play; nothing = no card.",
                   type: .choice(["ask", "same", "nothing"]), store: .library),
        SettingDef(key: "displays.perDisplay", label: "Displays", place: "Settings ▸ Displays",
                   meaning: "The connected displays (key → name, state default/custom/spanned, and each display's own settings — stored per display, so they follow it to any desk; always in effect, except on a surface a span covers). Set one with update_settings {\"display.<key>.<field>\": value} (a connected display or one in displays.remembered) — fields: " + DisplayOverrides.fields.joined(separator: ", ") + "; \"default\" (or null) puts that field back to the default. Values: screensaver/wallpaper = what that surface shows on the display: " + AppSettings.contentUsage + "; screensaverStyle/wallpaperStyle a style id or exact name (the same setting as screensaver/wallpaper {\"style\": …}); wallpaperOn true|false (false = wallpaper \"off\"); lockPicture true|false; frameRateLimit display|15|20|24|30|40|60|120; music off|corner|fullScreen; quality full|balanced|efficient.",
                   type: .readOnly, store: .library, howToChange: "update_settings with display.<key>.<field> (keys from here, displays.remembered or list_displays); displays.mode same puts them aside, custom brings them back"),
        SettingDef(key: "displays.remembered", label: "Not connected", place: "Settings ▸ Displays",
                   meaning: "Displays DotStudio has seen that aren't connected now (key → name, when last seen, and their own settings, which come back when they're plugged in). Their settings can be changed with display.<key>.<field> too.",
                   type: .readOnly, store: .library, howToChange: "update_settings with display.<key>.<field>; forgetting one is only in Settings ▸ Displays"),
        SettingDef(key: "displays.setups", label: "Setups", place: "Settings ▸ Displays ▸ Setups",
                   meaning: "Saved sets of displays (desks): plugging into a set seen before brings its settings back. Named from their displays unless the user renamed them.",
                   type: .readOnly, store: .library, howToChange: "Only in Settings ▸ Displays (rename, delete)."),
        SettingDef(key: "displays.spans", label: "Span groups", place: "Settings ▸ Displays",
                   meaning: "Displays linked into one picture in the current setup: each group's id, number (1, 2…), members, style (\"default\" = the lineup), fill, bezelMM, covers (both | screensaver | wallpaper: what it spans; the members' own settings play the other surface), screensaver (covers isn't wallpaper) and musicDisplay (\"automatic\" = the main display if it's in the group, else the largest). " + SpanEdit.help,
                   type: .readOnly, store: .library,
                   howToChange: "update_settings with displays.span.create = [2+ display keys] and displays.span.<group>.<field> (fields: " + SpanEdit.fields.joined(separator: ", ") + "); <group> = the group's id, its number or a member's display key"),

        // Source
        SettingDef(key: "source.kind", label: "Source", place: "Inspector ▸ Source (any Look)",
                   meaning: "What every Look restyles: collection (a photo slideshow: built-in or the user's photos), gradient, image or video. Changing it changes every Look; scenes ignore it.",
                   type: .choice(["collection", "gradient", "image", "video"]), store: .library),
        SettingDef(key: "source.photos", label: "Use Your Own Photos… / Use Built-in Photos", place: "Inspector ▸ Source ▸ Slideshow",
                   meaning: "The slideshow's photos: \"builtIn\" (the curated set) or the user's own images (copied into DotStudio's media folder). Sets the source to collection.",
                   type: .photos, store: .library),
        SettingDef(key: "source.mediaFile", label: "Image / Video", place: "Inspector ▸ Source ▸ Image or Video",
                   meaning: "One image or video file to restyle (copied into DotStudio's media folder); sets the source to image or video.",
                   type: .mediaFile, store: .library),
        SettingDef(key: "source.secondsEach", label: "Seconds Each", place: "Inspector ▸ Source ▸ Slideshow",
                   meaning: "Seconds each slideshow photo holds before cross-fading to the next.",
                   type: .number(min: 6, max: 120), store: .library),
        SettingDef(key: "source.panAndZoom", label: "Pan & Zoom", place: "Inspector ▸ Source ▸ Slideshow",
                   meaning: "Ken Burns pan/zoom strength, 0 (still) to 1.",
                   type: .number(min: 0, max: 1), store: .library),
        SettingDef(key: "source.gradientFrom", label: "From", place: "Inspector ▸ Source ▸ Gradient",
                   meaning: "The gradient's first colour.", type: .color, store: .library),
        SettingDef(key: "source.gradientTo", label: "To", place: "Inspector ▸ Source ▸ Gradient",
                   meaning: "The gradient's second colour.", type: .color, store: .library),
        SettingDef(key: "source.gradientAngle", label: "Angle", place: "Inspector ▸ Source ▸ Gradient",
                   meaning: "The gradient's angle in radians.", type: .number(min: 0, max: 6.28), store: .library),
        SettingDef(key: "source.gradientDrift", label: "Drift", place: "Inspector ▸ Source ▸ Gradient",
                   meaning: "How much the gradient slowly drifts.", type: .number(min: 0, max: 3), store: .library),
        SettingDef(key: "source.scaling", label: "Scaling", place: "Inspector ▸ Source ▸ Image or Video",
                   meaning: "How an image or video fits the screen: fill (crop to cover), fit (letterbox) or stretch.",
                   type: .choice(["fill", "fit", "stretch"]), store: .library),

        // Updates
        SettingDef(key: "updates.checkAutomatically", label: "Check for updates automatically", place: "Settings ▸ Updates",
                   meaning: "Look for new DotStudio versions (GitHub releases) about every hour.",
                   type: .bool, store: .prefs, prefKey: "SUEnableAutomaticChecks"),
        SettingDef(key: "updates.installAutomatically", label: "Download and install updates automatically", place: "Settings ▸ Updates",
                   meaning: "Download new versions in the background and install them when DotStudio quits (needs checkAutomatically on).",
                   type: .bool, store: .prefs, prefKey: "SUAutomaticallyUpdate"),

        // AI: the user's own permissions
        SettingDef(key: "ai.allowPlaybackChanges", label: "Let AI change what plays", place: "Settings ▸ AI",
                   meaning: "Whether assistants may change the screensaver, wallpaper and other settings marked changesWhatPlays. Styles can always be created and edited.",
                   type: .readOnly, store: .ai, howToChange: "Only the user can change this, in DotStudio ▸ Settings ▸ AI. Never ask a tool to."),
        SettingDef(key: "ai.allowSignals", label: "Let AI add live data signals", place: "Settings ▸ AI",
                   meaning: "Whether assistants may add, change and delete signals (live values When rules react to). They never see or set a signal's key either way.",
                   type: .readOnly, store: .ai, howToChange: "Only the user can change this, in DotStudio ▸ Settings ▸ AI. Never ask a tool to."),
        SettingDef(key: "ai.showNotices", label: "Notices", place: "—",
                   meaning: "Each change an assistant makes shows a small notice in the app, with Undo.",
                   type: .readOnly, store: .ai, howToChange: "Only the user decides this (ai-settings.json)."),

        // macOS
        SettingDef(key: "system.screensaverInstalled", label: "Screensaver installed", place: "Settings ▸ Screensaver ▸ Status",
                   meaning: "DotStudio.saver is in ~/Library/Screen Savers.",
                   type: .readOnly, store: .system, howToChange: "app_action install_screensaver (Settings ▸ Screensaver ▸ Install / Reinstall)."),
        SettingDef(key: "system.screensaverChosen", label: "Chosen in System Settings", place: "System Settings ▸ Wallpaper ▸ Screen Saver…",
                   meaning: "Whether macOS shows DotStudio as the screensaver, on how many of the connected displays.",
                   type: .readOnly, store: .system, howToChange: "macOS owns this: the user picks DotStudio in System Settings ▸ Wallpaper ▸ Screen Saver…. app_action open_screensaver_settings opens it; show_setup_guide / guide_me walk them through it."),
        SettingDef(key: "system.startScreenSaverAfter", label: "Start Screen Saver when inactive", place: "System Settings ▸ Lock Screen",
                   meaning: "Minutes of inactivity before macOS starts the screensaver (0 = never; macOS's default is 20).",
                   type: .readOnly, store: .system, howToChange: "macOS owns this: System Settings ▸ Lock Screen (app_action open_lock_screen_settings)."),
        SettingDef(key: "system.displayOffMinutes", label: "Turn display off when inactive", place: "System Settings ▸ Lock Screen",
                   meaning: "Minutes before the display sleeps, per power source; if it's not longer than the screensaver's start time the screensaver never shows.",
                   type: .readOnly, store: .system, howToChange: "macOS owns this: System Settings ▸ Lock Screen (app_action open_lock_screen_settings)."),
        SettingDef(key: "system.loginItemApproval", label: "Login item", place: "System Settings ▸ General ▸ Login Items",
                   meaning: "enabled, off, or requiresApproval (macOS is waiting for the user to allow DotStudio).",
                   type: .readOnly, store: .system, howToChange: "Turn it on with general.openAtLogin; if it says requiresApproval, the user allows DotStudio in System Settings ▸ General ▸ Login Items (app_action open_login_items_settings)."),
        SettingDef(key: "system.accessibilityForGuideMe", label: "Accessibility (Guide Me)", place: "System Settings ▸ Privacy & Security ▸ Accessibility (macOS 27.3+: System & App Protection Override)",
                   meaning: "Whether DotStudio may read System Settings to point at the next click in the setup guide's Guide Me.",
                   type: .readOnly, store: .system, howToChange: "macOS owns this: the user allows it when Guide Me asks (app_action guide_me), or in System Settings ▸ Privacy & Security ▸ Accessibility. On macOS 27.3 and later macOS asks about System Settings alone (Allow Until Tomorrow); lasting access is under System & App Protection Override: +, DotStudio, Choose Apps, System Settings."),
        SettingDef(key: "system.textSize", label: "Text size", place: "System Settings ▸ Accessibility ▸ Display ▸ Text Size",
                   meaning: "DotStudio has no text-size, density or layout-scale setting of its own: its text and layout (layout.scaled) follow macOS's text size and the window's width.",
                   type: .readOnly, store: .system, howToChange: "macOS owns this: System Settings ▸ Accessibility ▸ Display ▸ Text Size."),
    ]

    static func def(_ key: String) -> SettingDef? { all.first { $0.key == key } }
    static var settable: [SettingDef] { all.filter { !$0.readOnly } }
    static var prefKeys: [(key: String, def: Bool)] { all.compactMap { d in d.prefKey.map { ($0, d.prefDefault) } } }

    static func fmt(_ d: Double) -> String {
        d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(format: "%g", d)
    }

    // MARK: Actions (the running app only)

    /// "Do it for me": things the app's own buttons do, which an assistant may trigger.
    static let actions: [(id: String, meaning: String)] = [
        ("install_screensaver", "Install (or reinstall) DotStudio's screensaver in ~/Library/Screen Savers — Settings ▸ Screensaver ▸ Install. If it isn't chosen yet, System Settings opens where the user picks it."),
        ("open_screensaver_settings", "Open System Settings ▸ Wallpaper, where the user clicks Screen Saver… and picks DotStudio (Settings ▸ Screensaver ▸ Open Wallpaper Settings)."),
        ("show_setup_guide", "Open the step-by-step setup guide panel (Help ▸ Set Up Screensaver…, Settings ▸ General ▸ Run Setup Again…): install, choose DotStudio, the idle and display-sleep times, open at login."),
        ("guide_me", "Open the setup guide and start Guide Me: DotStudio rings the next control to click in System Settings. The first time, macOS asks the user to allow Accessibility (on macOS 27.3+: to control System Settings until tomorrow)."),
        ("open_lock_screen_settings", "Open System Settings ▸ Lock Screen (when the screensaver starts, when the display turns off)."),
        ("open_login_items_settings", "Open System Settings ▸ General ▸ Login Items (for a login item waiting for approval)."),
        ("check_for_updates", "Settings ▸ Updates ▸ Check Now: look for a new DotStudio (Sparkle shows what it finds). Never installs by itself."),
        ("open_settings", "Open DotStudio's Settings window."),
        ("open_main_window", "Open DotStudio's main window (the gallery)."),
        ("show_welcome", "Show the welcome tour again (Help ▸ Welcome to DotStudio…)."),
    ]
}

struct SettingsError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

extension JSONValue {
    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var doubleValue: Double? {
        switch self {
        case .number(let d): return d
        case .integer(let i): return Double(i)
        default: return nil
        }
    }

    /// Compact, for messages.
    var display: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .integer(let i): return String(i)
        case .number(let d): return AppSettings.fmt(d)
        case .string(let s): return s
        case .array(let a): return "[" + a.map(\.display).joined(separator: ", ") + "]"
        case .object(let o):
            if let r = o["r"]?.doubleValue, let g = o["g"]?.doubleValue, let b = o["b"]?.doubleValue {
                return String(format: "rgb(%.2f, %.2f, %.2f)", r, g, b)
            }
            return "{" + o.keys.sorted().map { "\($0): \(o[$0]!.display)" }.joined(separator: ", ") + "}"
        }
    }
}
