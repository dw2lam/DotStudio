//  DisplaySetup.swift — how DotStudio uses the displays it knows (issues #7 and #5).
//
//  Two stores, both in library.json (the sandboxed screensaver reads them too):
//
//    • Library.knownDisplays — every display DotStudio has seen, remembered by its stable key
//      (DisplayIdentity.key — CGDisplayCreateUUIDFromDisplayID, "#2"/"#3" for identical
//      monitors) and its last-seen name, with ITS OWN settings (DisplayOverrides: screensaver
//      style, wallpaper on / style, frame rate, quality, music, lock picture). The settings
//      belong to the display, not to a desk: they come back on any desk it's plugged into. A
//      display back under a new UUID is matched again by name (one-to-one, unambiguous).
//
//    • Library.displaySetups — each COMBINATION of displays used together (a desk). A setup
//      keeps only what's about the combination: how its displays play —
//        Same on all   (mode .same, no span)  every display plays the default;
//        Each its own  (mode .custom)         each display plays its own settings;
//        One picture   (spans not empty)      one picture across the span group's displays,
//                                             each member placed where it sits on the desk —
//      and the span groups with each member's placement (keyed by display key + name).
//      Plugging into a set seen before brings that back.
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
    /// Same on all, or each display its own settings (while no span plays; see `play`).
    var mode: Mode = .same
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

    var play: Play { !spans.isEmpty ? .picture : mode == .custom ? .each : .same }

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

    private enum CodingKeys: String, CodingKey { case id, name, displays, names, mode, custom, spans, spansOff, seen }

    // Lenient: a missing field is its default; a group that won't decode never costs the setup.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        displays = try c.decode([String].self, forKey: .displays)
        names = (try? c.decodeIfPresent([String: String].self, forKey: .names)) ?? [:]
        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .same
        custom = (try? c.decodeIfPresent([String: DisplayOverrides].self, forKey: .custom)) ?? [:]
        spans = (try? c.decodeIfPresent([SpanGroup].self, forKey: .spans)) ?? []
        spansOff = (try? c.decodeIfPresent([SpanGroup].self, forKey: .spansOff)) ?? nil
        seen = (try? c.decodeIfPresent(Double.self, forKey: .seen)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(displays, forKey: .displays)
        try c.encode(names, forKey: .names)
        try c.encode(mode, forKey: .mode)
        if !custom.isEmpty { try c.encode(custom, forKey: .custom) }
        try c.encode(spans, forKey: .spans)
        if let off = spansOff, !off.isEmpty { try c.encode(off, forKey: .spansOff) }
        try c.encodeIfPresent(seen, forKey: .seen)
    }

    /// The span group a display belongs to, if any.
    func span(containing key: String) -> SpanGroup? {
        spans.first { $0.members.contains { $0.key == key } }
    }

    /// A display's state in this setup, given its own settings (Library.ownSettings).
    func state(of key: String, own: DisplayOverrides) -> DisplayState {
        if let g = span(containing: key) { return .spanned(g.id) }
        if mode == .custom, !own.isEmpty { return .custom }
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
struct DisplayOverrides: Codable, Equatable {
    /// Screensaver style on this display (replaces the old Library.displayStyles pin).
    var screensaverStyle: UUID?
    /// Live wallpaper style on this display (replaces WallpaperSettings.displayStyles).
    var wallpaperStyle: UUID?
    /// Live wallpaper on this display at all (off on a projector or a TV).
    var wallpaperOn: Bool?
    /// Frame rate limit (frames a second; 0 = the display's own rate).
    var frameRateLimit: Double?
    /// Music: off / compact / full screen on this display.
    var music: MusicSpec.Display?
    /// Wallpaper render quality (WallpaperSettings quality raw value: full / balanced / efficient).
    var quality: String?
    /// Use this display's wallpaper as its lock & login screen picture.
    var lockPicture: Bool?

    var isEmpty: Bool { self == DisplayOverrides() }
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

    private enum CodingKeys: String, CodingKey { case key, name, builtIn, own, seen }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        builtIn = (try? c.decodeIfPresent(Bool.self, forKey: .builtIn)) ?? nil
        own = (try? c.decodeIfPresent(DisplayOverrides.self, forKey: .own)) ?? DisplayOverrides()
        seen = (try? c.decodeIfPresent(Double.self, forKey: .seen)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encodeIfPresent(name, forKey: .name)
        if let builtIn { try c.encode(builtIn, forKey: .builtIn) }
        if !own.isEmpty { try c.encode(own, forKey: .own) }
        try c.encodeIfPresent(seen, forKey: .seen)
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
    /// Also span the screensaver (each saver instance draws its display's slice); otherwise the
    /// screensaver plays per display.
    var screensaver: Bool = true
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
        screensaver = (try? c.decode(Bool.self, forKey: .screensaver)) ?? true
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

    /// What a display plays with in `setup`: its own settings while the setup plays Each its own
    /// and the display isn't in a span group; nothing (the default) otherwise.
    func effectiveOverrides(_ key: String, in setup: DisplaySetup) -> DisplayOverrides {
        guard setup.mode == .custom, setup.displays.contains(key), setup.span(containing: key) == nil else {
            return DisplayOverrides()
        }
        return ownSettings(key)
    }

    /// The same for the setup of the connected set (none = the default).
    func effectiveOverrides(display key: String, connected: [String]) -> DisplayOverrides {
        guard let s = displaySetup(for: connected) else { return DisplayOverrides() }
        return effectiveOverrides(key, in: s)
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
    static let fields = ["screensaverStyle", "wallpaperStyle", "wallpaperOn", "frameRateLimit", "music", "quality", "lockPicture"]

    /// How many settings are overridden.
    var count: Int {
        [screensaverStyle != nil, wallpaperStyle != nil, wallpaperOn != nil, frameRateLimit != nil, music != nil,
         quality != nil, lockPicture != nil].filter { $0 }.count
    }

    /// Styles that no longer exist dropped (`alive`). Returns whether anything changed.
    @discardableResult
    mutating func prune(alive: (UUID) -> Bool) -> Bool {
        var changed = false
        if let s = screensaverStyle, !alive(s) { screensaverStyle = nil; changed = true }
        if let s = wallpaperStyle, !alive(s) { wallpaperStyle = nil; changed = true }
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

    /// Switch how the setup's displays play. One picture brings back the groups kept from last
    /// time (`spansOff`, trimmed to this setup's displays), else spans every display in `order`
    /// (the connected displays, roster order; needs two); the displays left out of the picture
    /// play the default. Same on all / Each its own keep the playing groups for later.
    mutating func setPlay(_ p: Play, order: [String]) {
        switch p {
        case .picture:
            if spans.isEmpty {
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
            }
            mode = .same
        case .same, .each:
            if !spans.isEmpty {
                spansOff = spans
                spans = []
            }
            mode = p == .each ? .custom : .same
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
    mutating func span(_ keys: [String], style: UUID? = nil) -> UUID? {
        var members: [String] = []
        for k in keys where displays.contains(k) && !members.contains(k) { members.append(k) }
        guard members.count >= 2 else { return nil }
        for k in members { removeFromSpan(k) }
        let g = SpanGroup(members: members.map { SpanMember(key: $0, name: names[$0]) }, style: style)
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
        /// Displays never seen in any setup before (never on the first run).
        var newDisplays: [String] = []
        /// Anything in the library or the wallpaper pins changed.
        var changed = false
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

        // 2. Pins changed since they were mirrored.
        if precedence == .pins || (precedence == .auto && !report.switched) {
            for k in keys where setup.span(containing: k) == nil {
                let eff = lib.effectiveOverrides(k, in: setup)
                let ss = lib.displayStyles?[k]?.presetID, wp = wallpaperPins[k]?.presetID
                if ss != eff.screensaverStyle { takeOwn(&lib, &setup, k) { $0.screensaverStyle = ss } }
                if wp != eff.wallpaperStyle { takeOwn(&lib, &setup, k) { $0.wallpaperStyle = wp } }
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
    /// assistant's display.<key>.<field>): stored on the display; when it now has settings of its
    /// own, it leaves its span and the setup plays Each its own — as before settings moved to
    /// the displays.
    static func takeOwn(_ lib: inout Library, _ setup: inout DisplaySetup, _ key: String, name: String? = nil,
                        _ change: (inout DisplayOverrides) -> Void) {
        lib.updateOwnSettings(key, name: name ?? setup.names[key], change)
        guard setup.displays.contains(key), !lib.ownSettings(key).isEmpty else { return }
        if setup.span(containing: key) != nil { setup.removeFromSpan(key) }
        setup.mode = .custom
    }

    /// The connected displays' pins = the setup's styles (a pin keeps its `seen` and name while
    /// its style is unchanged). Pins of displays that aren't connected are left alone.
    static func mirror(_ setup: DisplaySetup, connected: [Connected], into lib: inout Library,
                       wallpaperPins: inout [String: DisplayPin]) {
        var ss = lib.displayStyles ?? [:]
        for d in connected {
            let e = lib.effectiveOverrides(d.key, in: setup)
            ss[d.key] = pin(e.screensaverStyle, old: ss[d.key], name: d.name)
            wallpaperPins[d.key] = pin(e.wallpaperStyle, old: wallpaperPins[d.key], name: d.name)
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
    /// `takeEffect`: as an assistant's display.<key>.<field> always has: a connected display with
    /// settings of its own leaves its span and its desk plays Each its own. Settings › Displays
    /// passes false (it edits a display's settings without changing how the desk plays).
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

extension Library {
    /// The screensaver style the setup of the connected set decides for `display`: nil when no
    /// setup covers this set (then the old pin decides), `.some(nil)` for the default.
    func setupScreensaverStyle(display: String, connected: [String]) -> UUID?? {
        guard let s = displaySetup(for: connected), s.displays.contains(display) else { return nil }
        if let g = s.span(containing: display) { return .some(g.screensaver ? g.style : nil) }
        return .some(effectiveOverrides(display, in: s).screensaverStyle)
    }

    /// The music settings on `display` (#7): its own Off / Compact / Full Screen while the setup of
    /// the connected set plays Each its own, else the shared ones. A spanned display has none
    /// (`effectiveOverrides`): a span shows music's foreground on one display
    /// (SpanGeometry.presentation). The screensaver's; the live wallpaper's adds "on the
    /// wallpaper" (WallpaperController).
    func musicSpec(display: String?, connected: [String]) -> MusicSpec {
        var ms = musicSettings
        guard let display, displaySetups?.isEmpty == false, let s = displaySetup(for: connected),
              let m = effectiveOverrides(display, in: s).music else { return ms }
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
