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

import Foundation
import UniformTypeIdentifiers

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

    // MARK: Validate

    struct Change {
        let def: SettingDef
        /// Normalized: bools, choice strings, numbers, a style id string, colour objects,
        /// "builtIn" or [paths] for photos, a path for mediaFile.
        let value: JSONValue
    }

    /// Check a whole patch; any problem refuses all of it (the message lists every problem).
    static func validate(_ patch: [String: JSONValue], library: Library) -> Result<[Change], SettingsError> {
        var problems: [String] = []
        var out: [Change] = []
        guard !patch.isEmpty else { return .failure(SettingsError("Pass at least one setting, e.g. {\"music.show\": \"corner\"}. get_settings lists them.")) }
        for key in patch.keys.sorted() {
            let v = patch[key]!
            if key.hasPrefix("display.") || key.hasPrefix(SpanEdit.prefix) {
                switch key.hasPrefix(SpanEdit.prefix) ? spanChange(key, v, library) : displayChange(key, v, library) {
                case .success(let c): out.append(c)
                case .failure(let e): problems.append("\(key): \(e.message)")
                }
                continue
            }
            guard let d = def(key) else {
                let near = suggestions(key)
                problems.append("“\(key)” isn't a setting" + (near.isEmpty ? "" : " — did you mean \(near.joined(separator: " or "))?"))
                continue
            }
            if d.readOnly {
                problems.append("\(key) is read-only. \(d.howToChange ?? "")")
                continue
            }
            switch check(d, v, library) {
            case .success(let n): out.append(Change(def: d, value: n))
            case .failure(let e): problems.append("\(key): \(e.message)")
            }
        }
        // The app disables "install automatically" while checks are off.
        let checks = out.first { $0.def.key == "updates.checkAutomatically" }?.value.boolValue
        if out.contains(where: { $0.def.key == "updates.installAutomatically" && $0.value.boolValue == true }), checks == false {
            problems.append("updates.installAutomatically needs updates.checkAutomatically on (the app greys it out while checks are off).")
        }
        if patch["source.photos"] != nil && patch["source.mediaFile"] != nil {
            problems.append("Pass source.photos (a slideshow) or source.mediaFile (one image or video), not both.")
        }
        // Span edits apply in a sensible order whatever their keys: a new group first (so its
        // member keys address it in the same patch), removals last.
        out = out.enumerated().sorted { a, b in
            let ra = SpanEdit.rank(a.element.def.key), rb = SpanEdit.rank(b.element.def.key)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
        if !problems.isEmpty {
            return .failure(SettingsError("Nothing was changed:\n- " + problems.joined(separator: "\n- ") + "\nget_settings lists every setting with its allowed values."))
        }
        return .success(out)
    }

    /// Near keys for a typo: same leaf, a close spelling, or the app's label.
    static func suggestions(_ key: String) -> [String] {
        let k = key.lowercased()
        let leaf = k.split(separator: ".").last.map(String.init) ?? k
        let group = k.contains(".") ? k.split(separator: ".").first.map { $0 + "." } : nil   // (nothing in a key of dots)
        let scored: [(String, Int)] = all.compactMap { d in
            let dk = d.key.lowercased()
            let dleaf = dk.split(separator: ".").last.map(String.init) ?? dk
            if dk.hasSuffix("." + leaf) || (leaf.count >= 4 && (dk.contains(leaf) || d.label.lowercased().contains(leaf))) { return (d.key, 0) }
            let dist = min(distance(k, dk), distance(leaf, dleaf) + (group.map { !dk.hasPrefix($0) } ?? false ? 2 : 0))
            return dist <= max(2, leaf.count / 3) ? (d.key, dist) : nil
        }
        return Array(scored.sorted { $0.1 < $1.1 }.prefix(3).map(\.0))
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...b.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }

    private static func check(_ d: SettingDef, _ v: JSONValue, _ lib: Library) -> Result<JSONValue, SettingsError> {
        switch d.type {
        case .bool:
            guard let b = v.boolValue else { return .failure(SettingsError("expected true or false")) }
            return .success(.bool(b))
        case .choice(let c):
            guard let s = v.stringValue, c.contains(s) else {
                return .failure(SettingsError("\(v.display) isn't one of \(c.joined(separator: ", "))"))
            }
            if d.key == "source.kind", s == "image" || s == "video" {
                // The app picks image/video by importing a file; switching back needs that file.
                guard let f = lib.source.mediaFilename, !f.isEmpty else {
                    return .failure(SettingsError("there's no \(s) in the library yet — pass source.mediaFile (an absolute path) instead"))
                }
                if mediaKind(f) != s { return .failure(SettingsError("the library's media file is \(mediaKind(f) ?? "not an image or video") — pass source.mediaFile with a \(s) file")) }
            }
            return .success(.string(s))
        case .number(let lo, let hi):
            guard let n = v.doubleValue, n.isFinite else { return .failure(SettingsError("expected a number \(fmt(lo))…\(fmt(hi))")) }
            guard n >= lo, n <= hi else { return .failure(SettingsError("\(fmt(n)) is outside \(fmt(lo))…\(fmt(hi))")) }
            return .success(.number(n))
        case .numberChoice(let opts):
            guard let n = v.doubleValue, opts.contains(n) else {
                return .failure(SettingsError("\(v.display) isn't one of \(opts.map(fmt).joined(separator: ", ")) (the app's menu)"))
            }
            return .success(.number(n))
        case .color:
            guard case .object(let o) = v, let r = o["r"]?.doubleValue, let g = o["g"]?.doubleValue, let b = o["b"]?.doubleValue else {
                return .failure(SettingsError("expected a colour {\"r\":0…1,\"g\":0…1,\"b\":0…1,\"a\":0…1 (optional)}"))
            }
            let a = o["a"]?.doubleValue ?? 1
            guard [r, g, b, a].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else {
                return .failure(SettingsError("colour components must be 0…1"))
            }
            return .success(color(RGBA(r, g, b, a)))
        case .hex:
            guard let h = v.stringValue.flatMap(DisplayContent.normalizedHex) else {
                return .failure(SettingsError("\(v.display) isn't a colour — expected \"#rrggbb\""))
            }
            return .success(.string(h))
        case .choices(let c):
            guard case .array(let items) = v else { return .failure(SettingsError("expected an array of \(c.joined(separator: ", "))")) }
            if let bad = items.first(where: { i in !c.contains { $0 == i.stringValue } }) {
                return .failure(SettingsError("\(bad.display) isn't one of \(c.joined(separator: ", "))"))
            }
            return .success(.array(c.map { .string($0) }.filter { items.contains($0) }))      // the app's order, once each
        case .displayKeys:
            guard case .array(let items) = v, items.allSatisfy({ $0.stringValue?.isEmpty == false }) else {
                return .failure(SettingsError("expected an array of display keys (list_displays), [] for none"))
            }
            return .success(.array(items.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }))
        case .style:
            guard let s = v.stringValue, let id = UUID(uuidString: s), lib.presets.contains(where: { $0.id == id }) else {
                return .failure(SettingsError("no such style (pass an id or exact name from list_styles)"))
            }
            return .success(.string(id.uuidString))
        case .photos:
            if v.stringValue == "builtIn" { return .success(.string("builtIn")) }
            guard case .array(let items) = v, !items.isEmpty, items.count <= 200 else {
                return .failure(SettingsError("expected \"builtIn\" or an array of 1–200 absolute image paths"))
            }
            var paths: [JSONValue] = []
            for item in items {
                guard let p = item.stringValue, p.hasPrefix("/") else { return .failure(SettingsError("\(item.display) isn't an absolute path")) }
                guard FileManager.default.isReadableFile(atPath: p) else { return .failure(SettingsError("can't read \(p)")) }
                guard mediaKind(p) == "image" else { return .failure(SettingsError("\(p) isn't an image file")) }
                paths.append(.string(p))
            }
            return .success(.array(paths))
        case .mediaFile:
            guard let p = v.stringValue, p.hasPrefix("/") else { return .failure(SettingsError("expected an absolute path")) }
            guard FileManager.default.isReadableFile(atPath: p) else { return .failure(SettingsError("can't read \(p)")) }
            guard mediaKind(p) != nil else { return .failure(SettingsError("\(p) isn't an image or a video file")) }
            return .success(.string(p))
        case .location:
            let usage = "expected \"auto\" or {\"name\": \"Toronto, Ontario\" (optional), \"lat\": -90…90, \"lon\": -180…180}"
            if v.stringValue == "auto" { return .success(.string("auto")) }
            guard case .object(let o) = v, let lat = o["lat"]?.doubleValue, let lon = o["lon"]?.doubleValue else {
                return .failure(SettingsError(usage))
            }
            let extra = o.keys.filter { !["name", "lat", "lon"].contains($0) }.sorted()
            guard extra.isEmpty else { return .failure(SettingsError("unknown field(s) \(extra.joined(separator: ", ")) — \(usage)")) }
            guard lat.isFinite, lon.isFinite else { return .failure(SettingsError("lat and lon must be finite numbers")) }
            guard abs(lat) <= 90 else { return .failure(SettingsError("lat \(fmt(lat)) is outside -90…90")) }
            guard abs(lon) <= 180 else { return .failure(SettingsError("lon \(fmt(lon)) is outside -180…180")) }
            var name = ""
            if let n = o["name"], n != .null {
                guard let s = n.stringValue else { return .failure(SettingsError("name must be text")) }
                name = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.count <= maxPlaceName else { return .failure(SettingsError("name is longer than \(maxPlaceName) characters")) }
            }
            if name.isEmpty { name = NamedPlace.coordinateName(lat, lon) }
            return .success(.object(["name": .string(name), "lat": .number(lat), "lon": .number(lon)]))
        case .musicPlacement:
            return musicPlacementValue(v, lib)
        case .readOnly:
            return .failure(SettingsError("read-only"))
        }
    }

    /// "image" / "video" by the file's extension, else nil.
    static func mediaKind(_ path: String) -> String? {
        guard let t = UTType(filenameExtension: (path as NSString).pathExtension) else { return nil }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return "video" }
        if t.conforms(to: .image) { return "image" }
        return nil
    }

    /// The patch touches what plays (needs “Let AI change what plays”).
    static func gatedKeys(_ changes: [Change]) -> [String] { changes.filter(\.def.gated).map(\.def.key) }

    static let shortGroup: [String: String] = ["general": "General", "screensaver": "Screensaver", "music": "Music",
                                                "weather": "Weather", "wallpaper": "Live Wallpaper", "source": "Source",
                                                "displays": "Displays", "display": "Display",
                                                "updates": "Updates"]

    /// One line for a change ("Music ▸ Show music: fullScreen").
    static func describe(_ c: Change, library: Library) -> String {
        var v = c.value.display
        if let b = c.value.boolValue { v = b ? "on" : "off" }
        if c.def.key.hasPrefix(SpanEdit.prefix), c.value == .null {
            v = c.def.key.hasSuffix(".style") ? "default" : "automatic"
        }
        if c.def.type == .style || c.def.key.hasPrefix(SpanEdit.prefix), let id = c.value.stringValue.flatMap(UUID.init) {
            v = "“\(library.presets.first { $0.id == id }?.name ?? id.uuidString)”"
        }
        if c.def.type == .photos, case .array(let a) = c.value { v = "\(a.count) photo\(a.count == 1 ? "" : "s")" }
        if c.def.type == .location { v = place(c.value).map(\.name) ?? "automatic (from the internet connection)" }
        return "\(shortGroup[c.def.group] ?? c.def.group) ▸ \(c.def.label): \(v)"
    }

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

