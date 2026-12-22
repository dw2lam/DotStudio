//  SelfChecks.swift — `dotstudio-mcp --self-checks`: the parts of the app's own rules that no MCP
//  call reaches, run on the real code with a made-up clock and a made-up key store (never the
//  Keychain). For tools/mcp-selftest; prints "ok …" / "FAIL …" per check, exits 1 on a failure.

import Foundation

enum SelfChecks {
    private static var failed = false

    private static func check(_ ok: Bool, _ what: String) {
        print((ok ? "ok " : "FAIL ") + what)
        if !ok { failed = true }
    }

    static func run() -> Never {
        lease()
        keys()
        undo()
        grid()
        exit(failed ? 1 : 0)
    }

    /// A When rule that keeps matching, as SignalService runs it: every minute the built-in
    /// readings are taken again, the rules decided, and the file written when it says something new.
    private static func lease() {
        let style = Preset(name: "Plugged in")
        let rule = PlayRule(name: "On power", when: RuleCondition(all: [RuleClause(signal: "power.onAC", op: .eq, value: .bool(true))]), play: [style.id])
        var app = SignalState()
        var file = SignalState()
        var writes = 0
        func minute(_ now: Date, onAC: Bool = true) -> Bool {
            let t = now.timeIntervalSince1970
            app.values["power.onAC"] = SignalValue(v: onAC ? 1 : 0, at: t, stale: 30 * 60)
            app.values["sun.isDay"] = SignalValue(v: 1, at: t, stale: 30 * 60)
            let values = app
            let decision = RuleEngine.decide(rules: [rule], styles: [style.id], values: { values.value($0, at: now) }, range: { _ in nil },
                                             isNight: false, previous: app.rule, now: now)
            let changed = app.take(decision, at: now)
            if !app.saysTheSame(as: file) { file = app; writes += 1 }
            return changed
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var playing = 0, fresh = 0, changes = 0, asked = 0
        for m in 0...90 {
            let now = start.addingTimeInterval(Double(m) * 60)
            if minute(now) { changes += 1 }
            for s in [0.0, 30, 59] {
                asked += 1
                if file.activeRuleID(at: now.addingTimeInterval(s)) == rule.id { playing += 1 }
                if file.values["power.onAC"]?.isFresh(at: now.addingTimeInterval(s)) == true { fresh += 1 }
            }
        }
        check(playing == asked, "a rule that keeps matching plays for 90 minutes (\(playing) of \(asked) looks at the file)")
        check(fresh == asked, "the file's readings stay fresh all along (\(fresh) of \(asked))")
        check(changes == 1, "and it starts playing once (\(changes))")
        check((9...12).contains(writes), "with a write every 10 minutes, not every minute (\(writes))")
        // The Mac sleeps for 5 hours: the lease runs out; the first look after it renews it.
        let woke = start.addingTimeInterval(90 * 60 + 5 * 3600)
        check(file.activeRuleID(at: woke) == nil, "after 5 hours of sleep the lease has run out")
        check(minute(woke) && file.activeRuleID(at: woke) == rule.id, "the first look after waking plays the rule again, and says so")
        check(!minute(woke.addingTimeInterval(60)), "the look after that changes nothing")
        // The clock is set back 2 hours: no lease that runs for hours.
        let back = woke.addingTimeInterval(-2 * 3600)
        _ = minute(back)
        check((file.rule?.validUntil ?? 0) - back.timeIntervalSince1970 <= SignalState.leaseSeconds, "a clock set back shortens the lease again")
        // The rule stops matching (after its hold): gone at once.
        let off = back.addingTimeInterval(20 * 60)
        check(minute(off, onAC: false) && file.rule?.id == nil, "a rule that stops matching goes at once")
    }

    /// A key store in memory. `locked`: keys saved by a build with another signature, which macOS
    /// hands over only after asking the user (who says yes here).
    final class FakeKeys: SignalKeyStore {
        var items: [UUID: (key: String, address: String)] = [:]
        var locked: Set<UUID> = []
        func read(_ id: UUID, interactive: Bool) -> SignalKeyLookup {
            if locked.contains(id), !interactive { return .needsReentry }
            return items[id].map { .found($0.key) } ?? .missing
        }
        func address(_ id: UUID) -> String? { items[id]?.address }
        func save(_ key: String, for id: UUID, address: String) { items[id] = (key, address); locked.remove(id) }
        func remove(_ id: UUID) { items[id] = nil }
    }

    private static func keys() {
        let store = FakeKeys()
        var s = Signal(name: "Keyed")
        s.url = "https://api.example.com/v1?x=1"
        s.auth = SignalAuth(placement: .header, name: "X-Key")
        func usable(_ s: Signal, current: Signal? = nil) -> Bool { SignalKeys.key(for: s, current: current, in: store) == .found("k") }
        func at(_ url: String) -> Signal { var t = s; t.url = url; return t }

        store.items[s.id] = ("k", "")                                  // saved by an older version
        check(!usable(s), "a key without an address isn't used")
        SignalKeys.adopt([s], in: store)
        check(usable(s), "at launch an older version's key gets its signal's address")
        check(usable(at("https://API.example.com:443/other")), "the same address written another way, another path: used")
        for url in ["https://evil.example/v1", "http://api.example.com/v1", "https://api.example.com:8443/v1", "https://api.example.com.evil.example/",
                    "https://{lat}.example.com/", "file:///etc/hosts", ""] {
            check(!usable(at(url)), "another address, not used: \(url.isEmpty ? "(none)" : url)")
        }
        SignalKeys.adopt([at("https://evil.example/v1")], in: store)
        SignalKeys.savedInSettings(at("https://evil.example/v1"), before: at("https://evil.example/v1"), in: store)
        check(!usable(at("https://evil.example/v1")), "saving an address an assistant changed, without the key, doesn't move it")
        let moved = at("https://new.example/v1")
        check(usable(moved, current: s) && !usable(moved), "Settings can test an address before it's saved")
        SignalKeys.savedInSettings(moved, before: s, in: store)
        check(usable(moved) && !usable(s), "the user's own change of address takes the key along")
        store.items[s.id] = ("k", "")                                  // typed in Settings
        SignalKeys.savedInSettings(s, before: moved, in: store)
        check(usable(s), "a key typed in Settings belongs to the address there")
        var bare = s
        bare.auth = nil
        store.items[s.id] = ("k", "")
        SignalKeys.adopt([bare], in: store)
        check(store.items[s.id] == nil, "an older version's key goes when its signal sends none")

        // An update signed anew: macOS asks before it hands over the older version's key.
        func relock() { store.items[s.id] = ("k", ""); store.locked = [s.id]; SignalKeys.adopt([s], in: store) }
        func test(_ s: Signal, current: Signal) -> Bool { SignalKeys.key(for: s, current: current, in: store, interactive: true) == .found("k") }
        relock()
        check(!usable(s) && store.items[s.id]?.address == "", "a key macOS asks about isn't read in the background")
        check(test(s, current: s) && usable(s), "Settings' Test may ask, and the key works from then on")
        relock()
        var theirs = at("https://evil.example/v1")
        theirs.createdBy = "ai"
        check(!test(theirs, current: theirs) && store.items[s.id]?.address == "", "not at an address an assistant chose")
    }

    /// The notice's Undo: what the assistant changed goes back, the user's edits since stay.
    private static func undo() {
        var a = Preset(name: "A"), b = Preset(name: "B")
        a.effects = [EffectInstance(.custom)]
        b.effects = [EffectInstance(.silk)]
        a.effects[0].inputs = ["aqi": InputBinding(signal: "weather.tempC")]
        var before = Library()
        before.presets = [a, b]
        before.activeID = a.id
        let when = RuleCondition(all: [RuleClause(signal: "power.onAC", op: .eq, value: .bool(true))])
        let mine = PlayRule(name: "Mine", when: when, play: [a.id]), other = PlayRule(name: "Other", when: when, play: [b.id])
        before.rules = [mine, other]
        let displays = [DisplayEntry(key: "D1", name: "One", builtIn: true), DisplayEntry(key: "D2", name: "Two", builtIn: false)]
        var wall = WallpaperChoice()
        DisplaySetups.sync(&before, wallpaperPins: &wall.displayStyles, connected: displays.map { DisplaySetups.Connected($0.key, $0.name, builtIn: $0.builtIn) })
        let ctx = LibraryOps.Context(displays: displays, settings: AISettings(), live: nil)

        // A style of its own on one display: the pin, its setup and the display all go back.
        var after = before
        var wallAfter = wall
        let r = LibraryOps.apply(BridgeRequest(op: .setScreensaver, id: b.id, display: "D2", mode: "only"), library: &after, wallpaper: &wallAfter, ctx)
        check(r.ok && after.displayStyles?["D2"] != nil && after.knownDisplays != before.knownDisplays, "set_screensaver on one display changes its pin and its own settings")
        var now = after
        now.presets[1].name = "Renamed since"
        now.renderScale = 0.5
        now.takeBack(before, after)
        check(now.displayStyles == before.displayStyles && now.displaySetups == before.displaySetups && now.knownDisplays == before.knownDisplays,
              "Undo puts all of it back")
        check(now.presets[1].name == "Renamed since" && now.renderScale == 0.5, "and leaves what the user changed since")

        // A rule edited, one deleted, one added by the assistant; the user added one since.
        after = before
        after.rules?[0].enabled = false
        after.rules?.remove(at: 1)
        after.rules?.append(PlayRule(name: "Assistant's", when: when, play: [a.id]))
        after.presets[0].effects[0].inputs = nil
        now = after
        let mineSince = PlayRule(name: "Since", when: when, play: [b.id])
        now.rules?.append(mineSince)
        now.takeBack(before, after)
        check(now.rules?.map(\.name) == ["Mine", "Other", "Since"] && now.rules?[0] == mine, "rules: edited, deleted and added go back; the user's new one stays")
        check(now.presets[0].effects[0].inputs == a.effects[0].inputs, "a disconnected scene input is connected again")
        now = after
        now.rules?[0].name = "Mine, renamed"
        now.activeID = b.id
        now.takeBack(before, after)
        check(now.rules?.first?.name == "Mine, renamed" && now.rules?.first?.enabled == true && now.activeID == b.id,
              "a rule the user renamed since is switched on again and keeps the new name")

        // Signals: Undo gives back an address together with who chose it, and never a key's use elsewhere.
        var s = Signal(name: "Keyed")
        s.url = "https://api.example.com/v1"
        s.auth = SignalAuth(placement: .header, name: "X-Key")
        before.signals = [s]
        after = before
        after.signals?[0].auth = nil
        after.signals?[0].url = "https://one.example/v1"
        after.signals?[0].createdBy = "ai"
        now = after
        now.takeBack(before, after)
        check(now.signals == [s], "a signal's address, its key's place and who chose them go back together")
        now = after
        now.signals?[0].url = "https://two.example/v1"                // changed once more by an assistant, without a notice
        now.takeBack(before, after)
        let store = FakeKeys()
        store.items[s.id] = ("k", SignalKeys.address(s)!)
        check(now.signals?[0].url == "https://two.example/v1" && now.signals?[0].createdByAI == true, "an address changed again stays an assistant's")
        check(SignalKeys.key(for: now.signals![0], in: store) == .needsReentry, "and the saved key isn't used there")
        let was = WallpaperChoice(enabled: false, presetID: a.id), then = WallpaperChoice(enabled: true, presetID: a.id)
        let since = WallpaperChoice(enabled: true, presetID: b.id)
        check(since.takingBack(was, then) == WallpaperChoice(enabled: false, presetID: b.id), "the wallpaper goes off again; the style picked since stays")
    }

    /// A film's grid with impossible numbers: a message, never a crash.
    private static func grid() {
        func layers(_ grid: String) -> CustomSceneManifest.Layers? {
            try? JSONDecoder().decode(CustomSceneManifest.Layers.self, from: Data(#"{"file": "clips/none.mov", "grid": \#(grid), "tiles": ["sun", "sky"]}"#.utf8))
        }
        for g in ["[4611686018427387904, 4611686018427387904]", "[9, 1]", "[0, 2]", "[2]"] {
            let d = layers(g).map { FilmLayers.validate($0, packageDir: URL(fileURLWithPath: "/nonexistent"), engineVersion: nil).diagnostics } ?? []
            check(d.contains { $0.message.contains("grid") }, "film grid \(g): refused with a message")
        }
        if let ok = layers("[2, 1]") { check(ok.columns == 2 && ok.rows == 1, "film grid [2, 1] is read as before") } else { check(false, "film grid [2, 1] decodes") }
    }
}
