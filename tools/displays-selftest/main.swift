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
          && lib.knownDisplays?.count == 3, "both displays remembered (name, built-in)")
    check(lib.knownDisplay(C)?.name == "Epson Projector" && lib.ownSettings(C).screensaverStyle == standby,
          "…and the unplugged projector, with its pin as its own setting")
    check(lib.displayStyles?[B]?.presetID == aurora && lib.displayStyles?[C]?.presetID == standby && wall[B]?.presetID == universe,
          "every pin is kept (older builds still read them; the unplugged one too)")
    check(r.newDisplays.isEmpty && lib.displayPrefs == nil, "the first run asks about no display")
    check(s?.names[B] == "LG HDR 4K" && s?.title == "Built-in + LG HDR 4K", "named from its displays: \(s?.title ?? "-")")
    let again = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(1))
    check(!again.changed && !again.switched && !again.created, "the same displays a minute later: nothing changes")
    do {
        var lib = lib, wall = wall
        DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, proj], previous: [A, B].sorted(), now: at(2))
        check(lib.displayStyles?[C]?.presetID == standby && lib.ownSettings(C).screensaverStyle == standby,
              "the projector plugged in after the update: its style is still its own")
        DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, proj], now: at(3))
        check(lib.displayStyles?[C]?.presetID == standby, "…and stays")
    }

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
              && lib.effectiveOverrides(display: B, connected: [A, B, C]).frameRateLimit == 60,
              "Home plays the LG's own settings; so does Office (Same on all, but A + C span: a display left out of a picture plays its own)")
        let back = try! JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
        check(back == lib, "…and reads back the same")
    }
    // A display that already has settings of its own keeps them.
    json["knownDisplays"] = [["key": B, "name": "LG HDR 4K", "own": ["music": "corner"]]]
    let mixed = decode(json)
    check(mixed?.ownSettings(B) == DisplayOverrides(music: .corner) && mixed?.ownSettings(C).music == .off,
          "a display with its own settings keeps them; the rest move")
}

// MARK: 1.8 — own settings always apply; an older Same-on-all desk is settled once

