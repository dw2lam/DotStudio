//  tools/displays-selftest/main.swift — see run.sh. Pure checks of display setups; nothing here
//  reads a real display or writes outside the library values it builds.

import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
var passes = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "  ok   " : "  FAIL ") + what)
    if ok { passes += 1 } else { failures += 1 }
}

let base = DefaultPresets.makeLibrary()
func id(_ n: String) -> UUID { base.presets.first { $0.name == n }!.id }
let chrome = id("Liquid Chrome"), aurora = id("Aurora"), standby = id("StandBy"), universe = id("Universe")
let A = "37D8832A-2D66-02CA-B9F7-8F30A301B230"          // built-in
let B = "A1B2C3D4-0000-1111-2222-333344445555"          // LG
let C = "C0C0C0C0-0000-1111-2222-333344445555"          // a projector
let D = "D0D0D0D0-0000-1111-2222-333344445555"          // a Dell, new UUID each session
let D2 = "D2D2D2D2-0000-1111-2222-333344445555"
typealias Conn = DisplaySetups.Connected
let builtIn = Conn(A, "Built-in Retina Display"), lg = Conn(B, "LG HDR 4K"), proj = Conn(C, "Epson Projector")
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

var lib0 = base
lib0.activeID = chrome
lib0.rotation = nil
lib0.schedule = nil

// MARK: Migration

print("migration (once)")
do {
    var lib = lib0
    lib.displayStyles = [B: DisplayPin(presetID: aurora, name: "LG HDR 4K"),
                         C: DisplayPin(presetID: standby, name: "Epson Projector")]   // C unplugged
    var wall: [String: DisplayPin] = [B: DisplayPin(presetID: universe, name: "LG HDR 4K")]
    let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    let s = lib.displaySetups?.first
    check(r.migrated && r.created && lib.displaySetups?.count == 1, "first run: one setup for the connected displays, migrated")
    check(s?.mode == .custom && s?.custom[B]?.screensaverStyle == aurora && s?.custom[B]?.wallpaperStyle == universe,
          "the LG's screensaver and wallpaper pins became its overrides (Customise)")
    check(s?.custom[A] == nil && s?.state(of: A) == .default && s?.state(of: B) == .custom, "the built-in stays default")
    check(lib.displayStyles?[B]?.presetID == aurora && lib.displayStyles?[C]?.presetID == standby && wall[B]?.presetID == universe,
          "every pin is kept (older builds still read them; the unplugged one too)")
    check(r.newDisplays.isEmpty && lib.displayPrefs == nil, "the first run asks about no display")
    check(s?.names[B] == "LG HDR 4K" && s?.title == "Built-in + LG HDR 4K", "named from its displays: \(s?.title ?? "-")")
    let again = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(1))
    check(!again.changed && !again.switched && !again.created, "the same displays a minute later: nothing changes")

    var plain = lib0
    var none: [String: DisplayPin] = [:]
    DisplaySetups.sync(&plain, wallpaperPins: &none, connected: [builtIn, lg], now: t0)
    check(plain.displaySetups?.first?.mode == .same && plain.displayStyles == nil, "no pins: Same on every display")

    // Round trip, and a library from before setups.
    let enc = JSONEncoder()
    let data = try! enc.encode(lib)
    let back = try! JSONDecoder().decode(Library.self, from: data)
    check(back == lib, "setups round-trip through library.json")
    var old = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    old["displaySetups"] = nil
    let oldLib = try! JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: old))
    check(oldLib.displaySetups == nil && oldLib.displayStyles?[B]?.presetID == aurora, "a library without setups still decodes (pins only)")
    var bad = old
    bad["displaySetups"] = [["oops": 1]]
    bad["displayPrefs"] = ["newDisplay": "sometimes"]
    let badLib = try? JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: bad))
    check(badLib != nil && badLib?.displaySetups == nil && badLib?.displayPrefs?.newDisplay == .ask,
          "malformed setups / an unknown choice never cost the library")
    check(!(String(data: try! enc.encode(plain), encoding: .utf8)!.contains("displayPrefs")), "default prefs aren't written")
}

