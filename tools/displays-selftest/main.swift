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
let D3 = "D3D3D3D3-0000-1111-2222-333344445555"
typealias Conn = DisplaySetups.Connected
let builtIn = Conn(A, "Built-in Retina Display", builtIn: true), lg = Conn(B, "LG HDR 4K"), proj = Conn(C, "Epson Projector")
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

var lib0 = base
lib0.activeID = chrome
lib0.rotation = nil
lib0.schedule = nil

func decode(_ obj: [String: Any]) -> Library? {
    try? JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: obj))
}
func libraryJSON(_ lib: Library) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: JSONEncoder().encode(lib)) as! [String: Any]
}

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
    check(s?.mode == .custom && lib.ownSettings(B).screensaverStyle == aurora && lib.ownSettings(B).wallpaperStyle == universe,
          "the LG's screensaver and wallpaper pins became its own settings (Each its own)")
    check(s?.custom.isEmpty == true, "…stored on the display, not in the setup")
    check(lib.ownSettings(A).isEmpty && s.map { lib.displayState(A, in: $0) } == .default && s.map { lib.displayState(B, in: $0) } == .custom,
          "the built-in stays default")
    check(lib.knownDisplay(A)?.isBuiltIn == true && lib.knownDisplay(B)?.name == "LG HDR 4K" && lib.knownDisplay(B)?.isBuiltIn == false
          && lib.knownDisplays?.count == 2, "both displays remembered (name, built-in)")
    check(lib.displayStyles?[B]?.presetID == aurora && lib.displayStyles?[C]?.presetID == standby && wall[B]?.presetID == universe,
          "every pin is kept (older builds still read them; the unplugged one too)")
    check(r.newDisplays.isEmpty && lib.displayPrefs == nil, "the first run asks about no display")
    check(s?.names[B] == "LG HDR 4K" && s?.title == "Built-in + LG HDR 4K", "named from its displays: \(s?.title ?? "-")")
    let again = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(1))
    check(!again.changed && !again.switched && !again.created, "the same displays a minute later: nothing changes")

    var plain = lib0
    var none: [String: DisplayPin] = [:]
    DisplaySetups.sync(&plain, wallpaperPins: &none, connected: [builtIn, lg], now: t0)
    check(plain.displaySetups?.first?.mode == .same && plain.displayStyles == nil, "no pins: Same on all")

    // Round trip, and a library from before setups.
    let enc = JSONEncoder()
    let data = try! enc.encode(lib)
    let back = try! JSONDecoder().decode(Library.self, from: data)
    check(back == lib, "setups and known displays round-trip through library.json")
    var old = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    old["displaySetups"] = nil
    old["knownDisplays"] = nil
    let oldLib = decode(old)
    check(oldLib?.displaySetups == nil && oldLib?.knownDisplays == nil && oldLib?.displayStyles?[B]?.presetID == aurora,
          "a library without setups still decodes (pins only)")
    var bad = old
    bad["displaySetups"] = [["oops": 1]]
    bad["knownDisplays"] = [["name": 7]]
    bad["displayPrefs"] = ["newDisplay": "sometimes"]
    let badLib = decode(bad)
    check(badLib != nil && badLib?.displaySetups == nil && badLib?.knownDisplays == nil && badLib?.displayPrefs?.newDisplay == .ask,
          "malformed setups / known displays / an unknown choice never cost the library")
    check(!(String(data: try! enc.encode(plain), encoding: .utf8)!.contains("displayPrefs")), "default prefs aren't written")
}

// MARK: Older libraries: per-setup overrides move to the displays

