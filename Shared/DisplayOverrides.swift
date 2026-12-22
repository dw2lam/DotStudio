//  DisplayOverrides.swift — one display's own settings (KnownDisplay.own). See DisplaySetup.swift.

import Foundation

/// One display's own settings. Every field nil = "Uses the default"; only settings that change
/// that display's output (owner rule: show only real settings).
///
/// What the display shows is `screensaver` / `wallpaper` (DisplayContent: a style, a colour, an
/// image or off). The 1.7.1 fields `screensaverStyle`, `wallpaperStyle` and `wallpaperOn` are
/// views of them (get and set) and are still WRITTEN for older builds: a style → *Style, the
/// wallpaper off → wallpaperOn false, a colour, an image or the screensaver off → nothing (older
/// builds play the default there). A library from an older build is read into the new fields.
struct DisplayOverrides: Equatable {
    /// What the screensaver shows on this display; nil = the default (Library.screensaverContent).
    var screensaver: DisplayContent? { didSet { if screensaver == .style(nil) { screensaver = nil } } }
    /// What the live wallpaper shows on this display; nil = the default; .off = no wallpaper
    /// here (its own desktop picture shows — a projector, a TV).
    var wallpaper: DisplayContent? { didSet { if wallpaper == .style(nil) { wallpaper = nil } } }
    /// Frame rate limit (frames a second; 0 = the display's own rate).
    var frameRateLimit: Double?
    /// Music: off / compact / full screen on this display.
    var music: MusicSpec.Display?
    /// Wallpaper render quality (WallpaperSettings quality raw value: full / balanced / efficient).
    var quality: String?
    /// Use this display's wallpaper as its lock & login screen picture.
    var lockPicture: Bool?

    init(screensaver: DisplayContent? = nil, wallpaper: DisplayContent? = nil,
         screensaverStyle: UUID? = nil, wallpaperStyle: UUID? = nil, wallpaperOn: Bool? = nil,
         frameRateLimit: Double? = nil, music: MusicSpec.Display? = nil, quality: String? = nil, lockPicture: Bool? = nil) {
        self.screensaver = screensaver == .style(nil) ? nil : screensaver
        self.wallpaper = wallpaper == .style(nil) ? nil : wallpaper
        self.frameRateLimit = frameRateLimit
        self.music = music
        self.quality = quality
        self.lockPicture = lockPicture
        if let screensaverStyle { self.screensaverStyle = screensaverStyle }
        if let wallpaperStyle { self.wallpaperStyle = wallpaperStyle }
        if let wallpaperOn { self.wallpaperOn = wallpaperOn }
    }

    var isEmpty: Bool { self == DisplayOverrides() }

    /// What the screensaver shows here, always answered (nil = `.style(nil)`, the default).
    var screensaverContent: DisplayContent { screensaver ?? .style(nil) }
    /// What the wallpaper shows here, always answered. `.off` ⇔ `wallpaperOn == false`.
    var wallpaperContent: DisplayContent { wallpaper ?? .style(nil) }

    func content(_ surface: DisplaySurface) -> DisplayContent {
        surface == .screensaver ? screensaverContent : wallpaperContent
    }

    /// Set one surface's content (nil or `.style(nil)` = back to the default).
    mutating func setContent(_ c: DisplayContent?, for surface: DisplaySurface) {
        switch surface {
        case .screensaver: screensaver = c
        case .wallpaper: wallpaper = c
        }
    }

    // MARK: 1.7.1's fields, as views of the content

    /// The screensaver's style when it shows one of its own (nil: the default, a colour, an image
    /// or off). Setting a style shows it; setting nil puts the default back.
    var screensaverStyle: UUID? {
        get { if case .style(let id) = screensaver { return id }; return nil }
        set { screensaver = newValue.map { .style($0) } }
    }

    /// The wallpaper's style when it shows one of its own. Setting a style shows it (the
    /// wallpaper on); setting nil puts the default back unless the wallpaper is a colour, an
    /// image or off (1.7.1 kept "on" and "style" apart: clearing the style never turned it on).
    var wallpaperStyle: UUID? {
        get { if case .style(let id) = wallpaper { return id }; return nil }
        set {
            if let newValue { wallpaper = .style(newValue) } else if case .style = wallpaper { wallpaper = nil }
        }
    }

    /// The live wallpaper plays here: false = `.off`; nil = anything else (1.7.1's `true` was
    /// "on", the same as no override). Setting true (or nil) turns an `.off` back to the default.
    var wallpaperOn: Bool? {
        get { wallpaper == .off ? false : nil }
        set {
            if newValue == false { wallpaper = .off } else if wallpaper == .off { wallpaper = nil }
        }
    }
}

extension DisplayOverrides: Codable {
    private enum CodingKeys: String, CodingKey {
        case screensaver, wallpaper, screensaverStyle, wallpaperStyle, wallpaperOn, frameRateLimit, music, quality, lockPicture
    }

