//  DisplaySetup.swift — how DotStudio uses the displays it knows (issues #7 and #5).
//
//  Two stores, both in library.json (the sandboxed screensaver reads them too):
//
//    • Library.knownDisplays — every display DotStudio has seen, remembered by its stable key
//      (DisplayIdentity.key — CGDisplayCreateUUIDFromDisplayID, "#2"/"#3" for identical
//      monitors) and its last-seen name, with ITS OWN settings (DisplayOverrides: what its
//      screensaver and its wallpaper show — DisplayContent: a style, a colour, an image or off —
//      frame rate, quality, music, lock picture). The settings belong to the display, not to a
//      desk: they come back on any desk it's plugged into. A display back under a new UUID is
//      matched again by name (one-to-one, unambiguous).
//
//    • Library.displaySetups — each COMBINATION of displays used together (a desk). A setup
//      keeps only what's about the combination: its span
//      groups (one picture across some of its displays, each member placed where it sits on the
//      desk; each group spans the screensaver, the wallpaper or both — SpanGroup.covers), and
//      where music shows (MusicPlacement, Shared/MusicPlacement.swift). Plugging into a set seen
//      before brings that back.
//
//  ── API for the UI and the renderers (all pure; `connected` = the connected display keys) ──
//
//    What a surface shows on a display — the ONE resolution (app, saver, dotstudio-mcp):
//      Library.screensaverContent(display:connected:) -> DisplayContent
//      Library.wallpaperContent(display:connected:)   -> DisplayContent   (.off = no wallpaper)
//      Library.content(_:in:surface:)                 -> DisplayContent   (a given setup)
//      Library.spanForScreensaver(display:connected:) / spanForWallpaper(…) -> SpanGroup?
//      SpanHosting.plan(lib, displays:, editing:, surface: .wallpaper) / SpanHosting.saverSpan(lib, key:, displays:)
//      Library.effectiveOverrides(_:in:surface:) / (display:connected:surface:) — the own
//        settings in effect (frame rate, quality, music, lock picture too)
//      Library.musicSpec(display:connected:surface:) and Library.musicRole(display:displays:surface:)
//      Library.setupScreensaverStyle / pinnedPreset — 1.7.1's style-only answers, still right
//        for styles (a colour / image / off answers "the default" there)
//    Rules:
//      1. A span group covering that surface and containing the display → the group's style
//         (`.style(group.style)`, nil = the default). A group covers both, the screensaver only or
//         the wallpaper only.
//      2. Else the display's own content. Since 1.8 a display's own settings ALWAYS apply when
//         it has some (`DisplaySetup.ownSettingsApply` is true for every setup this build has
//         settled; see "The 1.8 rule" below). A display with none plays the default ("Same as
//         others"). A member of a wallpaper-only span keeps its own screensaver.
//      3. Else the default (`.style(nil)`).
//      No setup for the connected set yet: the screensaver's old pin (Library.displayStyles),
//      the wallpaper's default (its pins in wallpaper.json decide, as before).
//    Editing (mirror the pins after every change — these do):
//      DisplaySetups.editDisplay(&lib, wallpaperPins:, connected:, key:, takeEffect:) { $0.screensaver = .color("#000000") }
//      DisplaySetups.edit(&lib, …) { setup in setup.setSpanning(true, order:) / setup.mode = .custom /
//        setup.span(keys, covers: .wallpaper) / setup.spans[i].covers = … / setup.music = MusicPlacement(…) }
//      DisplaySetups.setPlay(&lib, &setup, .same | .each | .picture) — dotstudio-mcp's
//        displays.mode (Settings › Displays no longer asks it): picture spans (the groups kept
//        from last time, else every display); same ends the spans (kept in spansOff) and puts
//        the desk's displays' own settings ASIDE (KnownDisplay.putAside: kept, not applied — on
//        disk still inside `own`, the fields named in `aside`; see Compatibility) so
//        every display plays the same; each ends the spans and brings put-aside settings back.
//        DisplaySetup.setPlay is the setup-only half (spans + `mode`). setSpanning = spans only.
//      DisplaySetups.takeOwn — a card pin or an assistant's display.<key>.<field>: stored on the
//        display (mode = .custom, for older builds); a display STAYS in its span.
//
//  The 1.8 rule — own settings always apply (Settings › Displays dropped "How they play"):
//    • `DisplaySetup.mode` is kept (written, read by 1.7.x and by displays.mode) but no longer
//      decides anything for a SETTLED setup (`settled`, written by this build).
//    • 1.7.x applied own settings only in mode .custom or beside a span: a setup playing Same on
//      all kept its displays' own settings DORMANT. So that what plays doesn't change on
//      upgrade, each setup is settled ONCE (Library.settleSetups, at every sync, before anything
//      else): an unsettled setup in mode .same with no span puts its displays' own settings
//      aside (KnownDisplay.putAside) — unless the display's settings are already in effect on
//      another desk (custom, spanned or settled there): settings belong to the display, and
//      there they're in use, so they now apply on this desk too. Then it's marked settled.
//      Until then (the saver reading a library the app hasn't synced) an unsettled setup keeps
//      1.7.x's rule, so nothing flips back and forth. An older build that rewrites the library
//      drops `settled`: the next sync settles that setup again (the same rule — safe to repeat).
//    • Put-aside settings are never shown (they change nothing); displays.mode custom brings
//      them back.
//
//  Compatibility (1.7.1 reads what this build writes):
//    • DisplayOverrides writes screensaverStyle / wallpaperStyle / wallpaperOn = false for a
//      style / off; a colour or an image only under the new keys `screensaver` / `wallpaper`
//      (1.7.1 plays the default there). Older data is read into the content fields.
//    • SpanGroup writes `covers` and 1.7.1's `screensaver` Bool (covers != .wallpaper): 1.7.1
//      spans a screensaver-only group on the wallpaper too (it can't say screensaver-only).
//    • 1.7.1 applies own settings only in mode .custom and never to a span member; this build
//      applies them always (rule 2). A setting made here sets mode .custom (takeOwn), so 1.7.x
//      plays it too. setPlay(.picture) no longer forces mode .same.
//    • DisplaySetup.music is new (1.7.1 shows music on every display).
//    • Put-aside settings are written inside KnownDisplay's `own` — the one place 1.7.x keeps —
//      and marked dormant by `aside` (field names), which 1.7.x drops on a rewrite. 1.7.x only
//      put them aside on Same-on-all desks, where it applies no own settings anyway, so it plays
//      the same. Back here, the marker gone, they read as own settings — of a setup whose
//      `settled` the same rewrite dropped, so the next sync settles it again and puts them aside
//      again: nothing lost, nothing flips. (1.8 pre-releases wrote them under a key of their own,
//      `putAside` — still read — which a 1.7.x rewrite dropped, settings and all.)
//    • The pins (Library.displayStyles, WallpaperSettings.displayStyles) mirror what plays as a
//      style: a surface a span covers, a colour, an image or off has no pin.
//
//  Older libraries kept the overrides per setup (DisplaySetup.custom): they're moved into the
//  per-display store when the library is read (Library.adoptSetupOverrides), the most recently
//  used customised setup's winning for a display in several.
//
//  This file holds the data model only (pure, Codable, no AppKit beyond CGGeometry). The span
//  geometry lives in SpanGeometry.swift; the UI in App/DisplaysSettings*.swift; applying it in
//  WallpaperController / the saver. Older builds ignore the new fields (Library is decoded leniently).

import CoreGraphics
import Foundation

