//  DisplaySetup.swift — how DotStudio uses the displays it knows (issues #7 and #5).
//
//  The shared contract between per-display settings (#7) and spanning one picture across
//  several displays (#5). Every display DotStudio has seen is remembered by its stable key
//  (DisplayIdentity.key — CGDisplayCreateUUIDFromDisplayID, "#2"/"#3" for identical monitors),
//  and in a setup each connected display is in exactly ONE state:
//    • default — it plays what every display plays ("Same on every display");
//    • custom  — it has overrides of its own (each setting nil = same as the default);
//    • spanned — it's a member of a span group: one picture across the group's displays.
//
//  A *setup* (a desk) is one set of displays: plugging into a set seen before brings its whole
//  arrangement back — mode, overrides, span groups and their hand tuning. Stored in library.json
//  (Library.displaySetups) because the sandboxed screensaver reads it too (its own display's
//  screensaver style, and its slice of a span).
//
//  This file holds the data model only (pure, Codable, no AppKit beyond CGGeometry). The span
//  geometry lives in SpanGeometry.swift; the UI in App/DisplaysSettings*.swift; applying it in
//  WallpaperController / the saver. Older builds ignore the field (Library is decoded leniently).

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
    /// One setup for every display, or each display its own.
    var mode: Mode = .same
    /// Per-display overrides (custom mode only; ignored in .same). Keyed by display key.
    var custom: [String: DisplayOverrides] = [:]
    /// Span groups (#5). A display in a group is neither default nor custom while spanned.
    var spans: [SpanGroup] = []
    /// Last time this exact set was connected (seconds since 1970), for capping old setups.
    var seen: Double?

    enum Mode: String, Codable, CaseIterable {
        /// Same on every display (the default).
        case same
        /// Customise each display.
        case custom
    }

    /// The span group a display belongs to, if any.
    func span(containing key: String) -> SpanGroup? {
        spans.first { $0.members.contains { $0.key == key } }
    }

    /// A display's state in this setup.
    func state(of key: String) -> DisplayState {
        if let g = span(containing: key) { return .spanned(g.id) }
        if mode == .custom, let o = custom[key], !o.isEmpty { return .custom }
        return .default
    }
}

enum DisplayState: Equatable {
    case `default`
    case custom
    case spanned(UUID)
}

/// One display's own settings. Every field nil = "Same as default"; only settings that change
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
    /// Its name when added, for the UI while unplugged.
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

extension Library {
    /// The setup for exactly this set of connected display keys, if one was saved.
    func displaySetup(for connected: [String]) -> DisplaySetup? {
        let set = connected.sorted()
        return (displaySetups ?? []).first { $0.displays == set }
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

// MARK: - Pure helpers (state changes; unit-tested by tools/wallpaper-selftest)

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

    /// What a display plays with in this setup: its overrides while the setup customises each
    /// display and the display isn't spanned; nothing (the default) otherwise.
    func effective(_ key: String) -> DisplayOverrides {
        guard mode == .custom, span(containing: key) == nil else { return DisplayOverrides() }
        return custom[key] ?? DisplayOverrides()
    }

    /// Change one display's overrides. Overriding anything switches the setup to Customise; a
    /// display left with no override drops its entry. A spanned display leaves its span first
    /// (a display is in exactly one state).
    mutating func setOverride(_ key: String, _ change: (inout DisplayOverrides) -> Void) {
        var o = custom[key] ?? DisplayOverrides()
        change(&o)
        if o.isEmpty {
            custom[key] = nil
        } else {
            if span(containing: key) != nil { removeFromSpan(key, clearCustom: false) }
            custom[key] = o
            mode = .custom
        }
    }

    /// Every setting on one display back to "Same as default".
    mutating func reset(_ key: String) { custom[key] = nil }

    /// Take a display out of its span group: it returns to the default — never to a stale custom
    /// state (`clearCustom`, the default). A group left with fewer than two displays dissolves.
    mutating func removeFromSpan(_ key: String, clearCustom: Bool = true) {
        for i in spans.indices.reversed() {
            spans[i].members.removeAll { $0.key == key }
            if spans[i].members.count < 2 { spans.remove(at: i) }
        }
        if clearCustom { custom[key] = nil }
    }

    /// Link displays into one span group (#5): each leaves its custom state and any other group.
    /// Returns the group's id, or nil for fewer than two displays of this setup.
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

    /// Put a display in a state: default (no overrides, out of any span), custom (keeps or
    /// starts its overrides; the setup switches to Customise), spanned (joins that group).
    mutating func setState(_ key: String, _ state: DisplayState) {
        switch state {
        case .default:
            removeFromSpan(key)
        case .custom:
            if span(containing: key) != nil { removeFromSpan(key) }
            mode = .custom
        case .spanned(let id):
            guard let i = spans.firstIndex(where: { $0.id == id }),
                  !spans[i].members.contains(where: { $0.key == key }) else { return }
            for j in spans.indices where j != i { spans[j].members.removeAll { $0.key == key } }
            spans[i].members.append(SpanMember(key: key, name: names[key]))
            custom[key] = nil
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
        for i in spans.indices {
            for j in spans[i].members.indices { spans[i].members[j].key = k(spans[i].members[j].key) }
        }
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
        init(_ key: String, _ name: String) { self.key = key; self.name = name }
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
        /// The first run: today's pins became the first setup's overrides.
        var migrated = false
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

    /// Bring the library's setups in line with the connected displays, and the legacy pins in
    /// line with the current setup:
    ///   1. the setup for exactly this set (or the same displays under new UUIDs, matched by
    ///      name) — else a new one: on the first run (no setups yet) seeded from today's pins
    ///      (the migration); later from the setup it grew out of (the displays it shares keep
    ///      their own settings and spans; a new display starts at the default);
    ///   2. pins that changed since they were mirrored are taken in (`precedence`);
    ///   3. names refreshed, `seen` stamped (on a switch, else at most hourly), old setups capped;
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
        let before = (lib.displaySetups, lib.displayStyles, lib.displayPrefs), wallBefore = wallpaperPins
        let t = now.timeIntervalSince1970
        let keys = connected.map(\.key).sorted()
        let firstRun = lib.displaySetups == nil
        var setups = lib.displaySetups ?? []
        let last = previous ?? mostRecent(setups)?.displays
        let known = Set(setups.flatMap(\.displays))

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
                    if ss != nil || wp != nil {
                        s.setOverride(d.key) { $0.screensaverStyle = ss; $0.wallpaperStyle = wp }
                    }
                }
            } else {
                if let from = setups.first(where: { $0.displays == last }) ?? mostRecent(setups) {
                    s.mode = from.mode
                    for k in keys { if let o = from.custom[k] { s.custom[k] = o } }
                    // A span keeps going across the displays of it still here (#5: two or more —
                    // one left plays normally); the full group stays in the setup it came from, so
                    // it comes back whole when the display returns.
                    s.spans = from.spans.compactMap { g in
                        var g = g
                        g.members.removeAll { !keys.contains($0.key) }
                        if let m = g.musicDisplay, !keys.contains(m) { g.musicDisplay = nil }
                        return g.members.count >= 2 ? g : nil
                    }
                }
                report.newDisplays = keys.filter { !known.contains($0) }
            }
            setups.append(s)
            index = setups.count - 1
            report.created = true
            report.switched = true
        }
        let i = index!
        var setup = setups[i]

