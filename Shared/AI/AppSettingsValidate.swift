//  AppSettingsValidate.swift — AppSettings: a patch from update_settings checked against the
//  catalog, all of it or none, with messages an assistant can act on.

import Foundation
import UniformTypeIdentifiers

extension AppSettings {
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

    /// The style a display's or a span's setting names, by its id or exact name.
    static func style(_ v: JSONValue?, _ lib: Library) -> Preset? {
        guard let str = v?.stringValue else { return nil }
        return lib.presets.first { $0.id.uuidString == str.uppercased() || $0.name == str }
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
}
