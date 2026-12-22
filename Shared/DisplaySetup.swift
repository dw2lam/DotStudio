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
//  This file holds the setup, the remembered displays and the connect settings (pure, Codable, no
//  AppKit beyond CGGeometry). Beside it: DisplayContent.swift, DisplayOverrides.swift and
//  SpanGroup.swift (the rest of the model), DisplayLibrary.swift (the Library calls above) and
//  DisplaySetups.swift (sync and edits). The span geometry lives in SpanGeometry.swift; the UI in
//  App/DisplaysSettings*.swift; applying it in WallpaperController / the saver. Older builds ignore
//  the new fields (Library is decoded leniently).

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

// MARK: - Pure helpers (state changes; unit-tested by tools/displays-selftest)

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