print("1.8: own settings always apply (older Same-on-all desks settled once)")
do {
    let home = UUID(), office = UUID(), studio = UUID(), spanned = UUID()
    let lgOwn: [String: Any] = ["screensaverStyle": aurora.uuidString, "quality": "efficient"]
    // An older build's library: Home plays Same on all with the LG's settings DORMANT (set under
    // Each its own, then switched back); the projector's music is in effect at the Studio (Each
    // its own) and dormant at the Office (Same on all); a spanned Same-on-all desk.
    var json = libraryJSON(lib0)
    json["knownDisplays"] = [["key": A, "name": "Built-in Retina Display", "builtIn": true],
                             ["key": B, "name": "LG HDR 4K", "own": lgOwn],
                             ["key": C, "name": "Epson Projector", "own": ["music": "off"]],
                             ["key": D, "name": "DELL U2720Q", "own": ["frameRateLimit": 30]]]
    json["displaySetups"] = [
        ["id": home.uuidString, "displays": [A, B].sorted(), "names": [A: "Built-in Retina Display", B: "LG HDR 4K"],
         "mode": "same", "spans": [], "seen": t0.timeIntervalSince1970 - 60],
        ["id": office.uuidString, "displays": [A, C].sorted(), "names": [A: "Built-in Retina Display", C: "Epson Projector"],
         "mode": "same", "spans": [], "seen": t0.timeIntervalSince1970 - 86400],
        ["id": studio.uuidString, "displays": [C], "names": [C: "Epson Projector"], "mode": "custom", "spans": [],
         "seen": t0.timeIntervalSince1970 - 2 * 86400],
        ["id": spanned.uuidString, "displays": [A, D].sorted(), "names": [A: "Built-in Retina Display", D: "DELL U2720Q"],
         "mode": "same", "spans": [["id": UUID().uuidString, "members": [["key": A], ["key": D]]]],
         "seen": t0.timeIntervalSince1970 - 3 * 86400],
    ]
    guard var lib = decode(json) else { check(false, "an older library decodes"); exit(1) }
    check(lib.displaySetups?.allSatisfy { !$0.settled } == true, "read from an older build: no setup is settled yet")
    check(lib.screensaverContent(display: B, connected: [A, B]) == .style(nil) && lib.effectiveOverrides(display: B, connected: [A, B]).isEmpty,
          "…and until it is, 1.7.x's rule holds (the saver plays Home's LG as before)")
    var wall: [String: DisplayPin] = [:]
    let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: t0)
    check(r.settled && r.changed && lib.displaySetups?.allSatisfy(\.settled) == true, "the first sync settles every setup")
    check(lib.ownSettings(B).isEmpty && lib.knownDisplay(B)?.putAside == DisplayOverrides(screensaverStyle: aurora, quality: "efficient"),
          "Home's dormant LG settings are put aside (kept, not applied)")
    check(lib.screensaverContent(display: B, connected: [A, B]) == .style(nil) && lib.displayStyles?[B] == nil && wall[B] == nil,
          "…so what plays at Home doesn't change (no pin either)")
    check(lib.ownSettings(C).music == .off && lib.knownDisplay(C)?.putAside == nil,
          "the projector's settings are in effect at the Studio: kept, so they now apply at the Office too")
    check(lib.effectiveOverrides(display: C, connected: [A, C]).music == .off, "…the Office plays them (settings belong to the display)")
    check(lib.ownSettings(D).frameRateLimit == 30, "a spanned Same-on-all desk applied own settings already: nothing put aside")
    check(lib.displaySetups?.first { $0.id == home }?.mode == .same, "mode is left as it was (older builds and displays.mode read it)")
    let again = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(1))
    check(!again.settled && !again.changed, "once: the next sync changes nothing")

    // A downgrade round trip: 1.7.x (app or saver) rewrites the library with only the keys it
    // knows — a remembered display's key / name / builtIn / own / seen, a setup without `settled`.
    // The put-aside settings ride in `own`, so they survive; the `aside` marker doesn't.
    let settledJSON = libraryJSON(lib)
    let settledKnown = settledJSON["knownDisplays"] as? [[String: Any]] ?? []
    let bJSON = settledKnown.first { $0["key"] as? String == B }
    check((bJSON?["own"] as? [String: Any])?["screensaverStyle"] as? String == aurora.uuidString
          && (bJSON?["own"] as? [String: Any])?["quality"] as? String == "efficient"
          && Set(bJSON?["aside"] as? [String] ?? []) == ["screensaver", "quality"] && bJSON?["putAside"] == nil,
          "put-aside settings are written inside own (which 1.7.x keeps), marked by aside")
    func olderBuildRewrite(_ json: [String: Any]) -> [String: Any] {
        var o = json
        let known = (json["knownDisplays"] as? [[String: Any]] ?? []).map { k -> [String: Any] in
            var r = k.filter { ["key", "name", "builtIn", "seen"].contains($0.key) }
            if let own = k["own"] as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: own),
               let old = try? JSONDecoder().decode(Old171Overrides.self, from: data),
               let back = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) { r["own"] = back }
            return r
        }
        o["knownDisplays"] = known
        o["displaySetups"] = (json["displaySetups"] as? [[String: Any]] ?? []).map { var w = $0; w["settled"] = nil; return w }
        return o
    }
    guard var downgraded = decode(olderBuildRewrite(settledJSON)) else { check(false, "a 1.7.x rewrite decodes"); exit(1) }
    check(downgraded.knownDisplay(B)?.own == DisplayOverrides(screensaverStyle: aurora, quality: "efficient")
          && downgraded.knownDisplay(B)?.putAside == nil && downgraded.displaySetups?.allSatisfy { !$0.settled } == true,
          "after a 1.7.x rewrite: the LG's settings are all still there (as own settings), the marker and settled gone")
    check(downgraded.screensaverContent(display: B, connected: [A, B]) == .style(nil),
          "…until the next sync 1.7.x's rule holds: Home (Same on all) still plays the default")
    var wallDown: [String: DisplayPin] = [:]
    DisplaySetups.sync(&downgraded, wallpaperPins: &wallDown, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(1))
    check(downgraded.displaySetups?.allSatisfy(\.settled) == true && downgraded.ownSettings(B).isEmpty
          && downgraded.knownDisplay(B)?.putAside == DisplayOverrides(screensaverStyle: aurora, quality: "efficient"),
          "the next sync settles again: the LG's settings put back aside, nothing lost")
    check(downgraded.screensaverContent(display: B, connected: [A, B]) == .style(nil) && downgraded.displayStyles?[B] == nil
          && wallDown[B] == nil && downgraded.ownSettings(C).music == .off && downgraded.knownDisplay(C)?.putAside == nil,
          "…what plays never changed (Home's LG the default, the projector's own music still in effect)")
    var revived = downgraded
    revived.bringBack([B])
    check(revived.ownSettings(B) == DisplayOverrides(screensaverStyle: aurora, quality: "efficient") && revived.knownDisplay(B)?.putAside == nil,
          "…and displays.mode custom still brings them back")
    // A pre-release 1.8 library (put-aside settings under their own key) still reads.
    let pre = decodeJSON(KnownDisplay.self, "{\"key\":\"K\",\"own\":{\"music\":\"off\"},\"putAside\":{\"quality\":\"efficient\",\"music\":\"corner\"}}")
    check(pre?.own == DisplayOverrides(music: .off) && pre?.putAside == DisplayOverrides(quality: "efficient"),
          "a pre-release putAside key is read (a field set again since: the newer one)")

    // The 1.8 rule itself: a setting made on a settled Same-on-all desk plays at once.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: B, takeEffect: false, now: at(2)) {
        $0.wallpaper = .color("#112233")
    }
    check(lib.wallpaperContent(display: B, connected: [A, B]) == .color("#112233") && lib.displaySetups?.first { $0.id == home }?.mode == .same,
          "a setting made now plays at once (mode untouched by takeEffect false)")
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(3))
    check(lib.ownSettings(B).wallpaper == .color("#112233"), "…and a later sync never puts it aside (settled)")
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: A, now: at(4)) { $0.screensaverStyle = universe }
    check(lib.displaySetups?.first { $0.id == home }?.mode == .custom && lib.displayStyles?[A]?.presetID == universe,
          "Settings › Displays' edits (takeEffect) set mode custom, so 1.7.x plays them too")

    // Written and read back; an older build that drops `settled` gets the same rule again.
    let out = libraryJSON(lib)
    let written = out["displaySetups"] as? [[String: Any]] ?? []
    let known = out["knownDisplays"] as? [[String: Any]] ?? []
    check(written.allSatisfy { $0["settled"] as? Bool == true }, "settled is written")
    check(Set(known.first { $0["key"] as? String == B }?["aside"] as? [String] ?? []) == ["screensaver", "quality"],
          "put-aside settings are marked (aside)")
    let back = try! JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
    check(back == lib, "…and read back the same")
    var rewritten = out
    rewritten["displaySetups"] = written.map { var w = $0; w["settled"] = nil; if w["id"] as? String == home.uuidString { w["mode"] = "same" }; return w }
    guard var older = decode(rewritten) else { check(false, "an older build's rewrite decodes"); exit(1) }
    DisplaySetups.sync(&older, wallpaperPins: &wall, connected: [builtIn, lg], previous: [A, B].sorted(), now: at(5))
    check(older.displaySetups?.allSatisfy(\.settled) == true && older.ownSettings(B).isEmpty
          && older.knownDisplay(B)?.putAside?.wallpaper == .color("#112233") && older.knownDisplay(B)?.putAside?.quality == "efficient",
          "an older build switched Home back to Same on all: settled again, the newer settings put aside over the older")

    // A new desk made by this build is settled from the start.
    var fresh = lib0
    var none: [String: DisplayPin] = [:]
    DisplaySetups.sync(&fresh, wallpaperPins: &none, connected: [builtIn, lg], now: t0)
    check(fresh.displaySetups?.first?.settled == true && fresh.displaySetups?.first?.ownSettingsApply == true, "a new setup is settled")
    check(fresh.play(of: fresh.displaySetups![0]) == .same, "nothing of its own: reads same")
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

    // displays.mode same: pins go, the display's settings are put aside (kept) for later.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: [builtIn, lg], key: B, now: at(24)) { $0.screensaverStyle = aurora }
    check(lib.displayStyles?[B]?.presetID == aurora, "a display's own style is mirrored to the pin")
    DisplaySetups.editAll(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(25)) { l, s in
        DisplaySetups.setPlay(&l, &s, .same, order: [A, B])
    }
    check(lib.displayStyles?[B] == nil && lib.ownSettings(B).isEmpty && lib.knownDisplay(B)?.putAside?.screensaverStyle == aurora
          && lib.knownDisplay(B)?.putAside?.quality == "efficient", "same: no pins; its settings put aside (kept)")
    check(lib.pinnedPreset(display: B, connected: [A, B]) == nil, "…and the saver plays the lineup on the LG")
    DisplaySetups.editAll(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: at(26)) { l, s in
        DisplaySetups.setPlay(&l, &s, .each, order: [A, B])
    }
    check(lib.pinnedPreset(display: B, connected: [A, B])?.id == aurora && lib.knownDisplay(B)?.putAside == nil
          && lib.ownSettings(B).quality == "efficient", "custom again: the LG's settings are back")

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
    // displays.mode same at the office: the LG's settings are put aside — everywhere (they're
    // the display's, not the desk's); custom brings them back.
    DisplaySetups.editAll(&lib, wallpaperPins: &wall, connected: [lg, dellD], now: at(22)) { l, s in
        DisplaySetups.setPlay(&l, &s, .same, order: [B, D])
    }
    check(lib.effectiveOverrides(display: B, connected: [B, D]).isEmpty && lib.ownSettings(B).isEmpty
          && lib.knownDisplay(B)?.putAside?.music == .off && lib.effectiveOverrides(display: B, connected: [A, B]).isEmpty,
          "same at the office: the LG's settings put aside (a display's settings are one set, on every desk)")
    var back = lib, backWall = wall
    DisplaySetups.editAll(&back, wallpaperPins: &backWall, connected: [lg, dellD], now: at(22)) { l, s in
        DisplaySetups.setPlay(&l, &s, .each, order: [B, D])
    }
    check(back.ownSettings(B).music == .off && back.ownSettings(B).frameRateLimit == 30
          && back.effectiveOverrides(display: B, connected: [A, B]).music == .off, "custom: they're back, at home too")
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
    check(lib.displayState(C, in: s) == .spanned(g2) && s.span(containing: C)?.members.count == 3 && lib.ownSettings(C).quality == "full",
          "an assistant's setting is stored on the display; it STAYS in its span")
    s.setState(C, .default)
    check(s.span(containing: C) == nil && lib.displayState(C, in: s) == .custom && lib.effectiveOverrides(C, in: s).quality == "full",
          "out of the span: its own settings play (a span still plays beside it)")
    s.setState(A, .default)
    check(s.spans.isEmpty && lib.displayState(A, in: s) == .default && lib.displayState(B, in: s) == .custom,
          "default: out of the span; the span of one dissolves")
    lib.updateOwnSettings(C) { $0.quality = nil }
    check(lib.ownSettings(C).isEmpty && lib.displayState(C, in: s) == .default, "the last setting reset: nothing of its own")
    s.mode = .same
    check(lib.effectiveOverrides(B, in: s).music == .off && s.ownSettingsApply, "1.8: mode .same no longer hides own settings (a settled setup)")
    s.settled = false
    check(lib.effectiveOverrides(B, in: s).isEmpty && !s.ownSettingsApply,
          "an older build's Same on all, not settled yet: 1.7.x's rule (nothing in effect, kept)")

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
    guard case .success(let lgMusic) = AppSettings.validate(["display.\(B).music": .string("corner")], library: lib) else { exit(1) }
    try! AppSettings.apply(lgMusic, to: &state, importMedia: { _ in "" })
    check(AppSettings.read(state)["displays.mode"]?.stringValue == "custom", "a display with a setting of its own: reads custom")
    guard case .success(let same) = AppSettings.validate(["displays.mode": .string("same")], library: lib) else { exit(1) }
    try! AppSettings.apply(same, to: &state, importMedia: { _ in "" })
    check(state.library.displaySetups?[0].mode == .same && state.library.ownSettings(B).isEmpty
          && state.library.knownDisplay(B)?.putAside?.music == .corner && AppSettings.read(state)["displays.mode"]?.stringValue == "same",
          "displays.mode same: the displays' own settings put aside; reads same")
    try! AppSettings.apply(each, to: &state, importMedia: { _ in "" })
    check(state.library.ownSettings(B).music == .corner && AppSettings.read(state)["displays.mode"]?.stringValue == "custom",
          "displays.mode custom: they're back")
    try! AppSettings.apply(same, to: &state, importMedia: { _ in "" })
    if case .failure = AppSettings.validate(["displays.mode": .string("mirror")], library: lib) {
        check(true, "an unknown mode is refused")
    } else { check(false, "an unknown mode is refused") }
}

// MARK: What each surface shows (DisplayContent), covers, the 1.7.1 compatibility

func jsonString<T: Encodable>(_ v: T) -> String {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys]
    return String(data: try! e.encode(v), encoding: .utf8)!
}
func decodeJSON<T: Decodable>(_ t: T.Type, _ s: String) -> T? { try? JSONDecoder().decode(t, from: Data(s.utf8)) }

