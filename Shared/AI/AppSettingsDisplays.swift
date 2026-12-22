//  AppSettingsDisplays.swift — AppSettings: each display's own settings (display.<key>.<field>),
//  read, checked and applied.

import Foundation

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
            guard let p = style(v, lib) else {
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
            guard let p = style(o["style"], lib) else {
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