// MARK: Restoring a setup, growing a new one

print("setups follow the connected displays")
do {
    var lib = lib0
    lib.displayStyles = [B: DisplayPin(presetID: aurora, name: "LG HDR 4K")]
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    let home = lib.displaySetups![0].id

    // Unplug the LG: a new setup grown from Home (the built-in keeps its own settings).
    var r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn], previous: [A, B].sorted(), now: at(10))
    check(r.created && r.switched && r.newDisplays.isEmpty, "laptop only: a new setup, no new display to ask about")
    check(lib.displaySetups?.count == 2 && lib.displayStyles?[B]?.presetID == aurora, "the LG's pin stays while it's away")
    check(lib.displaySetups?.first { $0.displays == [A] }?.title == "Built-in only", "named “Built-in only”")

    // A stale pin while away (an older build): plugging back in restores Home — the setup wins.
    lib.displayStyles?[B] = DisplayPin(presetID: standby, name: "LG HDR 4K")
    r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A], now: at(20))
    check(r.switched && !r.created && r.current == home, "back at the desk: Home comes back")
    check(lib.displayStyles?[B]?.presetID == aurora, "…and its LG style with it (the pin follows the setup)")

    // A card's Displays menu (pins) while the set is unchanged: the pins win.
    lib.displayStyles?[A] = DisplayPin(presetID: universe, name: "Built-in")
    wall[B] = DisplayPin(presetID: chrome, name: "LG HDR 4K")
    r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(21))
    var home2 = lib.displaySetups!.first { $0.id == home }!
    check(!r.switched && home2.custom[A]?.screensaverStyle == universe && home2.custom[B]?.wallpaperStyle == chrome,
          "pins set from a card are taken into the setup")

    // "Same on All Displays" (pins cleared) clears the styles; other overrides stay.
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(22)) { $0.setOverride(B) { $0.quality = "efficient" } }
    lib.displayStyles = nil
    wall = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(23))
    home2 = lib.displaySetups!.first { $0.id == home }!
    check(home2.custom[A] == nil && home2.custom[B]?.screensaverStyle == nil && home2.custom[B]?.quality == "efficient",
          "clearing every pin clears the styles, keeps the LG's quality")

    // Same mode: pins go, overrides stay for later.
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(24)) { $0.setOverride(B) { $0.screensaverStyle = aurora } }
    check(lib.displayStyles?[B]?.presetID == aurora, "an override from Settings › Displays is mirrored to the pin")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(25)) { $0.mode = .same }
    home2 = lib.displaySetups!.first { $0.id == home }!
    check(lib.displayStyles?[B] == nil && home2.custom[B]?.screensaverStyle == aurora, "Same on every display: no pins; overrides kept")
    check(lib.pinnedPreset(display: B, connected: [A, B]) == nil, "…and the saver plays the lineup on the LG")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(26)) { $0.mode = .custom }
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == aurora, "Customise again: the LG's style is back")

    // A projector joins: the new set grows from Home; the projector is new → asked about.
    r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(30))
    let three = lib.displaySetups!.first { $0.displays.count == 3 }!
    check(r.created && r.newDisplays == [C] && three.mode == .custom && three.custom[B]?.screensaverStyle == aurora,
          "a projector joins: the LG keeps its style, the projector is new")
    check(lib.displayPrefs?.pending[C] == "Epson Projector", "…and waits for the card (Ask)")
    lib.updateDisplayPrefs { $0.answer(C, notNow: true) }
    check(lib.displayPrefs?.pending.isEmpty == true && lib.displayPrefs?.notNow == [C], "Not now: remembered")

    var other = lib
    other.displaySetups = other.displaySetups?.filter { $0.displays.count < 3 }
    other.displayPrefs = nil
    DisplaySetups.sync(&other, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(31))
    check(other.displayPrefs?.pending[C] != nil, "Ask (default) lists the new display")
    other.displaySetups = other.displaySetups?.filter { $0.displays.count < 3 }
    other.displayPrefs = nil
    other.updateDisplayPrefs { $0.newDisplay = .same }
    DisplaySetups.sync(&other, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(32))
    check(other.displayPrefs?.pending.isEmpty ?? true, "Use same as others: nothing to ask")
    other.displaySetups = other.displaySetups?.filter { $0.displays.count < 3 }
    other.displayPrefs = nil
    other.updateDisplayPrefs { $0.notNow = [C] }
    DisplaySetups.sync(&other, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(33))
    check(other.displayPrefs?.pending.isEmpty ?? true, "a display answered Not now is never asked again")
}