/// What 1.7.1 decodes (its synthesized Codable): the fields it knows, nothing else.
struct Old171Overrides: Codable, Equatable {
    var screensaverStyle: UUID?
    var wallpaperStyle: UUID?
    var wallpaperOn: Bool?
    var frameRateLimit: Double?
    var music: MusicSpec.Display?
    var quality: String?
    var lockPicture: Bool?
}
struct Old171Span: Codable {
    var id: UUID
    var members: [SpanMember]
    var style: UUID?
    var bezelMM: Double
    var fill: SpanGroup.Fill
    var screensaver: Bool
    var musicDisplay: String?
}

print("display content: JSON")
do {
    let img = DisplayContent.image(DisplayImage(file: "AB12.jpg", fill: .fit))
    let photo = DisplayContent.image(DisplayImage(file: "01-calahonda-cliff.jpg", builtIn: true))
    check(jsonString(DisplayContent.style(aurora)) == "{\"style\":\"\(aurora.uuidString)\"}", "a style: {\"style\":\"<id>\"}")
    check(jsonString(DisplayContent.style(nil)) == "{\"style\":null}", "the default: {\"style\":null}")
    check(jsonString(DisplayContent.color("#AABBCC")) == "{\"color\":\"#aabbcc\"}", "a colour: {\"color\":\"#aabbcc\"} (lower-cased)")
    check(jsonString(img) == "{\"fill\":\"fit\",\"image\":\"AB12.jpg\"}", "an image: {\"image\":…,\"fill\":…}")
    check(jsonString(photo) == "{\"builtIn\":\"01-calahonda-cliff.jpg\",\"fill\":\"fill\"}", "a built-in photo: {\"builtIn\":…}")
    check(jsonString(DisplayContent.off) == "\"off\"", "off: \"off\"")
    let all: [DisplayContent] = [.style(aurora), .style(nil), .color("#aabbcc"), img, photo, .off]
    check(all.allSatisfy { decodeJSON(DisplayContent.self, jsonString($0)) == $0 }, "every kind round-trips")
    check(decodeJSON(DisplayContent.self, "{\"color\":\"#ABCDEF\"}") == .color("#abcdef")
          && decodeJSON(DisplayContent.self, "{\"image\":\"x.png\"}") == .image(DisplayImage(file: "x.png"))
          && decodeJSON(DisplayContent.self, "{\"image\":\"x.png\",\"fill\":\"zoom\"}") == .image(DisplayImage(file: "x.png")),
          "lenient where it's safe: upper-case hex, a missing or unknown fill = fill")
    let junk = ["{\"weird\":1}", "\"on\"", "{\"color\":\"red\"}", "{\"color\":\"#12345\"}", "{\"image\":\"../secret.jpg\"}",
                "{\"image\":\"a/b.jpg\"}", "{\"builtIn\":\".hidden\"}", "5", "{\"style\":\"not-a-uuid\"}", "{}"]
    check(junk.allSatisfy { decodeJSON(DisplayContent.self, $0) == nil }, "junk doesn't decode (\(junk.count) kinds)")
    check(DisplayContent.color("#ff8000").rgb.map { $0.r == 1 && abs($0.g - 128.0 / 255) < 1e-9 && $0.b == 0 } == true
          && DisplayContent.off.rgb == nil, "a colour's components for the renderer")
    let o = decodeJSON(DisplayOverrides.self, "{\"screensaver\":{\"weird\":1},\"wallpaper\":\"sideways\",\"music\":\"off\",\"quality\":7,\"lockPicture\":true}")
    check(o == DisplayOverrides(music: .off, lockPicture: true), "junk fields are ignored one by one, the rest of the display's settings kept")
    let ko = decodeJSON(KnownDisplay.self, "{\"key\":\"K\",\"own\":{\"screensaver\":{\"color\":\"nope\"},\"frameRateLimit\":30}}")
    check(ko?.own == DisplayOverrides(frameRateLimit: 30), "…inside a remembered display too")
    check(DisplayImage.isSafeName("photo.jpg") && !DisplayImage.isSafeName("../x") && !DisplayImage.isSafeName("a/b")
          && !DisplayImage.isSafeName(".x") && !DisplayImage.isSafeName(""), "only bare file names reach media/")
    let media = URL(fileURLWithPath: "/tmp/store/media")
    check(DisplayImage(file: "x.jpg").url(mediaDir: media)?.path == "/tmp/store/media/x.jpg"
          && DisplayImage(file: "../x.jpg").url(mediaDir: media) == nil, "an image resolves inside media/")
}

print("display content: old data, new data, what 1.7.1 reads")
do {
    check(decodeJSON(DisplayOverrides.self, "{\"wallpaperOn\":false}")?.wallpaper == .off, "1.7.1 wallpaperOn false → wallpaper off")
    check(decodeJSON(DisplayOverrides.self, "{\"wallpaperOn\":false,\"wallpaperStyle\":\"\(aurora)\"}")?.wallpaperContent == .off,
          "…off wins over a style kept beside it")
    check(decodeJSON(DisplayOverrides.self, "{\"wallpaperOn\":true}")?.isEmpty == true, "wallpaperOn true = no override")
    let old = decodeJSON(DisplayOverrides.self, "{\"screensaverStyle\":\"\(aurora)\",\"wallpaperStyle\":\"\(chrome)\",\"frameRateLimit\":60}")
    check(old?.screensaverContent == .style(aurora) && old?.wallpaperContent == .style(chrome) && old?.frameRateLimit == 60,
          "1.7.1 styles → style content")
    check(decodeJSON(DisplayOverrides.self, "{\"screensaver\":{\"color\":\"#000000\"},\"screensaverStyle\":\"\(aurora)\"}")?.screensaver == .color("#000000"),
          "the new field wins over the old one")
    check(DisplayOverrides().screensaverContent == .style(nil) && DisplayOverrides().wallpaperContent == .style(nil),
          "the accessors always answer (the default)")

    // Writing: a colour / an image only under the new keys; a style and off the 1.7.1 way.
    var n = DisplayOverrides(screensaver: .color("#112233"), wallpaper: .off, music: .corner)
    var j = jsonString(n)
    check(j.contains("\"screensaver\":{\"color\":\"#112233\"}") && j.contains("\"wallpaperOn\":false") && !j.contains("\"wallpaper\":")
          && !j.contains("screensaverStyle"), "colour + off written: \(j)")
    check(decodeJSON(DisplayOverrides.self, j) == n, "…and read back the same")
    var o171 = decodeJSON(Old171Overrides.self, j)
    check(o171 == Old171Overrides(wallpaperOn: false, music: .corner), "1.7.1 reads it: the wallpaper off, the screensaver default (no colour)")
    n = DisplayOverrides(screensaver: .style(aurora), wallpaper: .image(DisplayImage(file: "p.heic")))
    j = jsonString(n)
    o171 = decodeJSON(Old171Overrides.self, j)
    check(o171 == Old171Overrides(screensaverStyle: aurora) && decodeJSON(DisplayOverrides.self, j) == n,
          "a style is written for 1.7.1; an image only for this build (\(j))")
    check(!jsonString(DisplayOverrides(screensaverStyle: aurora)).contains("\"screensaver\":"),
          "a 1.7.1-shaped setting writes exactly what 1.7.1 wrote")
    j = jsonString(DisplayOverrides(screensaver: .off))
    check(j == "{\"screensaver\":\"off\"}" && decodeJSON(Old171Overrides.self, j) == Old171Overrides()
          && decodeJSON(DisplayOverrides.self, j)?.screensaver == .off, "the screensaver off (1.7.1 can't say it): only the new key; 1.7.1 plays the default")

    // The 1.7.1 fields are views of the content.
    var v = DisplayOverrides()
    v.wallpaperOn = false
    check(v.wallpaper == .off && v.wallpaperOn == false, "wallpaperOn = false ⇔ wallpaper off")
    v.wallpaperStyle = nil
    check(v.wallpaper == .off, "clearing the wallpaper style leaves it off (1.7.1 kept them apart)")
    v.wallpaperStyle = chrome
    check(v.wallpaper == .style(chrome) && v.wallpaperOn == nil, "a wallpaper style turns it on")
    v.wallpaperOn = false
    v.wallpaperOn = true
    check(v.wallpaper == nil, "on again: the default")
    v.screensaver = .style(nil)
    check(v.screensaver == nil && v.isEmpty, "{\"style\":null} = no override")
    v.screensaver = .color("#ffffff")
    v.screensaverStyle = nil
    check(v.screensaver == nil, "the old reset (screensaverStyle = nil) puts any content back to the default")
    check(DisplayOverrides(screensaver: .off, wallpaper: .color("#000000"), quality: "full").count == 3, "count: content counts once a surface")
    check(DisplayOverrides.fields.prefix(2) == ["screensaver", "wallpaper"], "the MCP fields include screensaver and wallpaper")

    // Spans: covers, and 1.7.1's screensaver Bool.
    let mem = "[{\"key\":\"\(A)\"},{\"key\":\"\(B)\"}]"
    check(decodeJSON(SpanGroup.self, "{\"members\":\(mem),\"screensaver\":false}")?.covers == .wallpaper
          && decodeJSON(SpanGroup.self, "{\"members\":\(mem),\"screensaver\":true}")?.covers == .both
          && decodeJSON(SpanGroup.self, "{\"members\":\(mem)}")?.covers == .both, "1.7.1 groups: screensaver false → wallpaper only, else both")
    check(decodeJSON(SpanGroup.self, "{\"members\":\(mem),\"covers\":\"screensaver\",\"screensaver\":true}")?.covers == .screensaver
          && decodeJSON(SpanGroup.self, "{\"members\":\(mem),\"covers\":\"sideways\",\"screensaver\":false}")?.covers == .wallpaper,
          "covers wins; an unknown one falls back to the Bool")
    for c in SpanGroup.Covers.allCases {
        let g = SpanGroup(members: [SpanMember(key: A), SpanMember(key: B)], covers: c)
        let gj = jsonString(g)
        let back = decodeJSON(SpanGroup.self, gj)
        let old = decodeJSON(Old171Span.self, gj)
        check(back == g && old?.screensaver == (c != .wallpaper) && gj.contains("\"covers\":\"\(c.rawValue)\""),
              "covers \(c.rawValue): round-trips; 1.7.1 reads screensaver = \(c != .wallpaper)")
    }
    var g = SpanGroup(members: [SpanMember(key: A), SpanMember(key: B)])
    g.screensaver = false
    check(g.covers == .wallpaper && !g.covers(.screensaver) && g.covers(.wallpaper), "the old switch off: wallpaper only")
    g.covers = .screensaver
    g.screensaver = true
    check(g.covers == .screensaver, "the old switch on keeps screensaver-only")
    g.screensaver = false
    g.screensaver = true
    check(g.covers == .both, "…and turns wallpaper-only into both")
}