print("per-setup overrides → per-display (an older build's library.json)")
do {
    // Home (Each its own, used a week ago): the LG on Aurora at 60 fps. Office (Same on all, used
    // yesterday): the LG's "kept for later" quality and the projector's music; the built-in none.
    let home = UUID(), office = UUID()
    var json = libraryJSON(lib0)
    json["displaySetups"] = [
        ["id": home.uuidString, "displays": [A, B].sorted(), "names": [A: "Built-in Retina Display", B: "LG HDR 4K"],
         "mode": "custom", "custom": [B: ["screensaverStyle": aurora.uuidString, "frameRateLimit": 60]],
         "spans": [], "seen": t0.timeIntervalSince1970 - 7 * 86400],
        ["id": office.uuidString, "displays": [A, B, C].sorted(),
         "names": [A: "Built-in Retina Display", B: "LG HDR 4K", C: "Epson Projector"],
         "mode": "same", "custom": [B: ["quality": "efficient"], C: ["music": "off"]],
         "spans": [["id": UUID().uuidString, "members": [["key": A], ["key": C]], "bezelMM": 0, "fill": "fill", "screensaver": true]],
         "seen": t0.timeIntervalSince1970 - 86400],
    ]
    let lib = decode(json)
    check(lib != nil, "an older library decodes")
    if let lib {
        check(lib.ownSettings(B) == DisplayOverrides(screensaverStyle: aurora, frameRateLimit: 60),
              "the LG takes Home's settings (the setup that played Each its own wins over a newer Same one)")
        check(lib.ownSettings(C).music == .off, "the projector takes Office's (its only one)")
        check(lib.ownSettings(A).isEmpty, "the built-in has none")
        check(lib.displaySetups?.allSatisfy { $0.custom.isEmpty } == true, "no setup keeps overrides any more")
        check(lib.displaySetups?.first { $0.id == office }?.spans.first?.members.map(\.key) == [A, C],
              "spans are untouched (nothing dropped)")
        check(Set(lib.knownDisplays?.map(\.key) ?? []) == [A, B, C] && lib.knownDisplay(C)?.name == "Epson Projector"
              && lib.knownDisplay(A)?.isBuiltIn == true && lib.knownDisplay(C)?.seen == t0.timeIntervalSince1970 - 86400,
              "every display a setup names is remembered (name, built-in from the name, last seen)")
        let out = libraryJSON(lib)
        let written = out["displaySetups"] as? [[String: Any]] ?? []
        check(written.count == 2 && written.allSatisfy { $0["custom"] == nil } && (out["knownDisplays"] as? [Any])?.count == 3,
              "written back without per-setup overrides, with the known displays")
        check(lib.effectiveOverrides(display: B, connected: [A, B]).frameRateLimit == 60
              && lib.effectiveOverrides(display: B, connected: [A, B, C]).isEmpty,
              "Home plays the LG's own settings; Office (Same on all) doesn't")
        let back = try! JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
        check(back == lib, "…and reads back the same")
    }
    // A display that already has settings of its own keeps them.
    json["knownDisplays"] = [["key": B, "name": "LG HDR 4K", "own": ["music": "corner"]]]
    let mixed = decode(json)
    check(mixed?.ownSettings(B) == DisplayOverrides(music: .corner) && mixed?.ownSettings(C).music == .off,
          "a display with its own settings keeps them; the rest move")
}

// MARK: Restoring a setup, growing a new one