// MARK: New UUIDs, identical monitors

print("displays under new keys")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D, "DELL U2720Q")], now: t0)
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D, "DELL U2720Q")], now: t0) {
        $0.setOverride(D) { $0.screensaverStyle = aurora; $0.frameRateLimit = 60 }
    }
    let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D2, "DELL U2720Q")], previous: [A, D].sorted(), now: at(60))
    let s = lib.displaySetups!
    check(!r.created && s.count == 1 && s[0].displays.contains(D2) && !s[0].displays.contains(D),
          "a display back under a new UUID: matched by name, the setup re-keyed")
    check(s[0].custom[D2]?.screensaverStyle == aurora && s[0].custom[D2]?.frameRateLimit == 60 && lib.displayStyles?[D2]?.presetID == aurora,
          "…its overrides and pin follow it")

    // Two monitors with the same name both new: ambiguous → a new setup, nothing guessed.
    var twin = lib0
    DisplaySetups.sync(&twin, wallpaperPins: &wall, connected: [Conn(D, "DELL"), Conn("E", "DELL")], now: t0)
    let amb = DisplaySetups.sync(&twin, wallpaperPins: &wall, connected: [Conn(D2, "DELL"), Conn("E2", "DELL")], previous: [D, "E"].sorted(), now: at(1))
    check(amb.created && twin.displaySetups?.count == 2, "two same-named displays both renamed: ambiguous, a new setup")

    // Identical monitors without serials ("#2" keys): one setup, each its own overrides.
    let u = "BBBBBBBB-0000-1111-2222-333344445555"
    let twins: [DisplayIdentity.Entry] = [.init(id: 9, uuid: u, x: 1920, y: 0), .init(id: 4, uuid: u, x: 0, y: 0)]
    let keys = DisplayIdentity.keys(twins)
    check(keys[4] == u && keys[9] == u + "#2", "identical monitors: \(u.prefix(8))… and …#2 (left to right)")
    var pair = lib0
    let c2 = [Conn(u, "DELL"), Conn(u + "#2", "DELL")]
    DisplaySetups.edit(&pair, wallpaperPins: &wall, connected: c2, now: t0) { $0.setOverride(u + "#2") { $0.wallpaperOn = false } }
    let again = DisplaySetups.sync(&pair, wallpaperPins: &wall, connected: c2.reversed(), previous: nil, now: at(5))
    check(!again.created && pair.displaySetups?.count == 1 && pair.displaySetups?[0].custom[u + "#2"]?.wallpaperOn == false,
          "the pair matches its setup again (order doesn't matter); the second keeps its own setting")
}

// MARK: States