print("display content: resolution (span + own settings on one desk)")
do {
    let dA = SpanDisplay(key: A, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), pixels: CGSize(width: 3024, height: 1964), isMain: true)
    let dB = SpanDisplay(key: B, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), pixels: CGSize(width: 5120, height: 2880))
    let dC = SpanDisplay(key: C, frame: CGRect(x: 4072, y: 0, width: 1920, height: 1080), pixels: CGSize(width: 1920, height: 1080))
    let three = [dA, dB, dC], keys = [A, B, C].sorted()
    let pic = DisplayContent.image(DisplayImage(file: "logo.png", fill: .fit))
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    let conn = [builtIn, lg, proj]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, now: t0)
    // Two span, the third is off on the screensaver and shows a picture as its wallpaper.
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.span([A, B], style: universe) }
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: C, takeEffect: false, now: t0) {
        $0.screensaver = .off; $0.wallpaper = pic
    }
    var s = lib.displaySetup(for: keys)!
    check(s.mode == .same && s.play == .picture && s.ownSettingsApply, "Same on all + a span: own settings apply beside it")
    check(lib.screensaverContent(display: A, connected: keys) == .style(universe) && lib.wallpaperContent(display: B, connected: keys) == .style(universe),
          "members: the span's style on both surfaces")
    check(lib.screensaverContent(display: C, connected: keys) == .off && lib.wallpaperContent(display: C, connected: keys) == pic,
          "the third: off on the screensaver, its picture on the wallpaper")
    check(lib.setupScreensaverStyle(display: C, connected: keys) == .some(nil) && lib.pinnedPreset(display: C, connected: keys) == nil,
          "1.7.1's style answer for off: the default (screensaverContent tells them apart)")
    check(lib.effectiveOverrides(display: C, connected: keys).wallpaperOn == nil && lib.effectiveOverrides(C, in: s, surface: .screensaver).screensaver == .off,
          "effectiveOverrides carries the content")
    check(lib.displayStyles?[C] == nil && wall[C] == nil && lib.displayStyles?[A] == nil, "no pins: off, an image and a span have none")
    check(lib.spanForScreensaver(display: A, connected: keys) != nil && lib.spanForWallpaper(display: A, connected: keys) != nil
          && lib.spanForScreensaver(display: C, connected: keys) == nil, "span queries")

    // A member's own settings play the surface its span doesn't cover.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: A, takeEffect: false, now: t0) {
        $0.screensaver = .style(aurora); $0.wallpaper = .color("#102030")
    }
    check(lib.screensaverContent(display: A, connected: keys) == .style(universe) && lib.wallpaperContent(display: A, connected: keys) == .style(universe),
          "covers both: a member's own content waits")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.spans[0].covers = .wallpaper }
    check(lib.screensaverContent(display: A, connected: keys) == .style(aurora) && lib.wallpaperContent(display: A, connected: keys) == .style(universe)
          && lib.screensaverContent(display: B, connected: keys) == .style(nil),
          "wallpaper-only span: A's own screensaver plays; B (nothing of its own) the default")
    check(lib.displayStyles?[A]?.presetID == aurora && wall[A] == nil, "…its screensaver style is mirrored to the pin; the spanned wallpaper has none")
    check(lib.spanForScreensaver(display: A, connected: keys) == nil && lib.spanForWallpaper(display: A, connected: keys) != nil,
          "spanForScreensaver / spanForWallpaper honour covers")
    check(SpanHosting.plan(lib, displays: three).keys.sorted() == [A, B].sorted() && SpanHosting.saverSpan(lib, key: A, displays: three) == nil,
          "the wallpaper hosts the span; the saver doesn't")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.spans[0].covers = .screensaver }
    check(lib.screensaverContent(display: A, connected: keys) == .style(universe) && lib.wallpaperContent(display: A, connected: keys) == .color("#102030")
          && lib.spanForWallpaper(display: A, connected: keys) == nil && lib.spanForScreensaver(display: A, connected: keys) != nil,
          "screensaver-only span: A's own wallpaper (a colour) plays")
    check(SpanHosting.plan(lib, displays: three).isEmpty && SpanHosting.saverSpan(lib, key: B, displays: three)?.slice != nil
          && SpanHosting.plan(lib, displays: three, surface: .screensaver).count == 2, "the saver spans; the wallpaper doesn't")
    check(lib.displayStyles?[A] == nil && lib.effectiveOverrides(A, in: lib.displaySetup(for: keys)!, surface: .screensaver).isEmpty
          && lib.effectiveOverrides(A, in: lib.displaySetup(for: keys)!, surface: .wallpaper).wallpaper == .color("#102030"),
          "effectiveOverrides per surface")
    check(lib.displaySetup(for: keys)!.spans[0].screensaver, "the saver's existing check (group.screensaver) is true for screensaver-only")

    // setPlay round-trips: the span and the third display's own settings coexist throughout.
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.spans[0].covers = .both }
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.setPlay(.each, order: keys) }
    s = lib.displaySetup(for: keys)!
    check(s.mode == .custom && s.spans.isEmpty && lib.screensaverContent(display: C, connected: keys) == .off
          && lib.screensaverContent(display: A, connected: keys) == .style(aurora), "Each its own: no span; everyone's own settings")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.setPlay(.picture, order: keys) }
    s = lib.displaySetup(for: keys)!
    check(s.mode == .custom && s.spans.first?.members.map(\.key) == [A, B] && s.spans.first?.style == universe
          && lib.wallpaperContent(display: C, connected: keys) == pic && lib.screensaverContent(display: A, connected: keys) == .style(universe),
          "One picture again: the span comes back, mode kept (custom), C keeps its own")
    func play(_ p: DisplaySetup.Play) {
        DisplaySetups.editAll(&lib, wallpaperPins: &wall, connected: conn, now: t0) { l, s in DisplaySetups.setPlay(&l, &s, p, order: keys) }
    }
    play(.same)
    check(lib.screensaverContent(display: C, connected: keys) == .style(nil) && lib.wallpaperContent(display: C, connected: keys) == .style(nil)
          && lib.screensaverContent(display: A, connected: keys) == .style(nil) && lib.play(of: lib.displaySetup(for: keys)!) == .same,
          "displays.mode same: everyone the default (own settings put aside)")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.setSpanning(true, order: keys) }
    s = lib.displaySetup(for: keys)!
    check(s.mode == .same && s.play == .picture && lib.screensaverContent(display: C, connected: keys) == .style(nil),
          "a span from same: mode stays same, C plays the default beside it")
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: C, takeEffect: false, now: t0) { $0.screensaver = .off }
    check(lib.screensaverContent(display: C, connected: keys) == .off && lib.displaySetup(for: keys)!.mode == .same,
          "a setting made now plays at once, whatever mode says (1.8)")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.setSpanning(false, order: keys) }
    s = lib.displaySetup(for: keys)!
    check(s.spans.isEmpty && s.spansOff?.count == 1 && lib.screensaverContent(display: C, connected: keys) == .off
          && lib.play(of: s) == .each, "setSpanning(false): no span; C's own setting stays in effect (reads custom)")
    play(.each)
    check(lib.wallpaperContent(display: C, connected: keys) == pic && lib.screensaverContent(display: C, connected: keys) == .off
          && lib.ownSettings(A).screensaver == .style(aurora), "displays.mode custom: put-aside settings back; the newer one wins")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.setSpanning(true, order: keys) }
    check(lib.displaySetup(for: keys)!.spans.first?.style == universe, "setSpanning(true): the kept span is back")

    // A card pins a spanned display: stored as its own (it stays spanned); no pin while the span covers it.
    lib.displayStyles = (lib.displayStyles ?? [:]).merging([B: DisplayPin(presetID: standby, name: "LG HDR 4K")]) { _, n in n }
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, previous: keys, now: at(1))
    s = lib.displaySetup(for: keys)!
    check(lib.ownSettings(B).screensaver == .style(standby) && s.span(containing: B) != nil && s.mode == .custom,
          "a card's pin on a spanned display is stored as its own screensaver (not dropped); it stays in the span")
    check(lib.displayStyles?[B] == nil && lib.screensaverContent(display: B, connected: keys) == .style(universe),
          "…the span still plays there, so no pin")
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.spans[0].covers = .wallpaper }
    check(lib.screensaverContent(display: B, connected: keys) == .style(standby) && lib.displayStyles?[B]?.presetID == standby,
          "the span on the wallpaper only: B's own screensaver plays, its pin is back")
    // A colour on a screensaver isn't undone by a sync (no pin is expected).
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: B, takeEffect: false, now: t0) { $0.screensaver = .color("#000000") }
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, previous: keys, now: at(2))
    check(lib.ownSettings(B).screensaver == .color("#000000") && lib.displayStyles?[B] == nil, "a colour survives a sync (no pin, nothing to take in)")
    // An unpinned style goes back to the default.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: B, takeEffect: false, now: t0) { $0.screensaver = .style(chrome) }
    check(lib.displayStyles?[B]?.presetID == chrome, "a style of its own is pinned")
    lib.displayStyles?[B] = nil
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, previous: keys, now: at(3))
    check(lib.ownSettings(B).screensaver == nil, "a pin taken away (a card's Same on all) puts it back to the default")
    // Wallpaper off: one source of truth.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: C, takeEffect: false, now: t0) { $0.wallpaperOn = false }
    check(lib.wallpaperContent(display: C, connected: keys) == .off && lib.effectiveOverrides(display: C, connected: keys).wallpaperOn == false
          && wall[C] == nil, "wallpaperOn false ⇔ .off (the controller's check and the content agree)")

    // Prune: a style that's gone → the default; a missing image file stays.
    var p = lib0
    p.knownDisplays = [KnownDisplay(key: A, name: "A", own: DisplayOverrides(screensaver: .style(UUID()), wallpaper: pic)),
                       KnownDisplay(key: B, name: "B", own: DisplayOverrides(screensaver: .style(aurora), wallpaper: .style(UUID())))]
    check(p.pruneDisplayStyles() && p.ownSettings(A) == DisplayOverrides(wallpaper: pic)
          && p.ownSettings(B) == DisplayOverrides(screensaver: .style(aurora)), "prune: deleted styles go back to the default; images stay")
    check(!p.pruneDisplayStyles(), "…and once is enough")

    // No setup for the set yet: the old pin (screensaver), the default (wallpaper).
    var bare = lib0
    bare.displayStyles = [B: DisplayPin(presetID: aurora, name: "LG")]
    check(bare.screensaverContent(display: B, connected: [A, B]) == .style(aurora) && bare.wallpaperContent(display: B, connected: [A, B]) == .style(nil),
          "no setups yet: the old pin decides the screensaver")

    // Round trip of the whole library.
    let back = try! JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
    check(back == lib, "spans with covers and colour / image / off content round-trip through library.json")
}