print("setups follow the connected displays")
do {
    var lib = lib0
    lib.displayStyles = [B: DisplayPin(presetID: aurora, name: "LG HDR 4K")]
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    let home = lib.displaySetups![0].id

    // Unplug the LG: a new setup grown from Home.
    var r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn], previous: [A, B].sorted(), now: at(10))
    check(r.created && r.switched && r.newDisplays.isEmpty, "laptop only: a new setup, no new display to ask about")
    check(lib.displaySetups?.count == 2 && lib.displayStyles?[B]?.presetID == aurora, "the LG's pin stays while it's away")
    check(lib.displaySetups?.first { $0.displays == [A] }?.title == "Built-in only", "named “Built-in only”")
    check(lib.knownDisplay(B)?.own.screensaverStyle == aurora, "the LG is remembered with its own settings while it's away")

    // A stale pin while away (an older build): plugging back in restores Home — the setup wins.
    lib.displayStyles?[B] = DisplayPin(presetID: standby, name: "LG HDR 4K")
    r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A], now: at(20))
    check(r.switched && !r.created && r.current == home, "back at the desk: Home comes back")
    check(lib.displayStyles?[B]?.presetID == aurora, "…and its LG style with it (the pin follows the display's own setting)")

    // A card's Displays menu (pins) while the set is unchanged: the pins win.
    lib.displayStyles?[A] = DisplayPin(presetID: universe, name: "Built-in")
    wall[B] = DisplayPin(presetID: chrome, name: "LG HDR 4K")
    r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(21))
    check(!r.switched && lib.ownSettings(A).screensaverStyle == universe && lib.ownSettings(B).wallpaperStyle == chrome,
          "pins set from a card become the displays' own settings")

    // "Same on All Displays" (pins cleared) clears the styles; other settings stay.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: B, now: at(22)) { $0.quality = "efficient" }
    lib.displayStyles = nil
    wall = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(23))
    check(lib.ownSettings(A).isEmpty && lib.ownSettings(B).screensaverStyle == nil && lib.ownSettings(B).quality == "efficient",
          "clearing every pin clears the styles, keeps the LG's quality")

    // Same on all: pins go, the display's settings stay for later.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: B, now: at(24)) { $0.screensaverStyle = aurora }
    check(lib.displayStyles?[B]?.presetID == aurora, "a display's own style is mirrored to the pin")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(25)) { $0.setPlay(.same, order: [A, B]) }
    check(lib.displayStyles?[B] == nil && lib.ownSettings(B).screensaverStyle == aurora, "Same on all: no pins; its settings kept")
    check(lib.pinnedPreset(display: B, connected: [A, B]) == nil, "…and the saver plays the lineup on the LG")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(26)) { $0.setPlay(.each, order: [A, B]) }
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == aurora, "Each its own again: the LG's style is back")

    // A projector joins: the new set grows from Home; the projector is new → asked about.
    r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(30))
    let three = lib.displaySetups!.first { $0.displays.count == 3 }!
    check(r.created && r.newDisplays == [C] && three.mode == .custom && lib.effectiveOverrides(B, in: three).screensaverStyle == aurora,
          "a projector joins: the LG keeps its style, the projector is new")
    check(lib.displayPrefs?.pending[C] == "Epson Projector", "…and waits for the card (Ask)")
    lib.updateDisplayPrefs { $0.answer(C, notNow: true) }
    check(lib.displayPrefs?.pending.isEmpty == true && lib.displayPrefs?.notNow == [C], "Not now: remembered")

    var other = lib
    func fresh(_ l: inout Library) {
        l.displaySetups = l.displaySetups?.filter { $0.displays.count < 3 }
        l.forgetDisplay(C)
        l.displayPrefs = nil
    }
    fresh(&other)
    DisplaySetups.sync(&other, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(31))
    check(other.displayPrefs?.pending[C] != nil, "Ask (default) lists the new display")
    fresh(&other)
    other.updateDisplayPrefs { $0.newDisplay = .same }
    DisplaySetups.sync(&other, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(32))
    check(other.displayPrefs?.pending.isEmpty ?? true, "Use same as others: nothing to ask")
    fresh(&other)
    other.updateDisplayPrefs { $0.notNow = [C] }
    DisplaySetups.sync(&other, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(33))
    check(other.displayPrefs?.pending.isEmpty ?? true, "a display answered Not now is never asked again")
    var seenBefore = lib
    seenBefore.displaySetups = seenBefore.displaySetups?.filter { $0.displays.count < 3 }
    seenBefore.displayPrefs = nil
    DisplaySetups.sync(&seenBefore, wallpaperPins: &wall, connected: [builtIn, lg, proj], previous: [A, B].sorted(), now: at(34))
    check(seenBefore.displayPrefs?.pending.isEmpty ?? true, "a display remembered before isn't new (even in a combination never seen)")
}

// MARK: A display's settings travel with it

