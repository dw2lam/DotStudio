//  LyricsSpec.swift — CONTRACT: the owner's lyrics settings, stored as `MusicSpec.lyrics`
//  (optional; nil fields = defaults). Lyrics are Full Screen music's fourth layout.

import Foundation
import CoreGraphics

/// How the words arrive. Our own drawings of familiar ideas.
enum LyricsStyle: String, Codable, CaseIterable, Identifiable {
    // Moving type
    case drift, lens, stack
    // The song's cover, filling the screen
    case zoom, expand, tiles, roam, slices, orbit
    // The words draw a picture
    case terminal, branch, web, constellation, sky
    // The song as screens on a phone
    case thread, payments, walk, notices

    var id: String { rawValue }
    init(from decoder: Decoder) throws {
        self = LyricsStyle(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .drift
    }

    enum Family: String, CaseIterable { case type = "Moving Type", cover = "Album Art", picture = "Drawn by the Words", phone = "On a Phone" }

    var family: Family {
        switch self {
        case .drift, .lens, .stack: return .type
        case .zoom, .expand, .tiles, .roam, .slices, .orbit: return .cover
        case .terminal, .branch, .web, .constellation, .sky: return .picture
        case .thread, .payments, .walk, .notices: return .phone
        }
    }

    var label: String {
        switch self {
        case .drift: return "Drift"
        case .lens: return "Lens"
        case .stack: return "Stack"
        case .zoom: return "Zoom Blur"
        case .expand: return "Expand"
        case .tiles: return "Repeat"
        case .roam: return "Close-Up"
        case .slices: return "Slices"
        case .orbit: return "Orbit"
        case .terminal: return "Terminal"
        case .branch: return "Branch"
        case .web: return "Web"
        case .constellation: return "Constellation"
        case .sky: return "Sky"
        case .thread: return "Messages"
        case .payments: return "Payments"
        case .walk: return "Walk"
        case .notices: return "Notifications"
        }
    }

    var detail: String {
        switch self {
        case .drift: return "Words land one by one on a wall that drifts in space."
        case .lens: return "Three words at a time, bulging through a lens."
        case .stack: return "The song in one column, each word lighting up as it's sung."
        case .zoom: return "The cover fills the screen, sharp in the middle and rushing outward in a blur."
        case .expand: return "The cover grows until it fills the screen, melting into a blur under the words."
        case .tiles: return "The cover repeated into the distance, with the words in front."
        case .roam: return "A camera wanders over the cover, stopping somewhere new for every line."
        case .slices: return "The cover cut into strips that slide as the words land."
        case .orbit: return "The words circle the cover."
        case .terminal: return "The lyric typed out as code, under a blinking cursor."
        case .branch: return "A line draws itself, and each word lights a node on it."
        case .web: return "Each line spun into a spider’s web, a strand for every word."
        case .constellation: return "Each line traced star by star."
        case .sky: return "Words gather out of the clouds, and drift off to join them."
        case .thread: return "The song as a message thread, a bubble for every line."
        case .payments: return "The song as a run of payments, one for every line."
        case .walk: return "A walk across a city, with a pin for every line."
        case .notices: return "Lines arrive as notifications and pile into stacks."
        }
    }

    /// Word icons can sit beside the words.
    var takesIcons: Bool { self == .lens || self == .stack || self == .terminal }
    /// Follows the lyric colours and typeface; the phone screens keep their own.
    var takesAppearance: Bool { family != .phone }
    /// Draws the song's cover over the whole screen itself.
    var usesArtwork: Bool { family == .cover }
    /// Paints the whole screen itself, with the cover or a sky of its own: "Behind the lyrics" has no effect.
    var isItsOwnBackdrop: Bool { usesArtwork || self == .sky }
    /// Draws "Album Cover, Blurred" itself: the cover's colours, drifting under its words.
    var blursArtwork: Bool { self == .stack }
    /// Gets the cover to draw with, if only as a small picture on its screen.
    var takesArtwork: Bool { usesArtwork || self == .thread || self == .payments || self == .notices }
}

enum LyricsFont: String, Codable, CaseIterable, Identifiable {
    case system, rounded, newYork, helvetica, avenir, futura, didot
    var id: String { rawValue }
    init(from decoder: Decoder) throws {
        self = LyricsFont(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .system
    }
    var label: String {
        switch self {
        case .system: return "SF Pro"
        case .rounded: return "SF Rounded"
        case .newYork: return "New York"
        case .helvetica: return "Helvetica Neue"
        case .avenir: return "Avenir Next"
        case .futura: return "Futura"
        case .didot: return "Didot"
        }
    }
}

struct LyricsSpec: Codable, Equatable {
    /// What's behind the words (the phone screens too).
    enum Backdrop: String, Codable, CaseIterable, Identifiable {
        /// `cover` is the cover itself, darkened; `albumArt` is it blurred away to its colours.
        case black, cover, albumArt, screensaver
        var id: String { rawValue }
        var label: String {
            switch self {
            case .black: return "Black"
            case .cover: return "Album Cover"
            case .albumArt: return "Album Cover, Blurred"
            case .screensaver: return "Your Screensaver"
            }
        }
        init(from decoder: Decoder) throws {
            self = Backdrop(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .black
        }
    }

    /// What's behind them on the lock screen and the desktop (never over the owner's windows).
    enum WindowBackdrop: String, Codable, CaseIterable, Identifiable {
        case none, black, cover
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: return "Nothing"
            case .black: return "Black"
            case .cover: return "Album Cover"
            }
        }
        init(from decoder: Decoder) throws {
            self = WindowBackdrop(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
        }
    }