/// A set of displays used together, and how DotStudio drives them.
struct DisplaySetup: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// The user's name for it; nil = named from its displays ("Built-in + LG HDR 4K").
    var name: String?
    /// The display keys in this setup, sorted — the setup's identity. A setup matches when
    /// exactly this set is connected (DisplaySetups.match).
    var displays: [String]
    /// The displays' names when last seen (key → name), for menus while unplugged.
    var names: [String: String] = [:]
    /// 1.7.x's Same on all / Each its own. Since 1.8 it decides nothing for a settled setup (own
    /// settings always apply); kept for older builds and dotstudio-mcp's displays.mode.
    var mode: Mode = .same
    /// This build's rule has been applied (see "The 1.8 rule" above): own settings apply whatever
    /// `mode` says. Made by this build = true; read from a file without it = false until the
    /// next sync settles it (Library.settleSetups).
    var settled = true
    /// LEGACY: per-display overrides as older builds kept them, per setup. Read only to move them
    /// into the per-display store (Library.adoptSetupOverrides); empty after that.
    var custom: [String: DisplayOverrides] = [:]
    /// Span groups (#5) playing now: the setup plays One picture while there's one.
    var spans: [SpanGroup] = []
    /// The span groups kept while the setup plays Same on all / Each its own, so switching back
    /// to One picture brings their arrangement back. nil = none.
    var spansOff: [SpanGroup]?
    /// Last time this exact set was connected (seconds since 1970), for capping old setups.
    var seen: Double?
    /// Where music shows on this desk (one display, and what the others do); nil = on every
    /// display, as before (MusicPlacement). Older builds ignore it.
    var music: MusicPlacement?

    enum Mode: String, Codable, CaseIterable {
        /// Same on every display (the default).
        case same
        /// Each display its own settings.
        case custom

        init(from decoder: Decoder) throws {
            self = Mode(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .same
        }
    }

    /// How the setup's displays play — the one question Settings › Displays asks.
    enum Play: String, CaseIterable {
        /// Every display plays the same (the default).
        case same
        /// Each display plays its own settings.
        case each
        /// One picture across two or more displays.
        case picture
    }

    /// The three-way summary older UI asks about: One picture while any span group plays (the
    /// same / each choice is kept underneath it — `mode`), else Same on all / Each its own.
    var play: Play { !spans.isEmpty ? .picture : mode == .custom ? .each : .same }

    /// The displays' own settings apply on this desk (to the surfaces no span covers). Always,
    /// for a settled setup (1.8). An unsettled one (an older build's, not synced yet) keeps 1.7.x's
    /// rule — Each its own, or while any span group plays — until Library.settleSetups.
    var ownSettingsApply: Bool { settled || mode == .custom || !spans.isEmpty }

    init(id: UUID = UUID(), name: String? = nil, displays: [String], names: [String: String] = [:], mode: Mode = .same,
         spans: [SpanGroup] = [], seen: Double? = nil) {
        self.id = id
        self.name = name
        self.displays = displays
        self.names = names
        self.mode = mode
        self.spans = spans
        self.seen = seen
    }

    private enum CodingKeys: String, CodingKey { case id, name, displays, names, mode, settled, custom, spans, spansOff, seen, music }

    // Lenient: a missing field is its default; a group that won't decode never costs the setup.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        displays = try c.decode([String].self, forKey: .displays)
        names = (try? c.decodeIfPresent([String: String].self, forKey: .names)) ?? [:]
        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .same
        settled = (try? c.decodeIfPresent(Bool.self, forKey: .settled)) ?? false
        custom = (try? c.decodeIfPresent([String: DisplayOverrides].self, forKey: .custom)) ?? [:]
        spans = (try? c.decodeIfPresent([SpanGroup].self, forKey: .spans)) ?? []
        spansOff = (try? c.decodeIfPresent([SpanGroup].self, forKey: .spansOff)) ?? nil
        seen = (try? c.decodeIfPresent(Double.self, forKey: .seen)) ?? nil
        music = (try? c.decodeIfPresent(MusicPlacement.self, forKey: .music)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(displays, forKey: .displays)
        try c.encode(names, forKey: .names)
        try c.encode(mode, forKey: .mode)
        if settled { try c.encode(true, forKey: .settled) }
        if !custom.isEmpty { try c.encode(custom, forKey: .custom) }
        try c.encode(spans, forKey: .spans)
        if let off = spansOff, !off.isEmpty { try c.encode(off, forKey: .spansOff) }
        try c.encodeIfPresent(seen, forKey: .seen)
        if let music, !music.isDefault { try c.encode(music, forKey: .music) }
    }

    /// The span group a display belongs to, if any (whatever it covers).
    func span(containing key: String) -> SpanGroup? {
        spans.first { $0.members.contains { $0.key == key } }
    }

    /// The span group that draws `surface` on a display, if any (a group covering only the other
    /// surface leaves this one to the display's own settings).
    func span(containing key: String, on surface: DisplaySurface) -> SpanGroup? {
        spans.first { $0.covers(surface) && $0.members.contains { $0.key == key } }
    }

    /// A display's state in this setup, given its own settings (Library.ownSettings): spanned
    /// (in a group, whatever it covers), custom (settings of its own in effect), or default.
    func state(of key: String, own: DisplayOverrides) -> DisplayState {
        if let g = span(containing: key) { return .spanned(g.id) }
        if ownSettingsApply, !own.isEmpty { return .custom }
        return .default
    }
}

enum DisplayState: Equatable {
    case `default`
    case custom
    case spanned(UUID)
}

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

/// The two things DotStudio draws on a display.
enum DisplaySurface: String, Codable, CaseIterable {
    case screensaver
    case wallpaper
}

/// What one surface (screensaver or wallpaper) shows on one display.
///
/// JSON (library.json and dotstudio-mcp's display.<key>.screensaver / .wallpaper, the same):
///   {"style": "<style id>"}   a style            {"style": null}  the default (what the others play)
///   {"color": "#112233"}      a solid colour (sRGB, lower-case on the way out)
///   {"image": "<file>", "fill": "fill"|"fit"|"stretch"}     a file in <store>/media/
///   {"builtIn": "<photo>", "fill": …}                        a built-in photo ("01-calahonda-cliff.jpg")
///   "off"                                                    nothing (screensaver: black; wallpaper: none)
/// Anything else doesn't decode (DisplayOverrides then ignores the field).
enum DisplayContent: Equatable, Hashable {
    /// A style; nil = the default (the lineup / the wallpaper's shared pick).
    case style(UUID?)
    /// A solid colour, "#rrggbb".
    case color(String)
    /// A still picture.
    case image(DisplayImage)
    /// Nothing.
    case off

    /// 1.7.1 can say it on that surface: a style; off only for the wallpaper (wallpaperOn).
    func isLegacy(on surface: DisplaySurface) -> Bool {
        switch self {
        case .style: return true
        case .off: return surface == .wallpaper
        case .color, .image: return false
        }
    }

    /// The style it names, if any.
    var styleID: UUID? { if case .style(let id) = self { return id }; return nil }

    /// "#RRGGBB" / "#rrggbb" → "#rrggbb"; nil for anything else.
    static func normalizedHex(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.count == 7, t.first == "#", t.dropFirst().allSatisfy({ $0.isHexDigit }) else { return nil }
        return t
    }