print("a display carries its settings to another desk")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    let dellD = Conn(D, "DELL U2720Q")
    // Home: built-in + LG, Each its own, the LG with its own music and frame rate.
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { $0.setPlay(.each, order: [A, B]) }
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: B, takeEffect: false, now: t0) {
        $0.music = .corner; $0.frameRateLimit = 30; $0.screensaverStyle = aurora
    }
    // The laptop alone, set to Same on all.
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn], previous: [A, B].sorted(), now: at(10))
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [builtIn], now: at(11)) { $0.setPlay(.same, order: [A]) }
    // The office: the LG beside a DELL — a combination never seen, grown from the laptop's Same.
    let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [lg, dellD], previous: [A], now: at(20))
    let officeSetup = lib.displaySetups!.first { $0.displays == [B, D].sorted() }!
    check(r.created && officeSetup.mode == .custom, "a new desk with a display that has settings of its own plays Each its own")
    check(lib.effectiveOverrides(B, in: officeSetup) == lib.ownSettings(B) && lib.ownSettings(B).music == .corner,
          "the LG's own settings come back on the office desk")
    check(lib.musicSpec(display: B, connected: [B, D]).displayMode == .corner && lib.pinnedPreset(display: B, connected: [B, D])?.id == aurora
          && lib.displayStyles?[B]?.presetID == aurora, "…the saver plays them there (its music, its style; the pin follows)")
    check(lib.effectiveOverrides(D, in: officeSetup).isEmpty, "the DELL plays the default")
    // A change at the office is the LG's: Home sees it too.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [lg, dellD], key: B, takeEffect: false, now: at(21)) { $0.music = .off }
    check(lib.effectiveOverrides(display: B, connected: [A, B]).music == .off, "a change made at the office is there at home")
    // Same on all at the office: not in effect there, kept.
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: [lg, dellD], now: at(22)) { $0.setPlay(.same, order: [B, D]) }
    check(lib.effectiveOverrides(display: B, connected: [B, D]).isEmpty && lib.ownSettings(B).music == .off
          && lib.effectiveOverrides(display: B, connected: [A, B]).music == .off,
          "Same on all at the office: not in effect there; still the LG's at home")
    // An unplugged display's settings can change too (Settings › Displays, an assistant).
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [lg, dellD], key: A, now: at(23)) { $0.quality = "balanced" }
    check(lib.ownSettings(A).quality == "balanced" && lib.displaySetups!.first { $0.displays == [B, D].sorted() }!.mode == .same,
          "a remembered display's settings change without touching this desk")
    check(lib.displayStyles?[A] == nil, "…and no pin is written for a display that isn't connected")
    // Forget.
    var f = lib
    f.forgetDisplay(A)
    check(f.knownDisplay(A) == nil && f.ownSettings(A).isEmpty, "Forget drops a remembered display and its settings")
}

// MARK: New UUIDs, identical monitors