// MARK: - Displays (issue #7)

extension AppSettings {
    /// The displays the per-display settings are for: the connected ones, else (none known) the
    /// most recently used setup's.
    static func connected(_ s: State) -> [DisplaySetups.Connected] {
        if !s.displays.isEmpty { return s.displays.map { DisplaySetups.Connected($0.key, $0.name, builtIn: $0.builtIn) } }
        guard let recent = DisplaySetups.mostRecent(s.library.displaySetups ?? []) else { return [] }
        return recent.displays.map { DisplaySetups.Connected($0, recent.names[$0] ?? "Display") }
    }

    static func readDisplays(_ s: State, into o: inout [String: JSONValue], name: (UUID) -> JSONValue) {
        let lib = s.library
        let conn = connected(s)
        let setup = lib.displaySetup(for: conn.map(\.key))
        o["displays.mode"] = .string(modeValue(setup.map { lib.play(of: $0) } ?? .same))
        o["displays.music"] = json(setup?.music ?? MusicPlacement())
        o["displays.whenNewDisplayConnects"] = .string(lib.displayPrefsOrDefault.newDisplay.rawValue)
        var per: [String: JSONValue] = [:]
        for d in conn {
            var e: [String: JSONValue] = ["name": .string(d.name)]
            switch setup.map({ lib.displayState(d.key, in: $0) }) ?? .default {
            case .default: e["state"] = .string("default")
            case .custom: e["state"] = .string("custom")
            case .spanned: e["state"] = .string("spanned")
            }
            let f = overridesJSON(lib.ownSettings(d.key), name: name)
            e["overrides"] = .object(f)
            if !f.isEmpty, let setup {
                if let g = setup.span(containing: d.key) {
                    switch g.covers {
                    case .both: e["note"] = .string("its own settings; not in effect while it's part of the picture")
                    case .screensaver: e["note"] = .string("its own settings; in effect on the live wallpaper (its span covers the screensaver only)")
                    case .wallpaper: e["note"] = .string("its own settings; in effect on the screensaver (its span covers the wallpaper only)")
                    }
                } else if !setup.ownSettingsApply {
                    e["note"] = .string("its own settings; not in effect while the setup plays same (displays.mode custom)")
                }
            }
            per[d.key] = .object(e)
        }
        o["displays.perDisplay"] = .object(per)
        let connectedKeys = Set(conn.map(\.key))
        var away: [String: JSONValue] = [:]
        for d in lib.knownDisplays ?? [] where !connectedKeys.contains(d.key) {
            var e: [String: JSONValue] = ["name": .string(d.name ?? "Display"), "overrides": .object(overridesJSON(d.own, name: name))]
            if let seen = d.seen { e["lastSeen"] = .string(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: seen))) }
            away[d.key] = .object(e)
        }
        o["displays.remembered"] = .object(away)
        o["displays.setups"] = .array((lib.displaySetups ?? []).map { st in
            .object(["name": .string(st.title), "current": .bool(st.id == setup?.id), "mode": .string(modeValue(lib.play(of: st))),
                     "displays": .array(st.displays.map { .string(st.names[$0] ?? $0) })])
        })
        o["displays.spans"] = .array((setup?.spans ?? []).enumerated().map { i, g in
            let members: [JSONValue] = g.members.map { m in
                .object(["key": .string(m.key), "name": .string(m.name ?? setup?.names[m.key] ?? "Display")])
            }
            let e: [String: JSONValue] = [
                "id": .string(g.id.uuidString),
                "number": .integer(Int64(i + 1)),
                "members": .array(members),
                "style": g.style.map(name) ?? .string("default"),
                "fill": .string(g.fill.rawValue),
                "bezelMM": .number(g.bezelMM),
                "covers": .string(g.covers.rawValue),
                "screensaver": .bool(g.screensaver),
                "musicDisplay": .string(g.musicDisplay ?? "automatic"),
            ]
            return .object(e)
        })
    }

    /// displays.mode's value for how a setup plays.
    static func modeValue(_ p: DisplaySetup.Play) -> String {
        switch p {
        case .same: return "same"
        case .each: return "custom"
        case .picture: return "picture"
        }
    }

    /// A value as JSONValue (DisplayContent, MusicPlacement: their own compact JSON).
    static func json<T: Encodable>(_ v: T) -> JSONValue {
        guard let d = try? JSONEncoder().encode(v), let j = try? JSONDecoder().decode(JSONValue.self, from: d) else { return .null }
        return j
    }

    /// One display's own settings as get_settings shows them.
    static func overridesJSON(_ ov: DisplayOverrides, name: (UUID) -> JSONValue) -> [String: JSONValue] {
        var f: [String: JSONValue] = [:]
        if let v = ov.screensaver { f["screensaver"] = json(v) }
        if let v = ov.wallpaper { f["wallpaper"] = json(v) }
        if let v = ov.screensaverStyle { f["screensaverStyle"] = name(v) }
        if let v = ov.wallpaperStyle { f["wallpaperStyle"] = name(v) }
        if let v = ov.wallpaperOn { f["wallpaperOn"] = .bool(v) }
        if let v = ov.frameRateLimit { f["frameRateLimit"] = .string(v <= 0 ? "display" : fmt(v)) }
        if let v = ov.music { f["music"] = .string(v.rawValue) }
        if let v = ov.quality { f["quality"] = .string(v) }
        if let v = ov.lockPicture { f["lockPicture"] = .bool(v) }
        return f
    }

    /// `display.<key>.<field>`: one display's setting, checked like any other.
    static func displayChange(_ key: String, _ v: JSONValue, _ lib: Library) -> Result<Change, SettingsError> {
        let parts = key.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let field = parts.last, DisplayOverrides.fields.contains(field) else {
            return .failure(SettingsError("expected display.<display key>.<field>, field one of \(DisplayOverrides.fields.joined(separator: ", "))"))
        }
        let display = parts[1..<(parts.count - 1)].joined(separator: ".")
        guard !display.isEmpty else { return .failure(SettingsError("no display key (list_displays or get_settings displays.perDisplay)")) }
        let def = SettingDef(key: key, label: field, place: "Settings ▸ Displays", meaning: "", type: .readOnly,
                             store: .library, gated: true)
        if v == .null || v.stringValue == "default" { return .success(Change(def: def, value: .null)) }
        switch field {
        case "screensaver", "wallpaper":
            return contentValue(v, lib).map { Change(def: def, value: $0) }
        case "screensaverStyle", "wallpaperStyle":
            guard let str = v.stringValue,
                  let p = lib.presets.first(where: { $0.id.uuidString == str.uppercased() || $0.name == str }) else {
                return .failure(SettingsError("no such style (pass an id or exact name from list_styles, or \"default\")"))
            }
            return .success(Change(def: def, value: .string(p.id.uuidString)))
        case "wallpaperOn", "lockPicture":
            guard let b = v.boolValue else { return .failure(SettingsError("expected true, false or \"default\"")) }
            return .success(Change(def: def, value: .bool(b)))
        case "frameRateLimit":
            let opts = ["display", "15", "20", "24", "30", "40", "60", "120"]
            let str = v.stringValue ?? v.doubleValue.map { fmt($0) }
            guard let str, opts.contains(str) else { return .failure(SettingsError("\(v.display) isn't one of \(opts.joined(separator: ", ")) or default")) }
            return .success(Change(def: def, value: .string(str)))
        case "music":
            guard let str = v.stringValue, MusicSpec.Display(rawValue: str) != nil else {
                return .failure(SettingsError("\(v.display) isn't one of off, corner, fullScreen or default"))
            }
            return .success(Change(def: def, value: .string(str)))
        default: // quality
            guard let str = v.stringValue, ["full", "balanced", "efficient"].contains(str) else {
                return .failure(SettingsError("\(v.display) isn't one of full, balanced, efficient or default"))
            }
            return .success(Change(def: def, value: .string(str)))
        }
    }

    static let contentUsage = "\"default\" (or null, or {\"style\": null}) | {\"style\": \"<style id or exact name>\"} | {\"color\": \"#rrggbb\"} | {\"image\": \"<absolute path to an image (copied into the library)> or <a file name already in <store>/media>\", \"fill\": \"fill|fit|stretch\" (optional, fill)} | {\"builtIn\": \"<a built-in photo, e.g. 01-calahonda-cliff.jpg>\", \"fill\": …} | \"off\""

    static let musicPlacementUsage = "{\"where\": \"all\"} (the default: every display) | {\"where\": \"main\" | \"<display key>\", \"others\": \"keepPlaying\" | \"backdrop\" | \"artwork\" | \"off\" (optional, keepPlaying)}"

    /// display.<key>.screensaver / .wallpaper: DisplayContent JSON, normalized (a style name
    /// resolved to its id, a colour lower-cased, a built-in photo to its file name). An image
    /// path stays a path here: applyDisplay copies it into media/ (a bare name must be there).
    static func contentValue(_ v: JSONValue, _ lib: Library) -> Result<JSONValue, SettingsError> {
        let usage = "expected " + contentUsage
        if let str = v.stringValue {
            guard str == "off" else { return .failure(SettingsError("\(v.display) isn't “off” or “default” — \(usage)")) }
            return .success(.string("off"))
        }
        guard case .object(let o) = v, o.count >= 1 else { return .failure(SettingsError(usage)) }
        let kinds = ["style", "color", "image", "builtIn"].filter { o[$0] != nil }
        guard kinds.count == 1 else { return .failure(SettingsError("name exactly one of style, color, image, builtIn — \(usage)")) }
        let kind = kinds[0]
        let allowed = kind == "image" || kind == "builtIn" ? [kind, "fill"] : [kind]
        let extra = o.keys.filter { !allowed.contains($0) }.sorted()
        guard extra.isEmpty else { return .failure(SettingsError("unknown field(s) \(extra.joined(separator: ", ")) — \(usage)")) }
        switch kind {
        case "style":
            if o["style"] == .null || o["style"]?.stringValue == "default" { return .success(.null) }
            guard let str = o["style"]?.stringValue,
                  let p = lib.presets.first(where: { $0.id.uuidString == str.uppercased() || $0.name == str }) else {
                return .failure(SettingsError("no such style (pass an id or exact name from list_styles, or null for the default)"))
            }
            return .success(.object(["style": .string(p.id.uuidString)]))
        case "color":
            guard let str = o["color"]?.stringValue, let hex = DisplayContent.normalizedHex(str) else {
                return .failure(SettingsError("\(o["color"]?.display ?? "color") isn't a colour like \"#1a2b3c\""))
            }
            return .success(.object(["color": .string(hex)]))
        default:
            var fill = "fill"
            if let f = o["fill"], f != .null {
                guard let str = f.stringValue, SpanGroup.Fill(rawValue: str) != nil else {
                    return .failure(SettingsError("fill \(f.display) isn't one of fill, fit, stretch"))
                }
                fill = str
            }
            guard let name = o[kind]?.stringValue, !name.isEmpty else { return .failure(SettingsError(usage)) }
            if kind == "builtIn" {
                let names = DisplayImage.builtInNames()
                if names.isEmpty {
                    // This build can't see its photos (a bare tool): only the name's shape is checked.
                    guard DisplayImage.isSafeName(name) else { return .failure(SettingsError("\(name) isn't a built-in photo")) }
                    return .success(.object(["builtIn": .string(name), "fill": .string(fill)]))
                }
                guard let n = DisplayImage.builtInName(name, among: names) else {
                    return .failure(SettingsError("\(name) isn't a built-in photo (one of \(names.joined(separator: ", ")))"))
                }
                return .success(.object(["builtIn": .string(n), "fill": .string(fill)]))
            }
            if name.hasPrefix("/") {
                guard FileManager.default.isReadableFile(atPath: name) else { return .failure(SettingsError("can't read \(name)")) }
                guard mediaKind(name) == "image" else { return .failure(SettingsError("\(name) isn't an image file")) }
            } else {
                guard DisplayImage.isSafeName(name), mediaKind(name) == "image" else {
                    return .failure(SettingsError("\(name) isn't an absolute path to an image or the name of an image in DotStudio's media folder"))
                }
            }
            return .success(.object(["image": .string(name), "fill": .string(fill)]))
        }
    }

    /// displays.music, checked (the display named is resolved against the connected desk when
    /// applied).
    static func musicPlacementValue(_ v: JSONValue, _ lib: Library) -> Result<JSONValue, SettingsError> {
        let usage = "expected " + musicPlacementUsage
        if v.stringValue == "all" || v == .null || v.stringValue == "default" { return .success(.object(["where": .string("all")])) }
        guard case .object(let o) = v, let w = o["where"]?.stringValue, !w.isEmpty else { return .failure(SettingsError(usage)) }
        let extra = o.keys.filter { !["where", "others"].contains($0) }.sorted()
        guard extra.isEmpty else { return .failure(SettingsError("unknown field(s) \(extra.joined(separator: ", ")) — \(usage)")) }
        if w == "all" {
            guard o["others"] == nil || o["others"] == .null else { return .failure(SettingsError("others only goes with one display (where = main or a display key)")) }
            return .success(.object(["where": .string("all")]))
        }
        var others = MusicPlacement.Others.keepPlaying
        if let x = o["others"], x != .null {
            guard let str = x.stringValue, let ot = MusicPlacement.Others(rawValue: str) else {
                return .failure(SettingsError("others \(x.display) isn't one of \(MusicPlacement.Others.allCases.map(\.rawValue).joined(separator: ", "))"))
            }
            others = ot
        }
        return .success(.object(["where": .string(w), "others": .string(others.rawValue)]))
    }

    /// displays.mode and display.<key>.<field> on the setup of the connected displays; the old
    /// per-display pins (library.json, wallpaper.json) follow, as the app keeps them.
    static func applyDisplay(_ c: Change, lib: inout Library, state s: inout State,
                             importMedia: (URL) throws -> String = { _ in throw SettingsError("no media folder") }) throws {
        let conn = connected(s)
        guard !conn.isEmpty else { throw SettingsError("no displays are known yet — open DotStudio once with them connected") }
        var pins: [String: DisplayPin] = [:]
        if let raw = s.wallpaper["displayStyles"], let d = try? JSONEncoder().encode(raw) {
            pins = (try? JSONDecoder().decode([String: DisplayPin].self, from: d)) ?? [:]
        }
        let v = c.value
        if c.def.key.hasPrefix(SpanEdit.prefix) {
            try applySpan(c, conn: conn, lib: &lib, pins: &pins)
        } else if c.def.key == "displays.music" {
            guard let d = try? JSONEncoder().encode(v), let p = try? JSONDecoder().decode(MusicPlacement.self, from: d) else {
                throw SettingsError("expected " + musicPlacementUsage + " — nothing was changed")
            }
            if case .one(let k?) = p.target, !conn.contains(where: { $0.key == k }) {
                throw SettingsError("display \(k) isn't connected (displays.perDisplay lists the connected ones: "
                                    + conn.map(\.key).joined(separator: ", ") + ") — pass one of them, \"main\" or \"all\"; nothing was changed")
            }
            DisplaySetups.edit(&lib, wallpaperPins: &pins, connected: conn) { $0.music = p.isDefault ? nil : p }
        } else if c.def.key == "displays.mode" {
            let play: DisplaySetup.Play = v.stringValue == "custom" ? .each : v.stringValue == "picture" ? .picture : .same
            if play == .picture, conn.count < 2 {
                throw SettingsError("one picture needs 2 or more connected displays — nothing was changed")
            }
            DisplaySetups.editAll(&lib, wallpaperPins: &pins, connected: conn) { lib, s in
                DisplaySetups.setPlay(&lib, &s, play, order: conn.map(\.key))
            }
        } else {
            let parts = c.def.key.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            let field = parts.last ?? ""
            let key = parts[1..<(parts.count - 1)].joined(separator: ".")
            guard conn.contains(where: { $0.key == key }) || lib.knownDisplay(key) != nil else {
                throw SettingsError("display \(key) isn't connected or remembered (displays.perDisplay and displays.remembered list them) — nothing was changed")
            }
            var content: DisplayContent?
            if field == "screensaver" || field == "wallpaper", v != .null {
                var v = v
                // A picked image: copied into media/ (the sandboxed saver reads only the store);
                // a bare name must already be there.
                if case .object(var o) = v, let name = o["image"]?.stringValue {
                    if name.hasPrefix("/") {
                        o["image"] = .string(try importMedia(URL(fileURLWithPath: name)))
                        v = .object(o)
                    } else if let store = s.store,
                              !FileManager.default.fileExists(atPath: store.appendingPathComponent("media").appendingPathComponent(name).path) {
                        throw SettingsError("there's no \(name) in DotStudio's media folder — pass an absolute path to copy it in; nothing was changed")
                    }
                }
                guard let d = try? JSONEncoder().encode(v), let parsed = try? JSONDecoder().decode(DisplayContent.self, from: d) else {
                    throw SettingsError("expected " + contentUsage + " — nothing was changed")
                }
                content = parsed
            }
            // The display's own setting (it follows the display to any desk): a connected display
            // with settings of its own makes its desk play custom; a span it's in stays (its own
            // settings take effect on what the span doesn't cover).
            DisplaySetups.editDisplay(&lib, wallpaperPins: &pins, connected: conn, key: key) { o in
                switch field {
                case "screensaver": o.screensaver = content
                case "wallpaper": o.wallpaper = content
                case "screensaverStyle": o.screensaverStyle = v.stringValue.flatMap(UUID.init)
                case "wallpaperStyle": o.wallpaperStyle = v.stringValue.flatMap(UUID.init)
                case "wallpaperOn": o.wallpaperOn = v.boolValue
                case "lockPicture": o.lockPicture = v.boolValue
                case "frameRateLimit": o.frameRateLimit = v.stringValue.map { $0 == "display" ? 0 : Double($0) ?? 0 }
                case "music": o.music = v.stringValue.flatMap(MusicSpec.Display.init)
                default: o.quality = v.stringValue
                }
            }
        }
        if pins.isEmpty {
            s.wallpaper["displayStyles"] = nil
        } else if let d = try? JSONEncoder().encode(pins), let j = try? JSONDecoder().decode(JSONValue.self, from: d) {
            s.wallpaper["displayStyles"] = j
        }
    }
}