print("music placement")
do {
    let dA = SpanDisplay(key: A, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), pixels: CGSize(width: 3024, height: 1964), isMain: true)
    let dB = SpanDisplay(key: B, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), pixels: CGSize(width: 5120, height: 2880))
    let dC = SpanDisplay(key: C, frame: CGRect(x: 4072, y: 0, width: 1920, height: 1080), pixels: CGSize(width: 1920, height: 1080))
    let three = [dA, dB, dC], keys = [A, B, C].sorted()
    let conn = [builtIn, lg, proj]
    var lib = lib0
    lib.music = { var m = MusicSpec(); m.setDisplay(.corner); return m }()
    var wall: [String: DisplayPin] = [:]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, now: t0)
    func role(_ k: String, _ ds: [SpanDisplay] = three) -> MusicRole { lib.musicRole(display: k, displays: ds) }
    func isFG(_ r: MusicRole, span: Bool? = nil) -> Bool {
        if case .foreground(_, let s) = r { return span.map { $0 == (s != nil) } ?? true }
        return false
    }

    check([A, B, C].allSatisfy { isFG(role($0), span: false) } && lib.musicDisplayKey(displays: three) == nil,
          "no placement: music on every display, as before")
    func place(_ p: MusicPlacement?) { DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { $0.music = p } }

    place(MusicPlacement(target: .one(B), others: .keepPlaying))
    check(isFG(role(B), span: false) && role(A) == .keepPlaying && role(C) == .keepPlaying, "on B, the others keep playing")
    place(MusicPlacement(target: .one(B), others: .off))
    check(isFG(role(B), span: false) && role(A) == .off && role(C) == .off, "on B, the others off (black)")
    place(MusicPlacement(target: .one(B), others: .backdrop))
    if case .foreground(let spec, let sp?) = role(B), case .backdrop(let sa) = role(A), case .backdrop(let sc) = role(C) {
        check(spec.displayMode == .corner && sp.musicKey == B && sa.musicKey == B && sp.layout == sa.layout && sa.layout == sc.layout
              && sp.layout.members.count == 3 && sa.slice.rect.maxX <= sp.slice.rect.minX + 1e-6 && sc.slice.rect.minX >= sp.slice.rect.maxX - 1e-6,
              "backdrop: one picture over all three, spanning from B (A left of it, C right)")
    } else { check(false, "backdrop: one picture over all three") }
    place(MusicPlacement(target: .one(B), others: .artwork))
    if case .artwork(let sa) = role(A), case .foreground(_, let sp?) = role(B) {
        check(sa.layout == sp.layout && sa.musicKey == B, "artwork: the album art spans the others")
    } else { check(false, "artwork: the album art spans the others") }
    place(MusicPlacement(target: .one(nil), others: .keepPlaying))
    check(lib.musicDisplayKey(displays: three) == A && isFG(role(A)) && role(B) == .keepPlaying, "main: macOS's main display (A)")
    let noMain = three.map { d -> SpanDisplay in var d = d; d.isMain = false; return d }
    check(lib.musicDisplayKey(displays: noMain) == B, "no main among them: the largest (B)")
    place(MusicPlacement(target: .one("GONE"), others: .off))
    check(lib.musicDisplayKey(displays: three) == A && role(B) == .off, "a named display that isn't here: the automatic pick")
    place(MusicPlacement(target: .one(B), others: .backdrop))
    check(isFG(role(A, [dA]), span: false), "one display only: plain foreground")

    // Precedence: the music display's mode; its Off = no music anywhere; another display's own Off is left alone.
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: B, now: t0) { $0.music = .fullScreen }
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: C, now: t0) { $0.music = .off }
    if case .foreground(let spec, _) = role(B) { check(spec.displayMode == .fullScreen, "the music display's own Full Screen sets the mode") }
    else { check(false, "the music display's own Full Screen sets the mode") }
    check(role(C) == .keepPlaying, "a display whose own music is Off isn't touched (keepPlaying, not backdrop)")
    if case .backdrop = role(A) { check(true, "the others still get the backdrop") } else { check(false, "the others still get the backdrop") }
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: B, now: t0) { $0.music = .off }
    check(role(A) == .keepPlaying && role(C) == .keepPlaying, "the music display's music Off: no music anywhere (the others keep playing)")
    DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: B, now: t0) { $0.music = nil }

    // The implicit picture reuses the desk's span placement.
    DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, now: t0) { s in
        s.span([A, B]); s.spans[0].members[1].originMM = CGPoint(x: 400, y: 50); s.spans[0].bezelMM = 8
    }
    if case .backdrop(let sa) = role(A) {
        check(sa.layout.member(B)?.tunedOrigin == true && sa.layout.member(C)?.tunedOrigin == false,
              "the music picture places B where the span has it (hand-tuned), C from macOS")
    } else { check(false, "the music picture reuses the span's placement") }

    // JSON.
    check(jsonString(MusicPlacement()) == "{\"where\":\"all\"}" && jsonString(MusicPlacement(target: .one(nil), others: .backdrop)) == "{\"others\":\"backdrop\",\"where\":\"main\"}"
          && jsonString(MusicPlacement(target: .one(B), others: .off)) == "{\"others\":\"off\",\"where\":\"\(B)\"}", "placement JSON")
    for p in [MusicPlacement(), MusicPlacement(target: .one(nil)), MusicPlacement(target: .one(C), others: .artwork)] {
        check(decodeJSON(MusicPlacement.self, jsonString(p)) == p, "round-trips: \(jsonString(p))")
    }
    check(decodeJSON(MusicPlacement.self, "{\"where\":\"main\",\"others\":\"confetti\"}") == MusicPlacement(target: .one(nil))
          && decodeJSON(MusicPlacement.self, "{}") == MusicPlacement(), "lenient: unknown others = keepPlaying, no where = all")
    let sj = "{\"displays\":[\"\(A)\"],\"music\":\"loud\"}"
    check(decodeJSON(DisplaySetup.self, sj)?.music == nil, "junk placement: the setup still decodes, music everywhere")
    var plain = DisplaySetup(displays: [A, B])
    plain.music = MusicPlacement()
    check(!jsonString(plain).contains("\"music\""), "the default placement isn't written")
    plain.music = MusicPlacement(target: .one(A), others: .backdrop)
    check(decodeJSON(DisplaySetup.self, jsonString(plain)) == plain, "a placement round-trips in its setup")
    let back = try! JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
    check(back == lib, "…and in library.json")
}

