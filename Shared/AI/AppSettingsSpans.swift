//  AppSettingsSpans.swift — AppSettings: displays linked into one picture (displays.span.*),
//  checked and applied.

import Foundation

// MARK: - Span groups (issue #5)

/// update_settings' span keys — the write side of displays.spans:
///   displays.span.create               = ["<display key>", "<display key>", …]  (2+ connected displays)
///   displays.span.<group>.style        = a style id or exact name; "default" (or null) = the lineup
///   displays.span.<group>.musicDisplay = a member's display key; "automatic" (or null)
///   displays.span.<group>.fill         = fill | fit | stretch
///   displays.span.<group>.bezelMM      = 0…500 (mm; clamped)
///   displays.span.<group>.covers       = both | screensaver | wallpaper  (what the group spans)
///   displays.span.<group>.screensaver  = true | false  (1.7.1's: true = both, false = wallpaper)
///   displays.span.<group>.remove       = true  (unlink: the members play on their own again)
/// <group> = the group's id, its number in displays.spans (1, 2…) or any member's display key.
enum SpanEdit {
    static let prefix = "displays.span."
    static let create = prefix + "create"
    static let fields = ["style", "musicDisplay", "fill", "bezelMM", "covers", "screensaver", "remove"]
    static let maxBezelMM = 500.0

    static let help = "Link displays with update_settings {\"displays.span.create\": [\"<key>\", \"<key>\"]} (2+ connected displays; each leaves any other group; its own settings stay with it); "
        + "then displays.span.<group>.<field>, <group> = the group's id, its number or a member's display key: "
        + "style (a style id or exact name; \"default\" = the lineup), musicDisplay (a member's key; \"automatic\"), fill (fill|fit|stretch), "
        + "bezelMM (0…500, the gap the frames hide), covers (both|screensaver|wallpaper: what the group spans — the members' own settings play the other surface), screensaver (true|false, older: true = both, false = wallpaper only), remove (true: unlink; the members play their own settings again, or the same as the others)."

    /// Apply order inside one patch: create, the field edits, then removals.
    static func rank(_ key: String) -> Int {
        guard key.hasPrefix(prefix) else { return 1 }
        if key == create { return 0 }
        return key.hasSuffix(".remove") ? 2 : 1
    }

    /// "<group>.<field>" of a span key.
    static func parse(_ key: String) -> (group: String, field: String) {
        let parts = key.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return (parts.dropLast().joined(separator: "."), parts.last ?? "")
    }
}

extension AppSettings {
    /// `displays.span.create` / `displays.span.<group>.<field>`: the value checked; the group and
    /// the displays are resolved against the connected setup when applied (applySpan).
    static func spanChange(_ key: String, _ v: JSONValue, _ lib: Library) -> Result<Change, SettingsError> {
        func change(_ label: String, _ value: JSONValue) -> Result<Change, SettingsError> {
            let def = SettingDef(key: key, label: label, place: "Settings ▸ Displays", meaning: "", type: .readOnly,
                                 store: .library, gated: true)
            return .success(Change(def: def, value: value))
        }
        if key == SpanEdit.create {
            var keys: [String] = []
            if case .array(let a) = v {
                for e in a {
                    guard let k = e.stringValue, !k.isEmpty else { keys = []; break }
                    if !keys.contains(k) { keys.append(k) }
                }
            }
            guard case .array = v, !keys.isEmpty else {
                return .failure(SettingsError("expected an array of display keys, e.g. [\"<key>\", \"<key>\"] (list_displays or displays.perDisplay)"))
            }
            guard keys.count >= 2 else { return .failure(SettingsError("a span needs 2 or more different displays")) }
            return change("New span", .array(keys.map { .string($0) }))
        }
        let (group, field) = SpanEdit.parse(key)
        guard SpanEdit.fields.contains(field), key.dropFirst(SpanEdit.prefix.count).contains(".") else {
            return .failure(SettingsError("expected displays.span.create or displays.span.<group>.<field>, field one of \(SpanEdit.fields.joined(separator: ", "))"))
        }
        guard !group.isEmpty else { return .failure(SettingsError("no group: its id, number or a member's display key (get_settings displays.spans)")) }
        let label = "Span \(group) ▸ \(field)"
        switch field {
        case "style":
            if v == .null || v.stringValue == "default" { return change(label, .null) }
            guard let p = style(v, lib) else {
                return .failure(SettingsError("no such style (pass an id or exact name from list_styles, or \"default\")"))
            }
            return change(label, .string(p.id.uuidString))
        case "musicDisplay":
            if v == .null || v.stringValue == "automatic" { return change(label, .null) }
            guard let str = v.stringValue, !str.isEmpty else { return .failure(SettingsError("expected a member's display key or \"automatic\"")) }
            return change(label, .string(str))
        case "fill":
            guard let str = v.stringValue, SpanGroup.Fill(rawValue: str) != nil else {
                return .failure(SettingsError("\(v.display) isn't one of \(SpanGroup.Fill.allCases.map(\.rawValue).joined(separator: ", "))"))
            }
            return change(label, .string(str))
        case "bezelMM":
            guard let n = v.doubleValue, n.isFinite else {
                return .failure(SettingsError("expected a number of millimetres, 0…\(fmt(SpanEdit.maxBezelMM))"))
            }
            return change(label, .number(min(max(n, 0), SpanEdit.maxBezelMM)))
        case "screensaver":
            guard let b = v.boolValue else { return .failure(SettingsError("expected true or false")) }
            return change(label, .bool(b))
        case "covers":
            guard let str = v.stringValue, SpanGroup.Covers(rawValue: str) != nil else {
                return .failure(SettingsError("\(v.display) isn't one of \(SpanGroup.Covers.allCases.map(\.rawValue).joined(separator: ", "))"))
            }
            return change(label, .string(str))
        default: // remove
            guard v.boolValue == true else { return .failure(SettingsError("pass true to unlink the group")) }
            return change(label, .bool(true))
        }
    }