// MARK: - Span groups (issue #5)

/// update_settings' span keys — the write side of displays.spans:
///   displays.span.create               = ["<display key>", "<display key>", …]  (2+ connected displays)
///   displays.span.<group>.style        = a style id or exact name; "default" (or null) = the lineup
///   displays.span.<group>.musicDisplay = a member's display key; "automatic" (or null)
///   displays.span.<group>.fill         = fill | fit | stretch
///   displays.span.<group>.bezelMM      = 0…500 (mm; clamped)
///   displays.span.<group>.covers       = both | screensaver | wallpaper  (what the group spans)
///   displays.span.<group>.screensaver  = true | false  (1.7.1's: true = both, false = wallpaper)
///   displays.span.<group>.remove       = true  (unlink: the members play on their own again)
/// <group> = the group's id, its number in displays.spans (1, 2…) or any member's display key.
enum SpanEdit {
    static let prefix = "displays.span."
    static let create = prefix + "create"
    static let fields = ["style", "musicDisplay", "fill", "bezelMM", "covers", "screensaver", "remove"]
    static let maxBezelMM = 500.0

    static let help = "Link displays with update_settings {\"displays.span.create\": [\"<key>\", \"<key>\"]} (2+ connected displays; each leaves any other group; its own settings stay with it); "
        + "then displays.span.<group>.<field>, <group> = the group's id, its number or a member's display key: "
        + "style (a style id or exact name; \"default\" = the lineup), musicDisplay (a member's key; \"automatic\"), fill (fill|fit|stretch), "
        + "bezelMM (0…500, the gap the frames hide), covers (both|screensaver|wallpaper: what the group spans — the members' own settings play the other surface), screensaver (true|false, older: true = both, false = wallpaper only), remove (true: unlink; the members play their own settings again, or the same as the others)."