        // 2. Pins changed since they were mirrored.
        if precedence == .pins || (precedence == .auto && !report.switched) {
            for k in keys where setup.span(containing: k) == nil {
                let eff = setup.effective(k)
                let ss = lib.displayStyles?[k]?.presetID, wp = wallpaperPins[k]?.presetID
                if ss != eff.screensaverStyle { setup.setOverride(k) { $0.screensaverStyle = ss } }
                if wp != eff.wallpaperStyle { setup.setOverride(k) { $0.wallpaperStyle = wp } }
            }
        }

        // 3. Names and the clock; the cap.
        for d in connected { setup.names[d.key] = d.name }
        if report.switched || setup.seen.map({ t - $0 > 3600 || $0 > t }) ?? true { setup.seen = t }
        setups[i] = setup
        if setups.count > keep {
            let current = setup.id
            let ordered = setups.filter { $0.id != current }.sorted { ($0.seen ?? 0) > ($1.seen ?? 0) }
            let kept = Set(ordered.prefix(keep - 1).map(\.id) + [current])
            setups.removeAll { !kept.contains($0.id) }
        }
        lib.displaySetups = setups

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
            || wallpaperPins != wallBefore
        return report
    }

    /// The connected displays' pins = the setup's styles (a pin keeps its `seen` and name while
    /// its style is unchanged). Pins of displays that aren't connected are left alone.
    static func mirror(_ setup: DisplaySetup, connected: [Connected], into lib: inout Library,
                       wallpaperPins: inout [String: DisplayPin]) {
        var ss = lib.displayStyles ?? [:]
        for d in connected {
            let e = setup.effective(d.key)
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
        guard !connected.isEmpty else { return }
        sync(&lib, wallpaperPins: &wallpaperPins, connected: connected, precedence: .setup, now: now)
        let keys = connected.map(\.key).sorted()
        guard var setups = lib.displaySetups, let i = setups.firstIndex(where: { $0.displays == keys }) else { return }
        change(&setups[i])
        lib.displaySetups = setups
        mirror(setups[i], connected: connected, into: &lib, wallpaperPins: &wallpaperPins)
    }
}

extension Library {
    /// The screensaver style the setup of the connected set decides for `display`: nil when no
    /// setup covers this set (then the old pin decides), `.some(nil)` for the default.
    func setupScreensaverStyle(display: String, connected: [String]) -> UUID?? {
        guard let s = displaySetup(for: connected), s.displays.contains(display) else { return nil }
        if let g = s.span(containing: display) { return .some(g.screensaver ? g.style : nil) }
        return .some(s.effective(display).screensaverStyle)
    }

    /// The music settings on `display` (#7): its own Off / Compact / Full Screen while the setup of
    /// the connected set customises it, else the shared ones. A spanned display has no overrides
    /// (`effective`): a span shows music's foreground on one display (SpanGeometry.presentation).
    /// The screensaver's; the live wallpaper's adds "on the wallpaper" (WallpaperController).
    func musicSpec(display: String?, connected: [String]) -> MusicSpec {
        var ms = musicSettings
        guard let display, displaySetups?.isEmpty == false, let s = displaySetup(for: connected),
              s.displays.contains(display), let m = s.effective(display).music else { return ms }
        ms.setDisplay(m)
        return ms
    }

    /// Drop overrides naming styles that are gone (a style this build can't draw still counts).
    @discardableResult
    mutating func pruneDisplayOverrides() -> Bool {
        guard var setups = displaySetups else { return false }
        let ids = Set(presets.map(\.id) + unknownPresets.map(\.preset.id))
        var changed = false
        for i in setups.indices {
            for (k, o) in setups[i].custom {
                var o = o
                guard o.prune(alive: { ids.contains($0) }) else { continue }
                setups[i].custom[k] = o.isEmpty ? nil : o
                changed = true
            }
            for j in setups[i].spans.indices {
                if let s = setups[i].spans[j].style, !ids.contains(s) { setups[i].spans[j].style = nil; changed = true }
            }
        }
        if changed { displaySetups = setups }
        return changed
    }
}