    /// A colour's components, 0…1 sRGB (nil when it isn't a colour).
    var rgb: (r: Double, g: Double, b: Double)? {
        guard case .color(let hex) = self, let h = Self.normalizedHex(hex), let v = UInt32(h.dropFirst(), radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

/// A still picture on one display: a file the user picked (copied into <store>/media/, which the
/// sandboxed saver can read) or one of the built-in photos (their file names, as the saver
/// bundles them: CollectionSource.builtInPhotoURLs).
struct DisplayImage: Equatable, Hashable {
    /// The file's name in media/, or the built-in photo's file name.
    var file: String
    var builtIn: Bool = false
    /// How it fills the display (the span's fill / fit / stretch).
    var fill: SpanGroup.Fill = .fill

    init(file: String, builtIn: Bool = false, fill: SpanGroup.Fill = .fill) {
        self.file = file
        self.builtIn = builtIn
        self.fill = fill
    }

    /// A bare file name (no folders, not hidden): never reaches outside media/.
    static func isSafeName(_ f: String) -> Bool {
        !f.isEmpty && f.count <= 255 && !f.contains("/") && !f.contains("\\") && !f.hasPrefix(".") && !f.contains("\0")
    }

    /// The built-in photos' names (empty where the bundle can't be found).
    static func builtInNames() -> [String] { CollectionSource.builtInPhotoURLs().map(\.lastPathComponent) }

    /// A built-in photo named by its file name or its stem ("01-calahonda-cliff"), as stored.
    static func builtInName(_ s: String, among names: [String] = builtInNames()) -> String? {
        names.first { $0 == s } ?? names.first { ($0 as NSString).deletingPathExtension == s }
    }

    /// Where to read it: <store>/media/<file>, or the bundled photo. nil = a built-in photo this
    /// build doesn't carry (or an unsafe name). A missing media file still answers (the caller
    /// checks; never pruned).
    func url(mediaDir: URL) -> URL? {
        guard Self.isSafeName(file) else { return nil }
        if builtIn { return CollectionSource.builtInPhotoURLs().first { $0.lastPathComponent == file } }
        return mediaDir.appendingPathComponent(file)
    }

    func url(in store: SharedStore) -> URL? { url(mediaDir: store.mediaDir) }
}

extension DisplayContent: Codable {
    private enum Keys: String, CodingKey { case style, color, image, builtIn, fill }

    init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            guard s == "off" else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown content \(s)"))
            }
            self = .off
            return
        }
        let c = try decoder.container(keyedBy: Keys.self)
        if c.contains(.style) {
            if (try? c.decodeNil(forKey: .style)) == true { self = .style(nil); return }
            self = .style(try c.decode(UUID.self, forKey: .style))
            return
        }
        if c.contains(.color) {
            guard let hex = Self.normalizedHex(try c.decode(String.self, forKey: .color)) else {
                throw DecodingError.dataCorruptedError(forKey: .color, in: c, debugDescription: "not #rrggbb")
            }
            self = .color(hex)
            return
        }
        let fill = (try? c.decode(String.self, forKey: .fill)).flatMap(SpanGroup.Fill.init(rawValue:)) ?? .fill
        for (key, builtIn) in [(Keys.image, false), (Keys.builtIn, true)] where c.contains(key) {
            let f = try c.decode(String.self, forKey: key)
            guard DisplayImage.isSafeName(f) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not a file name")
            }
            self = .image(DisplayImage(file: f, builtIn: builtIn, fill: fill))
            return
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown content"))
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .off:
            var c = encoder.singleValueContainer()
            try c.encode("off")
        case .style(let id):
            var c = encoder.container(keyedBy: Keys.self)
            if let id { try c.encode(id, forKey: .style) } else { try c.encodeNil(forKey: .style) }
        case .color(let hex):
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(Self.normalizedHex(hex) ?? hex, forKey: .color)
        case .image(let i):
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(i.file, forKey: i.builtIn ? .builtIn : .image)
            try c.encode(i.fill.rawValue, forKey: .fill)
        }
    }
}

/// A display DotStudio has seen (#7), and its own settings: they belong to the display and come
/// back on any desk it's plugged into (in effect where that desk plays Each its own).
struct KnownDisplay: Codable, Equatable, Identifiable {
    /// DisplayIdentity.key.
    var key: String
    /// Its name when last seen (NSScreen.localizedName, numbered like the roster's).
    var name: String?
    /// The Mac's own panel (nil in older data: told from the name).
    var builtIn: Bool?
    /// Its own settings; empty = it plays the default everywhere.
    var own = DisplayOverrides()
    /// Own settings put aside (kept, not applied): 1.7.x's dormant settings on a desk that played
    /// Same on all (Library.settleSetups), or displays.mode same. displays.mode custom brings
    /// them back (Library.bringBack). nil = none.
    /// Written INSIDE `own` (which every build keeps), with the fields that are aside named in
    /// `aside` (which 1.7.x drops when it rewrites the library): a downgrade round trip never
    /// loses them. 1.7.x plays a Same-on-all desk without own settings anyway; back here, a lost
    /// `aside` reads them as own settings of a setup that lost `settled` too, so the next sync
    /// settles it again and puts them back aside (settleSetups — the same rule, what plays
    /// unchanged).
    var putAside: DisplayOverrides?
    /// When it was last seen connected (seconds since 1970).
    var seen: Double?

    var id: String { key }
    var isBuiltIn: Bool { builtIn ?? (name?.hasPrefix("Built-in") ?? false) }

    init(key: String, name: String?, builtIn: Bool? = nil, own: DisplayOverrides = DisplayOverrides(), seen: Double? = nil) {
        self.key = key
        self.name = name
        self.builtIn = builtIn
        self.own = own
        self.seen = seen
    }

    /// (`putAside`: written only by pre-release 1.8 builds — read, never written.)
    private enum CodingKeys: String, CodingKey { case key, name, builtIn, own, aside, putAside, seen }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        builtIn = (try? c.decodeIfPresent(Bool.self, forKey: .builtIn)) ?? nil
        let stored = (try? c.decodeIfPresent(DisplayOverrides.self, forKey: .own)) ?? DisplayOverrides()
        let aside = Set((try? c.decodeIfPresent([String].self, forKey: .aside)) ?? [])
        own = stored.without(aside)
        var away = stored.only(aside)
        if let old = (try? c.decodeIfPresent(DisplayOverrides.self, forKey: .putAside)) ?? nil { away = away.filling(from: old) }
        putAside = away.without(Set(own.fieldsSet)).nilIfEmpty
        seen = (try? c.decodeIfPresent(Double.self, forKey: .seen)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encodeIfPresent(name, forKey: .name)
        if let builtIn { try c.encode(builtIn, forKey: .builtIn) }
        // Own and put-aside settings together (a field set in both: own's — bringBack keeps it).
        let away = (putAside ?? DisplayOverrides()).without(Set(own.fieldsSet))
        let stored = own.filling(from: away)
        if !stored.isEmpty { try c.encode(stored, forKey: .own) }
        if !away.isEmpty { try c.encode(away.fieldsSet, forKey: .aside) }
        try c.encodeIfPresent(seen, forKey: .seen)
    }

    /// A setting made while others are aside: the aside one for that field is superseded
    /// (bringBack would keep the new one anyway) — so it reads back exactly as written.
    mutating func dropSupersededAside() {
        guard let a = putAside else { return }
        putAside = a.without(Set(own.fieldsSet)).nilIfEmpty
    }
}

/// One picture across several displays (#5). Geometry is physical (millimetres on the desk),
/// not pixels: two 27" monitors, one 4K and one 1080p, show the picture at the same size.
struct SpanGroup: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// The displays in the group, with their hand-tuned placement.
    var members: [SpanMember]
    /// The style spanned across the group; nil = what the setup plays by default.
    var style: UUID?
    /// The gap the frames hide between neighbouring panels, in mm: the picture continues behind
    /// the bezels instead of jumping at the seam.
    var bezelMM: Double = 0
    /// How the style fills the combined canvas when its aspect differs.
    var fill: Fill = .fill
    /// The surfaces the group spans: both (the default), the screensaver only, or the live
    /// wallpaper only. A member's own settings apply to the surface the group doesn't cover.
    /// Written as `covers`, and as 1.7.1's `screensaver` Bool (covers != .wallpaper) — 1.7.1
    /// can't span the screensaver alone: it spans both there.
    var covers: Covers = .both
    /// The member that carries music's foreground (Full Screen's artwork and type, Compact's card
    /// in the centre) and where Full Screen's backdrop is strongest (it fades across the others).
    /// nil = macOS's main display if it's in the group, else the largest member
    /// (SpanGeometry.musicKey). Added for #5's music decisions; optional, so older files decode.
    var musicDisplay: String?

    enum Fill: String, Codable, CaseIterable {
        /// Cover the whole canvas (crop the overflow).
        case fill
        /// Fit inside it (letterbox in the style's field).
        case fit
        /// Stretch to it.
        case stretch
    }

    enum Covers: String, Codable, CaseIterable {
        case both
        case screensaver
        case wallpaper
    }

    init(id: UUID = UUID(), members: [SpanMember], style: UUID? = nil, bezelMM: Double = 0, fill: Fill = .fill,
         covers: Covers = .both, musicDisplay: String? = nil) {
        self.id = id
        self.members = members
        self.style = style
        self.bezelMM = bezelMM
        self.fill = fill
        self.covers = covers
        self.musicDisplay = musicDisplay
    }

    /// The group spans this surface.
    func covers(_ surface: DisplaySurface) -> Bool {
        covers == .both || covers.rawValue == surface.rawValue
    }

    /// 1.7.1's switch, "also span the screensaver": covers != .wallpaper. Setting true from
    /// wallpaper-only spans both; false spans the wallpaper only. The saver's check
    /// (`group.screensaver`) keeps meaning "this group draws the screensaver".
    var screensaver: Bool {
        get { covers != .wallpaper }
        set {
            if newValue { if covers == .wallpaper { covers = .both } } else { covers = .wallpaper }
        }
    }

    private enum CodingKeys: String, CodingKey { case id, members, style, bezelMM, fill, covers, screensaver, musicDisplay }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(members, forKey: .members)
        try c.encodeIfPresent(style, forKey: .style)
        try c.encode(bezelMM, forKey: .bezelMM)
        try c.encode(fill, forKey: .fill)
        try c.encode(covers, forKey: .covers)
        try c.encode(screensaver, forKey: .screensaver)
        try c.encodeIfPresent(musicDisplay, forKey: .musicDisplay)
    }
}