print("displays under new keys")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D, "DELL U2720Q")], now: t0)
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D, "DELL U2720Q")], key: D, now: t0) {
        $0.screensaverStyle = aurora; $0.frameRateLimit = 60
    }
    let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D2, "DELL U2720Q")], previous: [A, D].sorted(), now: at(60))
    let s = lib.displaySetups!
    check(!r.created && s.count == 1 && s[0].displays.contains(D2) && !s[0].displays.contains(D),
          "a display back under a new UUID: matched by name, the setup re-keyed")
    check(lib.ownSettings(D2).screensaverStyle == aurora && lib.ownSettings(D2).frameRateLimit == 60 && lib.displayStyles?[D2]?.presetID == aurora
          && lib.knownDisplay(D) == nil, "…its own settings and pin follow it (remembered under the new key)")
    check(r.newDisplays.isEmpty, "…and it isn't asked about as new")

    // Back under yet another UUID, in a combination never seen: the setup can't match, the display does.
    let r3 = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, Conn(D3, "DELL U2720Q"), proj], previous: [A, D2].sorted(), now: at(70))
    check(r3.created && lib.ownSettings(D3).frameRateLimit == 60 && lib.knownDisplay(D2) == nil && r3.newDisplays == [C],
          "a new desk: the DELL is found again by name, its settings with it; only the projector is new")

    // Two remembered displays with one name, one new one connected: never guessed.
    var guess = lib0
    guess.knownDisplays = [KnownDisplay(key: "OLD1", name: "DELL", own: DisplayOverrides(music: .off)),
                           KnownDisplay(key: "OLD2", name: "DELL", own: DisplayOverrides(music: .corner))]
    DisplaySetups.sync(&guess, wallpaperPins: &wall, connected: [Conn("NEW", "DELL")], now: t0)
    check(guess.ownSettings("NEW").isEmpty && guess.knownDisplay("OLD1") != nil && guess.knownDisplay("OLD2") != nil,
          "two remembered displays with the same name: ambiguous, nothing guessed")

    // Two monitors with the same name both new: ambiguous → a new setup, nothing guessed.
    var twin = lib0
    DisplaySetups.sync(&twin, wallpaperPins: &wall, connected: [Conn(D, "DELL"), Conn("E", "DELL")], now: t0)
    let amb = DisplaySetups.sync(&twin, wallpaperPins: &wall, connected: [Conn(D2, "DELL"), Conn("E2", "DELL")], previous: [D, "E"].sorted(), now: at(1))
    check(amb.created && twin.displaySetups?.count == 2 && twin.knownDisplay(D) != nil, "two same-named displays both renamed: ambiguous, a new setup")

    // Identical monitors without serials ("#2" keys): one setup, each its own settings.
    let u = "BBBBBBBB-0000-1111-2222-333344445555"
    let twins: [DisplayIdentity.Entry] = [.init(id: 9, uuid: u, x: 1920, y: 0), .init(id: 4, uuid: u, x: 0, y: 0)]
    let keys = DisplayIdentity.keys(twins)
    check(keys[4] == u && keys[9] == u + "#2", "identical monitors: \(u.prefix(8))… and …#2 (left to right)")
    var pair = lib0
    let c2 = [Conn(u, "DELL (1)"), Conn(u + "#2", "DELL (2)")]
    DisplaySetups.editDisplay(&pair, wallpaperPins: &wall, connected: c2, key: u + "#2", now: t0) { $0.wallpaperOn = false }
    let again = DisplaySetups.sync(&pair, wallpaperPins: &wall, connected: c2.reversed(), previous: nil, now: at(5))
    check(!again.created && pair.displaySetups?.count == 1 && pair.ownSettings(u + "#2").wallpaperOn == false && pair.ownSettings(u).isEmpty,
          "the pair matches its setup again (order doesn't matter); the second keeps its own setting")

    // Remembered generously: a few dozen, the connected ones always.
    var many = lib0
    for i in 0..<(Library.keepKnownDisplays + 6) {
        DisplaySetups.sync(&many, wallpaperPins: &wall, connected: [builtIn, Conn("K\(i)", "Display \(i)")], now: at(Double(i) * 10))
    }
    let list = many.knownDisplays ?? []
    check(list.count == Library.keepKnownDisplays && list.contains { $0.key == A }
          && list.contains { $0.key == "K\(Library.keepKnownDisplays + 5)" } && !list.contains { $0.key == "K0" },
          "\(Library.keepKnownDisplays) displays remembered (the most recent; connected ones always)")
}

// MARK: How a setup plays