    var style: LyricsStyle?
    var backdrop: Backdrop?
    var windowBackdrop: WindowBackdrop?
    var font: LyricsFont?
    /// 0.6…1.6 × the style's own size.
    var size: Double?
    var icons: Bool?
    /// Colours from the cover. Off uses the three below.
    var matchCover: Bool?
    var text: RGBA?
    var highlight: RGBA?
    var secondary: RGBA?

    // Lyrics outside the screensaver and the wallpaper: windows the app draws itself
    // (App/LyricsWindows.swift), whatever "Show music" and its layout say.
    /// Over the lock screen while a song plays.
    var onLockScreen: Bool?
    /// On the desktop while the Mac is unlocked: behind its icons and every window.
    var whileUnlocked: Bool?
    /// With `whileUnlocked`: floating over every window instead; clicks pass through.
    var overWindows: Bool?
    /// Keep the displays awake while a song plays and those lyrics show.
    var keepAwake: Bool?
    /// Display keys (DisplayIdentity) those windows stay off.
    var hiddenDisplays: [String]?
    /// Styles kept in the menu-bar menu.
    var pinned: [LyricsStyle]?

    static let sizes: ClosedRange<Double> = 0.6...1.6
    var stylePreference: LyricsStyle { style ?? .drift }
    /// (Stack is drawn for the cover's colours, so it has them until something else is chosen.)
    var backdropPreference: Backdrop { backdrop ?? (stylePreference.blursArtwork ? .albumArt : .black) }
    /// The style paints what's behind the words, so nothing else does.
    var paintsBackdrop: Bool { stylePreference.isItsOwnBackdrop || blursCover }
    /// …with the cover's colours, for a style that has no other use for the cover.
    var blursCover: Bool { stylePreference.blursArtwork && backdropPreference == .albumArt }
    var fontPreference: LyricsFont { font ?? .system }
    var scale: Double { min(max(size ?? 1, Self.sizes.lowerBound), Self.sizes.upperBound) }
    var showsIcons: Bool { icons ?? true }
    var matchesCover: Bool { matchCover ?? true }
    var showsOnLockScreen: Bool { onLockScreen ?? false }
    var showsWhileUnlocked: Bool { whileUnlocked ?? false }
    var floatsOverWindows: Bool { overWindows ?? false }
    var windowBackdropPreference: WindowBackdrop { windowBackdrop ?? .none }
    /// Some window of theirs can have something behind it (over the owner's windows, never).
    var usesWindowBackdrop: Bool { showsOnLockScreen || (showsWhileUnlocked && !floatsOverWindows) }
    /// The app draws lyrics windows of its own.
    var usesWindows: Bool { showsOnLockScreen || showsWhileUnlocked }
    var keepsAwake: Bool { keepAwake ?? true }
    var pinnedStyles: [LyricsStyle] { pinned ?? [] }
    func shows(onDisplay key: String) -> Bool { !(hiddenDisplays ?? []).contains(key) }

    func colors(palette: [RGBA]) -> LyricsColors {
        if matchesCover, let c = LyricsColors.matching(palette) { return c }
        var c = LyricsColors.standard
        if !matchesCover {
            if let text { c.text = text }
            if let highlight { c.highlight = highlight }
            if let secondary { c.secondary = secondary }
        }
        return c
    }
}

struct LyricsColors: Equatable {
    /// Words already sung · the word being sung · words to come, lines and small type.
    var text: RGBA
    var highlight: RGBA
    var secondary: RGBA
    /// The cover's second colour, for the chorus (nil: it has only one to speak of).
    var accent: RGBA? = nil

    static let standard = LyricsColors(text: RGBA(0.96, 0.96, 0.97), highlight: RGBA(1.0, 0.42, 0.36), secondary: RGBA(0.50, 0.51, 0.55))

    /// The cover's most vivid colour, lifted until it reads on black, as the highlight; the text
    /// nearly white with a breath of it. nil when the cover has no colour to speak of.
    static func matching(_ palette: [RGBA]) -> LyricsColors? {
        func chroma(_ c: RGBA) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
        func luma(_ c: RGBA) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        func mix(_ a: RGBA, _ b: RGBA, _ k: Double) -> RGBA {
            RGBA(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k)
        }
        guard let v = palette.max(by: { chroma($0) < chroma($1) }), chroma(v) > 0.12 else { return nil }
        let white = RGBA(1, 1, 1)
        /// As bright as it goes, then paler until it reads on black.
        func lifted(_ v: RGBA) -> RGBA {
            let top = max(v.r, v.g, v.b, 0.01)
            var h = RGBA(v.r / top, v.g / top, v.b / top)
            for _ in 0..<12 where luma(h) < 0.38 { h = mix(h, white, 0.08) }
            return h
        }
        /// Round the colour wheel, 0…1.
        func hue(_ c: RGBA) -> Double {
            let hi = max(c.r, c.g, c.b), d = max(chroma(c), 0.0001)
            let h = hi == c.r ? (c.g - c.b) / d : hi == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d
            return (h / 6 + 1).truncatingRemainder(dividingBy: 1)
        }
        let h = lifted(v)
        let second = palette.filter { chroma($0) > 0.12 }.map(lifted).filter { let d = abs(hue($0) - hue(h)); return min(d, 1 - d) > 0.09 && chroma($0) > 0.2 }
            .max { chroma($0) < chroma($1) }
        return LyricsColors(text: mix(white, h, 0.10), highlight: h, secondary: mix(RGBA(0.48, 0.48, 0.50), h, 0.22), accent: second)
    }
}