print("default / custom / spanned")
do {
    var s = DisplaySetup(displays: [A, B, C].sorted(), names: [A: "Built-in", B: "LG", C: "Epson"])
    s.setOverride(B) { $0.music = .off }
    check(s.mode == .custom && s.state(of: B) == .custom && s.state(of: A) == .default, "an override: custom")
    let g = s.span([B, C], style: universe)
    check(g != nil && s.state(of: B) == .spanned(g!) && s.state(of: C) == .spanned(g!) && s.custom[B] == nil,
          "spanning B and C: both spanned, B's custom state gone")
    check(s.span([A]) == nil && s.span([A, "nope"]) == nil, "a span needs two displays of the setup")
    s.removeFromSpan(C)
    check(s.spans.isEmpty && s.state(of: B) == .default && s.state(of: C) == .default,
          "removing one of two: the group dissolves, both back to default (not a stale custom)")
    let g2 = s.span([A, B])!
    s.setState(C, .spanned(g2))
    check(s.span(containing: C)?.members.count == 3, "joining a group")
    s.setOverride(C) { $0.quality = "full" }
    check(s.state(of: C) == .custom && s.span(containing: C) == nil && s.spans.count == 1, "an override takes a display out of its span")
    s.setState(A, .default)
    check(s.spans.isEmpty && s.state(of: A) == .default && s.state(of: B) == .default, "default: out of the span; the span of one dissolves")
    s.setOverride(C) { $0.quality = nil }
    check(s.custom[C] == nil, "the last override reset: no entry left")
    s.setState(B, .custom)
    check(s.mode == .custom && s.effective(B).isEmpty, "custom with nothing overridden plays the default")
    s.setOverride(B) { $0.lockPicture = true }
    s.mode = .same
    check(s.effective(B).isEmpty && s.custom[B]?.lockPicture == true, "same mode: nothing in effect, overrides kept")

    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { st in
        st.span([A, B], style: aurora)
    }
    check(lib.pinnedPreset(display: A, connected: [A, B])?.id == aurora && lib.displayStyles == nil,
          "the saver: a spanned display plays the span's style (no pins for a span)")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { $0.spans[0].screensaver = false }
    check(lib.pinnedPreset(display: A, connected: [A, B]) == nil, "…unless the span leaves the screensaver per display")
}

// MARK: The saver's style resolution

print("the saver asks the setup first")
do {
    var lib = lib0
    lib.displayStyles = [B: DisplayPin(presetID: aurora, name: "LG")]
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == aurora, "no setups yet: the old pin")
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { $0.setOverride(B) { $0.screensaverStyle = standby } }
    lib.displayStyles?[B] = DisplayPin(presetID: universe, name: "LG")    // stale, as an older build might leave it
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == standby, "a setup for this set: its override, not a stale pin")
    check(Playback.effectivePreset(in: lib, now: t0, display: B, connected: [A, B], live: nil).id == standby, "Playback agrees")
    check(lib.pinnedPreset(display: B, connected: [B, C])?.id == universe, "a set with no setup yet (app not run since): the pin")
    check(lib.pinnedPreset(display: nil, connected: [A, B]) == nil && Playback.effectivePreset(in: lib, now: t0, display: nil, live: nil).id == chrome,
          "no display (a thumbnail): the lineup")
    check(Playback.shownPreset(in: lib, now: t0, displays: [A, B], live: nil).id == chrome, "the card names the lineup while one display plays it")

    // A deleted style's overrides go with its pins.
    lib.presets.removeAll { $0.id == standby }
    check(lib.pruneDisplayStyles() && lib.displaySetups?[0].custom[B] == nil && lib.pinnedPreset(display: B, connected: [A, B]) == nil,
          "deleting a style drops it from overrides too")
}

// MARK: The cap

print("old setups are capped")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    for i in 0..<(DisplaySetups.keep + 4) {
        DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn("X\(i)", "Display \(i)")], now: at(Double(i) * 10))
    }
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn("X0", "Display 0")], now: at(1000))
    let all = lib.displaySetups ?? []
    check(all.count == DisplaySetups.keep, "\(DisplaySetups.keep) setups kept (made \(DisplaySetups.keep + 5))")
    check(all.contains { $0.displays.contains("X0") } && all.contains { $0.displays.contains("X\(DisplaySetups.keep + 3)") }
          && !all.contains { $0.displays.contains("X2") }, "the current one and the most recent stay; the oldest go")
    check(DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [], now: at(1001)) == DisplaySetups.Report(), "no displays (headless): nothing")
}

// MARK: Assistants (get_settings / update_settings)