/// A display's place in a span group, on the desk, in millimetres.
struct SpanMember: Codable, Equatable {
    /// DisplayIdentity.key.
    var key: String
    /// Its name when added, for the UI while unplugged (and to find it again under a new key).
    var name: String?
    /// Top-left corner of the panel's active area on the desk canvas (mm; y grows downward).
    /// nil = derived from the macOS arrangement and the panel's physical size (SpanGeometry).
    var originMM: CGPoint?
    /// The panel's active area (mm). nil = from EDID (CGDisplayScreenSize), or an estimate when
    /// that's missing or wrong — the user can correct it.
    var sizeMM: CGSize?
    /// Rotation as macOS reports it (0, 90, 180, 270).
    var rotation: Int = 0
}

// Lenient decoding (in extensions, so the memberwise initialisers stay): a missing field is its
// default, so a group written by hand or by another build never drops out of the setup.
extension SpanGroup {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        members = try c.decode([SpanMember].self, forKey: .members)
        style = (try? c.decodeIfPresent(UUID.self, forKey: .style)) ?? nil
        bezelMM = (try? c.decode(Double.self, forKey: .bezelMM)) ?? 0
        fill = (try? c.decode(String.self, forKey: .fill)).flatMap(Fill.init(rawValue:)) ?? .fill
        if let v = (try? c.decode(String.self, forKey: .covers)).flatMap(Covers.init(rawValue:)) {
            covers = v
        } else {
            covers = (try? c.decode(Bool.self, forKey: .screensaver)) == false ? .wallpaper : .both
        }
        musicDisplay = (try? c.decodeIfPresent(String.self, forKey: .musicDisplay)) ?? nil
    }
}

extension SpanMember {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        originMM = (try? c.decodeIfPresent(CGPoint.self, forKey: .originMM)) ?? nil
        sizeMM = (try? c.decodeIfPresent(CGSize.self, forKey: .sizeMM)) ?? nil
        rotation = (try? c.decode(Int.self, forKey: .rotation)) ?? 0
    }
}

extension Library {
    /// The setup for exactly this set of connected display keys, if one was saved.
    func displaySetup(for connected: [String]) -> DisplaySetup? {
        let set = connected.sorted()
        return (displaySetups ?? []).first { $0.displays == set }
    }
}

// MARK: - The per-display store

extension Library {
    /// Displays remembered (the most recently seen kept; connected ones always).
    static let keepKnownDisplays = 48

    /// A remembered display.
    func knownDisplay(_ key: String) -> KnownDisplay? { knownDisplays?.first { $0.key == key } }

    /// A display's own settings (empty: it plays the default), whatever desk it's on.
    func ownSettings(_ key: String) -> DisplayOverrides { knownDisplay(key)?.own ?? DisplayOverrides() }

    /// Change a display's own settings; remembered if it wasn't (`name`, when given, refreshes its
    /// name). Returns whether anything changed.
    @discardableResult
    mutating func updateOwnSettings(_ key: String, name: String? = nil, _ change: (inout DisplayOverrides) -> Void) -> Bool {
        var list = knownDisplays ?? []
        if !list.contains(where: { $0.key == key }) { list.append(KnownDisplay(key: key, name: name)) }
        guard let i = list.firstIndex(where: { $0.key == key }) else { return false }
        change(&list[i].own)
        list[i].dropSupersededAside()
        if let name, list[i].name != name { list[i].name = name }
        guard list != (knownDisplays ?? []) else { return false }
        knownDisplays = list
        return true
    }

    /// Forget a remembered display: its own settings go (a display that's connected is
    /// remembered again on the next sync, with none).
    mutating func forgetDisplay(_ key: String) {
        guard var list = knownDisplays else { return }
        list.removeAll { $0.key == key }
        knownDisplays = list.isEmpty ? nil : list
    }

    /// The display's own settings in effect in `setup` (empty = it plays the default):
    ///   • none unless the setup applies own settings (`DisplaySetup.ownSettingsApply`: it plays
    ///     Each its own, or a span group plays) and the display is one of its displays;
    ///   • a surface a span group covers on this display is the group's: its content is left
    ///     out, and asking for that `surface` answers empty (the span decides everything there);
    ///   • `surface` nil = both: empty only when a group covers both.
    func effectiveOverrides(_ key: String, in setup: DisplaySetup, surface: DisplaySurface? = nil) -> DisplayOverrides {
        guard setup.ownSettingsApply, setup.displays.contains(key) else { return DisplayOverrides() }
        let ss = setup.span(containing: key, on: .screensaver) != nil
        let wp = setup.span(containing: key, on: .wallpaper) != nil
        switch surface {
        case .screensaver?: if ss { return DisplayOverrides() }
        case .wallpaper?: if wp { return DisplayOverrides() }
        case nil: if ss && wp { return DisplayOverrides() }
        }
        var o = ownSettings(key)
        if ss { o.screensaver = nil }
        if wp { o.wallpaper = nil }
        return o
    }

    /// The same for the setup of the connected set (none = the default).
    func effectiveOverrides(display key: String, connected: [String], surface: DisplaySurface? = nil) -> DisplayOverrides {
        guard let s = displaySetup(for: connected) else { return DisplayOverrides() }
        return effectiveOverrides(key, in: s, surface: surface)
    }

    /// A display's state in `setup` (default / custom / spanned).
    func displayState(_ key: String, in setup: DisplaySetup) -> DisplayState {
        setup.state(of: key, own: ownSettings(key))
    }