print("MCP: content, covers, music placement")
do {
    var lib = lib0
    var wall: [String: DisplayPin] = [:]
    let conn = [builtIn, lg, proj]
    DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, now: t0)
    let store = FileManager.default.temporaryDirectory.appendingPathComponent("displays-selftest-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: store.appendingPathComponent("media"), withIntermediateDirectories: true)
    try! Data([0]).write(to: store.appendingPathComponent("media/have.jpg"))
    let src = store.appendingPathComponent("pick.png")
    try! Data([0]).write(to: src)
    defer { try? FileManager.default.removeItem(at: store) }
    var state = AppSettings.State(library: lib, wallpaper: [:], prefs: [:], ai: AISettings(), store: store)
    state.displays = conn.map { DisplayEntry(key: $0.key, name: $0.name, builtIn: $0.builtIn) }
    var imported: [String] = []
    func apply(_ patch: [String: JSONValue]) -> String? {
        switch AppSettings.validate(patch, library: state.library) {
        case .failure(let e): return e.message
        case .success(let c):
            do { try AppSettings.apply(c, to: &state, importMedia: { u in imported.append(u.path); return "COPIED.png" }) }
            catch let e as SettingsError { return e.message } catch { return "\(error)" }
            return nil
        }
    }
    func refused(_ patch: [String: JSONValue], _ words: String) -> Bool { apply(patch)?.contains(words) == true }

    check(apply(["displays.span.create": .array([.string(A), .string(B)]), "displays.span.1.covers": .string("wallpaper")]) == nil
          && state.library.displaySetup(for: [A, B, C].sorted())?.spans.first?.covers == .wallpaper, "span covers set over update_settings")
    check(apply(["display.\(C).screensaver": .string("off"), "display.\(C).wallpaper": .object(["color": .string("#AABBCC")]),
                 "display.\(A).screensaver": .object(["style": .string("Aurora")])]) == nil, "content values apply")
    var o = state.library.ownSettings(C)
    check(o.screensaver == .off && o.wallpaper == .color("#aabbcc") && state.library.ownSettings(A).screensaver == .style(aurora),
          "stored as content (a style name resolved, the colour lower-cased)")
    check(state.library.displaySetup(for: [A, B, C].sorted())?.span(containing: A) != nil, "A stays in its span")
    check(apply(["display.\(B).wallpaper": .object(["image": .string(src.path), "fill": .string("fit")])]) == nil
          && imported == [src.path] && state.library.ownSettings(B).wallpaper == .image(DisplayImage(file: "COPIED.png", fill: .fit)),
          "an image path is copied into media/ and stored by its new name")
    check(apply(["display.\(B).screensaver": .object(["image": .string("have.jpg")])]) == nil
          && state.library.ownSettings(B).screensaver == .image(DisplayImage(file: "have.jpg")), "a file already in media/ by name")
    check(refused(["display.\(B).screensaver": .object(["image": .string("missing.jpg")])], "media folder"), "a name that isn't in media/: refused")
    check(apply(["display.\(B).screensaver": .object(["builtIn": .string("01-calahonda-cliff.jpg")])]) == nil
          && state.library.ownSettings(B).screensaver == .image(DisplayImage(file: "01-calahonda-cliff.jpg", builtIn: true)), "a built-in photo")
    check(refused(["display.\(B).screensaver": .object(["color": .string("red")])], "#1a2b3c"), "a colour that isn't #rrggbb: refused")
    check(refused(["display.\(B).screensaver": .object(["style": .string("No Such")])], "no such style"), "an unknown style: refused")
    check(refused(["display.\(B).screensaver": .object(["image": .string("a/b.jpg")])], "isn't an absolute path"), "a path-ish name: refused")
    check(refused(["display.\(B).screensaver": .object(["image": .string("/nope/x.jpg")])], "can't read"), "an unreadable path: refused")
    check(refused(["display.\(B).screensaver": .object(["color": .string("#000000"), "style": .null])], "exactly one"), "two kinds at once: refused")
    check(refused(["display.\(B).screensaver": .object(["image": .string("have.jpg"), "fill": .string("zoom")])], "fill"), "a bad fill: refused")
    check(refused(["display.\(B).wallpaper": .string("on")], "isn't “off”"), "a bad word: refused")
    check(apply(["display.\(B).screensaver": .object(["style": .null])]) == nil && state.library.ownSettings(B).screensaver == nil,
          "{\"style\": null} = the default")
    check(apply(["display.\(C).wallpaperOn": .bool(true)]) == nil && state.library.ownSettings(C).wallpaper == .color("#aabbcc"),
          "the old wallpaperOn true leaves a colour alone")
    check(apply(["display.\(C).wallpaperOn": .bool(false)]) == nil && state.library.ownSettings(C).wallpaper == .off, "wallpaperOn false = off")
    var read = AppSettings.read(state)
    if case .object(let per)? = read["displays.perDisplay"], case .object(let e)? = per[C], case .object(let ov)? = e["overrides"],
       case .object(let ea)? = per[A] {
        check(ov["screensaver"] == .string("off") && ov["wallpaper"] == .string("off") && ov["wallpaperOn"] == .bool(false)
              && e["state"]?.stringValue == "custom" && ea["note"]?.stringValue?.contains("screensaver") == true,
              "get_settings reads content back; a wallpaper-only span's member: its own settings play the screensaver")
    } else { check(false, "get_settings reads content back") }
    if case .array(let spans)? = read["displays.spans"], case .object(let g)? = spans.first {
        check(g["covers"] == .string("wallpaper") && g["screensaver"] == .bool(false), "displays.spans reads covers (and the old Bool)")
    } else { check(false, "displays.spans reads covers") }
    check(refused(["displays.span.1.covers": .string("sideways")], "isn't one of"), "an unknown covers: refused")
    check(apply(["displays.span.1.screensaver": .bool(true)]) == nil
          && state.library.displaySetup(for: [A, B, C].sorted())?.spans.first?.covers == .both, "the old screensaver true still works (both)")

    // displays.music
    check(read["displays.music"] == .object(["where": .string("all")]), "displays.music reads the default")
    check(apply(["displays.music": .object(["where": .string(B), "others": .string("backdrop")])]) == nil
          && state.library.displaySetup(for: [A, B, C].sorted())?.music == MusicPlacement(target: .one(B), others: .backdrop),
          "displays.music on one display, the backdrop across the others")
    read = AppSettings.read(state)
    check(read["displays.music"] == .object(["where": .string(B), "others": .string("backdrop")]), "…read back")
    check(apply(["displays.music": .object(["where": .string("main")])]) == nil
          && state.library.displaySetup(for: [A, B, C].sorted())?.music == MusicPlacement(target: .one(nil)), "main, others default keepPlaying")
    check(refused(["displays.music": .object(["where": .string("NOPE"), "others": .string("off")])], "isn't connected"), "a display that isn't connected: refused")
    check(refused(["displays.music": .object(["where": .string(B), "others": .string("confetti")])], "isn't one of"), "unknown others: refused")
    check(refused(["displays.music": .object(["where": .string("all"), "others": .string("off")])], "only goes with one"), "others with all: refused")
    check(refused(["displays.music": .object(["others": .string("off")])], "expected"), "no where: refused")
    check(refused(["displays.music": .string("everywhere")], "expected"), "a bad value: refused")
    if case .success(let c) = AppSettings.validate(["displays.music": .object(["where": .string("all")])], library: state.library) {
        check(AppSettings.gatedKeys(c) == ["displays.music"], "displays.music changes what plays (gated)")
    } else { check(false, "displays.music validates") }
    check(apply(["displays.music": .object(["where": .string("all")])]) == nil
          && state.library.displaySetup(for: [A, B, C].sorted())?.music == nil, "all: back to the default (not written)")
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

// MARK: A pin whose style is gone

print("pins of missing styles")
do {
    // wallpaper.json outlived the library (started over with the default styles).
    var lib = lib0
    var wall = [B: DisplayPin(presetID: UUID(), name: "LG HDR 4K")]
    var rounds = 0
    repeat {                                   // DisplaySetupCenter.sync ↔ AppModel.save
        rounds += 1
        let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: [builtIn, lg], now: t0)
        lib.pruneDisplayStyles()
        if !r.changed { break }
    } while rounds < 10
    check(rounds < 10, "sync and save settle (round \(rounds)), instead of starting each other for ever")
    check(wall.isEmpty && lib.ownSettings(B).isEmpty, "…with the pin gone: the display plays the shared pick")
}