print("same / each / picture")
do {
    var p = DisplaySetup(displays: [A, B, C].sorted(), names: [A: "Built-in", B: "LG", C: "Epson"])
    check(p.play == .same, "a new setup plays Same on all")
    p.setPlay(.picture, order: [A, B, C])
    check(p.play == .picture && p.spans.count == 1 && p.spans[0].members.map(\.key) == [A, B, C] && p.mode == .same
          && p.spans[0].members[1].name == "LG", "One picture: every display, in the roster's order (named)")
    p.spans[0].members[1].originMM = CGPoint(x: 700, y: 10)
    p.spans[0].bezelMM = 9
    p.removeFromSpan(C)
    p.setPlay(.each, order: [A, B, C])
    check(p.play == .each && p.spans.isEmpty && p.spansOff?.count == 1 && p.mode == .custom, "Each its own: the picture is kept for later")
    let coded = try! JSONDecoder().decode(DisplaySetup.self, from: JSONEncoder().encode(p))
    check(coded == p, "…through library.json too")
    p.setPlay(.picture, order: [A, B, C])
    check(p.play == .picture && p.spans.first?.bezelMM == 9 && p.spans.first?.members.map(\.key) == [A, B]
          && p.spans.first?.members[1].originMM == CGPoint(x: 700, y: 10) && p.spansOff == nil,
          "One picture again: its displays and arrangement come back")
    p.setPlay(.same, order: [A, B, C])
    check(p.play == .same && p.mode == .same && p.spans.isEmpty, "Same on all")
    var one = DisplaySetup(displays: [A])
    one.setPlay(.picture, order: [A])
    check(one.play == .same && one.spans.isEmpty, "One picture needs two displays")
    var trimmed = DisplaySetup(displays: [A, B].sorted())
    trimmed.spansOff = [SpanGroup(members: [SpanMember(key: A), SpanMember(key: C)])]
    trimmed.setPlay(.picture, order: [A, B])
    check(trimmed.spans.first?.members.map(\.key) == [A, B], "a kept picture that no longer fits these displays: every display instead")
    // An older setup decodes without the new fields.
    let older = try? JSONDecoder().decode(DisplaySetup.self, from: Data("{\"displays\":[\"\(A)\"],\"mode\":\"sideways\"}".utf8))
    check(older?.mode == .same && older?.spans.isEmpty == true && older?.spansOff == nil, "a setup with missing fields or an unknown mode still decodes")

    // States
    var lib = lib0
    var s = DisplaySetup(displays: [A, B, C].sorted(), names: [A: "Built-in", B: "LG", C: "Epson"])
    DisplaySetups.takeOwn(&lib, &s, B) { $0.music = .off }
    check(s.mode == .custom && lib.displayState(B, in: s) == .custom && lib.displayState(A, in: s) == .default, "a setting of its own: custom")
    let g = s.span([B, C], style: universe)
    check(g != nil && lib.displayState(B, in: s) == .spanned(g!) && lib.displayState(C, in: s) == .spanned(g!)
          && lib.ownSettings(B).music == .off && lib.effectiveOverrides(B, in: s).isEmpty,
          "spanning B and C: both spanned; B's own settings stay with it, not in effect")
    check(s.span([A]) == nil && s.span([A, "nope"]) == nil, "a span needs two displays of the setup")
    s.removeFromSpan(C)
    check(s.spans.isEmpty && lib.displayState(B, in: s) == .custom && lib.displayState(C, in: s) == .default,
          "removing one of two: the group dissolves; B plays its own settings again")
    let g2 = s.span([A, B])!
    s.setState(C, .spanned(g2))
    check(s.span(containing: C)?.members.count == 3, "joining a group")
    DisplaySetups.takeOwn(&lib, &s, C) { $0.quality = "full" }
    check(lib.displayState(C, in: s) == .custom && s.span(containing: C) == nil && s.spans.count == 1,
          "an assistant's setting takes a display out of its span")
    s.setState(A, .default)
    check(s.spans.isEmpty && lib.displayState(A, in: s) == .default && lib.displayState(B, in: s) == .custom,
          "default: out of the span; the span of one dissolves")
    lib.updateOwnSettings(C) { $0.quality = nil }
    check(lib.ownSettings(C).isEmpty && lib.displayState(C, in: s) == .default, "the last setting reset: nothing of its own")
    s.mode = .same
    check(lib.effectiveOverrides(B, in: s).isEmpty && lib.ownSettings(B).music == .off, "Same on all: nothing in effect, its settings kept")

    var sl = lib0
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.edit(&sl, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { st in
        st.span([A, B], style: aurora)
    }
    check(sl.pinnedPreset(display: A, connected: [A, B])?.id == aurora && sl.displayStyles == nil,
          "the saver: a spanned display plays the span's style (no pins for a span)")
    DisplaySetups.edit(&sl, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { $0.spans[0].screensaver = false }
    check(sl.pinnedPreset(display: A, connected: [A, B]) == nil, "…unless the span leaves the screensaver per display")
    DisplaySetups.edit(&sl, wallpaperPins: &wall, connected: [builtIn, lg], now: t0) { $0.setPlay(.each, order: [A, B]) }
    check(sl.displaySetups?[0].spans.isEmpty == true && sl.pinnedPreset(display: A, connected: [A, B]) == nil
          && SpanHosting.plan(sl, displays: [SpanDisplay(key: A, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), pixels: CGSize(width: 3024, height: 1964)),
                                              SpanDisplay(key: B, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), pixels: CGSize(width: 5120, height: 2880))]).isEmpty,
          "Each its own: no span is hosted (the picture is only kept)")
}

