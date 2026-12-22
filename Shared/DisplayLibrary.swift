//  DisplayLibrary.swift — the library's side of the displays (DisplaySetup.swift): the remembered
//  displays' own settings, the setups, and what the screensaver and the wallpaper show on each.

import Foundation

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

extension Library {
    var displayPrefsOrDefault: DisplayPrefs { displayPrefs ?? DisplayPrefs() }

    mutating func updateDisplayPrefs(_ change: (inout DisplayPrefs) -> Void) {
        var p = displayPrefsOrDefault
        change(&p)
        displayPrefs = p == DisplayPrefs() ? nil : p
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