// MARK: Music on a display that came back under a new key

print("music's display under a new key")
do {
    var s = DisplaySetup(displays: [A, D].sorted())
    s.music = MusicPlacement(target: .one(D), others: .off)
    s.rekey([D: D2])
    check(s.music == MusicPlacement(target: .one(D2), others: .off), "music stays on the display it was put on")
    s.music = MusicPlacement(target: .one(nil))
    s.rekey([D2: D3])
    check(s.music?.target == .one(nil), "…and automatic stays automatic")
}

// MARK: The library file

print("library.json: when it may be written")
do {
    let fm = FileManager.default
    let store = SharedStore(role: .app)
    let file = store.libraryURL
    func bytes() -> Data? { try? Data(contentsOf: file) }
    func isUnread(_ l: SharedStore.LibraryLoad) -> Bool { if case .corrupt(nil) = l { return true } else { return false } }
    var mine = lib0
    mine.activeID = aurora

    if case .missing = store.loadLibrary() { check(true, "no file: a new library may start") } else { check(false, "no file: a new library may start") }
    check(store.save(mine) && store.load()?.activeID == aurora, "…and is saved")

    // There, but not readable.
    let good = bytes()
    try! fm.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    check(isUnread(store.loadLibrary()), "a file that can't be read isn't a missing one")
    check(!store.save(lib0) && !store.save(lib0, overwriting: true) && store.lastSaveError != nil, "…and is never saved over")
    try! fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    check(bytes() == good, "…it's as it was")
    check(store.load()?.activeID == aurora && store.save(mine), "readable again: loads and saves as ever")

    // A link to a drive that isn't connected.
    let aside = file.appendingPathExtension("aside")
    try! fm.moveItem(at: file, to: aside)
    try! fm.createSymbolicLink(atPath: file.path, withDestinationPath: "/Volumes/not-connected/library.json")
    check(isUnread(store.loadLibrary()) && !store.save(lib0, overwriting: true), "a link that leads nowhere: not missing, not saved over")
    check((try? fm.destinationOfSymbolicLink(atPath: file.path)) != nil, "…the link stays")
    try! fm.removeItem(at: file)
    let linkedStore = store.baseDir.deletingLastPathComponent().appendingPathComponent("linked-store")
    try! fm.createSymbolicLink(atPath: linkedStore.path, withDestinationPath: "/Volumes/not-connected/DotStudio")
    setenv("DOTSTUDIO_STORE_DIR", linkedStore.path, 1)
    check(isUnread(SharedStore(role: .app).loadLibrary()), "nor is a linked folder that isn't there")
    setenv("DOTSTUDIO_STORE_DIR", store.baseDir.path, 1)

    // Damaged: a whole copy first, or nothing is written.
    let junk = Data("{ \"presets\": [".utf8)
    try! junk.write(to: file)
    guard case .corrupt(let backup?) = store.loadLibrary() else { check(false, "a damaged file is backed up"); exit(1) }
    check((try? Data(contentsOf: backup)) == junk, "a damaged file is backed up")
    try! Data("{".utf8).write(to: backup)              // a copy cut short (a full disk)
    if case .corrupt(let second?) = store.loadLibrary() {
        check(second != backup && (try? Data(contentsOf: second)) == junk, "a backup that isn't whole doesn't count: another is made")
        try! fm.removeItem(at: second)
    } else { check(false, "a backup that isn't whole doesn't count: another is made") }
    try! fm.removeItem(at: backup)
    try! fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.baseDir.path)
    check(isUnread(store.loadLibrary()), "no room for a copy")
    try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.baseDir.path)
    check(!store.save(lib0, overwriting: true) && bytes() == junk, "…and the damaged file is never saved over")
    if case .corrupt(.some) = store.loadLibrary() { check(store.save(lib0), "backed up: a new library may take its place") }
    else { check(false, "backed up: a new library may take its place") }
    try! fm.removeItem(at: file)
    try! fm.moveItem(at: aside, to: file)

    // Two writers: dotstudio-mcp read the file, then the app opened and saved.
    let app = SharedStore(role: .app)
    var edit = store.load()!
    edit.activeID = standby
    _ = app.load()
    check(app.save(mine, overwriting: true), "the app saves")
    check(!store.save(edit) && store.load()?.activeID == aurora, "an edit of what was there before it is refused, not written over it")
    check(store.save(edit) && store.save(edit) && app.save(mine, overwriting: true) && app.load()?.activeID == aurora,
          "read again, it goes through; and the app always may")
    try! fm.removeItem(at: file)
    _ = store.loadLibrary()
    check(app.save(mine, overwriting: true) && !store.save(lib0), "a library that appeared meanwhile counts too")

    check(base.seenBuiltIns?.contains(DefaultPresets.fpsLimitMarker) == true, "a new library keeps the frame rate limit picked in it (the 1.6.8 change is for older ones)")
}

// MARK: What files may bring

print("numbers and names from files")
do {
    var obj = libraryJSON(lib0)
    var src = obj["source"] as! [String: Any]
    for (given, kept) in [(9_999_999_999, 2), (-9_999_999_999, 0), (3, 2), (0, 0), (1, 1), (2, 2)] {
        src["fillMode"] = given
        obj["source"] = src
        var lib = decode(obj)
        lib?.sanitize()
        check(lib?.source.fillMode == kept, "fillMode \(given) → \(kept)")
    }
    var s = SourceSpec()
    s.gradientAngle = 1e300; s.gradientDrift = -.infinity; s.slideSeconds = .nan
    s.sanitize()
    check(s.gradientAngle == SourceSpec().gradientAngle && s.gradientDrift == SourceSpec().gradientDrift && s.slideSeconds == nil, "a gradient's numbers too")
    var fine = SourceSpec(); fine.kind = .image; fine.mediaFilename = "a.png"; fine.gradientAngle = 6.28; fine.fillMode = 0
    let same = fine
    check(!fine.sanitize() && fine == same, "ordinary settings are untouched")

    func share(_ change: (inout SourceSpec) -> Void) -> (preset: Preset, source: SourceSpec?)? {
        var doc = PresetExport(preset: lib0.presets[0])
        var s = SourceSpec(); s.kind = .gradient; s.colorA = .amber; s.gradientAngle = 2
        change(&s)
        doc.source = s
        doc.preset.source = s
        guard let d = try? JSONEncoder().encode(doc), let r = try? PresetExport.decodeShared(d) else { return nil }
        return (r.0, r.source)
    }
    let gradient = share { _ in }
    check(gradient?.source?.kind == .gradient && gradient?.source?.colorA == .amber && gradient?.source?.gradientAngle == 2, "a shared style brings its gradient")
    check(gradient?.preset.source == nil, "…and nothing under it")
    check(share { $0.kind = .image; $0.mediaFilename = "x.png" }.map { $0.source == nil } == true, "…never a picture")
    check(share { $0.kind = .collection; $0.mediaFilenames = ["x.png"] }.map { $0.source == nil } == true, "…nor a slideshow")
    let named = share { $0.mediaFilename = "x.png"; $0.mediaFilenames = ["y.png"]; $0.fillMode = 77 }?.source
    check(named != nil && named?.mediaFilename == nil && named?.mediaFilenames == nil && named?.fillMode == 2, "…nor one waiting behind the gradient")

    let store = SharedStore(role: .app)
    for n in ["../library.json", "a/b.png", "/etc/hosts", "..", ".hidden", ""] {
        let u = store.mediaURL(n).standardizedFileURL
        check(u.deletingLastPathComponent().path == store.mediaDir.standardizedFileURL.path && !FileManager.default.fileExists(atPath: u.path),
              "media “\(n)” leads to nothing")
    }
    check(store.mediaURL("6F1C.jpeg").path == store.mediaDir.appendingPathComponent("6F1C.jpeg").path, "a stored file's name leads to it")
}