    /// Apply order inside one patch: create, the field edits, then removals.
    static func rank(_ key: String) -> Int {
        guard key.hasPrefix(prefix) else { return 1 }
        if key == create { return 0 }
        return key.hasSuffix(".remove") ? 2 : 1
    }

    /// "<group>.<field>" of a span key.
    static func parse(_ key: String) -> (group: String, field: String) {
        let parts = key.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return (parts.dropLast().joined(separator: "."), parts.last ?? "")
    }
}

extension AppSettings {
    /// `displays.span.create` / `displays.span.<group>.<field>`: the value checked; the group and
    /// the displays are resolved against the connected setup when applied (applySpan).
    static func spanChange(_ key: String, _ v: JSONValue, _ lib: Library) -> Result<Change, SettingsError> {
        func change(_ label: String, _ value: JSONValue) -> Result<Change, SettingsError> {
            let def = SettingDef(key: key, label: label, place: "Settings ▸ Displays", meaning: "", type: .readOnly,
                                 store: .library, gated: true)
            return .success(Change(def: def, value: value))
        }
        if key == SpanEdit.create {
            var keys: [String] = []
            if case .array(let a) = v {
                for e in a {
                    guard let k = e.stringValue, !k.isEmpty else { keys = []; break }
                    if !keys.contains(k) { keys.append(k) }
                }
            }
            guard case .array = v, !keys.isEmpty else {
                return .failure(SettingsError("expected an array of display keys, e.g. [\"<key>\", \"<key>\"] (list_displays or displays.perDisplay)"))
            }
            guard keys.count >= 2 else { return .failure(SettingsError("a span needs 2 or more different displays")) }
            return change("New span", .array(keys.map { .string($0) }))
        }
        let (group, field) = SpanEdit.parse(key)
        guard SpanEdit.fields.contains(field), key.dropFirst(SpanEdit.prefix.count).contains(".") else {
            return .failure(SettingsError("expected displays.span.create or displays.span.<group>.<field>, field one of \(SpanEdit.fields.joined(separator: ", "))"))
        }
        guard !group.isEmpty else { return .failure(SettingsError("no group: its id, number or a member's display key (get_settings displays.spans)")) }
        let label = "Span \(group) ▸ \(field)"
        switch field {
        case "style":
            if v == .null || v.stringValue == "default" { return change(label, .null) }
            guard let str = v.stringValue,
                  let p = lib.presets.first(where: { $0.id.uuidString == str.uppercased() || $0.name == str }) else {
                return .failure(SettingsError("no such style (pass an id or exact name from list_styles, or \"default\")"))
            }
            return change(label, .string(p.id.uuidString))
        case "musicDisplay":
            if v == .null || v.stringValue == "automatic" { return change(label, .null) }
            guard let str = v.stringValue, !str.isEmpty else { return .failure(SettingsError("expected a member's display key or \"automatic\"")) }
            return change(label, .string(str))
        case "fill":
            guard let str = v.stringValue, SpanGroup.Fill(rawValue: str) != nil else {
                return .failure(SettingsError("\(v.display) isn't one of \(SpanGroup.Fill.allCases.map(\.rawValue).joined(separator: ", "))"))
            }
            return change(label, .string(str))
        case "bezelMM":
            guard let n = v.doubleValue, n.isFinite else {
                return .failure(SettingsError("expected a number of millimetres, 0…\(fmt(SpanEdit.maxBezelMM))"))
            }
            return change(label, .number(min(max(n, 0), SpanEdit.maxBezelMM)))
        case "screensaver":
            guard let b = v.boolValue else { return .failure(SettingsError("expected true or false")) }
            return change(label, .bool(b))
        case "covers":
            guard let str = v.stringValue, SpanGroup.Covers(rawValue: str) != nil else {
                return .failure(SettingsError("\(v.display) isn't one of \(SpanGroup.Covers.allCases.map(\.rawValue).joined(separator: ", "))"))
            }
            return change(label, .string(str))
        default: // remove
            guard v.boolValue == true else { return .failure(SettingsError("pass true to unlink the group")) }
            return change(label, .bool(true))
        }
    }