    /// One span edit on the setup of the connected displays.
    static func applySpan(_ c: Change, conn: [DisplaySetups.Connected], lib: inout Library,
                          pins: inout [String: DisplayPin]) throws {
        let v = c.value
        let connected = conn.map(\.key)
        if c.def.key == SpanEdit.create {
            var keys: [String] = []
            if case .array(let a) = v { keys = a.compactMap(\.stringValue) }
            let unknown = keys.filter { !connected.contains($0) }
            guard unknown.isEmpty else {
                throw SettingsError("display \(unknown.joined(separator: ", ")) isn't connected (displays.perDisplay lists the connected ones: "
                                    + connected.joined(separator: ", ") + ") — nothing was changed")
            }
            DisplaySetups.edit(&lib, wallpaperPins: &pins, connected: conn) { $0.span(keys) }
            return
        }
        let (ref, field) = SpanEdit.parse(c.def.key)
        let spans = lib.displaySetup(for: connected)?.spans ?? []
        var found = spans.first { $0.id.uuidString == ref.uppercased() } ?? spans.first { $0.members.contains { $0.key == ref } }
        if found == nil, let n = Int(ref), n >= 1, n <= spans.count { found = spans[n - 1] }
        guard let group = found else {
            let known = spans.isEmpty ? "there are none in the current setup" : "displays.spans lists \(spans.count)"
            throw SettingsError("no span group “\(ref)” (\(known); name one by its id, its number or a member's display key) — nothing was changed")
        }
        if field == "musicDisplay", let k = v.stringValue, !group.members.contains(where: { $0.key == k }) {
            throw SettingsError("\(k) isn't in that span (members: " + group.members.map(\.key).joined(separator: ", ")
                                + ") — pass a member's key or \"automatic\"; nothing was changed")
        }
        DisplaySetups.edit(&lib, wallpaperPins: &pins, connected: conn) { setup in
            guard let i = setup.spans.firstIndex(where: { $0.id == group.id }) else { return }
            switch field {
            case "style": setup.spans[i].style = v.stringValue.flatMap(UUID.init)
            case "musicDisplay": setup.spans[i].musicDisplay = v.stringValue
            case "fill": setup.spans[i].fill = v.stringValue.flatMap(SpanGroup.Fill.init) ?? .fill
            case "bezelMM": setup.spans[i].bezelMM = v.doubleValue ?? 0
            case "screensaver": setup.spans[i].screensaver = v.boolValue ?? true
            case "covers": setup.spans[i].covers = v.stringValue.flatMap(SpanGroup.Covers.init(rawValue:)) ?? .both
            default: for m in group.members { setup.removeFromSpan(m.key) }
            }
        }
    }
}