    /// Move per-setup overrides (older builds: DisplaySetup.custom) into the per-display store,
    /// and remember every display a setup names. For a display customised in several setups, the
    /// most recently used setup that played Each its own wins, then the most recent one; a
    /// display that already has settings of its own keeps them. Pure; run when the library is
    /// read and before every sync. Returns whether anything changed.
    @discardableResult
    mutating func adoptSetupOverrides() -> Bool {
        guard var setups = displaySetups, !setups.isEmpty else { return false }
        let seeding = knownDisplays == nil
        guard seeding || setups.contains(where: { !$0.custom.isEmpty }) else { return false }
        var list = knownDisplays ?? []
        var index = Dictionary(list.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
        let order = setups.indices.sorted { a, b in
            let ka = (setups[a].mode == .custom ? 1 : 0, setups[a].seen ?? 0)
            let kb = (setups[b].mode == .custom ? 1 : 0, setups[b].seen ?? 0)
            return ka > kb
        }
        var taken = Set(list.filter { !$0.own.isEmpty }.map(\.key))
        for i in order {
            for (k, o) in setups[i].custom.sorted(by: { $0.key < $1.key }) where !o.isEmpty && !taken.contains(k) {
                if let j = index[k] {
                    list[j].own = o
                    list[j].dropSupersededAside()
                } else {
                    list.append(KnownDisplay(key: k, name: setups[i].names[k], own: o, seen: setups[i].seen))
                    index[k] = list.count - 1
                }
                taken.insert(k)
            }
            setups[i].custom = [:]
        }
        // Every display a setup names, with its name from the most recently used one.
        for i in setups.indices.sorted(by: { (setups[$0].seen ?? 0) > (setups[$1].seen ?? 0) }) {
            for k in setups[i].displays {
                if let j = index[k] {
                    if list[j].name == nil { list[j].name = setups[i].names[k] }
                    if (list[j].seen ?? 0) < (setups[i].seen ?? 0) { list[j].seen = setups[i].seen }
                } else {
                    list.append(KnownDisplay(key: k, name: setups[i].names[k], seen: setups[i].seen))
                    index[k] = list.count - 1
                }
            }
        }
        displaySetups = setups
        knownDisplays = list.isEmpty ? nil : list
        return true
    }

    /// The 1.8 rule, once per setup (see the file comment): every unsettled setup is settled; one
    /// that played Same on all (mode .same, no span) first puts its displays' dormant own settings
    /// aside — except a display whose settings are in effect on another desk (settled, custom or
    /// spanned there), which keeps them (they now apply here too). Pure; run at every sync,
    /// before anything else. Returns whether anything changed.
    @discardableResult
    mutating func settleSetups() -> Bool {
        guard var setups = displaySetups, setups.contains(where: { !$0.settled }) else { return false }
        let inEffect = Set(setups.filter { $0.ownSettingsApply }.flatMap(\.displays))
        var aside: [String] = []
        for i in setups.indices where !setups[i].settled {
            if setups[i].mode == .same && setups[i].spans.isEmpty {
                aside += setups[i].displays.filter { !inEffect.contains($0) && !ownSettings($0).isEmpty }
            }
            setups[i].settled = true
        }
        displaySetups = setups
        putAside(aside)
        return true
    }

    /// Put these displays' own settings aside (kept on the display, not applied: they play the
    /// default). Settings already put aside are kept under the newer ones.
    mutating func putAside(_ keys: [String]) {
        guard var list = knownDisplays else { return }
        for i in list.indices where keys.contains(list[i].key) && !list[i].own.isEmpty {
            list[i].putAside = list[i].own.filling(from: list[i].putAside ?? DisplayOverrides())
            list[i].own = DisplayOverrides()
        }
        if list != knownDisplays { knownDisplays = list }
    }

    /// Bring these displays' put-aside settings back (a setting made since wins).
    mutating func bringBack(_ keys: [String]) {
        guard var list = knownDisplays else { return }
        for i in list.indices where keys.contains(list[i].key) {
            guard let back = list[i].putAside else { continue }
            list[i].own = list[i].own.filling(from: back)
            list[i].putAside = nil
        }
        if list != knownDisplays { knownDisplays = list }
    }

    /// How a setup plays, as displays.mode says it: a picture while a span group plays; custom
    /// while a display of it has settings of its own in effect; else same.
    func play(of setup: DisplaySetup) -> DisplaySetup.Play {
        if !setup.spans.isEmpty { return .picture }
        if setup.ownSettingsApply, setup.displays.contains(where: { !ownSettings($0).isEmpty }) { return .each }
        return .same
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

// MARK: - When a display connects (issue #7)

/// What DotStudio does when a display it hasn't seen connects, and which displays still wait for
/// an answer. Stored in library.json (Library.displayPrefs) so dotstudio-mcp reads and sets it too.
struct DisplayPrefs: Codable, Equatable {
    enum NewDisplay: String, Codable, CaseIterable {
        /// A quiet card: "<Name> connected. DotStudio isn't its screensaver yet." (the default).
        case ask
        /// The new display plays what the others play; no card.
        case same
        /// Nothing at all.
        case nothing

        init(from decoder: Decoder) throws {
            self = NewDisplay(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .ask
        }
    }

    var newDisplay: NewDisplay = .ask
    /// New displays waiting for the card's answer (key → name).
    var pending: [String: String] = [:]
    /// Displays the user said "Not now" to: never asked again.
    var notNow: [String] = []

    init() {}

    private enum CodingKeys: String, CodingKey { case newDisplay, pending, notNow }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        newDisplay = (try? c.decode(NewDisplay.self, forKey: .newDisplay)) ?? .ask
        pending = (try? c.decode([String: String].self, forKey: .pending)) ?? [:]
        notNow = (try? c.decode([String].self, forKey: .notNow)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if newDisplay != .ask { try c.encode(newDisplay, forKey: .newDisplay) }
        if !pending.isEmpty { try c.encode(pending, forKey: .pending) }
        if !notNow.isEmpty { try c.encode(notNow, forKey: .notNow) }
    }

    /// Displays remembered as "Not now" (the most recent kept).
    static let keepNotNow = 32

    /// Answer the card for one display: it no longer waits; "Not now" is remembered.
    mutating func answer(_ key: String, notNow later: Bool) {
        pending[key] = nil
        if later, !notNow.contains(key) {
            notNow.append(key)
            if notNow.count > Self.keepNotNow { notNow.removeFirst(notNow.count - Self.keepNotNow) }
        }
    }
}

extension Library {
    var displayPrefsOrDefault: DisplayPrefs { displayPrefs ?? DisplayPrefs() }

    mutating func updateDisplayPrefs(_ change: (inout DisplayPrefs) -> Void) {
        var p = displayPrefsOrDefault
        change(&p)
        displayPrefs = p == DisplayPrefs() ? nil : p
    }
}

// MARK: - Pure helpers (state changes; unit-tested by tools/displays-selftest)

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

extension DisplaySetup {
    /// The name shown when the user hasn't given one: "Built-in + LG HDR 4K", "LG HDR 4K only".
    var autoName: String {
        let list = displays.map { names[$0] ?? "Display" }
            .map { $0.hasPrefix("Built-in") ? "Built-in" : $0 }
            .sorted { a, b in
                if (a == "Built-in") != (b == "Built-in") { return a == "Built-in" }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
        switch list.count {
        case 0: return "No displays"
        case 1: return "\(list[0]) only"
        default: return list.joined(separator: " + ")
        }
    }

    /// The user's name, else the automatic one.
    var title: String { (name?.isEmpty == false ? name : nil) ?? autoName }

    /// Switch how the setup's displays play (the three-way question): One picture spans
    /// (`setSpanning(true)`) and leaves `mode` as it was — the same / each choice stays underneath
    /// for when the picture ends, and while it plays every display's own settings apply to what
    /// no span covers (`ownSettingsApply`). Same on all / Each its own keep the playing groups
    /// for later (`setSpanning(false)`) and set `mode`.
    mutating func setPlay(_ p: Play, order: [String]) {
        switch p {
        case .picture:
            setSpanning(true, order: order)
        case .same, .each:
            setSpanning(false, order: order)
            mode = p == .each ? .custom : .same
        }
    }

    /// Span groups on or off, `mode` untouched. On brings back the groups kept from last time
    /// (`spansOff`, trimmed to this setup's displays), else spans every display in `order` (the
    /// connected displays, roster order; needs two — fewer: nothing changes). Off keeps the
    /// playing groups in `spansOff` for later.
    mutating func setSpanning(_ on: Bool, order: [String]) {
        if on {
            guard spans.isEmpty else { return }
            var back: [SpanGroup] = []
            for var g in spansOff ?? [] {
                g.members.removeAll { m in !displays.contains(m.key) || back.contains { $0.members.contains { $0.key == m.key } } }
                if let m = g.musicDisplay, !g.members.contains(where: { $0.key == m }) { g.musicDisplay = nil }
                if g.members.count >= 2 { back.append(g) }
            }
            if back.isEmpty {
                var keys: [String] = []
                for k in order where displays.contains(k) && !keys.contains(k) { keys.append(k) }
                for k in displays where !keys.contains(k) { keys.append(k) }
                guard keys.count >= 2 else { return }
                back = [SpanGroup(members: keys.map { SpanMember(key: $0, name: names[$0]) })]
            }
            spans = back
            spansOff = nil
        } else if !spans.isEmpty {
            spansOff = spans
            spans = []
        }
    }

    /// Take a display out of its span group (its own settings stay with it). A group left with
    /// fewer than two displays dissolves.
    mutating func removeFromSpan(_ key: String) {
        for i in spans.indices.reversed() {
            spans[i].members.removeAll { $0.key == key }
            if spans[i].musicDisplay == key { spans[i].musicDisplay = nil }
            if spans[i].members.count < 2 { spans.remove(at: i) }
        }
    }

    /// Link displays into one span group (#5): each leaves any other group. Returns the group's
    /// id, or nil for fewer than two displays of this setup.
    @discardableResult
    mutating func span(_ keys: [String], style: UUID? = nil, covers: SpanGroup.Covers = .both) -> UUID? {
        var members: [String] = []
        for k in keys where displays.contains(k) && !members.contains(k) { members.append(k) }
        guard members.count >= 2 else { return nil }
        for k in members { removeFromSpan(k) }
        let g = SpanGroup(members: members.map { SpanMember(key: $0, name: names[$0]) }, style: style, covers: covers)
        spans.append(g)
        return g.id
    }

    /// Put a display in a state: default (out of any span), custom (out of any span; the setup
    /// plays Each its own), spanned (joins that group).
    mutating func setState(_ key: String, _ state: DisplayState) {
        switch state {
        case .default:
            removeFromSpan(key)
        case .custom:
            removeFromSpan(key)
            mode = .custom
        case .spanned(let id):
            guard let i = spans.firstIndex(where: { $0.id == id }),
                  !spans[i].members.contains(where: { $0.key == key }), displays.contains(key) else { return }
            let gid = spans[i].id
            for j in spans.indices where spans[j].id != gid {
                spans[j].members.removeAll { $0.key == key }
                if spans[j].musicDisplay == key { spans[j].musicDisplay = nil }
            }
            if let i = spans.firstIndex(where: { $0.id == gid }) {
                spans[i].members.append(SpanMember(key: key, name: names[key]))
            }
            spans.removeAll { $0.members.count < 2 }
        }
    }

    /// A display back under a new key (a new UUID): renamed everywhere in the setup.
    mutating func rekey(_ map: [String: String]) {
        guard !map.isEmpty else { return }
        func k(_ s: String) -> String { map[s] ?? s }
        displays = displays.map(k).sorted()
        names = Dictionary(names.map { (k($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        custom = Dictionary(custom.map { (k($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        func rekeyGroups(_ gs: inout [SpanGroup]) {
            for i in gs.indices {
                for j in gs[i].members.indices { gs[i].members[j].key = k(gs[i].members[j].key) }
                if let m = gs[i].musicDisplay { gs[i].musicDisplay = k(m) }
            }
        }
        rekeyGroups(&spans)
        if var off = spansOff { rekeyGroups(&off); spansOff = off }
        if case .one(let key?)? = music?.target { music?.target = .one(k(key)) }
    }
}

/// Matching, creating, migrating and mirroring setups — pure, so the app, dotstudio-mcp and the
/// self-tests decide the same way.
enum DisplaySetups {
    /// Setups kept (the current one always, then the most recently used).
    static let keep = 16

    /// A connected display: its key (DisplayIdentity.key) and name.
    struct Connected: Equatable {
        var key: String
        var name: String
        var builtIn: Bool = false
        init(_ key: String, _ name: String, builtIn: Bool = false) {
            self.key = key
            self.name = name
            self.builtIn = builtIn
        }
    }

    /// Who wins when the legacy pins (Library.displayStyles, WallpaperSettings.displayStyles)
    /// and the current setup disagree.
    enum Precedence {
        /// The setup when the set of displays just changed (a desk restored); otherwise the pins
        /// (a card's Displays menu, an assistant, an older build).
        case auto
        /// The setup (an edit made on it: Settings › Displays, update_settings).
        case setup
        /// The pins (an edit made on them: LibraryOps).
        case pins
    }

    struct Report: Equatable {
        /// The current setup's id (nil: no displays).
        var current: UUID?
        /// A setup was made for this set of displays now.
        var created = false
        /// The set of displays differs from the one used last.
        var switched = false
        /// The first run: today's pins became the displays' own settings.
        var migrated = false
        /// Per-setup overrides of an older build moved to the displays (adoptSetupOverrides).
        var adopted = false
        /// Setups of an older build settled to the 1.8 rule (settleSetups).
        var settled = false
        /// Displays never seen in any setup before (never on the first run).
        var newDisplays: [String] = []
        /// Anything in the library or the wallpaper pins changed.
        var changed = false
    }

    /// dotstudio-mcp's displays.mode (see the file comment): picture spans; same ends the spans
    /// and puts the desk's displays' own settings aside, so every display plays the same; each
    /// ends the spans and brings put-aside settings back. `mode` follows (older builds read it).
    static func setPlay(_ lib: inout Library, _ setup: inout DisplaySetup, _ p: DisplaySetup.Play, order: [String]) {
        setup.setPlay(p, order: order)
        switch p {
        case .same: lib.putAside(setup.displays)
        case .each: lib.bringBack(setup.displays)
        case .picture: break
        }
    }

    /// The setup used most recently.
    static func mostRecent(_ setups: [DisplaySetup]) -> DisplaySetup? {
        setups.max { ($0.seen ?? 0) < ($1.seen ?? 0) }
    }

    /// A saved setup for `connected` whose differing displays are the same displays under new
    /// keys (some displays get a new UUID each session): matched by name, one-to-one and
    /// unambiguous. Its index and the key map (old → new); the most recently used wins.
    static func rekeyMatch(_ setups: [DisplaySetup], connected: [Connected]) -> (index: Int, map: [String: String])? {
        let keys = Set(connected.map(\.key))
        var best: (index: Int, map: [String: String], seen: Double)?
        for (i, s) in setups.enumerated() where s.displays.count == keys.count {
            let missing = s.displays.filter { !keys.contains($0) }
            let extra = connected.filter { !s.displays.contains($0.key) }
            guard !missing.isEmpty, missing.count == extra.count else { continue }
            var map: [String: String] = [:]
            var ok = true
            for e in extra {
                let byName = missing.filter { s.names[$0] == e.name }
                guard byName.count == 1, extra.filter({ $0.name == e.name }).count == 1 else { ok = false; break }
                map[byName[0]] = e.key
            }
            guard ok, Set(map.values).count == map.count else { continue }
            if best == nil || (s.seen ?? 0) > best!.seen { best = (i, map, s.seen ?? 0) }
        }
        return best.map { ($0.index, $0.map) }
    }

    /// Remembered displays under a key that isn't connected whose name a connected, unremembered
    /// display carries — one-to-one both ways (two same-named displays are never guessed): the
    /// same display back under a new UUID. Old key → new key.
    static func knownRekey(_ known: [KnownDisplay], connected: [Connected]) -> [String: String] {
        let keys = Set(connected.map(\.key))
        let have = Set(known.map(\.key))
        var map: [String: String] = [:]
        for d in connected where !have.contains(d.key) {
            guard connected.filter({ $0.name == d.name }).count == 1 else { continue }
            let c = known.filter { !keys.contains($0.key) && $0.name == d.name }
            guard c.count == 1, map[c[0].key] == nil else { continue }
            map[c[0].key] = d.key
        }
        return map
    }

    /// Bring the library's setups in line with the connected displays, and the legacy pins in
    /// line with the current setup:
    ///   0. older per-setup overrides moved to the displays (adoptSetupOverrides); the connected
    ///      displays remembered (a remembered one back under a new UUID re-keyed by name);
    ///   1. the setup for exactly this set (or the same displays under new UUIDs, matched by
    ///      name) — else a new one: on the first run (no setups yet) today's pins become the
    ///      displays' own settings (the migration); later it grows from the setup it came out of
    ///      (its spans, trimmed to the displays still here); it plays Each its own when that one
    ///      did or when one of its displays has settings of its own;
    ///   2. pins that changed since they were mirrored are taken in (`precedence`);
    ///   3. names refreshed, `seen` stamped (on a switch, else at most hourly), old setups and
    ///      remembered displays capped;
    ///   4. the connected displays' pins become the setup's styles again (older builds and
    ///      everything that reads pins see the same thing); disconnected displays' pins stay.
    /// `previous`: the set used last (nil = the most recently seen setup's). Pure.
    @discardableResult
    static func sync(_ lib: inout Library, wallpaperPins: inout [String: DisplayPin], connected: [Connected],
                     previous: [String]? = nil, precedence: Precedence = .auto, now: Date = Date()) -> Report {
        var report = Report()
        guard !connected.isEmpty else { return report }
        // (Only these fields change here: comparing them, not the whole library, keeps a sync
        // after every library save cheap.)
        let before = (lib.displaySetups, lib.displayStyles, lib.displayPrefs, lib.knownDisplays), wallBefore = wallpaperPins
        let t = now.timeIntervalSince1970
        let keys = connected.map(\.key).sorted()
        let firstRun = lib.displaySetups == nil
        report.adopted = lib.adoptSetupOverrides() && before.0?.contains(where: { !$0.custom.isEmpty }) == true
        // The 1.8 rule, once per setup: a desk that played Same on all keeps playing the same.
        report.settled = lib.settleSetups()

        // 0. The connected displays remembered (re-keyed by name when back under a new UUID).
        var known = lib.knownDisplays ?? []
        let knownMap = knownRekey(known, connected: connected)
        for i in known.indices { if let n = knownMap[known[i].key] { known[i].key = n } }
        let wasKnown = Set(known.map(\.key))
        for d in connected {
            if let i = known.firstIndex(where: { $0.key == d.key }) {
                if known[i].name != d.name { known[i].name = d.name }
                if known[i].builtIn != d.builtIn, d.builtIn || known[i].builtIn != nil { known[i].builtIn = d.builtIn }
            } else {
                known.append(KnownDisplay(key: d.key, name: d.name, builtIn: d.builtIn ? true : nil, seen: t))
            }
        }

        var setups = lib.displaySetups ?? []
        let last = previous ?? mostRecent(setups)?.displays
        let inSetups = Set(setups.flatMap(\.displays))

        var index = setups.firstIndex { $0.displays == keys }
        if index == nil, let m = rekeyMatch(setups, connected: connected) {
            setups[m.index].rekey(m.map)
            index = m.index
        }
        if index != nil {
            report.switched = last != keys
        } else {
            var s = DisplaySetup(displays: keys)
            if firstRun {
                report.migrated = true
                for d in connected {
                    let ss = lib.displayStyles?[d.key]?.presetID
                    let wp = wallpaperPins[d.key]?.presetID
                    if ss != nil || wp != nil, let i = known.firstIndex(where: { $0.key == d.key }) {
                        known[i].own.screensaverStyle = ss
                        known[i].own.wallpaperStyle = wp
                    }
                }
                // …and the displays that aren't connected now: remembered with their pins, which
                // then come back with them.
                let away = Set((lib.displayStyles ?? [:]).keys).union(wallpaperPins.keys)
                for key in away.sorted() where !known.contains(where: { $0.key == key }) {
                    let ss = lib.displayStyles?[key], wp = wallpaperPins[key]
                    var d = KnownDisplay(key: key, name: ss?.name ?? wp?.name, seen: ss?.seen ?? wp?.seen)
                    d.own.screensaverStyle = ss?.presetID
                    d.own.wallpaperStyle = wp?.presetID
                    known.append(d)
                }
            } else {
                if let from = setups.first(where: { $0.displays == last }) ?? mostRecent(setups) {
                    s.mode = from.mode
                    // A span keeps going across the displays of it still here (#5: two or more —
                    // one left plays normally); the full group stays in the setup it came from, so
                    // it comes back whole when the display returns.
                    func trimmed(_ gs: [SpanGroup]) -> [SpanGroup] {
                        gs.compactMap { g in
                            var g = g
                            g.members.removeAll { !keys.contains($0.key) }
                            if let m = g.musicDisplay, !keys.contains(m) { g.musicDisplay = nil }
                            return g.members.count >= 2 ? g : nil
                        }
                    }
                    s.spans = trimmed(from.spans)
                    let off = trimmed(from.spansOff ?? [])
                    s.spansOff = off.isEmpty ? nil : off
                }
                report.newDisplays = keys.filter { !inSetups.contains($0) && !wasKnown.contains($0) }
            }
            // A display's own settings come back on any desk: a desk with one plays Each its own.
            if s.spans.isEmpty, known.contains(where: { keys.contains($0.key) && !$0.own.isEmpty }) { s.mode = .custom }
            setups.append(s)
            index = setups.count - 1
            report.created = true
            report.switched = true
        }
        let i = index!
        var setup = setups[i]
        lib.knownDisplays = known.isEmpty ? nil : known

        // 2. Pins changed since they were mirrored: a pin set (a card, an older build) becomes
        // the display's own style for that surface — also on a surface a span covers, where it
        // waits (stored) until the span doesn't; a pin taken away puts a style of its own back
        // to the default (a colour, an image or off has no pin, and stays).
        // (A pin of a style that's gone isn't taken up: saving drops it from the display again,
        // which would start the next round. Mirroring clears it.)
        if precedence == .pins || (precedence == .auto && !report.switched) {
            let styles = Set(lib.presets.map(\.id) + lib.unknownPresets.map(\.preset.id))
            for k in keys {
                for surface in DisplaySurface.allCases {
                    let pin = surface == .screensaver ? lib.displayStyles?[k]?.presetID : wallpaperPins[k]?.presetID
                    guard pin != mirroredStyle(lib, setup, k, surface) else { continue }
                    if let pin, !styles.contains(pin) { continue }
                    if let pin {
                        takeOwn(&lib, &setup, k) { $0.setContent(.style(pin), for: surface) }
                    } else if case .style(.some) = lib.ownSettings(k).content(surface) {
                        takeOwn(&lib, &setup, k) { $0.setContent(nil, for: surface) }
                    }
                }
            }
        }

        // 3. Names and the clock; the caps.
        for d in connected { setup.names[d.key] = d.name }
        let stamp = report.switched || setup.seen.map({ t - $0 > 3600 || $0 > t }) ?? true
        if stamp { setup.seen = t }
        setups[i] = setup
        if setups.count > keep {
            let current = setup.id
            let ordered = setups.filter { $0.id != current }.sorted { ($0.seen ?? 0) > ($1.seen ?? 0) }
            let kept = Set(ordered.prefix(keep - 1).map(\.id) + [current])
            setups.removeAll { !kept.contains($0.id) }
        }
        lib.displaySetups = setups
        if var list = lib.knownDisplays {
            for j in list.indices where keys.contains(list[j].key) {
                if stamp || list[j].seen.map({ t - $0 > 3600 || $0 > t }) ?? true { list[j].seen = t }
            }
            if list.count > Library.keepKnownDisplays {
                let away = list.filter { !keys.contains($0.key) }
                    .sorted { ($0.seen ?? 0, $0.key) > ($1.seen ?? 0, $1.key) }
                let drop = Set(away.dropFirst(max(Library.keepKnownDisplays - keys.count, 0)).map(\.key))
                list.removeAll { drop.contains($0.key) }
            }
            lib.knownDisplays = list
        }

        // 4. Mirror the pins.
        mirror(setup, connected: connected, into: &lib, wallpaperPins: &wallpaperPins)

        // New displays wait for the card's answer (Ask), unless already answered "Not now".
        if !report.newDisplays.isEmpty, lib.displayPrefsOrDefault.newDisplay == .ask {
            lib.updateDisplayPrefs { p in
                for k in report.newDisplays where !p.notNow.contains(k) {
                    p.pending[k] = connected.first { $0.key == k }?.name ?? "Display"
                }
            }
        }
        report.current = setup.id
        report.changed = lib.displaySetups != before.0 || lib.displayStyles != before.1 || lib.displayPrefs != before.2
            || lib.knownDisplays != before.3 || wallpaperPins != wallBefore
        return report
    }

    /// A display's own setting changed where it should take effect (a pin set from a card, an
    /// assistant's display.<key>.<field>, Settings › Displays): stored on the display; when it
    /// now has settings of its own, the setup's `mode` becomes .custom (1.7.x then plays them too;
    /// this build applies them anyway). A display in a span STAYS in it: its own settings take
    /// effect on the surfaces the span doesn't cover (and on all of them once it leaves).
    static func takeOwn(_ lib: inout Library, _ setup: inout DisplaySetup, _ key: String, name: String? = nil,
                        _ change: (inout DisplayOverrides) -> Void) {
        lib.updateOwnSettings(key, name: name ?? setup.names[key], change)
        guard setup.displays.contains(key), !lib.ownSettings(key).isEmpty else { return }
        setup.mode = .custom
    }

    /// The style a display's pin for `surface` should name: its own style where that's what
    /// plays there (own settings in effect, no span covering it); nil for the default, a colour,
    /// an image, off, or a surface a span covers (a span has no pins).
    static func mirroredStyle(_ lib: Library, _ setup: DisplaySetup, _ key: String, _ surface: DisplaySurface) -> UUID? {
        lib.effectiveOverrides(key, in: setup, surface: surface).content(surface).styleID
    }

    /// The connected displays' pins = the setup's styles (a pin keeps its `seen` and name while
    /// its style is unchanged). Pins of displays that aren't connected are left alone.
    static func mirror(_ setup: DisplaySetup, connected: [Connected], into lib: inout Library,
                       wallpaperPins: inout [String: DisplayPin]) {
        var ss = lib.displayStyles ?? [:]
        for d in connected {
            ss[d.key] = pin(mirroredStyle(lib, setup, d.key, .screensaver), old: ss[d.key], name: d.name)
            wallpaperPins[d.key] = pin(mirroredStyle(lib, setup, d.key, .wallpaper), old: wallpaperPins[d.key], name: d.name)
        }
        let next = ss.isEmpty ? nil : ss
        if next != lib.displayStyles { lib.displayStyles = next }
    }

    private static func pin(_ id: UUID?, old: DisplayPin?, name: String) -> DisplayPin? {
        guard let id else { return nil }
        if let old, old.presetID == id { return old }
        return DisplayPin(presetID: id, name: name)
    }

    /// Edit the current setup (the one for `connected`; made if there's none), then mirror the
    /// pins. Settings › Displays and update_settings.
    static func edit(_ lib: inout Library, wallpaperPins: inout [String: DisplayPin], connected: [Connected],
                     now: Date = Date(), _ change: (inout DisplaySetup) -> Void) {
        editAll(&lib, wallpaperPins: &wallpaperPins, connected: connected, now: now) { _, s in change(&s) }
    }

    /// The same, with the library at hand (the displays' own settings).
    static func editAll(_ lib: inout Library, wallpaperPins: inout [String: DisplayPin], connected: [Connected],
                     now: Date = Date(), _ change: (inout Library, inout DisplaySetup) -> Void) {
        guard !connected.isEmpty else { return }
        sync(&lib, wallpaperPins: &wallpaperPins, connected: connected, precedence: .setup, now: now)
        let keys = connected.map(\.key).sorted()
        guard var setups = lib.displaySetups, let i = setups.firstIndex(where: { $0.displays == keys }) else { return }
        var s = setups[i]
        change(&lib, &s)
        setups = lib.displaySetups ?? setups
        if let j = setups.firstIndex(where: { $0.id == s.id }) { setups[j] = s }
        lib.displaySetups = setups
        mirror(s, connected: connected, into: &lib, wallpaperPins: &wallpaperPins)
    }

    /// Change one display's own settings — connected or remembered — then mirror the pins.
    /// `takeEffect` (Settings › Displays and an assistant's display.<key>.<field> both): a
    /// connected display with settings of its own sets its desk's `mode` .custom (takeOwn; a span
    /// stays) — what older builds read. false leaves `mode` alone.
    static func editDisplay(_ lib: inout Library, wallpaperPins: inout [String: DisplayPin], connected: [Connected],
                            key: String, takeEffect: Bool = true, now: Date = Date(),
                            _ change: (inout DisplayOverrides) -> Void) {
        let name = connected.first { $0.key == key }?.name
        guard !connected.isEmpty else {
            lib.updateOwnSettings(key, name: name, change)
            return
        }
        editAll(&lib, wallpaperPins: &wallpaperPins, connected: connected, now: now) { lib, s in
            if takeEffect {
                takeOwn(&lib, &s, key, name: name, change)
            } else {
                lib.updateOwnSettings(key, name: name ?? s.names[key], change)
            }
        }
    }
}

// MARK: - What each display shows (one resolution for the app, the saver and dotstudio-mcp)

extension Library {
    /// What `surface` shows on `key` in `setup`: a span group covering that surface → its style
    /// (`.style(group.style)`, nil = the default); else the display's own content where own
    /// settings apply (effectiveOverrides); else the default `.style(nil)`.
    func content(_ key: String, in setup: DisplaySetup, surface: DisplaySurface) -> DisplayContent {
        guard setup.displays.contains(key) else { return .style(nil) }
        if let g = setup.span(containing: key, on: surface) { return .style(g.style) }
        return effectiveOverrides(key, in: setup, surface: surface).content(surface)
    }

    /// What the screensaver shows on `display` with `connected` plugged in. No setup for this set
    /// yet (an older library, the app not run since): the old pin's style, else the default.
    func screensaverContent(display: String, connected: [String]) -> DisplayContent {
        guard displaySetups?.isEmpty == false, let s = displaySetup(for: connected), s.displays.contains(display) else {
            return .style(displayStyles?[display]?.presetID)
        }
        return content(display, in: s, surface: .screensaver)
    }

    /// What the live wallpaper shows on `display`. No setup for this set yet: the default (the
    /// wallpaper's own pins in wallpaper.json decide, as before). `.off` = no wallpaper there.
    func wallpaperContent(display: String, connected: [String]) -> DisplayContent {
        guard displaySetups?.isEmpty == false, let s = displaySetup(for: connected), s.displays.contains(display) else {
            return .style(nil)
        }
        return content(display, in: s, surface: .wallpaper)
    }

    /// The span group drawing the screensaver on `display` now (covers both or screensaver).
    func spanForScreensaver(display: String, connected: [String]) -> SpanGroup? {
        displaySetup(for: connected)?.span(containing: display, on: .screensaver)
    }

    /// The span group drawing the live wallpaper on `display` now (covers both or wallpaper).
    func spanForWallpaper(display: String, connected: [String]) -> SpanGroup? {
        displaySetup(for: connected)?.span(containing: display, on: .wallpaper)
    }

    /// The screensaver style the setup of the connected set decides for `display`: nil when no
    /// setup covers this set (then the old pin decides), `.some(nil)` for the default — and for a
    /// colour, an image or off, which only screensaverContent tells apart.
    func setupScreensaverStyle(display: String, connected: [String]) -> UUID?? {
        guard let s = displaySetup(for: connected), s.displays.contains(display) else { return nil }
        return .some(content(display, in: s, surface: .screensaver).styleID)
    }

    /// The music settings on `display` (#7): its own Off / Compact / Full Screen where its own
    /// settings apply on that surface (effectiveOverrides — not on a surface a span covers: a span
    /// shows music's foreground on one display, SpanGeometry.presentation), else the shared ones.
    /// Says nothing about WHICH display shows music on a desk that places it on one: musicRole.
    /// The live wallpaper's adds "on the wallpaper" (WallpaperController).
    func musicSpec(display: String?, connected: [String], surface: DisplaySurface = .screensaver) -> MusicSpec {
        var ms = musicSettings
        guard let display, displaySetups?.isEmpty == false, let s = displaySetup(for: connected),
              let m = effectiveOverrides(display, in: s, surface: surface).music else { return ms }
        ms.setDisplay(m)
        return ms
    }

    /// Drop overrides naming styles that are gone (a style this build can't draw still counts).
    @discardableResult
    mutating func pruneDisplayOverrides() -> Bool {
        let ids = Set(presets.map(\.id) + unknownPresets.map(\.preset.id))
        var changed = false
        if var list = knownDisplays {
            for i in list.indices where list[i].own.prune(alive: { ids.contains($0) }) { changed = true }
            if changed { knownDisplays = list }
        }
        guard var setups = displaySetups else { return changed }
        var setupsChanged = false
        for i in setups.indices {
            for (k, o) in setups[i].custom {
                var o = o
                guard o.prune(alive: { ids.contains($0) }) else { continue }
                setups[i].custom[k] = o.isEmpty ? nil : o
                setupsChanged = true
            }
            for j in setups[i].spans.indices {
                if let s = setups[i].spans[j].style, !ids.contains(s) { setups[i].spans[j].style = nil; setupsChanged = true }
            }
            if var off = setups[i].spansOff {
                for j in off.indices {
                    if let s = off[j].style, !ids.contains(s) { off[j].style = nil; setupsChanged = true }
                }
                setups[i].spansOff = off
            }
        }
        if setupsChanged { displaySetups = setups }
        return changed || setupsChanged
    }
}