// MARK: The saver's style resolution

print("the saver asks the setup first")
do {
    var lib = lib0
    lib.displayStyles = [B: DisplayPin(presetID: aurora, name: "LG")]
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == aurora, "no setups yet: the old pin")
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: B, now: t0) { $0.screensaverStyle = standby }
    lib.displayStyles?[B] = DisplayPin(presetID: universe, name: "LG")    // stale, as an older build might leave it
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == standby, "a setup for this set: the display's own style, not a stale pin")
    check(Playback.effectivePreset(in: lib, now: t0, display: B, connected: [A, B], live: nil).id == standby, "Playback agrees")
    check(lib.pinnedPreset(display: B, connected: [B, C])?.id == universe, "a set with no setup yet (app not run since): the pin")
    check(lib.pinnedPreset(display: nil, connected: [A, B]) == nil && Playback.effectivePreset(in: lib, now: t0, display: nil, live: nil).id == chrome,
          "no display (a thumbnail): the lineup")
    check(Playback.shownPreset(in: lib, now: t0, displays: [A, B], live: nil).id == chrome, "the card names the lineup while one display plays it")

    // A deleted style goes from the displays' own settings too.
    lib.presets.removeAll { $0.id == standby }
    check(lib.pruneDisplayStyles() && lib.ownSettings(B).screensaverStyle == nil && lib.pinnedPreset(display: B, connected: [A, B]) == nil,
          "deleting a style drops it from the displays' settings too")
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
    check((lib.knownDisplays ?? []).count == DisplaySetups.keep + 5, "…while every display stays remembered")
    check(DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [], now: at(1001)) == DisplaySetups.Report(), "no displays (headless): nothing")
}

// MARK: Assistants (get_settings / update_settings)