print("MCP: display.<key>.<field>")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    var state = AppSettings.State(library: lib, wallpaper: [:], prefs: [:], ai: AISettings())
    state.displays = [DisplayEntry(key: A, name: builtIn.name, builtIn: true), DisplayEntry(key: B, name: lg.name, builtIn: false)]
    let patch: [String: JSONValue] = ["display.\(B).music": .string("corner"), "display.\(B).frameRateLimit": .string("60"),
                                      "display.\(B).wallpaperStyle": .string("Aurora"), "displays.whenNewDisplayConnects": .string("nothing")]
    guard case .success(let changes) = AppSettings.validate(patch, library: lib) else { check(false, "a per-display patch validates"); exit(1) }
    check(changes.count == 4 && AppSettings.gatedKeys(changes).count == 3, "a per-display patch validates (what plays is gated)")
    try! AppSettings.apply(changes, to: &state, importMedia: { _ in "" })
    let o = state.library.displaySetups?[0].custom[B]
    check(state.library.displaySetups?[0].mode == .custom && o?.music == .corner && o?.frameRateLimit == 60 && o?.wallpaperStyle == aurora,
          "applied to the setup of the connected displays (Customise)")
    if case .object(let pins)? = state.wallpaper["displayStyles"], case .object(let p)? = pins[B] {
        check(p["presetID"]?.stringValue == aurora.uuidString, "the wallpaper pin in wallpaper.json follows")
    } else { check(false, "the wallpaper pin in wallpaper.json follows") }
    check(state.library.displayPrefs?.newDisplay == .nothing, "when a new display connects: nothing")
    let read = AppSettings.read(state)
    if case .object(let per)? = read["displays.perDisplay"], case .object(let lgEntry)? = per[B], case .object(let ov)? = lgEntry["overrides"] {
        check(lgEntry["state"]?.stringValue == "custom" && ov["music"]?.stringValue == "corner" && ov["frameRateLimit"]?.stringValue == "60",
              "get_settings reads it back per display key")
    } else { check(false, "get_settings reads it back per display key") }
    check(read["displays.mode"]?.stringValue == "custom" && read["displays.spans"] == .array([]), "mode and (no) spans read")
    guard case .success(let reset) = AppSettings.validate(["display.\(B).music": .string("default"), "display.\(B).frameRateLimit": .null,
                                                          "display.\(B).wallpaperStyle": .string("default")], library: lib) else { exit(1) }
    try! AppSettings.apply(reset, to: &state, importMedia: { _ in "" })
    check(state.library.displaySetups?[0].custom[B] == nil && state.wallpaper["displayStyles"] == nil, "\"default\" resets each field")
    if case .failure(let e) = AppSettings.validate(["display.\(B).brightness": .number(1), "display.\(B).music": .string("loud")], library: lib) {
        check(e.message.contains("brightness") && e.message.contains("loud"), "unknown fields and values are refused, with words")
    } else { check(false, "unknown fields and values are refused") }
    guard case .success(let away) = AppSettings.validate(["display.\(C).music": .string("off")], library: lib) else { exit(1) }
    check((try? AppSettings.apply(away, to: &state, importMedia: { _ in "" })) == nil, "a display that isn't connected: refused")
    guard case .success(let same) = AppSettings.validate(["displays.mode": .string("same")], library: lib) else { exit(1) }
    try! AppSettings.apply(same, to: &state, importMedia: { _ in "" })
    check(state.library.displaySetups?[0].mode == .same, "displays.mode same")
}

// MARK: Names

print("names")
do {
    let s = DisplaySetup(displays: [A, B, C].sorted(), names: [A: "Built-in Retina Display", B: "LG HDR 4K", C: "Dell U2720Q"])
    check(s.autoName == "Built-in + Dell U2720Q + LG HDR 4K", "built-in first, then by name: \(s.autoName)")
    var n = s
    n.name = "Home desk"
    check(n.title == "Home desk", "a renamed setup keeps its name")
    n.name = ""
    check(n.title == s.autoName, "an empty name falls back")
}

print(failures == 0 ? "all \(passes) checks passed" : "\(failures) FAILED (\(passes) passed)")
exit(failures == 0 ? 0 : 1)