    // Lenient, field by field: one bad value never costs the display its other settings. The new
    // content wins when present and readable; else the 1.7.1 fields are read into it.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        var ss = (try? c.decodeIfPresent(DisplayContent.self, forKey: .screensaver)) ?? nil
        if ss == nil || ss == .style(nil), let id = (try? c.decodeIfPresent(UUID.self, forKey: .screensaverStyle)) ?? nil {
            ss = .style(id)
        }
        var wp = (try? c.decodeIfPresent(DisplayContent.self, forKey: .wallpaper)) ?? nil
        if wp == nil || wp == .style(nil) {
            if (try? c.decodeIfPresent(Bool.self, forKey: .wallpaperOn)) == false {
                wp = .off
            } else if let id = (try? c.decodeIfPresent(UUID.self, forKey: .wallpaperStyle)) ?? nil {
                wp = .style(id)
            }
        }
        screensaver = ss
        wallpaper = wp
        frameRateLimit = (try? c.decodeIfPresent(Double.self, forKey: .frameRateLimit)) ?? nil
        music = (try? c.decodeIfPresent(MusicSpec.Display.self, forKey: .music)) ?? nil
        quality = (try? c.decodeIfPresent(String.self, forKey: .quality)) ?? nil
        lockPicture = (try? c.decodeIfPresent(Bool.self, forKey: .lockPicture)) ?? nil
    }

    // The new keys only for what 1.7.1 can't say (a colour, an image, the screensaver off); a
    // style and the wallpaper off are written the 1.7.1 way, so an unchanged library reads the same in both builds.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let s = screensaver, !s.isLegacy(on: .screensaver) { try c.encode(s, forKey: .screensaver) }
        if let w = wallpaper, !w.isLegacy(on: .wallpaper) { try c.encode(w, forKey: .wallpaper) }
        try c.encodeIfPresent(screensaverStyle, forKey: .screensaverStyle)
        try c.encodeIfPresent(wallpaperStyle, forKey: .wallpaperStyle)
        try c.encodeIfPresent(wallpaperOn, forKey: .wallpaperOn)
        try c.encodeIfPresent(frameRateLimit, forKey: .frameRateLimit)
        try c.encodeIfPresent(music, forKey: .music)
        try c.encodeIfPresent(quality, forKey: .quality)
        try c.encodeIfPresent(lockPicture, forKey: .lockPicture)
    }
}

extension DisplayOverrides {
    /// The names of the fields set (KnownDisplay's `aside` marker).
    var fieldsSet: [String] {
        var f: [String] = []
        if screensaver != nil { f.append("screensaver") }
        if wallpaper != nil { f.append("wallpaper") }
        if frameRateLimit != nil { f.append("frameRateLimit") }
        if music != nil { f.append("music") }
        if quality != nil { f.append("quality") }
        if lockPicture != nil { f.append("lockPicture") }
        return f
    }

    /// These settings without the named fields.
    func without(_ fields: Set<String>) -> DisplayOverrides {
        guard !fields.isEmpty else { return self }
        var o = self
        if fields.contains("screensaver") { o.screensaver = nil }
        if fields.contains("wallpaper") { o.wallpaper = nil }
        if fields.contains("frameRateLimit") { o.frameRateLimit = nil }
        if fields.contains("music") { o.music = nil }
        if fields.contains("quality") { o.quality = nil }
        if fields.contains("lockPicture") { o.lockPicture = nil }
        return o
    }

    /// Only the named fields of these settings.
    func only(_ fields: Set<String>) -> DisplayOverrides {
        without(Set(DisplayOverrides.allFields).subtracting(fields))
    }

    static let allFields = ["screensaver", "wallpaper", "frameRateLimit", "music", "quality", "lockPicture"]

    var nilIfEmpty: DisplayOverrides? { isEmpty ? nil : self }

    /// These settings, each one that's unset taken from `other`.
    func filling(from other: DisplayOverrides) -> DisplayOverrides {
        var o = self
        o.screensaver = o.screensaver ?? other.screensaver
        o.wallpaper = o.wallpaper ?? other.wallpaper
        o.frameRateLimit = o.frameRateLimit ?? other.frameRateLimit
        o.music = o.music ?? other.music
        o.quality = o.quality ?? other.quality
        o.lockPicture = o.lockPicture ?? other.lockPicture
        return o
    }
}

extension DisplayOverrides {
    /// The fields an assistant names (update_settings `display.<key>.<field>`).
    /// (`screensaver` / `wallpaper` take DisplayContent JSON; the three 1.7.1 fields after them
    /// are views of the same two settings.)
    static let fields = ["screensaver", "wallpaper", "screensaverStyle", "wallpaperStyle", "wallpaperOn", "frameRateLimit",
                         "music", "quality", "lockPicture"]

    /// How many settings are overridden (the screensaver's and the wallpaper's content count once
    /// each, whatever they show).
    var count: Int {
        [screensaver != nil, wallpaper != nil, frameRateLimit != nil, music != nil, quality != nil, lockPicture != nil]
            .filter { $0 }.count
    }

    /// Styles that no longer exist dropped (`alive`): that surface plays the default. An image
    /// whose file is missing is NOT dropped here (the renderer shows the default meanwhile; the
    /// file may come back with a restored store). Returns whether anything changed.
    @discardableResult
    mutating func prune(alive: (UUID) -> Bool) -> Bool {
        var changed = false
        if let s = screensaver?.styleID, !alive(s) { screensaver = nil; changed = true }
        if let s = wallpaper?.styleID, !alive(s) { wallpaper = nil; changed = true }
        return changed
    }
}