print("MCP: display.<key>.<field>")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
    lib.updateOwnSettings(C, name: "Epson Projector") { $0.lockPicture = false }    // remembered, not connected
    var state = AppSettings.State(library: lib, wallpaper: [:], prefs: [:], ai: AISettings())
    state.displays = [DisplayEntry(key: A, name: builtIn.name, builtIn: true), DisplayEntry(key: B, name: lg.name, builtIn: false)]
    let patch: [String: JSONValue] = ["display.\(B).music": .string("corner"), "display.\(B).frameRateLimit": .string("60"),
                                      "display.\(B).wallpaperStyle": .string("Aurora"), "displays.whenNewDisplayConnects": .string("nothing")]
    guard case .success(let changes) = AppSettings.validate(patch, library: lib) else { check(false, "a per-display patch validates"); exit(1) }
    check(changes.count == 4 && AppSettings.gatedKeys(changes).count == 3, "a per-display patch validates (what plays is gated)")
    try! AppSettings.apply(changes, to: &state, importMedia: { _ in "" })
    let o = state.library.ownSettings(B)
    check(state.library.displaySetups?[0].mode == .custom && o.music == .corner && o.frameRateLimit == 60 && o.wallpaperStyle == aurora,
          "stored on the display; the desk plays Each its own (custom)")
    check(state.library.displaySetups?[0].custom.isEmpty == true, "…nothing per setup")
    if case .object(let pins)? = state.wallpaper["displayStyles"], case .object(let p)? = pins[B] {
        check(p["presetID"]?.stringValue == aurora.uuidString, "the wallpaper pin in wallpaper.json follows")
    } else { check(false, "the wallpaper pin in wallpaper.json follows") }
    check(state.library.displayPrefs?.newDisplay == .nothing, "when a new display connects: nothing")
    var read = AppSettings.read(state)
    if case .object(let per)? = read["displays.perDisplay"], case .object(let lgEntry)? = per[B], case .object(let ov)? = lgEntry["overrides"] {
        check(lgEntry["state"]?.stringValue == "custom" && ov["music"]?.stringValue == "corner" && ov["frameRateLimit"]?.stringValue == "60",
              "get_settings reads it back per display key")
    } else { check(false, "get_settings reads it back per display key") }
    if case .object(let away)? = read["displays.remembered"], case .object(let e)? = away[C], case .object(let ov)? = e["overrides"] {
        check(e["name"]?.stringValue == "Epson Projector" && ov["lockPicture"]?.boolValue == false && away[A] == nil,
              "displays.remembered: the projector (not connected) with its own settings")
    } else { check(false, "displays.remembered lists the projector") }
    check(read["displays.mode"]?.stringValue == "custom" && read["displays.spans"] == .array([]), "mode and (no) spans read")
    guard case .success(let reset) = AppSettings.validate(["display.\(B).music": .string("default"), "display.\(B).frameRateLimit": .null,
                                                          "display.\(B).wallpaperStyle": .string("default")], library: lib) else { exit(1) }
    try! AppSettings.apply(reset, to: &state, importMedia: { _ in "" })
    check(state.library.ownSettings(B).isEmpty && state.wallpaper["displayStyles"] == nil, "\"default\" resets each field")
    if case .failure(let e) = AppSettings.validate(["display.\(B).brightness": .number(1), "display.\(B).music": .string("loud")], library: lib) {
        check(e.message.contains("brightness") && e.message.contains("loud"), "unknown fields and values are refused, with words")
    } else { check(false, "unknown fields and values are refused") }
    guard case .success(let away) = AppSettings.validate(["display.\(C).music": .string("off")], library: lib) else { exit(1) }
    try! AppSettings.apply(away, to: &state, importMedia: { _ in "" })
    check(state.library.ownSettings(C).music == .off && state.library.ownSettings(C).lockPicture == false
          && state.library.displayStyles?[C] == nil, "a remembered display's setting: stored on it, no pin")
    guard case .success(let nobody) = AppSettings.validate(["display.NOPE.music": .string("off")], library: lib) else { exit(1) }
    check((try? AppSettings.apply(nobody, to: &state, importMedia: { _ in "" })) == nil, "a display never seen: refused")
    guard case .success(let pic) = AppSettings.validate(["displays.mode": .string("picture")], library: lib) else { exit(1) }
    try! AppSettings.apply(pic, to: &state, importMedia: { _ in "" })
    read = AppSettings.read(state)
    check(state.library.displaySetups?[0].spans.first?.members.map(\.key) == [A, B] && read["displays.mode"]?.stringValue == "picture",
          "displays.mode picture: one picture across both")
    guard case .success(let each) = AppSettings.validate(["displays.mode": .string("custom")], library: lib) else { exit(1) }
    try! AppSettings.apply(each, to: &state, importMedia: { _ in "" })
    check(state.library.displaySetups?[0].spans.isEmpty == true && state.library.displaySetups?[0].spansOff?.count == 1,
          "displays.mode custom: the picture is kept for later")
    guard case .success(let same) = AppSettings.validate(["displays.mode": .string("same")], library: lib) else { exit(1) }
    try! AppSettings.apply(same, to: &state, importMedia: { _ in "" })
    check(state.library.displaySetups?[0].mode == .same, "displays.mode same")
    if case .failure = AppSettings.validate(["displays.mode": .string("mirror")], library: lib) {
        check(true, "an unknown mode is refused")
    } else { check(false, "an unknown mode is refused") }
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
