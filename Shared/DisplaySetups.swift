//  DisplaySetups.swift — keeping the setups (DisplaySetup.swift) in step with the connected
//  displays and the per-display pins, and changing them.

import Foundation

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