// MARK: Undo of an assistant's change

print("undo")
do {
    var before = lib0
    var wallBefore: [String: DisplayPin] = [:]
    DisplaySetups.sync(&before, wallpaperPins: &wallBefore, connected: [builtIn, lg], now: t0)
    var state = AppSettings.State(library: before, wallpaper: [:], prefs: [:], ai: AISettings())
    state.displays = [DisplayEntry(key: A, name: builtIn.name, builtIn: true), DisplayEntry(key: B, name: lg.name, builtIn: false)]
    guard case .success(let changes) = AppSettings.validate(["display.\(B).music": .string("corner"), "display.\(B).screensaverStyle": .string("Aurora"),
                                                             "displays.whenNewDisplayConnects": .string("nothing")], library: before) else { check(false, "the patch validates"); exit(1) }
    try! AppSettings.apply(changes, to: &state, importMedia: { _ in "" })
    let after = state.library
    check(after.ownSettings(B).screensaverStyle == aurora && after.displayPrefs?.newDisplay == .nothing, "an assistant sets up the LG")

    // Then the app stamps what it saw, and the user turns the built-in off and changes the playlist.
    var now = after
    now.displayStyles?[B]?.seen = 1_900_000_000
    now.updateOwnSettings(A, name: builtIn.name) { $0.wallpaperOn = false }
    now.displayStyles?[C] = DisplayPin(presetID: standby, name: "Epson Projector")
    now.rotation = RotationSpec()
    func undone(_ now: Library) -> Library {
        var l = now
        l.rotation = JSONValue.undo(before.rotation, after.rotation, now: now.rotation)
        l.displaySetups = JSONValue.undo(before.displaySetups, after.displaySetups, now: now.displaySetups)
        l.knownDisplays = JSONValue.undo(before.knownDisplays, after.knownDisplays, now: now.knownDisplays)
        l.displayPrefs = JSONValue.undo(before.displayPrefs, after.displayPrefs, now: now.displayPrefs)
        l.displayStyles = JSONValue.undo(before.displayStyles ?? [:], after.displayStyles ?? [:], now: now.displayStyles ?? [:])
        return l
    }
    let back = undone(now)
    check(back.ownSettings(B).isEmpty && back.displayStyles?[B] == nil && back.displayPrefs?.newDisplay != .nothing
          && back.displaySetups?.first?.mode == before.displaySetups?.first?.mode, "Undo: the LG, its pin and the new-display choice are back")
    check(back.ownSettings(A).wallpaperOn == false && back.rotation == now.rotation && back.displayStyles?[C]?.presetID == standby,
          "…and what the user changed since stays")
    let clean = undone(after)
    check(clean.displaySetups == before.displaySetups && clean.knownDisplays == before.knownDisplays && (clean.displayStyles ?? [:]) == (before.displayStyles ?? [:]),
          "nothing changed since: exactly as before")

    check(JSONValue.undo(1.5 as Double?, nil, now: nil) == 1.5 && JSONValue.undo(nil, 1.5 as Double?, now: 2.0) == 2.0
          && JSONValue.undo(1.0 as Double?, 1.0, now: 2.0) == 2.0, "single values: back, unless changed again or never touched")
    // Lists: one the assistant removed returns to its place, one it added goes, the user's stays.
    func rule(_ n: String) -> PlayRule { PlayRule(name: n, when: RuleCondition(all: [RuleClause(signal: "power.battery", op: .lt, value: .integer(20))]), play: [aurora]) }
    let r1 = rule("1"), r2 = rule("2"), r3 = rule("3"), r4 = rule("4")
    check(JSONValue.undo([r1, r2], [r2, r3] as [PlayRule]?, now: [r2, r3, r4]) == [r1, r2, r4], "lists: item by item, in their order")
}

// MARK: The When editor

print("when editor")
do {
    var lib = lib0
    func signal(_ t: SignalValueType) -> String { BuiltInSignals.all.first { $0.type == t }!.id }
    let level = signal(.number), yesNo = signal(.bool)
    var r = PlayRule(name: "Wet", when: RuleCondition(any: [RuleClause(signal: "weather.condition", op: .eq, value: .string("rain")),
                                                            RuleClause(signal: "weather.condition", op: .eq, value: .string("snow"))]),
                     play: [aurora, standby], holdMinutes: 25)
    r.createdBy = "ai"
    lib.rules = [r]
    check(RuleDraft(r, in: lib).rule(in: lib) == r, "opened and saved: the rule as it was")
    var d = RuleDraft(r, in: lib)
    check(d.extraTests == 1 && d.extraStyles == 1, "it says what the sentence leaves out")
    d.name = "Rainy or snowy"
    var want = r; want.name = "Rainy or snowy"
    check(d.rule(in: lib) == want, "renamed: still either, both styles, its hold, its maker")
    d = RuleDraft(r, in: lib); d.words = ["fog"]; d.style = chrome; d.timeOfDay = "night"
    let e = d.rule(in: lib)
    check(e.when.any == [RuleClause(signal: "weather.condition", op: .eq, value: .string("fog")), r.when.any![1]] && e.when.all == nil,
          "the test edited: only that one, in its place")
    check(e.play == [chrome, standby] && e.when.timeOfDay == "night" && e.holdMinutes == 25, "the style and time edited: the other style stays")
    d = RuleDraft(r, in: lib); d.style = standby
    check(d.rule(in: lib).play == [standby], "the other style picked: once, not twice")
    d = RuleDraft(r, in: lib); d.name = "X"
    lib.rules![0].enabled = false
    check(d.rule(in: lib).enabled == false, "switched off meanwhile: stays off")

    let tests: [RuleClause] = [RuleClause(signal: level, op: .gte, value: .integer(20)), RuleClause(signal: level, op: .lte, value: .number(20.5)),
                               RuleClause(signal: level, op: .neq, value: .integer(3)), RuleClause(signal: level, op: .between, values: [.integer(20), .integer(30)]),
                               RuleClause(signal: level, op: .in, values: [.integer(1), .integer(2)]), RuleClause(signal: yesNo, op: .neq, value: .bool(false)),
                               RuleClause(signal: "weather.condition", op: .neq, value: .string("rain")),
                               RuleClause(signal: "weather.condition", op: .in, values: [.string("snow"), .string("rain")])]
    for t in tests {
        let r = PlayRule(name: "T", when: RuleCondition(all: [t]), play: [aurora])
        lib.rules = [r]
        var d = RuleDraft(r, in: lib)
        d.name = "U"
        check(d.rule(in: lib).when == r.when, "renamed: “\(RuleText.clause(t, in: lib))” is still that")
    }
    func edited(_ t: RuleClause, _ change: (inout RuleDraft) -> Void) -> RuleClause? {
        let r = PlayRule(name: "T", when: RuleCondition(all: [t]), play: [aurora])
        lib.rules = [r]
        var d = RuleDraft(r, in: lib)
        change(&d)
        return d.rule(in: lib).when.all?.first
    }
    check(edited(tests[0]) { $0.number = 40 } == RuleClause(signal: level, op: .gte, value: .number(40)), "another number: still at least")
    check(edited(tests[0]) { $0.op = .lt } == RuleClause(signal: level, op: .lt, value: .number(20)), "another comparison")
    check(edited(tests[3]) { $0.number = 10 } == RuleClause(signal: level, op: .between, values: [.number(10), .integer(30)]), "a range keeps its other end")
    check(RuleDraft(PlayRule(name: "", when: RuleCondition(all: [tests[5]]), play: []), in: lib).yes, "“isn't no” is said as “is yes”")
    check(edited(tests[5]) { $0.yes = false } == RuleClause(signal: yesNo, op: .eq, value: .bool(false)), "…and turned to no")
    check(edited(tests[6]) { $0.words = ["fog"] } == RuleClause(signal: "weather.condition", op: .neq, value: .string("fog")), "isn't rain → isn't fog")
    check(edited(tests[3]) { $0.pick("weather.condition", in: lib) }?.op == .eq, "another signal: a plain test of it")

    lib.rules = nil
    let new = RuleDraft(new: lib).rule(in: lib)
    check(new.when == RuleCondition(all: [RuleClause(signal: "weather.condition", op: .eq, value: .string("snow"))])
          && new.play == [lib.presets[0].id] && !new.name.isEmpty && new.holdMinutes == nil && new.createdBy == nil, "a new rule: as before")
    var free = RuleDraft(new: lib); free.pick(level, in: lib); free.number = 7
    check(free.rule(in: lib).when.all == [RuleClause(signal: level, op: .gt, value: .number(7))], "a new rule on a number: is above")
}

print(failures == 0 ? "all \(passes) checks passed" : "\(failures) FAILED (\(passes) passed)")
exit(failures == 0 ? 0 : 1)