    /// One span edit on the setup of the connected displays.
    static func applySpan(_ c: Change, conn: [DisplaySetups.Connected], lib: inout Library,
                          pins: inout [String: DisplayPin]) throws {
        let v = c.value
        let connected = conn.map(\.key)
        if c.def.key == SpanEdit.create {
            var keys: [String] = []
            if case .array(let a) = v { keys = a.compactMap(\.stringValue) }
            let unknown = keys.filter { !connected.contains($0) }
            guard unknown.isEmpty else {
                throw SettingsError("display \(unknown.joined(separator: ", ")) isn't connected (displays.perDisplay lists the connected ones: "
                                    + connected.joined(separator: ", ") + ") — nothing was changed")
            }
            DisplaySetups.edit(&lib, wallpaperPins: &pins, connected: conn) { $0.span(keys) }
            return
        }
        let (ref, field) = SpanEdit.parse(c.def.key)
        let spans = lib.displaySetup(for: connected)?.spans ?? []
        var found = spans.first { $0.id.uuidString == ref.uppercased() } ?? spans.first { $0.members.contains { $0.key == ref } }
        if found == nil, let n = Int(ref), n >= 1, n <= spans.count { found = spans[n - 1] }
        guard let group = found else {
            let known = spans.isEmpty ? "there are none in the current setup" : "displays.spans lists \(spans.count)"
            throw SettingsError("no span group “\(ref)” (\(known); name one by its id, its number or a member's display key) — nothing was changed")
        }
        if field == "musicDisplay", let k = v.stringValue, !group.members.contains(where: { $0.key == k }) {
            throw SettingsError("\(k) isn't in that span (members: " + group.members.map(\.key).joined(separator: ", ")
                                + ") — pass a member's key or \"automatic\"; nothing was changed")
        }
        DisplaySetups.edit(&lib, wallpaperPins: &pins, connected: conn) { setup in
            guard let i = setup.spans.firstIndex(where: { $0.id == group.id }) else { return }
            switch field {
            case "style": setup.spans[i].style = v.stringValue.flatMap(UUID.init)
            case "musicDisplay": setup.spans[i].musicDisplay = v.stringValue
            case "fill": setup.spans[i].fill = v.stringValue.flatMap(SpanGroup.Fill.init) ?? .fill
            case "bezelMM": setup.spans[i].bezelMM = v.doubleValue ?? 0
            case "screensaver": setup.spans[i].screensaver = v.boolValue ?? true
            case "covers": setup.spans[i].covers = v.stringValue.flatMap(SpanGroup.Covers.init(rawValue:)) ?? .both
            default: for m in group.members { setup.removeFromSpan(m.key) }
            }
        }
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
