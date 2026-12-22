//  tools/wallpaper-selftest/main.swift — see run.sh. Never touches the real desktop picture:
//  LockScreenPicture runs against FakeDesktop, and every file goes under argv[1] (a temp dir).

import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
guard CommandLine.arguments.count > 1 else { print("usage: wallpaper-selftest <tmpDir>"); exit(2) }
let tmp = URL(fileURLWithPath: CommandLine.arguments[1])

var failures = 0
func check(_ ok: Bool, _ what: String, file: StaticString = #file, line: UInt = #line) {
    print((ok ? "  ok   " : "  FAIL ") + what)
    if !ok { failures += 1 }
}

// MARK: wallpaper.json

print("wallpaper.json")
func decode(_ json: String) -> WallpaperSettings {
    try! JSONDecoder().decode(WallpaperSettings.self, from: Data(json.utf8))
}
check(decode(#"{"enabled":true,"freezeOnBattery":true}"#).batteryMode == .still, "freezeOnBattery true → Still")
check(decode(#"{"enabled":true,"freezeOnBattery":false}"#).batteryMode == .efficient, "freezeOnBattery false → Efficient")
check(decode(#"{"enabled":true}"#).batteryMode == .efficient, "no key → Efficient (the default)")
check(decode(#"{"batteryMode":"full","freezeOnBattery":true}"#).batteryMode == .full, "batteryMode wins over the old key")
check(decode(#"{"batteryMode":"turbo"}"#).batteryMode == .efficient, "unknown batteryMode → Efficient")
check(decode(#"{"enabled":true,"quality":"full","frameRate":120}"#).quality == .full, "other fields still decode")
check(decode("{}").lockScreen == false && decode("{}").savedDesktopPictures.isEmpty, "lock screen off by default")
do {
    var s = WallpaperSettings()
    s.enabled = true
    s.batteryMode = .still
    s.lockScreen = true
    s.savedDesktopPictures = ["A": SavedDesktopPicture(url: "file:///a.heic", scaling: 3, allowClipping: true,
                                                       fillColor: [0, 0.5, 1, 1])]
    let url = tmp.appendingPathComponent("wallpaper.json")
    s.save(to: url)
    let raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
    check(raw["batteryMode"] as? String == "still" && raw["freezeOnBattery"] as? Bool == true,
          "writes batteryMode and the old freezeOnBattery (Still ⇔ true) for older builds")
    check(WallpaperSettings.load(from: url) == s, "round-trips (lockScreen, saved pictures)")
    // a damaged file is copied before anything can be written over it; a good or missing one isn't
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("wallpaper.json")
    func copies() -> [URL] {
        try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("backup") }
    }
    check(WallpaperSettings.keepIfUnread(file) && copies().isEmpty, "no settings file: nothing to keep")
    s.save(to: file)
    check(WallpaperSettings.keepIfUnread(file) && copies().isEmpty, "a good settings file isn't copied")
    try! Data("{\"enabled\": tr".utf8).write(to: file)
    check(WallpaperSettings.keepIfUnread(file) && copies().count == 1, "a damaged one is copied first")
    check((try? Data(contentsOf: copies()[0])) == (try? Data(contentsOf: file)), "…whole")
    try! FileManager.default.removeItem(at: folder)
    check(!s.save(to: tmp.appendingPathComponent("no such folder/wallpaper.json")) && s.save(to: url),
          "a save that doesn't reach the disk says so (no still replaces a picture whose record isn't kept)")
    s.batteryMode = .efficient
    s.savedDesktopPictures = [:]
    s.save(to: url)
    let raw2 = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
    check(raw2["freezeOnBattery"] as? Bool == false && raw2["savedDesktopPictures"] == nil,
          "Efficient writes freezeOnBattery false; no saved pictures key while empty")
}

// MARK: WallpaperBudget

print("WallpaperBudget")
do {
    var s = WallpaperSettings()
    check(WallpaperBudget.fps(s, presetFPS: 30, onBattery: false) == 30, "AC Balanced: 30 fps")
    check(WallpaperBudget.fps(s, presetFPS: 30, onBattery: true) == 20, "battery Efficient: 20 fps")
    check(WallpaperBudget.fps(s, presetFPS: 12, onBattery: true) == 12, "battery Efficient: the style's own lower fps")
    check(WallpaperBudget.renderScale(s, onBattery: true, profile: .motion) == 0.6, "battery Efficient motion: 0.6× resolution")
    check(WallpaperBudget.renderScale(s, onBattery: true, profile: .clock(period: 60, burst: 0.65)) == 1,
          "battery Efficient clock: full resolution (1 Hz frames)")
    check(WallpaperBudget.renderScale(s, onBattery: false, profile: .motion) == 1, "AC: full resolution")
    check(WallpaperBudget.batteryStatus(s, onBattery: true) == "Efficient — on battery", "status: Efficient — on battery")
    check(WallpaperBudget.batteryStatus(s, onBattery: false) == nil, "status on AC: none")
    s.frameRate = .smooth
    check(WallpaperBudget.fps(s, presetFPS: 0, onBattery: false) == 120, "AC Smooth, style Auto: display rate")
    check(WallpaperBudget.fps(s, presetFPS: 30, onBattery: false) == 30, "AC Smooth, a 30 fps style: its own 30 (the limit is a cap)")
    s.batteryMode = .full
    check(WallpaperBudget.fps(s, presetFPS: 30, onBattery: true) == 30, "battery Full + Smooth: 30 fps")
    check(WallpaperBudget.renderScale(s, onBattery: true, profile: .motion) == 1, "battery Full: full resolution")
    check(WallpaperBudget.batteryStatus(s, onBattery: true) == nil, "status, battery Full: none (the limit is the user's)")
    s.batteryMode = .still
    var st = WallpaperPowerMonitor.State()
    st.onBattery = true
    check(WallpaperBudget.stillReason(s, st) == "Paused — on battery", "battery Pause holds")
    st.onBattery = false
    check(WallpaperBudget.stillReason(s, st) == nil, "AC with Pause set: plays")
    // Another app focused: keep playing by default; Pause per power source
    var fs = WallpaperSettings()
    var fo = WallpaperPowerMonitor.State()
    fo.otherAppFront = true
    check(WallpaperBudget.stillReason(fs, fo) == nil, "another app focused, defaults: keeps playing")
    fs.otherAppOnBattery = .pause
    check(WallpaperBudget.stillReason(fs, fo) == nil, "plugged in, Pause set only on battery: plays")
    fo.onBattery = true
    check(WallpaperBudget.stillReason(fs, fo) == "Paused — another app in front", "on battery + another app focused: holds")
    fo.otherAppFront = false
    check(WallpaperBudget.stillReason(fs, fo) == nil, "desktop focused again: plays")
    fs.otherAppPluggedIn = .pause
    fo.onBattery = false; fo.otherAppFront = true
    check(WallpaperBudget.stillReason(fs, fo) == "Paused — another app in front", "plugged in + Pause: holds")
    var sd = WallpaperSettings()
    sd.otherAppPluggedIn = .efficient
    var so = WallpaperPowerMonitor.State()
    so.otherAppFront = true
    check(WallpaperBudget.slowed(sd, so) && WallpaperBudget.stillReason(sd, so) == nil, "Slow Down: slowed, not held")
    check(WallpaperBudget.fps(sd, presetFPS: 30, onBattery: false, slowed: true) == 20
          && WallpaperBudget.renderScale(sd, onBattery: false, profile: .motion, slowed: true) == 0.6,
          "Slow Down: Efficient's 20 fps and 0.6x resolution, plugged in")
    check(WallpaperBudget.batteryStatus(sd, onBattery: false, slowed: true) == "Slowed — another app in front", "Slow Down: status")
    so.otherAppFront = false
    check(!WallpaperBudget.slowed(sd, so), "Slow Down: desktop focused again — full speed")
    let round = try! JSONDecoder().decode(WallpaperSettings.self, from: JSONEncoder().encode(fs))
    check(round.otherAppPluggedIn == .pause && round.otherAppOnBattery == .pause, "focus modes survive wallpaper.json")
    let old = try! JSONDecoder().decode(WallpaperSettings.self, from: Data(#"{"enabled":true,"batteryMode":"full"}"#.utf8))
    check(old.otherAppPluggedIn == .keepPlaying && old.otherAppOnBattery == .keepPlaying && old.batteryMode == .full,
          "a 1.6.4 wallpaper.json: keeps playing, battery mode kept")
    // Frame Rate Mode: Forced keeps the rate; Dynamic follows load; Reactive follows input
    do {
        var m = WallpaperSettings()
        var a = WallpaperPowerMonitor.State()
        a.load = .busy; a.userActive = true
        check(WallpaperBudget.level(m, a) == .quiet, "Forced: never steps down, busy or not")
        check(WallpaperBudget.adaptiveStatus(m, a) == nil, "Forced: no status")
        m.fpsModePluggedIn = .dynamic
        a.load = .moderate; a.userActive = false
        check(WallpaperBudget.fps(m, presetFPS: 0, onBattery: false, universal: 120, level: WallpaperBudget.level(m, a)) == 60,
              "Dynamic, moderate load: 120 → 60")
        a.load = .busy
        check(WallpaperBudget.fps(m, presetFPS: 0, onBattery: false, universal: 120, level: WallpaperBudget.level(m, a)) == 40,
              "Dynamic, busy: 120 → 40")
        check(WallpaperBudget.adaptiveStatus(m, a) == "Dynamic — your Mac is busy", "Dynamic: status")
        a.load = .quiet
        check(WallpaperBudget.fps(m, presetFPS: 0, onBattery: false, universal: 120, level: WallpaperBudget.level(m, a)) == 120,
              "Dynamic, quiet: full 120")
        a.onBattery = true; a.load = .busy
        check(WallpaperBudget.level(m, a) == .quiet, "Dynamic set only plugged in: on battery stays Forced")
        m.fpsModeOnBattery = .reactive
        a.load = .quiet; a.userActive = true
        check(WallpaperBudget.fps(m, presetFPS: 30, onBattery: true, universal: 60, level: WallpaperBudget.level(m, a)) == 15,
              "Reactive on battery Efficient (20 cap): one step down → 15")
        a.userActive = false; a.load = .busy
        check(WallpaperBudget.level(m, a) == .quiet, "Reactive, idle user, busy Mac: full rate (it follows you)")
        a.userActive = true
        check(WallpaperBudget.level(m, a) == .busy, "Reactive, active user + busy Mac: two steps")
        check(WallpaperBudget.stepDown(1, 2) == 1 && WallpaperBudget.stepDown(30, 1) == 24 && WallpaperBudget.stepDown(15, 2) == 15,
              "ladder: a clock's 1 fps untouched, 30 → 24, never under 15")
        check(WallpaperBudget.stepDown(90, 1) == 60, "ladder: a rate between rungs steps to the next rung")
        // Limits and floors (1.6.8): battery has its own limit; a style plays under it
        var lim = WallpaperSettings()
        check(WallpaperBudget.fps(lim, presetFPS: 0, onBattery: true, universal: 120) == 20, "battery limit unset, Efficient: 20 (as before)")
        lim.batteryFPS = 60
        check(WallpaperBudget.fps(lim, presetFPS: 0, onBattery: true, universal: 30) == 60, "battery limit 60: Auto plays 60, whatever the plugged-in limit")
        check(WallpaperBudget.fps(lim, presetFPS: 24, onBattery: true, universal: 120) == 24, "battery limit 60, a 24 fps style: 24")
        check(WallpaperBudget.fps(lim, presetFPS: 120, onBattery: true, universal: 120) == 60, "battery limit 60, a 120 fps style: capped at 60")
        lim.fpsModeOnBattery = .dynamic; lim.fpsFloorOnBattery = 30
        var bst = WallpaperPowerMonitor.State(); bst.onBattery = true; bst.load = .busy
        check(WallpaperBudget.fps(lim, presetFPS: 0, onBattery: true, universal: 120, level: WallpaperBudget.level(lim, bst)) == 30,
              "battery Dynamic, busy, floor 30: 30")
        bst.load = .moderate
        check(WallpaperBudget.fps(lim, presetFPS: 0, onBattery: true, universal: 120, level: WallpaperBudget.level(lim, bst)) == 40,
              "battery Dynamic, moderate: one rung down (60 → 40)")
        lim.fpsFloorOnBattery = 60
        check(WallpaperBudget.fps(lim, presetFPS: 0, onBattery: true, universal: 120, level: WallpaperBudget.level(lim, bst)) == 60,
              "a floor at the limit: never eases")
        var auto = Preset(name: "x"); auto.fps = 30; auto.fpsAuto = true
        check(auto.playFPS(limit: 120) == 120 && auto.ownFPS == 0, "style Auto: plays at the limit")
        auto.fpsAuto = false
        check(auto.playFPS(limit: 120) == 30 && auto.playFPS(limit: 24) == 24, "style 30: its own, capped by the limit")
        let pr = try! JSONDecoder().decode(Preset.self, from: JSONEncoder().encode({ var p = auto; p.fpsAuto = true; return p }()))
        check(pr.fpsAuto && pr.fps == 30, "Auto survives library.json (fps kept for older builds)")
        let rtl = try! JSONDecoder().decode(WallpaperSettings.self, from: JSONEncoder().encode(lim))
        check(rtl.batteryFPS == 60 && rtl.fpsFloorOnBattery == 60 && rtl.fpsFloorPluggedIn == nil, "limits and floors survive wallpaper.json")
        let rt = try! JSONDecoder().decode(WallpaperSettings.self, from: JSONEncoder().encode(m))
        check(rt.fpsModePluggedIn == .dynamic && rt.fpsModeOnBattery == .reactive, "frame rate modes survive wallpaper.json")
        check(old.fpsModePluggedIn == .forced && old.fpsModeOnBattery == .forced, "a 1.6.7 wallpaper.json: Forced")
        // the governor: quick down, slow up, holds when it bounces
        var gov = LoadGovernor()
        let t0 = Date()
        check(gov.feed(cpu: 0.9, gpu: 0, now: t0) == .quiet, "governor: one spike isn't enough")
        check(gov.feed(cpu: 0.9, gpu: 0, now: t0 + 1) == .busy, "governor: two busy readings step down")
        var lv = ActivityLevel.busy
        for i in 2..<12 { lv = gov.feed(cpu: 0.05, gpu: 0.05, now: t0 + Double(i)) }
        check(lv == .quiet, "governor: settles back to quiet after a few calm readings")
        _ = gov.feed(cpu: 0.9, gpu: 0.9, now: t0 + 12)
        _ = gov.feed(cpu: 0.9, gpu: 0.9, now: t0 + 13)
        for i in 14..<40 { lv = gov.feed(cpu: 0.05, gpu: 0.05, now: t0 + Double(i)) }
        check(lv == .busy, "governor: bounced back within 20 s — held busy for a minute")
        for i in 80..<90 { lv = gov.feed(cpu: 0.05, gpu: 0.05, now: t0 + Double(i)) }
        check(lv == .quiet, "governor: released after the hold")
        var smp = ActivitySampler()
        check(smp.read().cpu == nil, "sampler: no CPU load from a single reading")
        let r2 = smp.read()
        check((0...1).contains(r2.cpu ?? -1) && (0...1).contains(r2.gpu) && r2.idleSeconds >= 0, "sampler: readings in range")
        gov = LoadGovernor()
        _ = gov.feed(cpu: 0.9, gpu: 0, now: t0); _ = gov.feed(cpu: 0.9, gpu: 0, now: t0 + 1)
        gov.resume()
        check(gov.level == .busy, "governor: a rest keeps the level")
        check(gov.feed(cpu: 0.05, gpu: 0.05, now: t0 + 600) == .busy, "governor: one calm reading after it isn't enough")
        for i in 601..<606 { lv = gov.feed(cpu: 0.05, gpu: 0.05, now: t0 + Double(i)) }
        check(lv == .quiet, "governor: …a few are")
        // the readings are taken only while frames follow them
        let mon = WallpaperPowerMonitor()
        mon.samplesActivity = true
        check(mon.isSampling, "activity: Dynamic takes readings")
        mon.activityRests = true
        check(!mon.isSampling, "activity: none while nothing is drawn")
        mon.samplesActivity = false; mon.samplesActivity = true
        check(!mon.isSampling, "activity: …nor when the mode changes meanwhile")
        mon.activityRests = false
        check(mon.isSampling, "activity: back with the frames")
        mon.samplesActivity = false
        check(!mon.isSampling && mon.state.load == .quiet, "activity: Forced takes none")
    }
    st.thermalHot = true
    check(WallpaperBudget.stillReason(WallpaperSettings(), st) == "Still — Mac is running hot", "hot Mac holds")
    // Low Power Mode holds a still (drawn first) instead of pausing: a wallpaper turned on in
    // Low Power used to never show a frame at all.
    var lp = WallpaperPowerMonitor.State()
    lp.lowPowerMode = true
    check(WallpaperBudget.stillReason(WallpaperSettings(), lp) == "Still — Low Power Mode", "Low Power Mode holds a still")
    check(WallpaperPacing.plan(.motion, fps: 30, still: true) == .none, "a held still runs no display link (one frame, drawn on entry)")
    // A clock whose seconds hand sweeps runs as motion; held, it turns over each minute.
    var chrono = EffectInstance(.watchClock), dial = EffectInstance(.dialClock)
    chrono.params["seconds"] = 0
    dial.params["seconds"] = 1
    let half = Date(timeIntervalSince1970: 1_800_000_030)      // 30 s into a minute
    for (inst, name) in [(chrono, "Chronometer, Sweep"), (dial, "Dial Clock with seconds")] {
        let p = Preset(name: name, effects: [inst])
        let profile = WallpaperPacing.profile(for: p, source: SourceSpec())
        var next: Double?
        if case .after(let s) = WallpaperPacing.plan(WallpaperPacing.held(profile, for: p), fps: 30, still: true, now: half) { next = s }
        check(profile == .motion && next.map { abs($0 - 30) < 0.1 } == true, "\(name), held: the next frame at the minute (\(next ?? -1) s)")
        check(WallpaperPacing.held(.still, for: p) == .still, "…behind black it stays one frame")
    }
    let chrome = Preset(name: "Chrome", effects: [EffectInstance(.liquidChrome)])
    check(WallpaperPacing.held(.motion, for: chrome) == .motion, "a moving scene that tells no time stays one held frame")
    check(WallpaperPacing.divisorRate(target: 20, refresh: 120) == 20 && WallpaperPacing.divisorRate(target: 20, refresh: 60) == 20,
          "20 fps is an exact divisor of 60 and 120 Hz")
    // Bloom steps its time at 24 fps: drawn at the slowest exact divisor at or above that
    check(WallpaperPacing.rate(target: 24, step: 24, refresh: 120) == 24 && WallpaperPacing.rate(target: 24, step: 24, refresh: 60) == 30
          && WallpaperPacing.rate(target: 120, step: 24, refresh: 120) == 24 && WallpaperPacing.rate(target: 24, step: nil, refresh: 60) == 20,
          "stepped 24 fps: 24 on 120 Hz, 30 on 60 Hz, never skipping a step")
    check(!SceneCatalog.penguinPresets.isEmpty && SceneCatalog.penguinPresets.allSatisfy { WallpaperPacing.steppedFPS($0) == 24 },
          "Penguin steps its time at 24 fps, like Bloom")
    // …and below 24 (Efficient's 20, the saver's Low Power 15) every other step, evenly: 12, an
    // exact divisor of 60, 120 and 144 Hz (20 or 15 would drop steps unevenly)
    check(WallpaperPacing.rate(target: 20, step: 24, refresh: 60) == 12 && WallpaperPacing.rate(target: 15, step: 24, refresh: 120) == 12
          && WallpaperPacing.rate(target: 15, step: 24, refresh: 144) == 12 && WallpaperPacing.rate(target: 15, step: 24, refresh: 50) == 16.666666666666668,
          "stepped 24 fps under budget: 12 (on twos) on 60/120/144 Hz; 50 Hz has no such divisor (plain divisor rule)")
    // The screensaver's rate: always an exact divisor of its own display's refresh, never above
    // the style's rate or the power budget (an Auto style on a 60 Hz panel asked for 120 fps).
    check(FramePacing.saverRate(target: 120, budget: .infinity, step: nil, refresh: 60) == 60
          && FramePacing.saverRate(target: 120, budget: .infinity, step: nil, refresh: 120) == 120
          && FramePacing.saverRate(target: 120, budget: .infinity, step: nil, refresh: 144) == 72,
          "saver, plugged in: Auto (120) plays 60 on 60 Hz beside 120 on ProMotion; 72 on 144 Hz (never above the limit)")
    check(FramePacing.saverRate(target: 50, budget: .infinity, step: nil, refresh: 60) == 30
          && FramePacing.saverRate(target: 90, budget: .infinity, step: nil, refresh: 120) == 60
          && FramePacing.saverRate(target: 30, budget: .infinity, step: nil, refresh: 60) == 30
          && FramePacing.saverRate(target: 60, budget: .infinity, step: nil, refresh: 50) == 50,
          "saver: a style's rate between divisors steps down to one (50 on 60 Hz → 30, 90 on 120 Hz → 60)")
    check(FramePacing.saverRate(target: 120, budget: 24, step: nil, refresh: 60) == 20
          && FramePacing.saverRate(target: 120, budget: 24, step: nil, refresh: 120) == 24
          && FramePacing.saverRate(target: 120, budget: 15, step: nil, refresh: 60) == 15
          && FramePacing.saverRate(target: 120, budget: 24, step: 24, refresh: 60) == 30
          && FramePacing.saverRate(target: 120, budget: 15, step: 24, refresh: 120) == 12,
          "saver under a budget: battery 24 → 20 on 60 Hz / 24 on 120 Hz, Low Power 15; stepped Bloom keeps its rule")
    // FrameGrid: the saver's frame times. Ticks late by up to 6 ms (0.6 of an interval at most: a
    // busy shared main thread) or now and then 0.65 of one still advance exactly one interval; a
    // fire the timer skipped advances two; two views ticking in the same pass (the second
    // 0.5–1.5 ms after the first — a tick costs ~0.1 ms now) draw the same times.
    do {
        var seed: UInt64 = 0x2545F4914F6CDD1D
        func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        for (hz, offset) in [(60.0, 0.0031), (120.0, 0.0006), (60.0, 0.0162), (144.0, 0.0047)] {
            let iv = 1 / hz
            var a = FrameGrid(), b = FrameGrid()
            var ta: [Double] = [], tb: [Double] = []
            for k in 0..<2000 {
                let sched = 5000 + offset + Double(k) * iv
                if k == 700 { continue }                               // a fire the timer skipped
                let late = k % 97 == 0 ? 0.65 * iv : rnd() * min(0.006, 0.6 * iv)
                ta.append(a.time(now: sched + late, interval: iv))
                tb.append(b.time(now: sched + late + 0.0005 + rnd() * 0.001, interval: iv))
            }
            let steps = zip(ta, ta.dropFirst()).map { (($1 - $0) / iv).rounded() }
            let exact = zip(ta, ta.dropFirst()).allSatisfy { abs(($1 - $0) / iv - (($1 - $0) / iv).rounded()) < 1e-6 }
            check(exact && steps.filter { $0 == 1 }.count == steps.count - 1 && steps.filter { $0 == 2 }.count == 1,
                  "frame grid \(Int(hz)) Hz: every frame one interval on, jitter and 0.65-interval-late ticks absorbed, the skipped fire two")
            check(ta == tb, "frame grid \(Int(hz)) Hz: two displays ticking in the same pass draw the same times (lockstep)")
        }
    }
    // StepClock: draws at exactly the step rate, encoded with up to ±3 ms of jitter around a
    // boundary, show every step once (no repeat-then-skip); 30 draws/s never skip; 12/s advance 2.
    do {
        func steps(drawFPS: Double, jitter: Double, phase0: Double, n: Int = 600) -> [Int] {
            var clock = StepClock(), out: [Int] = []
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
            for k in 0..<n {
                let at = 1000 + Double(k) / drawFPS + (rnd() * 2 - 1) * jitter
                let t = at - 1000 + phase0 / 24                 // draws land phase0 steps past a boundary
                out.append(Int((clock.time(t, rate: 24, at: at) * 24).rounded(.down)))
            }
            return out
        }
        var worst24 = 0, worst30 = 0, worst12 = 0
        for p in [0.0, 0.01, 0.05, 0.5, 0.95, 0.99] { for j in [0.0, 0.003] {
            let a = steps(drawFPS: 24, jitter: j, phase0: p), b = steps(drawFPS: 30, jitter: j, phase0: p)
            let c = steps(drawFPS: 12, jitter: j, phase0: p)
            // after the first few draws (the lock), consecutive draws: 24/s → +1 each, 30/s → +0/+1, 12/s → +2
            worst24 += zip(a.dropFirst(4), a.dropFirst(5)).filter { $1 - $0 != 1 }.count
            worst30 += zip(b, b.dropFirst()).filter { $1 - $0 > 1 || $1 < $0 }.count
            worst12 += zip(c.dropFirst(4), c.dropFirst(5)).filter { $1 - $0 != 2 }.count
        } }
        check(worst24 == 0 && worst30 == 0 && worst12 == 0,
              "StepClock: 24 draws/s show each 24 fps step once, 12/s every other one, 30/s never skip (exact or ±3 ms jitter, at any phase; \(worst24)/\(worst12)/\(worst30) misses)")
    }
}

print("time of day")
do {
    let lib = DefaultPresets.makeLibrary()
    func p(_ n: String) -> Preset { lib.presets.first { $0.name == n } ?? Preset(name: n) }
    var live = p("Golden Hour")   // Follow the Sun on (what Tidewater was until 1.4.5)
    for i in live.effects.indices where live.effects[i].kind == .oceanHorizon { live.effects[i].params["live"] = 1 }
    check(WallpaperPacing.changesWithTimeOfDay(live), "Golden Hour with Follow the Sun follows the time of day")
    check(WallpaperPacing.changesWithTimeOfDay(p("StandBy")) && WallpaperPacing.changesWithTimeOfDay(p("Flip Clock")),
          "clocks follow the time of day")
    check(!WallpaperPacing.changesWithTimeOfDay(p("Liquid Chrome")), "Liquid Chrome doesn't")
}

// MARK: RenderScale: soft scenes, the pixel cap, natural frame rates (Shared/RenderScale.swift)

print("RenderScale")
do {
    let all = DefaultPresets.makeLibrary().presets + DefaultPresets.coolPack() + SceneCatalog.presets
    func named(_ n: String) -> Preset { var p = all.first { $0.name == n }!; p.fpsAuto = true; return p }
    let currents = named("Currents"), lava = named("Lava Lamp"), bounce = named("Bounce"), chrome = named("Liquid Chrome")
    let silk = named("Silk"), flip = named("Flip Clock"), film = named("Film"), afterglow = named("Afterglow")
    check(RenderScale.softHint(lava) == 0.5 && RenderScale.softHint(currents) == 0.75 && RenderScale.softHint(chrome) == 0.75,
          "soft hints: Lava Lamp 0.5, Currents and Liquid Chrome 0.75")
    check(RenderScale.softHint(silk) == 1 && RenderScale.softHint(bounce) == 1 && RenderScale.softHint(afterglow) == 1
          && RenderScale.softHint(film) == 1, "not soft: Silk, Bounce, Mesh Gradient with grain, a Look")
    var noGrain = afterglow; noGrain.effects[0].params["grain"] = 0
    check(RenderScale.softHint(noGrain) == 0.5, "Mesh Gradient with Grain off: 0.5")
    var dotted = lava; dotted.effects.append(EffectInstance(.halftone))
    check(RenderScale.softHint(dotted) == 1, "a soft scene under a dot effect keeps every pixel")
    check(!RenderScale.capsPixels(bounce) && !RenderScale.capsPixels(flip) && !RenderScale.capsPixels(film)
          && RenderScale.capsPixels(currents), "pixel cap: scenes, not Bounce, clocks or Looks")
    // The owner's desk at Quality Full: 3008×1692 pt @2x (6016×3384) and 1800×1169 pt @2x.
    let six = CGSize(width: 3008, height: 1692), builtIn = CGSize(width: 1800, height: 1169)
    func px(_ z: CGSize) -> Double { Double(z.width * z.height) }
    let moving = RenderScale.Style(currents, moving: true, backdrop: false)
    let d6 = WallpaperBudget.drawable(points: six, backing: 2, quality: .full, style: moving)
    check(px(d6.size) <= RenderScale.pixelCap * 1.001 && px(d6.size) > RenderScale.pixelCap * 0.99 && d6.filter == .linear,
          "Currents on a 6016×3384 display: capped to a 4K frame (\(Int(d6.size.width))×\(Int(d6.size.height))), linear upscale")
    let dB = WallpaperBudget.drawable(points: builtIn, backing: 2, quality: .full, style: moving)
    check(dB.size == CGSize(width: 2700, height: 1754), "Currents on the 3600×2338 built-in: its 0.75 hint (\(dB.size))")
    let bo = WallpaperBudget.drawable(points: builtIn, backing: 2, quality: .full,
                                      style: RenderScale.Style(bounce, moving: true, backdrop: false))
    check(bo.size == CGSize(width: 3600, height: 2338) && bo.filter == .nearest, "Bounce keeps every pixel")
    let b6 = WallpaperBudget.drawable(points: six, backing: 2, quality: .full,
                                      style: RenderScale.Style(bounce, moving: true, backdrop: false))
    check(b6.size == CGSize(width: 6016, height: 3384), "Bounce on 6K: native (exempt from the cap)")
    let held = WallpaperBudget.drawable(points: six, backing: 2, quality: .full,
                                        style: RenderScale.Style(currents, moving: false, backdrop: false))
    check(held.size == CGSize(width: 6016, height: 3384), "a held frame keeps every pixel")
    let music = WallpaperBudget.drawable(points: builtIn, backing: 2, quality: .full,
                                         style: RenderScale.Style(lava, moving: true, backdrop: true))
    check(music.size == CGSize(width: 3600, height: 2338), "behind music's Full Screen backdrop: every pixel")
    let bal = WallpaperBudget.drawable(points: builtIn, backing: 2, quality: .balanced,
                                       style: RenderScale.Style(lava, moving: true, backdrop: false))
    check(bal.size == CGSize(width: 1350, height: 877), "Balanced multiplies the hint (1.5 × 0.5 px/pt: \(bal.size))")
    let eff = WallpaperBudget.drawable(points: builtIn, backing: 2, quality: .efficient, budget: 0.6,
                                       style: RenderScale.Style(lava, moving: true, backdrop: false))
    check(eff.size == CGSize(width: 900, height: 585), "never under a quarter of the display's resolution (\(eff.size))")
    let plain = WallpaperBudget.drawable(points: builtIn, backing: 2, quality: .efficient)
    check(plain.size == CGSize(width: 1800, height: 1169) && plain.filter == .nearest, "no style: Quality alone, crisp 2× upscale")
    // Natural frame rates under Auto
    check(currents.naturalFPS == 60 && lava.naturalFPS == 30 && bounce.naturalFPS == nil && flip.naturalFPS == nil,
          "natural fps: Currents 60, Lava Lamp 30, Bounce and clocks the limit")
    check(currents.playFPS(limit: 120) == 60 && currents.playFPS(limit: 40) == 40 && bounce.playFPS(limit: 120) == 120,
          "Auto plays min(limit, natural)")
    var own = currents; own.fpsAuto = false; own.fps = 120
    check(own.playFPS(limit: 120) == 120 && own.ownFPS == 120, "a style's own frame rate still wins")
    var fast = lava; fast.effects[0].params["speed"] = (fast.effects[0].kind.params.first { $0.key == "speed" }?.def ?? 1) * 2.5
    check(fast.naturalFPS == nil, "Lava Lamp at 2.5× its default Speed: back to the limit (\(String(describing: fast.naturalFPS)))")
    check(WallpaperBudget.fps(WallpaperSettings(), presetFPS: currents.ownFPS, onBattery: false, universal: 120) == 60,
          "the wallpaper's budget plays Auto Currents at 60 under a 120 limit")
}

// MARK: Per-display styles (Shared/DisplayPins.swift, WallpaperPick)

print("per-display styles")
do {
    let base = DefaultPresets.makeLibrary()
    func id(_ n: String) -> UUID { base.presets.first { $0.name == n }!.id }
    let chrome = id("Liquid Chrome"), aurora = id("Aurora"), standby = id("StandBy"), universe = id("Universe")
    let builtIn = "37D8832A-2D66-02CA-B9F7-8F30A301B230", lg = "A1B2C3D4-0000-1111-2222-333344445555"
    let unplugged = "FFFFFFFF-0000-1111-2222-333344445555"
    var lib = base
    lib.activeID = chrome
    lib.rotation = nil
    lib.schedule = nil
    let now = Date()

    // The screensaver: default / override / unknown display / deleted style
    check(Playback.effectivePreset(in: lib, now: now, display: nil, live: nil).id == chrome, "no display (thumbnail, not known yet): the lineup")
    check(Playback.effectivePreset(in: lib, now: now, display: lg, live: nil).id == chrome, "no pins: every display plays the lineup")
    lib.displayStyles = [lg: DisplayPin(presetID: aurora, name: "LG HDR 4K")]
    check(Playback.effectivePreset(in: lib, now: now, display: lg, live: nil).id == aurora, "pinned display plays its own style")
    check(Playback.effectivePreset(in: lib, now: now, display: builtIn, live: nil).id == chrome, "other displays keep the lineup")
    check(Playback.effectivePreset(in: lib, now: now, display: nil, live: nil).id == chrome, "the thumbnail keeps the lineup")
    var rot = lib
    rot.rotation = RotationSpec(enabled: true, intervalMinutes: 5, presetIDs: [chrome, standby, universe])
    check(Playback.effectivePreset(in: rot, now: now, display: lg, live: nil).id == aurora
          && Playback.effectivePreset(in: rot, now: now, display: builtIn, live: nil).id == Playback.effectivePreset(in: rot, now: now, live: nil).id,
          "a pin overrides the rotation; the others rotate in step")
    var deleted = lib
    deleted.presets.removeAll { $0.id == aurora }
    check(Playback.effectivePreset(in: deleted, now: now, display: lg, live: nil).id == chrome, "deleted pinned style: that display falls back to the lineup")
    check(deleted.pruneDisplayStyles() && deleted.displayStyles == nil, "…and the pin is dropped on save (prune)")
    var kept = lib
    check(!kept.pruneDisplayStyles() && kept.displayStyles?[lg]?.presetID == aurora, "prune keeps a live pin")
    var newer = lib
    let gone = newer.presets.first { $0.id == aurora }!
    newer.presets.removeAll { $0.id == aurora }
    newer.unknownPresets = [UnknownPreset(index: 0, preset: gone)]
    check(!newer.pruneDisplayStyles(), "prune keeps a pin to a style only a newer build can draw")
    lib.displayStyles?[unplugged] = DisplayPin(presetID: standby, name: "Studio Display")
    check(Playback.effectivePreset(in: lib, now: now, display: builtIn, live: nil).id == chrome
          && lib.displayStyles?[unplugged] != nil, "a disconnected display's pin is kept and changes nothing here")

    // library.json: old libraries, round trip, unknown fields, malformed pins
    let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
    let oldData = try! enc.encode(base)
    var oldJSON = try! JSONSerialization.jsonObject(with: oldData) as! [String: Any]
    oldJSON["displayStyles"] = nil
    let decodedOld = try! JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: oldJSON))
    check(decodedOld.displayStyles == nil && decodedOld.unknownFields.isEmpty, "a 1.4.5 library (no field) decodes: no pins")
    check(!(String(data: try! enc.encode(decodedOld), encoding: .utf8)!.contains("displayStyles")), "…and saves without the key")
    let round = try! JSONDecoder().decode(Library.self, from: enc.encode(lib))
    check(round.displayStyles == lib.displayStyles && round == lib, "pins round-trip (with names)")
    var future = oldJSON
    future["perDisplayPlaylists"] = ["x": [1, 2, 3]]
    future["someFlag"] = true
    let fut = try! JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: future))
    let futBack = try! JSONSerialization.jsonObject(with: enc.encode(fut)) as! [String: Any]
    check(fut.unknownFields.count == 2 && (futBack["someFlag"] as? Bool) == true
          && ((futBack["perDisplayPlaylists"] as? [String: Any])?["x"] as? [Double]) == [1, 2, 3],
          "unknown top-level fields from a newer build survive a save")
    var bad = oldJSON
    bad["displayStyles"] = ["oops": 42]
    let badLib = try? JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: bad))
    check(badLib != nil && badLib?.displayStyles == nil, "a malformed pin map never costs the library")

    // The wallpaper
    var ws = WallpaperSettings()
    ws.enabled = true
    ws.presetID = universe
    check(WallpaperPick.preset(display: lg, ws, lib, now: now, live: nil)?.id == universe, "wallpaper: no pin → the shared pick")
    ws.displayStyles = [lg: DisplayPin(presetID: standby, name: "LG HDR 4K")]
    check(WallpaperPick.preset(display: lg, ws, lib, now: now, live: nil)?.id == standby
          && WallpaperPick.preset(display: builtIn, ws, lib, now: now, live: nil)?.id == universe
          && WallpaperPick.shared(ws, lib, now: now, live: nil)?.id == universe, "wallpaper pin on its display only")
    var noStandby = lib
    noStandby.presets.removeAll { $0.id == standby }
    check(WallpaperPick.preset(display: lg, ws, noStandby, now: now, live: nil)?.id == universe, "deleted pinned wallpaper style → the shared pick")
    check(WallpaperPick.pruned(ws, noStandby).displayStyles.isEmpty && WallpaperPick.pruned(ws, lib) == ws, "wallpaper prune drops only dead pins")
    var synced = ws
    synced.followsScreensaver = true
    check(WallpaperPick.preset(display: lg, synced, lib, now: now, live: nil)?.id == aurora,
          "SYNC: the LG wallpaper shows the LG screensaver's own style (not its wallpaper pin)")
    check(WallpaperPick.preset(display: builtIn, synced, lib, now: now, live: nil)?.id == chrome
          && WallpaperPick.shared(synced, lib, now: now, live: nil)?.id == chrome, "SYNC: other displays show the lineup")
    check(WallpaperPick.preset(display: lg, synced, rot, now: now, live: nil)?.id == aurora
          && WallpaperPick.preset(display: builtIn, synced, rot, now: now, live: nil)?.id == Playback.effectivePreset(in: rot, now: now, live: nil).id,
          "SYNC with a rotation: pinned display holds, others rotate with the screensaver")
    var shared0 = ws
    shared0.presetID = UUID()
    check(WallpaperPick.shared(shared0, lib, now: now, live: nil) == nil, "deleted shared pick: nothing (the controller stops)")
    check(decode(#"{"enabled":true,"presetID":"\#(universe.uuidString)"}"#).displayStyles.isEmpty, "a 1.4.5 wallpaper.json: no pins")
    check(decode(#"{"enabled":true,"displayStyles":{"a":7}}"#).enabled, "malformed wallpaper pins are ignored, the rest decodes")
    let wurl = tmp.appendingPathComponent("wallpaper-pins.json")
    ws.save(to: wurl)
    check(WallpaperSettings.load(from: wurl) == ws, "wallpaper pins round-trip")
    var none = ws; none.displayStyles = [:]
    none.save(to: wurl)
    let rawNone = (try? JSONSerialization.jsonObject(with: Data(contentsOf: wurl))) as? [String: Any] ?? [:]
    check(rawNone["displayStyles"] == nil, "no displayStyles key while there are no pins")

    // 1. One display connected with a style of its own: that's what the app names as playing.
    check(Playback.shownPreset(in: lib, now: now, displays: [lg], live: nil).id == aurora,
          "one display, pinned: the app names its own style as playing")
    check(Playback.shownPreset(in: lib, now: now, displays: [builtIn], live: nil).id == chrome,
          "one display, unpinned: the lineup")
    check(Playback.shownPreset(in: lib, now: now, displays: [builtIn, lg], live: nil).id == chrome,
          "two displays, one pinned: the lineup (it's on screen)")
    var allPinned = lib
    allPinned.displayStyles?[builtIn] = DisplayPin(presetID: standby, name: "Built-in Retina Display")
    check(Playback.shownPreset(in: allPinned, now: now, displays: [builtIn, lg], live: nil).id == standby,
          "every display pinned: the first display's style")
    check(Playback.shownPreset(in: lib, now: now, displays: [], live: nil).id == chrome, "no displays known: the lineup")

    // 3. Leaving sync by giving one display a wallpaper of its own changes nothing else.
    var syncedStale = WallpaperSettings()
    syncedStale.enabled = true
    syncedStale.followsScreensaver = true
    syncedStale.presetID = standby                                   // the old own pick, not on screen
    syncedStale.displayStyles = [builtIn: DisplayPin(presetID: universe, name: "Built-in")]   // stale
    let left = WallpaperPick.leavingSync(syncedStale, rot, now: now, live: nil,
                                         pin: DisplayPin(presetID: universe, name: "Studio"), display: unplugged)
    check(!left.followsScreensaver && left.presetID == Playback.effectivePreset(in: rot, now: now, live: nil).id,
          "leaving sync: the shared pick becomes what the lineup shows now")
    check(left.displayStyles[lg]?.presetID == aurora && left.displayStyles[builtIn] == nil
          && left.displayStyles[unplugged]?.presetID == universe,
          "…the screensaver's pins become wallpaper pins, stale wallpaper pins go, the pick is added")
    for d in [builtIn, lg] {
        check(WallpaperPick.preset(display: d, left, rot, now: now, live: nil)?.id == WallpaperPick.preset(display: d, syncedStale, rot, now: now, live: nil)?.id,
              "…display \(d.prefix(4)) shows the same style before and after")
    }

    // 4. Deleting the shared wallpaper style while another display has its own.
    var afterDelete = lib
    afterDelete.presets.removeAll { $0.id == universe }
    let pinsLG = [lg: DisplayPin(presetID: standby, name: "LG")]
    check(WallpaperPick.sharedReplacement(pins: pinsLG, afterDelete, connected: [builtIn, lg]) == chrome,
          "shared pick deleted, LG has its own: the others move to the active style (no stop)")
    var noActive = afterDelete
    noActive.activeID = UUID()
    check(WallpaperPick.sharedReplacement(pins: pinsLG, noActive, connected: [builtIn, lg]) == standby,
          "…no active style: the surviving pin's style")
    check(WallpaperPick.sharedReplacement(pins: [:], afterDelete, connected: [builtIn]) == nil
          && WallpaperPick.sharedReplacement(pins: pinsLG, afterDelete, connected: [builtIn]) == nil,
          "nothing survives on a connected display: stop, as before")
    check(WallpaperPick.sharedReplacement(pins: [lg: DisplayPin(presetID: universe, name: "LG")], afterDelete,
                                          connected: [builtIn, lg]) == nil, "a pin to the deleted style doesn't count")

    // 5. Identical monitors sharing a UUID get distinct, stable keys.
    let u = "11111111-2222-3333-4444-555555555555"
    let twins: [DisplayIdentity.Entry] = [.init(id: 9, uuid: u, x: 1920, y: 0), .init(id: 4, uuid: u, x: 0, y: 0),
                                         .init(id: 1, uuid: "B", x: -1500, y: 0)]
    let tk = DisplayIdentity.keys(twins)
    check(tk[4] == u && tk[9] == u + "#2" && tk[1] == "B", "twin monitors: left one keeps the UUID, the right one \"#2\"")
    check(DisplayIdentity.keys(twins.reversed()) == tk && Set(tk.values).count == 3, "…deterministic, all keys unique")

    // 6. Pins of displays that come back under a new UUID, and the cap on unplugged ones.
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let moved = DisplayPins.reconcile([unplugged: DisplayPin(presetID: aurora, name: "DELL U2720Q", seen: 1)],
                                      connected: [(lg, "DELL U2720Q"), (builtIn, "Built-in Retina Display")], now: t0)
    check(moved?[lg]?.presetID == aurora && moved?[unplugged] == nil && moved?[lg]?.seen == t0.timeIntervalSince1970,
          "a display back under a new UUID adopts its pin (same name, the only candidate)")
    let ambiguous = [unplugged: DisplayPin(presetID: aurora, name: "DELL", seen: 1),
                     "OTHER": DisplayPin(presetID: standby, name: "DELL", seen: 2)]
    let amb = DisplayPins.reconcile(ambiguous, connected: [(lg, "DELL")], now: t0)
    check(amb == nil || (amb?[lg] == nil && amb?.count == 2), "two unplugged pins with that name: nothing adopted")
    check(DisplayPins.reconcile([lg: DisplayPin(presetID: aurora, name: "LG", seen: t0.timeIntervalSince1970 - 60)],
                                connected: [(lg, "LG")], now: t0) == nil, "connected and recently seen: no write")
    var many: [String: DisplayPin] = [:]
    for i in 0..<12 { many["GONE-\(i)"] = DisplayPin(presetID: aurora, name: "Display \(i)", seen: Double(i)) }
    many[lg] = DisplayPin(presetID: standby, name: "LG", seen: t0.timeIntervalSince1970)
    let capped = DisplayPins.reconcile(many, connected: [(lg, "LG")], now: t0) ?? many
    check(capped.count == 9 && capped[lg] != nil && capped["GONE-11"] != nil && capped["GONE-3"] == nil,
          "unplugged pins capped at the 8 most recently seen (\(capped.count - 1) kept); connected ones untouched")

    // 8. Unknown fields keep big integers exactly.
    let bigJSON = #"{"n":9007199254740993,"f":0.25,"neg":-42}"#
    let bigVal = try! JSONDecoder().decode(JSONValue.self, from: Data(bigJSON.utf8))
    let bigBack = String(data: try! JSONEncoder().encode(bigVal), encoding: .utf8)!
    check(bigBack.contains("9007199254740993") && bigBack.contains("0.25") && bigBack.contains("-42"),
          "JSONValue: 2^53+1 survives a round trip (\(bigBack))")
    var futureBig = oldJSON
    futureBig["stamp"] = NSNumber(value: Int64(9_007_199_254_740_993))
    let fb = try! JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: futureBig))
    check(String(data: try! enc.encode(fb), encoding: .utf8)!.contains("\"stamp\":9007199254740993"),
          "…as an unknown library field too")

    // 9. A new library has been through the Tidewater fold; the fold and the 1.4.2 retirement
    // move display pins too.
    check(DefaultPresets.makeLibrary().seenBuiltIns?.contains(DefaultPresets.tidewaterMarker) == true,
          "makeLibrary records the Tidewater fold as done")
    if let tideDef = DefaultPresets.builtInDefinition("Tidewater") {
        var tl = base
        tl.presets.append(tideDef)
        tl.activeID = chrome
        tl.rotation = nil
        tl.schedule = nil
        let gold = tl.presets.first { $0.name == "Golden Hour" }!.id
        tl.displayStyles = [lg: DisplayPin(presetID: tideDef.id, name: "LG")]
        let (folded, report) = DefaultPresets.foldTidewater(tl, wallpaperPick: nil)
        let goldOn = folded.presets.first { $0.id == gold }?.effects.first { $0.kind == .oceanHorizon }?.params["live"]
        check(folded.displayStyles?[lg]?.presetID == gold && goldOn == 1 && report.removed == ["Tidewater"],
              "fold: a display pinned to Tidewater moves to Golden Hour, which follows the sun (in use)")
        var tw = tl
        tw.displayStyles = nil
        let (folded2, _) = DefaultPresets.foldTidewater(tw, wallpaperPick: nil, wallpaperPins: [tideDef.id])
        let gold2 = folded2.presets.first { $0.id == gold }?.effects.first { $0.kind == .oceanHorizon }?.params["live"]
        check(gold2 == 1, "fold: a wallpaper pin to Tidewater counts as in use")
    } else { check(false, "Tidewater's definition exists") }
    if let sunray = DefaultPresets.builtInDefinition("Sunray"), let blue = DefaultPresets.builtInDefinition("Blue Hour") {
        var rl = base
        rl.presets += [sunray, blue]
        rl.displayStyles = [lg: DisplayPin(presetID: sunray.id, name: "LG"), builtIn: DisplayPin(presetID: blue.id, name: "B")]
        let (retired, _) = DefaultPresets.retireUntouched(rl)
        let chrono = retired.presets.first { $0.name == "Chronometer" }?.id
        check(retired.displayStyles?[lg]?.presetID == chrono && retired.displayStyles?[builtIn] != nil
              && retired.displayStyles?[builtIn]?.presetID != blue.id,
              "retirement: pins move to the replacement (Sunray → Chronometer)")
    } else { check(false, "the retired definitions exist") }

    // Identity: a display's key is stable (read only; nothing is shown)
    let main = CGMainDisplayID()
    let k1 = DisplayIdentity.key(main), k2 = DisplayIdentity.key(main)
    check(k1 != nil && k1 == k2 && UUID(uuidString: k1 ?? "") != nil, "the main display has a stable UUID key")
    if let screen = NSScreen.screens.first {
        check(DisplayIdentity.key(screen) == DisplayIdentity.displayID(screen).flatMap(DisplayIdentity.key),
              "NSScreen → NSScreenNumber → key")
    }
}

// MARK: When rules (Shared/Signals: Playback's overlay, the lease, RuleEngine)

print("when rules")
do {
    let base = DefaultPresets.makeLibrary()
    func id(_ n: String) -> UUID { base.presets.first { $0.name == n }!.id }
    let chrome = id("Liquid Chrome"), aurora = id("Aurora"), standby = id("StandBy"), universe = id("Universe")
    let lg = "A1B2C3D4-0000-1111-2222-333344445555"
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let t = now.timeIntervalSince1970
    let snow = PlayRule(name: "Snow day", when: RuleCondition(all: [RuleClause(signal: "weather.condition", op: .eq, value: .string("snow"))]),
                        play: [aurora])
    func lease(_ r: UUID?, since: Double = t - 60, until: Double = t + 1800) -> SignalState {
        var s = SignalState(); s.rule = RuleLease(id: r, since: since, validUntil: until); return s
    }
    var lib = base
    lib.activeID = chrome
    lib.rotation = RotationSpec(enabled: true, intervalMinutes: 5, presetIDs: [chrome, standby, universe])
    lib.schedule = nil
    lib.rules = [snow]
    let live = lease(snow.id)

    // Precedence: pin > rule > night > rotation
    let rotating = Playback.effectivePreset(in: lib, now: now, live: nil).id
    check([chrome, standby, universe].contains(rotating), "no lease: the rotation plays")
    check(Playback.effectivePreset(in: lib, now: now, live: live).id == aurora, "an active rule beats the rotation")
    var night = lib
    night.schedule = ScheduleSpec(enabled: true, dayPresetID: standby, nightPresetID: standby)
    check(Playback.effectivePreset(in: night, now: now, live: nil).id == standby
          && Playback.effectivePreset(in: night, now: now, live: live).id == aurora, "…and the day/night schedule")
    var pinned = lib
    pinned.displayStyles = [lg: DisplayPin(presetID: universe, name: "LG")]
    check(Playback.effectivePreset(in: pinned, now: now, display: lg, live: live).id == universe
          && Playback.effectivePreset(in: pinned, now: now, display: nil, live: live).id == aurora,
          "a display's own style beats the rule; the others play the rule")
    check(Playback.shownPreset(in: lib, now: now, displays: [lg], live: live).id == aurora, "shownPreset follows the rule")
    var off = lib
    off.rules?[0].enabled = false
    check(Playback.effectivePreset(in: off, now: now, live: live).id == rotating, "a disabled rule's lease is ignored")
    var gone = lib
    gone.presets.removeAll { $0.id == aurora }
    check(Playback.effectivePreset(in: gone, now: now, live: live).id != aurora, "a rule whose style is gone: the lineup")
    var two = lib
    two.rules = [PlayRule(id: snow.id, name: "Snow", when: snow.when, play: [aurora, standby])]
    two.rotation?.enabled = false
    let a = Playback.effectivePreset(in: two, now: now, live: live).id
    let b = Playback.effectivePreset(in: two, now: now.addingTimeInterval(300), live: live).id
    check(Set([a, b]) == Set([aurora, standby]), "a rule with two styles rotates them (the playlist's interval)")
    check(Playback.secondsUntilNextSlot(in: two, now: now, live: live) != nil && Playback.secondsUntilNextSlot(in: two, now: now, live: nil) == nil,
          "…so the next slot is scheduled even with the rotation off")

    // Lease expiry: a quit app's decision runs out
    check(lease(snow.id, until: t - 1).activeRuleID(at: now) == nil
          && Playback.effectivePreset(in: lib, now: now, live: lease(snow.id, until: t - 1)).id == rotating,
          "an expired lease: the lineup again")
    check(lease(nil).activeRuleID(at: now) == nil && lease(snow.id).activeRuleID(at: now) == snow.id, "lease: id while valid, nil for “no rule”")
    let leaseJSON = try! JSONEncoder().encode(live)
    check((try? JSONDecoder().decode(SignalState.self, from: leaseJSON)) == live, "signal-values.json round-trips")
    check((try? JSONDecoder().decode(SignalState.self, from: Data(#"{"values":{"x":{"v":1}},"future":true}"#.utf8)))?.values["x"]?.v == 1,
          "a newer writer's extra fields don't break the readers")

    // Wallpaper "Same as Screensaver" follows the rule
    var ws = WallpaperSettings()
    ws.enabled = true
    ws.followsScreensaver = true
    check(WallpaperPick.shared(ws, lib, now: now, live: live)?.id == aurora
          && WallpaperPick.preset(display: lg, ws, pinned, now: now, live: live)?.id == universe,
          "the wallpaper matching the screensaver plays the rule (a pinned display keeps its style)")

    // Pruning on style delete
    var pr = lib
    pr.rules = [snow, PlayRule(name: "Two", when: snow.when, play: [aurora, standby])]
    pr.removePreset(aurora)
    check(pr.rules?.count == 1 && pr.rules?[0].play == [standby], "deleting a style: rules lose it; one left with none goes")
    pr.removePreset(standby)
    check(pr.rules == nil, "…and no rules left: the field goes")

    // library.json: round trip, and a newer build's rules kept verbatim
    var withSignal = lib
    var sig = Signal(name: "Air quality")
    sig.url = "https://example.com/aqi"; sig.pointer = "/aqi"; sig.range = [0, 300]
    sig.auth = SignalAuth(placement: .header, name: "X-API-Key")
    withSignal.signals = [sig]
    let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
    let data = try! enc.encode(withSignal)
    let back = try! JSONDecoder().decode(Library.self, from: data)
    check(back.signals == [sig] && back.rules == lib.rules, "signals and rules round-trip")
    check(String(data: data, encoding: .utf8)!.contains(#""auth":{"in":"header","name":"X-API-Key"}"#), "auth stores where the key goes, no value")
    var raw = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    raw["rules"] = [["id": UUID().uuidString, "name": "Future", "when": ["all": [["signal": "x", "op": "matchesRegex", "value": "a"]]], "play": []]]
    let fut = try! JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: raw))
    let futBack = try! JSONSerialization.jsonObject(with: enc.encode(fut)) as! [String: Any]
    check(fut.rules == nil && ((futBack["rules"] as? [[String: Any]])?.first?["name"] as? String) == "Future",
          "rules a newer build wrote (an op this build doesn't know) survive a save verbatim")

    // RuleEngine: first match wins, hysteresis, hold, stale
    func val(_ v: Double, age: Double = 60) -> SignalValue { SignalValue(v: v, at: t - age, stale: 1800) }
    let low = PlayRule(name: "Low battery", when: RuleCondition(all: [RuleClause(signal: "power.battery", op: .lt, value: .number(20))]),
                       play: [standby], holdMinutes: 0)
    let range: (String) -> ClosedRange<Double>? = { lib.signalInfo($0)?.range }
    let styles = Set(lib.presets.map(\.id))
    func decide(_ rules: [PlayRule], _ values: [String: SignalValue], prev: RuleLease? = nil, night: Bool = false, at: Date = now) -> UUID? {
        RuleEngine.decide(rules: rules, styles: styles, values: { values[$0] }, range: range, isNight: night, previous: prev, now: at).id
    }
    check(decide([low], ["power.battery": val(19)]) == low.id && decide([low], ["power.battery": val(21)]) == nil, "lt 20: 19 on, 21 off")
    let on = RuleLease(id: low.id, since: t - 3600, validUntil: t + 600)
    check(decide([low], ["power.battery": val(24)], prev: on) == low.id, "hysteresis: once on, 24 still holds (5 % of 0…100 back)")
    check(decide([low], ["power.battery": val(26)], prev: on) == nil, "…26 lets go")
    check(decide([low], ["power.battery": val(19, age: 3600)]) == nil, "a stale value counts as false")
    check(decide([low], [:]) == nil, "a missing value counts as false")
    var held = low
    held.holdMinutes = 10
    check(decide([held], ["power.battery": val(80)], prev: RuleLease(id: low.id, since: t - 60, validUntil: t + 600)) == low.id,
          "hold: a rule on for 1 minute stays (10-minute hold) though it no longer matches")
    check(decide([held], ["power.battery": val(80)], prev: RuleLease(id: low.id, since: t - 660, validUntil: t + 600)) == nil,
          "…and lets go after its hold")
    let both: [String: SignalValue] = ["power.battery": val(10), "weather.condition": SignalValue(s: "Snow", at: t - 60, stale: 1800)]
    check(decide([snow, low], both) == snow.id && decide([low, snow], both) == low.id, "the first matching rule in list order wins (words match any case)")
    var disabled = snow
    disabled.enabled = false
    check(decide([disabled, low], both) == low.id, "a disabled rule is skipped")
    let nowhere = PlayRule(name: "Nowhere", when: snow.when, play: [UUID()])
    check(decide([nowhere, low], both) == low.id, "a rule with no style left is skipped")
    var nightOnly = snow
    nightOnly.when.timeOfDay = "night"
    check(decide([nightOnly], both, night: false) == nil && decide([nightOnly], both, night: true) == snow.id, "timeOfDay night")
    let keep = RuleEngine.decide(rules: [snow], styles: styles, values: { both[$0] }, range: range, isNight: false,
                                 previous: RuleLease(id: snow.id, since: t - 500, validUntil: t + 100), now: now)
    check(keep.since == t - 500 && keep.validUntil == t + SignalState.leaseSeconds, "the same rule keeps its start; the lease is renewed")
    let between = PlayRule(name: "Mild", when: RuleCondition(all: [RuleClause(signal: "weather.tempC", op: .between, values: [.number(10), .number(20)])]), play: [aurora])
    check(decide([between], ["weather.tempC": val(15)]) == between.id && decide([between], ["weather.tempC": val(22)]) == nil
          && decide([between], ["weather.tempC": val(22)], prev: RuleLease(id: between.id, since: t - 3600, validUntil: t)) == between.id,
          "between 10–20: 15 on, 22 off, 22 held once on (5 % of −30…45 ≈ 3.75)")
    check(RuleEngine.validate(PlayRule(name: "x", when: RuleCondition(all: [RuleClause(signal: "weather.condition", op: .gt, value: .number(1))]), play: [aurora]), in: lib)
            .contains { $0.contains("is a word") }, "validate: op vs type")
    check(RuleText.condition(snow.when, in: lib) == "Weather is Snow", "a rule in words")

    // Scene inputs: a binding makes a signal watched (like a rule test) and holds it on delete.
    var bl = Library()
    var air = Signal(name: "Air")
    air.kind = .file; air.file = "air.txt"
    bl.signals = [air]
    var custom = EffectInstance(.custom)
    custom.custom = CustomSceneRef(id: "haze-3a71c0de")
    custom.inputs = ["aqi": InputBinding(signal: air.key.lowercased()), "warm": InputBinding(signal: "weather.tempC")]
    bl.presets = [Preset(name: "Haze", effects: [custom])]
    check(bl.ruleSignalKeys.isEmpty && bl.referencedSignalKeys == [air.key, "weather.tempC"],
          "bindings count as references (a UUID in any case): the app fetches them, the weather too")
    check(bl.deleteSignal(air.id, force: false)?.contains("scene input") == true && bl.signals?.count == 1,
          "deleting a signal a scene input is bound to: refused")
    check(bl.deleteSignal(air.id, force: true) == nil && bl.signals == nil
          && bl.presets[0].effects[0].inputs == ["warm": InputBinding(signal: "weather.tempC")],
          "…force: the signal goes and the input is disconnected (the other binding stays)")
    bl.presets[0].effects[0].enabled = false
    check(bl.referencedSignalKeys.isEmpty, "a hidden effect's bindings aren't watched")
}

// MARK: Location (Library.locationMode / manualPlace / autoPlace)

print("location")
do {
    /// A library as an older build writes it (37.77, -122.42 from the IP lookup), plus `extra` keys.
    func lib(_ extra: String) -> Library? {
        var base = Library(); base.locationLat = 37.77; base.locationLon = -122.42
        guard var obj = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(base))) as? [String: Any],
              let more = (try? JSONSerialization.jsonObject(with: Data("{\(extra.dropFirst())}".utf8))) as? [String: Any] ?? (extra.isEmpty ? [:] : nil)
        else { return nil }
        obj.merge(more) { _, new in new }
        return (try? JSONSerialization.data(withJSONObject: obj)).flatMap { try? JSONDecoder().decode(Library.self, from: $0) }
    }
    func roundTrip(_ l: Library) -> Library? {
        (try? JSONEncoder().encode(l)).flatMap { try? JSONDecoder().decode(Library.self, from: $0) }
    }
    var l = lib("")!
    check(!l.usesManualLocation && l.locationPlaceName == nil, "an older library: automatic, no name yet")
    l.autoPlace = NamedPlace(name: "San Francisco, California", lat: 37.77, lon: -122.42)
    check(l.locationPlaceName == "San Francisco, California", "the IP lookup's name while it matches the location")
    l.setManualLocation(NamedPlace(name: "Toronto, Ontario", lat: 43.65, lon: -79.38))
    check(l.usesManualLocation && l.locationLat == 43.65 && l.locationLon == -79.38 && l.locationPlaceName == "Toronto, Ontario",
          "manual: every reader's locationLat/Lon follow the user's place")
    let back = roundTrip(l)
    check(back == l && back?.locationMode == "manual" && back?.manualPlace?.name == "Toronto, Ontario", "manual place round-trips")
    l.setAutomaticLocation()
    check(!l.usesManualLocation && l.manualPlace == nil && l.locationLat == 37.77 && l.locationPlaceName == "San Francisco, California",
          "back to automatic: the last IP answer until the next lookup")
    let bad = lib(#","locationMode":"manual","manualPlace":{"name":"Nowhere","lat":200,"lon":0},"autoPlace":"oops""#)
    check(bad != nil && bad?.manualPlace == nil && bad?.autoPlace == nil && bad?.usesManualLocation == false,
          "a malformed place is dropped, never the library (and without one it's automatic)")
    let future = lib(#","locationMode":"device""#)
    check(future?.usesManualLocation == false && roundTrip(future!)?.locationMode == "device", "an unknown mode is automatic here, kept for its build")
    let stale = lib(#","autoPlace":{"name":"Elsewhere","lat":1,"lon":2}"#)
    check(stale?.locationPlaceName == nil, "an IP name for another location isn't shown")
    check(NamedPlace.coordinateName(-33.87, 151.21) == "33.9° S, 151.2° E", "coordinates name a place")
}

// MARK: LockScreenPicture

/// The desktop, in memory: what each screen shows, and every set call.
final class FakeDesktop: DesktopPictures {
    var connected: [LockScreenPicture.Screen]
    var shown: [String: SavedDesktopPicture]
    var sets: [(String, SavedDesktopPicture)] = []
    init(_ screens: [LockScreenPicture.Screen], shown: [String: SavedDesktopPicture]) {
        connected = screens
        self.shown = shown
    }
    func screens() -> [LockScreenPicture.Screen] { connected }
    func picture(for key: String) -> SavedDesktopPicture? { shown[key] }
    func setPicture(_ p: SavedDesktopPicture, for key: String) throws {
        guard connected.contains(where: { $0.key == key }) else { throw CocoaError(.fileNoSuchFile) }
        shown[key] = p
        sets.append((key, p))
    }
}

func solid(_ w: Int, _ h: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

print("LockScreenPicture (fake desktop)")
do {
    let dir = tmp.appendingPathComponent("store/lockscreen")
    let origA = SavedDesktopPicture(url: "file:///System/Library/Desktop%20Pictures/A.heic", scaling: 3,
                                    allowClipping: true, fillColor: [0.1, 0.2, 0.3, 1])
    let origB = SavedDesktopPicture(url: "file:///Users/x/Pictures/b.jpg", scaling: 1, allowClipping: false, fillColor: nil)
    let screens: [LockScreenPicture.Screen] = [
        .init(key: "A", pixelWidth: 3024, pixelHeight: 1964),
        .init(key: "B", pixelWidth: 1920, pixelHeight: 1080),
        .init(key: "C#2", pixelWidth: 1920, pixelHeight: 1080),
    ]
    let desk = FakeDesktop(screens, shown: ["A": origA, "B": origB])
    let pic = LockScreenPicture(dir: dir, desktop: desk)
    func slot(_ s: LockScreenPicture.Screen) -> URL { pic.slot(for: s.key, avoiding: [desk.shown[s.key]?.url]) }

    // Each display has two stable files; a refresh writes the one not on screen.
    check(pic.slots(for: "C#2").map(\.lastPathComponent) == ["still-C_2-a.heic", "still-C_2-b.heic"], "two stable files per display (key made file-safe)")
    var renders: [String] = []
    var prepared = pic.prepare(screens: screens, slot: slot) { s in renders.append("\(s.pixelWidth)x\(s.pixelHeight)"); return solid(s.pixelWidth, s.pixelHeight) }
    check(renders == ["3024x1964", "1920x1080"], "one render per native pixel size (shared by same-size screens)")
    check(prepared.map(\.url.lastPathComponent).sorted() == ["still-A-a.heic", "still-B-a.heic", "still-C_2-a.heic"], "each display's still in its own file")
    if let first = prepared.first, let img = NSImage(contentsOf: first.url), let rep = img.representations.first {
        check(rep.pixelsWide == 3024 && rep.pixelsHigh == 1964, "the still is native size (\(rep.pixelsWide)x\(rep.pixelsHigh))")
    } else { check(false, "the still reads back") }
    check(Set(pic.set(prepared)) == ["A", "B", "C#2"] && pic.isOurs(desk.shown["A"]!.url), "set on every screen")
    check(desk.shown["A"]?.allowClipping == true && desk.shown["A"]?.scaling == Int(NSImageScaling.scaleProportionallyUpOrDown.rawValue),
          "ours fills the screen")
    // Rotation: the other file each time (macOS caches by URL), the same two names forever.
    var seen: [String] = [desk.shown["A"]!.url]
    for _ in 0..<3 {
        pic.set(pic.prepare(screens: screens, slot: slot) { solid($0.pixelWidth, $0.pixelHeight) })
        seen.append(desk.shown["A"]!.url)
    }
    check(zip(seen, seen.dropFirst()).allSatisfy { $0 != $1 } && Set(seen).count == 2, "every refresh switches file (a, b, a, b)")
    check(pic.files().count == 6 && !pic.files().contains { $0.lastPathComponent.hasPrefix(".tmp-") },
          "never more than two files per display (\(pic.files().count)); no temp files left")
    // Avoiding the one on screen AND the one shown last (another Space likely shows that one).
    let a = pic.slots(for: "A")[0].absoluteString, b = pic.slots(for: "A")[1].absoluteString
    check(pic.slot(for: "A", avoiding: [origA.url, a]).lastPathComponent == "still-A-b.heic", "avoids the last still")
    check(pic.slot(for: "A", avoiding: [b, a]).lastPathComponent == "still-A-a.heic", "both avoided: never the one on screen")
    // A failed render skips that group.
    prepared = pic.prepare(screens: screens, slot: slot) { $0.pixelWidth == 3024 ? nil : solid($0.pixelWidth, $0.pixelHeight) }
    check(prepared.count == 2 && !prepared.contains { $0.screens == ["A"] }, "a failed render skips its screens")
    // Per-display styles: two screens of one size showing different styles render apart.
    var drawn: [String] = []
    let styleOf = ["A": "chrome", "B": "chrome", "C#2": "aurora"]
    _ = pic.prepare(screens: screens, style: { styleOf[$0.key]! }, slot: slot) { s in drawn.append("\(s.key):\(styleOf[s.key]!)"); return solid(s.pixelWidth, s.pixelHeight) }
    check(drawn == ["A:chrome", "B:chrome", "C#2:aurora"], "one render per (style, size): \(drawn)")
    check(!pic.isOurs("file:///Users/x/Pictures/still-A-a.heic") && pic.isOurs(dir.appendingPathComponent("still-x-a.heic").absoluteString),
          "only files in our folder count as ours")

    // Garbage: nothing a Space may still show is deleted.
    let fm = FileManager.default
    let old = Date().addingTimeInterval(-40 * 86_400)
    func age(_ name: String, _ d: Date = old) { try? fm.setAttributes([.modificationDate: d], ofItemAtPath: dir.appendingPathComponent(name).path) }
    for n in ["still-Gone-a.heic", "still-Gone-b.heic", "still-Recent-a.heic", "lock-1920x1080-00000001.heic", "lock-1920x1080-00000002.heic", ".tmp-x.heic", ".tmp-y.heic"] {
        fm.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data([1]))
    }
    age("still-Gone-a.heic"); age("still-Gone-b.heic"); age("lock-1920x1080-00000001.heic"); age("lock-1920x1080-00000002.heic"); age(".tmp-x.heic")
    age(".tmp-y.heic", Date())
    for k in ["A", "B", "C#2"] { for u in pic.slots(for: k) { age(u.lastPathComponent) } }   // even 40 days old
    let shownLegacy = dir.appendingPathComponent("lock-1920x1080-00000002.heic").absoluteString
    let gone = pic.collectGarbage(keep: ["A", "B", "C#2"], shown: [shownLegacy]).sorted()
    check(gone == [".tmp-x.heic", "lock-1920x1080-00000001.heic", "still-Gone-a.heic", "still-Gone-b.heic"],
          "deleted only: a display neither connected nor on record (40 days), an old lock- file, an old temp file (\(gone))")
    check(pic.slots(for: "A").allSatisfy { fm.fileExists(atPath: $0.path) } && fm.fileExists(atPath: URL(string: shownLegacy)!.path)
          && fm.fileExists(atPath: dir.appendingPathComponent("still-Recent-a.heic").path) && fm.fileExists(atPath: dir.appendingPathComponent(".tmp-y.heic").path),
          "kept: a connected / on-record display's files (however old), a file on screen, recent files, a write in progress")
    check(pic.collectGarbage(keep: [], shown: [], window: 30 * 86_400).contains("still-A-a.heic")
          && !pic.collectGarbage(keep: [], shown: []).contains("still-Recent-a.heic"), "…and a display that's gone for good goes after the window")
}

// MARK: DesktopStills: the menu-bar still (which screens show a still, what comes back when)

print("DesktopStills (menu-bar still, fake desktop)")
do {
    let light = SavedDesktopPicture(url: "file:///System/Library/Desktop%20Pictures/Light.heic", scaling: 3, allowClipping: true, fillColor: nil)
    let dark = SavedDesktopPicture(url: "file:///Users/x/Pictures/dark.jpg", scaling: 1, allowClipping: false, fillColor: nil)
    let ours = SavedDesktopPicture(url: "file:///store/lockscreen/still-A-a.heic", scaling: 3, allowClipping: true, fillColor: nil)
    typealias S = DesktopStills.Screen
    func scr(_ k: String, covered: Bool = true, lock: Bool = false, shown: SavedDesktopPicture?, ours o: Bool = false) -> S {
        S(key: k, covered: covered, lockPicture: lock, shown: shown, shownIsOurs: o)
    }

    // The owner's bug: three displays, the lock-screen picture off — every covered display gets a
    // still anyway (its own picture recorded first), whatever the switch says.
    let three = [scr("A", shown: light), scr("B", shown: dark), scr("C", shown: light)]
    var p = DesktopStills.plan(three, saved: [:], phase: .awake)
    check(p == [.record("A", light), .still("A"), .record("B", dark), .still("B"), .record("C", light), .still("C")],
          "lock picture off, 3 covered displays: each original recorded, then a still on each")
    p = DesktopStills.plan(three, saved: ["A": light, "B": dark], phase: .awake)
    check(p == [.still("A"), .still("B"), .record("C", light), .still("C")], "no original on record (C): recorded now, not skipped")
    p = DesktopStills.plan([scr("A", shown: ours, ours: true)], saved: ["A": light], phase: .awake)
    check(p == [.still("A")], "already showing ours: refreshed, the record kept")
    p = DesktopStills.plan([scr("A", shown: ours, ours: true)], saved: [:], phase: .awake)
    check(p == [.still("A")], "ours with nothing on record (a lost record): never recorded as an original")
    p = DesktopStills.plan([scr("A", shown: nil)], saved: [:], phase: .awake)
    check(p == [.skip("A")], "no picture URL and nothing on record: left alone")
    p = DesktopStills.plan([scr("A", shown: nil)], saved: ["A": light], phase: .awake)
    check(p == [.skip("A")], "no picture URL but one on record: that may be another Space's, left alone")
    p = DesktopStills.plan([scr("A", shown: dark)], saved: ["A": light], phase: .awake)
    check(p == [.record("A~s2", dark), .still("A")], "another picture (picked meanwhile, or another Space's) gets a record of its own")
    p = DesktopStills.plan([scr("A", shown: dark)], saved: ["A": light, "A~s2": dark], phase: .awake)
    check(p == [.still("A")], "…once")
    var tinted = light, again = light
    tinted.fillColor = [0.1, 0.2, 0.3, 1]
    again.fillColor = [0.1, 0.2, 0.3000001, 1]
    p = DesktopStills.plan([scr("A", shown: again)], saved: ["A": tinted], phase: .awake)
    check(p == [.still("A")], "a colour that comes back off in its last digits is the same picture")
    // The wallpaper off on a display, even with the lock picture on: its own back (the old leak).
    p = DesktopStills.plan([scr("A", shown: ours, ours: true), scr("D", covered: false, lock: true, shown: ours, ours: true)],
                           saved: ["A": light, "D": dark], phase: .awake)
    check(p == [.still("A"), .restore("D", dark)], "wallpaper off on D (lock picture on): D restored, A keeps its still")
    p = DesktopStills.plan([scr("D", covered: false, lock: true, shown: light)], saved: [:], phase: .awake)
    check(p.isEmpty, "not covered and nothing on record: nothing touched")
    p = DesktopStills.plan([scr("D", covered: false, shown: dark)], saved: ["D": light], phase: .awake)
    check(p.isEmpty, "not covered, showing the user's own picture: left alone (record kept for other Spaces)")
    let mixed = [scr("A", lock: true, shown: ours, ours: true), scr("B", lock: false, shown: ours, ours: true)]
    let rec = ["A": light, "B": dark]
    check(DesktopStills.plan(mixed, saved: rec, phase: .locked) == [.still("A"), .restore("B", dark)], "locked: B (no lock picture) gets its own back")
    check(DesktopStills.plan(mixed, saved: rec, phase: .quitting) == [.still("A"), .restore("B", dark)], "quitting: likewise; A keeps the still")
    check(DesktopStills.plan(mixed, saved: rec, phase: .awake) == [.still("A"), .still("B")], "unlocked again: both show stills")
    let stopped = mixed.map { var s = $0; s.covered = false; return s }
    check(DesktopStills.plan(stopped, saved: rec, phase: .awake) == [.restore("A", light), .restore("B", dark)], "wallpaper stopped: all restored")
    check(DesktopStills.plan(stopped, saved: rec, phase: .quitting) == [.restore("A", light), .restore("B", dark)],
          "quit with the wallpaper off: all restored, lock picture or not")

    // End to end against a fake desktop WITH SPACES: each Space has its own picture per display,
    // only the active Space's can be read or set.
    final class SpacesDesktop: DesktopPictures {
        var connected: [LockScreenPicture.Screen]
        var spaces: [[String: SavedDesktopPicture]]
        var active = 0
        init(_ s: [LockScreenPicture.Screen], spaces: [[String: SavedDesktopPicture]]) { connected = s; self.spaces = spaces }
        func screens() -> [LockScreenPicture.Screen] { connected }
        func picture(for key: String) -> SavedDesktopPicture? { spaces[active][key] }
        func setPicture(_ p: SavedDesktopPicture, for key: String) throws {
            guard connected.contains(where: { $0.key == key }) else { throw CocoaError(.fileNoSuchFile) }
            spaces[active][key] = p
        }
    }
    let screens: [LockScreenPicture.Screen] = [
        .init(key: "A", pixelWidth: 3024, pixelHeight: 1964),
        .init(key: "B", pixelWidth: 1920, pixelHeight: 1080),
        .init(key: "C", pixelWidth: 1920, pixelHeight: 1080),
    ]
    let desk = SpacesDesktop(screens, spaces: [["A": light, "B": dark, "C": light], ["A": light, "B": dark, "C": light]])
    let pic = LockScreenPicture(dir: tmp.appendingPathComponent("stills/lockscreen"), desktop: desk)
    var saved: [String: SavedDesktopPicture] = [:]
    var lockOn: Set<String> = []
    var covered: Set<String> = ["A", "B", "C"]
    func facts() -> [S] {
        desk.connected.map { s in
            let shown = desk.picture(for: s.key)
            return S(key: s.key, covered: covered.contains(s.key), lockPicture: lockOn.contains(s.key),
                     shown: shown, shownIsOurs: shown.map { pic.isOurs($0.url) } ?? false)
        }
    }
    func run(_ phase: DesktopStills.Phase) -> [String: String] {
        let (stills, outcomes) = pic.apply(DesktopStills.plan(facts(), saved: saved, phase: phase), saved: &saved)
        // (each still into the files of the record it goes with, as WallpaperController does)
        let record = Dictionary(uniqueKeysWithValues: facts().map { ($0.key, DesktopStills.recordKey($0, saved: saved) ?? $0.key) })
        pic.set(pic.prepare(screens: desk.connected.filter { stills.contains($0.key) },
                            slot: { pic.slot(for: record[$0.key]!, avoiding: [desk.picture(for: $0.key)?.url]) }) { solid($0.pixelWidth, $0.pixelHeight) })
        let files = DesktopStills.files(saved)
        pic.collectGarbage(keep: files.keep.union(desk.connected.map(\.key)), drop: files.drop,
                           shown: Set(desk.connected.compactMap { desk.picture(for: $0.key)?.url }))
        return outcomes
    }
    func exists(_ p: SavedDesktopPicture?) -> Bool { p.flatMap { URL(string: $0.url) }.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    func oursOn(_ space: Int, _ k: String) -> Bool { desk.spaces[space][k].map { pic.isOurs($0.url) } ?? false }

    _ = run(.awake)
    check(saved == ["A": light, "B": dark, "C": light] && ["A", "B", "C"].allSatisfy { oursOn(0, $0) },
          "awake, lock picture off: originals recorded, a still on every covered display")
    _ = run(.awake)
    check(saved == ["A": light, "B": dark, "C": light], "a refresh never records one of ours")
    desk.active = 1                            // Space 2
    _ = run(.awake)
    check(["A", "B", "C"].allSatisfy { oursOn(1, $0) }, "Space 2 (on its switch): stills there too")
    desk.active = 0
    for _ in 0..<3 { _ = run(.awake) }         // refreshes on Space 1 while Space 2 keeps its file
    check(["A", "B", "C"].allSatisfy { exists(desk.spaces[1][$0]) && exists(desk.spaces[0][$0]) },
          "every file a Space points at still exists after refreshes elsewhere")
    covered.remove("C")                        // wallpaper turned off on C
    var out = run(.awake)
    check(desk.spaces[0]["C"] == light && out["C"] == "restored" && saved["C"] == light, "wallpaper off on C: C's own picture back, record kept")
    check(oursOn(1, "C") && exists(desk.spaces[1]["C"]), "…Space 2 still shows our still for C, and its file still exists")
    desk.active = 1                            // the Space observer re-syncs on the switch
    out = run(.awake)
    check(desk.spaces[1]["C"] == light && out["C"] == "restored", "Space 2 becomes active: C's own picture back there too")
    desk.active = 0
    lockOn = ["A"]
    out = run(.locked)
    check(oursOn(0, "A") && desk.spaces[0]["B"] == dark && out["B"] == "restored", "locked: A (lock picture) keeps the still, B restored")
    _ = run(.awake)
    check(oursOn(0, "B") && saved["B"] == dark, "unlocked: B's still back")
    desk.connected.removeAll { $0.key == "B" }
    out = run(.quitting)
    check(oursOn(0, "A") && out["A"] == nil && saved.keys.sorted() == ["A", "B", "C"], "quit: A keeps its still; every record kept")
    // Next launch, the wallpaper off, B plugged back in: every Space restored as it becomes active,
    // and no file any Space showed was deleted in between.
    desk.connected = screens
    covered = []
    lockOn = []
    check(["A", "B"].allSatisfy { exists(desk.spaces[1][$0]) }, "after quit: Space 2's stills still resolve to files")
    _ = run(.awake)
    check(desk.spaces[0]["A"] == light && desk.spaces[0]["B"] == dark, "wallpaper off: Space 1 restored")
    check(oursOn(1, "A") && exists(desk.spaces[1]["A"]), "…Space 2 not active yet: ours, its file kept")
    desk.active = 1
    _ = run(.awake)
    check(desk.spaces[1]["A"] == light && desk.spaces[1]["B"] == dark && desk.spaces[1]["C"] == light, "Space 2 active: restored")
    check(!desk.spaces.contains { sp in sp.values.contains { pic.isOurs($0.url) } }, "nothing of ours left on any Space")
    // The user changes a covered display's picture: that's what comes back.
    desk.active = 0
    covered = ["A"]
    _ = run(.awake)
    desk.spaces[0]["A"] = dark
    _ = run(.awake)
    check(saved["A~s2"] == dark && saved["A"] == light && oursOn(0, "A"), "a picture picked while covered goes on record too")
    covered = []
    _ = run(.awake)
    check(desk.spaces[0]["A"] == dark, "…and is what comes back")
    desk.spaces[0]["C"] = nil
    covered = ["C"]
    saved["C"] = nil
    out = run(.awake)
    check(desk.spaces[0]["C"] == nil && saved["C"] == nil && out["C"]?.hasPrefix("skipped") == true, "no picture URL: left alone (logged as skipped)")

    // A different picture on each Space of one display: each gets its own back, whatever order the
    // Spaces are shown in, also after a relaunch; the records read by older versions stay.
    let third = SavedDesktopPicture(url: "file:///Users/x/Pictures/third.png", scaling: 3, allowClipping: true, fillColor: [0, 0, 0, 1])
    desk.spaces = [["A": light, "B": light], ["A": dark, "B": light], ["A": third, "B": light], ["A": dark, "B": light]]
    saved = [:]
    lockOn = []
    covered = ["A", "B"]
    for space in [0, 1, 2, 3, 0, 2, 1, 1, 3] { desk.active = space; _ = run(.awake) }
    check((0..<4).allSatisfy { oursOn($0, "A") && exists(desk.spaces[$0]["A"]) }, "four Spaces, three pictures: a still on each")
    check(saved == ["A": light, "A~s2": dark, "A~s3": third, "B": light], "each picture on record once (\(saved.keys.sorted()))")
    var relaunched = WallpaperSettings()
    relaunched.savedDesktopPictures = saved
    let file = tmp.appendingPathComponent("spaces.json")
    relaunched.save(to: file)
    saved = WallpaperSettings.load(from: file).savedDesktopPictures
    covered = []
    for space in [2, 0, 3, 1] { desk.active = space; _ = run(.awake) }
    check(desk.spaces.map { $0["A"] } == [light, dark, third, dark] && desk.spaces.allSatisfy { $0["B"] == light },
          "the wallpaper off: every Space has its own picture back")
    // The Mac locks on one Space and unlocks on another.
    covered = ["A"]
    desk.active = 1; _ = run(.awake)
    out = run(.locked)
    check(desk.spaces[1]["A"] == dark && out["A"] == "restored", "locked: this Space's own picture, not the first one recorded")
    // From a version that kept one record a display: that one comes back.
    desk.spaces = [["A": LockScreenPicture.picture(pic.slots(for: "A")[1])], ["A": LockScreenPicture.picture(pic.dir.appendingPathComponent("lock-3024x1964-1.heic"))]]
    saved = ["A": light]
    covered = []
    for space in [0, 1] { desk.active = space; _ = run(.awake) }
    check(desk.spaces.allSatisfy { $0["A"] == light }, "an older version's stills: its one record comes back")

    // An app that changes the picture all day: the records stay, the oldest ones' files go.
    var many = ["A": light, "B": light]
    for n in 2...40 { many["A~s\(n)"] = SavedDesktopPicture(url: "file:///p\(n).jpg", scaling: nil, allowClipping: nil, fillColor: nil) }
    let split = DesktopStills.files(many)
    check(split.drop == Set((2...16).map { "A~s\($0)" }) && split.keep.isSuperset(of: ["A", "B", "A~s17", "A~s40"]),
          "files stay for a display's first record and its newest 24 others")
    check(DesktopStills.nextKey(for: "A", many) == "A~s41" && DesktopStills.nextKey(for: "A#2", many) == "A#2", "records are numbered on, per display")
    for k in ["A~s2", "A~s3", "A~s17"] { FileManager.default.createFile(atPath: pic.slots(for: k)[0].path, contents: Data([1])) }
    let went = pic.collectGarbage(keep: split.keep, drop: split.drop, shown: [pic.slots(for: "A~s3")[0].absoluteString])
    check(went.contains("still-A_s2-a.heic") && !went.contains("still-A_s3-a.heic") && !went.contains("still-A_s17-a.heic"),
          "…at once, but never the one on screen (\(went))")
}

// MARK: Signals: where an AI-made signal's host points (Shared/Signals/Fetch/SignalPolicy.swift)
// A fake resolver only: no real DNS lookup.

print("signals: DNS policy")
do {
    for a in ["10.1.2.3", "127.0.0.1", "0.0.0.0", "169.254.169.254", "172.20.0.1", "192.168.1.5", "100.100.100.100",
              "224.0.0.251", "255.255.255.255", "::", "::1", "fe80::1", "fe80::1%en0", "fec0::1", "fd12:3456::1", "fc00::1",
              "ff02::1", "::ffff:192.168.1.1", "::10.0.0.1", "64:ff9b::a00:1", "2002:c0a8:0101::1"] {
        check(SignalPolicy.isPrivateAddress(a) == true, "private / local: \(a)")
    }
    for a in ["93.184.216.34", "1.1.1.1", "172.32.0.1", "100.128.0.1", "2606:4700::1111", "::ffff:8.8.8.8", "64:ff9b::808:808", "2002:0808:0808::1"] {
        check(SignalPolicy.isPrivateAddress(a) == false, "public: \(a)")
    }
    check(SignalPolicy.isPrivateAddress("example.com") == nil, "a name isn't an address")
    let table: [String: [String]] = ["public.example": ["93.184.216.34", "2606:2800:220:1::1"],
                                     "rebind.example": ["10.0.0.5"],
                                     "mixed.example": ["93.184.216.34", "192.168.0.10"],
                                     "v6local.example": ["fd00::7"],
                                     "mapped.example": ["::ffff:127.0.0.1"],
                                     "junk.example": ["not-an-address"]]
    var asked: [String] = []
    let fake: (String) -> [String]? = { asked.append($0); return table[$0] }
    check(SignalPolicy.resolvedRefusal("public.example", resolve: fake) == nil, "a name with only public addresses: allowed")
    for h in ["rebind.example", "mixed.example", "v6local.example", "mapped.example", "junk.example"] {
        check(SignalPolicy.resolvedRefusal(h, resolve: fake)?.contains("local network") == true, "\(h): refused (ANY private address)")
    }
    check(SignalPolicy.resolvedRefusal("nowhere.example", resolve: fake) == "Host not found", "a name that doesn't resolve: Host not found")
    check(asked.count == 7, "every check asked the (fake) resolver")
    check(SignalPolicy.hostToResolve(URL(string: "https://api.example.com/x")) == "api.example.com"
          && SignalPolicy.hostToResolve(URL(string: "https://API.Example.com./x")) == "api.example.com",
          "names are resolved (lowercased, trailing dot dropped)")
    check(SignalPolicy.hostToResolve(URL(string: "https://93.184.216.34/x")) == nil
          && SignalPolicy.hostToResolve(URL(string: "https://[2606:4700::1111]/x")) == nil,
          "IP literals aren't looked up (refusal() judges them as written)")
}

// MARK: Live weather: only what actually reads it (Shared/Weather/WeatherFeed.swift)

print("weather: who needs the live feed")
do {
    let store = SharedStore(role: .app).baseDir    // DOTSTUDIO_STORE_DIR: run.sh's temp dir
    var lib = DefaultPresets.makeLibrary()
    func ocean(_ weather: Double, enabled: Bool = true) -> Preset {
        var e = EffectInstance(.oceanHorizon)
        e.params["weather"] = weather
        e.enabled = enabled
        return Preset(name: "Ocean \(weather)", effects: [e])
    }
    check(WeatherLink.followsLive(ocean(0)), "Ocean Horizon, Weather Live: follows the live weather")
    check(!WeatherLink.followsLive(ocean(2)) && !WeatherLink.followsLive(ocean(10)), "…pinned to a condition: doesn't")
    check(!WeatherLink.followsLive(ocean(0, enabled: false)), "…a disabled scene doesn't")
    lib.presets = [ocean(2)]
    lib.rules = nil
    check(!WeatherLink.needed(by: lib, store: store), "a library of pinned weather: no fetch")
    lib.presets.append(ocean(0))
    check(WeatherLink.needed(by: lib, store: store), "…one Live style: fetch")
    lib.presets = [ocean(3)]
    lib.rules = [PlayRule(name: "Rainy", when: RuleCondition(all: [RuleClause(signal: "weather.condition", op: .eq, value: .string("rain"))]),
                          play: [lib.presets[0].id])]
    check(WeatherLink.needed(by: lib, store: store), "…a When rule on weather.*: fetch")
    lib.rules![0].enabled = false
    check(!WeatherLink.needed(by: lib, store: store), "…the rule disabled: no fetch")
    lib.rules = nil

    // A film that follows the weather (Commute: light layers, uses weather) — unless the style pins it.
    if let m = CustomScenes.manifest(id: "commute-5e7a1c0d", store: store) {
        var film = Preset.customScene(m)
        lib.presets = [film]
        check(WeatherLink.followsLive(film) && WeatherLink.needed(by: lib, store: store), "a film on Live weather: follows it, fetch")
        film.effects[0].params["ds.weather"] = 7      // Rain, pinned
        lib.presets = [film]
        check(!WeatherLink.followsLive(film) && !film.customUses("weather") && !WeatherLink.needed(by: lib, store: store),
              "the same film pinned to Rain: no live weather (although its manifest uses it)")
        check(film.customUses("sun"), "…it still follows the sun")
    } else {
        check(false, "the built-in Commute film package is readable")
    }
}

// MARK: AI library edits: WallpaperChoice (Shared/AI/LibraryOps.swift)

print("AI edits: the wallpaper choice")
do {
    let lib = DefaultPresets.makeLibrary()
    let a = lib.presets[0].id, b = lib.presets[1].id
    let json: [String: Any] = ["enabled": true, "presetID": a.uuidString, "frameRate": 120, "futureField": "kept",
                               "displayStyles": ["LG": ["presetID": b.uuidString, "name": "LG"]]]
    var c = WallpaperChoice(json: json)
    check(c.enabled && c.presetID == a && !c.followsScreensaver && c.displayStyles["LG"]?.presetID == b, "reads wallpaper.json's fields")
    c.displayStyles = [:]
    c.presetID = nil
    let back = c.merged(into: json)
    check(back["futureField"] as? String == "kept" && back["frameRate"] as? Int == 120 && back["displayStyles"] == nil
          && back["presetID"] == nil && back["enabled"] as? Bool == true, "writes its fields back over the rest (unknown ones kept)")

    // A deleted shared pick: a connected display's own style keeps it going, else it stops.
    var after = lib
    after.removePreset(a)
    var d = WallpaperChoice(enabled: true, presetID: a, displayStyles: ["LG": DisplayPin(presetID: b, name: "LG")])
    d.styleDeleted(a, in: after, connected: ["LG"])
    check(d.enabled && d.presetID != a && d.presetID != nil, "deleted shared pick, LG keeps its own: the others move on")
    var e = WallpaperChoice(enabled: true, presetID: a)
    e.styleDeleted(a, in: after, connected: ["LG"])
    check(!e.enabled, "deleted shared pick, nothing else: the wallpaper stops")
    var f = WallpaperChoice(enabled: true, presetID: a, followsScreensaver: true, displayStyles: ["LG": DisplayPin(presetID: a, name: "LG")])
    f.styleDeleted(a, in: after, connected: ["LG"])
    check(f.enabled && f.followsScreensaver && f.displayStyles.isEmpty, "following the screensaver: stays on; the dead pin goes")

    // A refusal leaves nothing half done.
    var l2 = lib
    var w2 = WallpaperChoice()
    var settings = AISettings()
    settings.allowPlaybackChanges = false
    let ctx = LibraryOps.Context(displays: [DisplayEntry(key: "LG", name: "LG", builtIn: false)], settings: settings, live: nil)
    let r = LibraryOps.apply(BridgeRequest(op: .setWallpaper, id: a, mode: "set"), library: &l2, wallpaper: &w2, ctx)
    check(!r.ok && r.error == LibraryOps.playbackOff && l2 == lib && w2 == WallpaperChoice(), "gated: refused, nothing changed")
    settings.allowPlaybackChanges = true
    let ok2 = LibraryOps.Context(displays: ctx.displays, settings: settings, live: nil)
    let u = LibraryOps.apply(BridgeRequest(op: .setScreensaver, display: "NOPE", mode: "unpin"), library: &l2, wallpaper: &w2, ok2)
    check(!u.ok && u.error?.contains("NOPE") == true, "unpin an unknown display: refused")
}

// MARK: Settings › Displays: a display's colour / picture / off on the wallpaper (DisplayStill)

print("a display's colour, picture or off")
do {
    let store = SharedStore(role: .app)
    guard let colour = DisplayStill.play(.color("#3366cc"), store: store) else { fatalError() }
    check(colour.preset.id == DisplayStill.colorPreset.id && colour.source.colorA == colour.source.colorB
          && colour.source.gradientDrift == 0 && abs(colour.source.colorA.b - 0.8) < 1e-9,
          "a colour: no effects over a gradient whose two ends are the colour, no drift")
    check(WallpaperPacing.profile(for: colour.preset, source: colour.source) == .still,
          "a colour is a still (one frame, no display link)")
    var media = SourceSpec(); media.kind = .image; media.mediaFilename = "x.jpg"
    check(WallpaperPacing.profile(for: DisplayStill.imagePreset, source: media) == .still, "a picture is a still")
    check(WallpaperPacing.profile(for: Preset(name: "Plain", effects: []), source: SourceSpec()) == .motion,
          "a style with no effects over the drifting gradient still moves")
    let missing = DisplayStill.play(.image(DisplayImage(file: "gone.jpg")), store: store)
    check(missing?.preset.id == DisplayStill.colorPreset.id && missing?.source.colorA == .black,
          "a picture whose file is gone plays black (never the navy → cyan fallback)")
    try? FileManager.default.createDirectory(at: store.mediaDir, withIntermediateDirectories: true)
    let photo = store.mediaDir.appendingPathComponent("desk.jpg")
    try? FileManager.default.removeItem(at: photo)
    let ok = FileManager.default.createFile(atPath: photo.path, contents: Data([0xFF, 0xD8]))
    let pic = DisplayStill.play(.image(DisplayImage(file: "desk.jpg", fill: .fit)), store: store)
    check(ok && pic?.preset.id == DisplayStill.imagePreset.id && pic?.source.kind == .image && pic?.source.mediaFilename == "desk.jpg"
          && pic?.source.fillMode == 0, "a picture in media/: an image source, fit = fill mode 0")
    let built = DisplayStill.play(.image(DisplayImage(file: "01-calahonda-cliff.jpg", builtIn: true)), store: store)
    check(built != nil, "a built-in photo resolves (or plays black where this build carries none)")
    check(DisplayStill.mediaURL(DisplayStill.builtInPrefix + "nope.jpg", store: store).path.hasPrefix(store.mediaDir.path)
          && !FileManager.default.fileExists(atPath: DisplayStill.mediaURL(DisplayStill.builtInPrefix + "nope.jpg", store: store).path)
          && DisplayStill.mediaURL("desk.jpg", store: store) == photo,
          "media names resolve under media/ (a built-in this build lacks names nothing there)")
    // Off: the wallpaper's own view of it — no window on that display, so it isn't covered and its
    // original desktop picture comes back (DesktopStills: covered = a host exists).
    var o = DisplayOverrides()
    o.wallpaper = .off
    check(o.wallpaperOn == false && o.wallpaperContent == .off, "wallpaper off ⇔ wallpaperOn false (no host, not covered)")
    let dark = SavedDesktopPicture(url: "file:///Users/x/Pictures/dark.jpg", scaling: 1, allowClipping: false, fillColor: nil)
    let ours = SavedDesktopPicture(url: "file:///store/lockscreen/still-B-a.heic", scaling: 3, allowClipping: true, fillColor: nil)
    let back = DesktopStills.plan([DesktopStills.Screen(key: "B", covered: false, lockPicture: false, shown: ours, shownIsOurs: true)],
                                  saved: ["B": dark], phase: .awake)
    check(back.contains(.restore("B", dark)), "a display turned off: its own picture comes back (\(back))")
    // The colour's still, rendered: exactly the colour.
    if let r = MetalRenderer(pixelFormat: .bgra8Unorm, store: store),
       let img = r.renderThumbnail(preset: colour.preset, source: colour.source, width: 64, height: 40) {
        var px = [UInt8](repeating: 0, count: 64 * 40 * 4)
        let ctx = CGContext(data: &px, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 256,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 64, height: 40))
        let i = (20 * 64 + 32) * 4
        check(abs(Int(px[i]) - 0x33) <= 1 && abs(Int(px[i + 1]) - 0x66) <= 1 && abs(Int(px[i + 2]) - 0xcc) <= 1,
              "the colour's still is #3366cc (\(px[i]),\(px[i + 1]),\(px[i + 2]))")
    } else { check(false, "the colour's still rendered") }
}

// MARK: A real still (offscreen render + HEIC write; nothing is set anywhere)

print("real still")
do {
    let store = SharedStore(role: .app)    // DOTSTUDIO_STORE_DIR: run.sh's temp dir
    let lib = DefaultPresets.makeLibrary()
    let dir = tmp.appendingPathComponent("store/lockscreen-real")
    let pic = LockScreenPicture(dir: dir, desktop: FakeDesktop([], shown: [:]))
    for name in ["Golden Hour", "StandBy", "Liquid Chrome"] {
        guard let preset = lib.presets.first(where: { $0.name == name }) else { continue }
        let t0 = CFAbsoluteTimeGetCurrent()
        var tRender = 0.0
        let prepared = pic.prepare(screens: [.init(key: "M", pixelWidth: 3024, pixelHeight: 1964)],
                                   slot: { pic.slots(for: $0.key)[0] }) { scr in
            let w = scr.pixelWidth, h = scr.pixelHeight
            guard let r = MetalRenderer(pixelFormat: .bgra8Unorm, store: store) else { return nil }
            r.waitsForScenePipelines = true
            let img = r.renderThumbnail(preset: preset, source: lib.source, width: w, height: h,
                                        time: Float(MetalRenderer.wallPhase(Date().timeIntervalSince1970)))
            tRender = CFAbsoluteTimeGetCurrent() - t0
            return img
        }
        let total = CFAbsoluteTimeGetCurrent() - t0
        let bytes = prepared.first.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.url.path)[.size] as? Int } ?? 0
        check(prepared.count == 1, String(format: "%@: renderer + render %.0f ms, HEIC write %.0f ms, %d KB",
                                          name, tRender * 1000, (total - tRender) * 1000, bytes / 1024))
    }
}

// MARK: Lyrics across the wallpaper's span, with "Show on" off for one of its displays

print("lyrics across a span")
do {
    func panel(_ key: String, _ x: CGFloat) -> SpanDisplay {
        SpanDisplay(key: key, frame: CGRect(x: x, y: 0, width: 2560, height: 1440), pixels: CGSize(width: 5120, height: 2880), scale: 2,
                    physicalMM: CGSize(width: 597, height: 336), rotation: 0, isMain: x == 0, mirrorOf: nil, name: key)
    }
    let desk = [panel("A", 0), panel("B", 2560), panel("C", 5120)]
    var lib = DefaultPresets.makeLibrary(), setup = DisplaySetup(displays: ["A", "B", "C"], names: [:])
    _ = setup.span(["A", "B", "C"], style: lib.presets[1].id)
    lib.displaySetups = [setup]
    let plans = SpanHosting.plan(lib, displays: desk)
    var ly = LyricsSpec()
    ly.whileUnlocked = true
    check(plans.count == 3 && WallpaperPick.lyricsSpans(plans, lyrics: ly, displays: desk) == plans, "shown on every display: the span as it is")
    ly.hiddenDisplays = ["C"]
    let two = WallpaperPick.lyricsSpans(plans, lyrics: ly, displays: desk)
    let a = two["A"]?.layout.lyricsCanvas(for: "A"), b = two["B"]?.layout.lyricsCanvas(for: "B")
    check(a != nil && a?.size == b?.size && abs((a?.part.width ?? 0) + (b?.part.width ?? 0) - (a?.size.width ?? -9)) < 2,
          "off on C: A and B hold all the words between them")
    check(two["A"]?.slice == plans["A"]?.slice, "…the picture's own parts stay as they were")
    ly.hiddenDisplays = ["B", "C"]
    check(WallpaperPick.lyricsSpans(plans, lyrics: ly, displays: desk)["A"] == nil, "off on B and C: A has the words to itself")
    ly.whileUnlocked = false
    check(WallpaperPick.lyricsSpans(plans, lyrics: ly, displays: desk) == plans, "no lyrics on the desktop's own windows: Show on doesn't apply")
}

// MARK: Films and video: who plays, and for how long

print("films and video")
do {
    let store = SharedStore(role: .app)
    let film = "butterflies-4b8d2e6f"
    var inst = EffectInstance(.custom)
    inst.custom = CustomSceneRef(id: film)
    let filmStyle = Preset(name: "Film", effects: [inst]), chrome = Preset(name: "Chrome", effects: [EffectInstance(.liquidChrome)])
    func player(_ f: CustomFilm?) -> VideoSource? {
        f.flatMap { Mirror(reflecting: $0).descendant("current", "some", "video", "some") as? VideoSource }
    }
    guard let r = MetalRenderer(pixelFormat: .bgra8Unorm, store: store) else { fatalError("no GPU") }
    r.waitsForScenePipelines = true
    r.apply(filmStyle, source: SourceSpec())
    _ = r.renderFrame(width: 160, height: 100)
    weak var playing = r.customLink.film(film)
    check(player(playing)?.isPaused == false, "a film on screen plays")
    r.transition(to: chrome, source: SourceSpec(), duration: 0.3)
    _ = r.renderFrame(width: 160, height: 100)
    check(playing != nil, "…also while it fades out")
    Thread.sleep(forTimeInterval: 0.35)
    for _ in 0..<2 { autoreleasepool { _ = r.renderFrame(width: 160, height: 100) } }
    check(playing == nil, "another style: its player is let go once the fade is over")
    // The same on a display whose frames another one's renderer draws (twins): it began the fade.
    r.apply(filmStyle, source: SourceSpec())
    _ = r.renderFrame(width: 160, height: 100)
    playing = r.customLink.film(film)
    r.transition(to: chrome, source: SourceSpec(), duration: 0.3)
    _ = r.renderFrame(width: 160, height: 100)
    Thread.sleep(forTimeInterval: 0.35)
    autoreleasepool { _ = r.mirrorDrawable(for: CAMetalLayer()) }
    check(playing == nil, "…also on a display that only shows another one's frames")
    // A film picked while held (Low Power Mode, Pause).
    r.setMediaPaused(true)
    r.apply(filmStyle, source: SourceSpec())
    _ = r.renderFrame(width: 160, height: 100, settled: true)
    check(player(r.customLink.film(film))?.isPaused == true, "a film picked while the wallpaper holds doesn't start playing")
    r.setMediaPaused(false)
    check(player(r.customLink.film(film))?.isPaused == false, "…and plays when it goes on")
    // Stills (thumbnails, exports): the last film drawn only.
    guard let off = MetalRenderer(pixelFormat: .bgra8Unorm, store: store) else { fatalError("no GPU") }
    _ = off.renderThumbnail(preset: filmStyle, source: SourceSpec(), width: 160, height: 100)
    weak var drawn = off.customLink.film(film)
    check(drawn != nil && player(drawn) == nil, "a still of a film plays nothing")
    autoreleasepool { _ = off.renderThumbnail(preset: chrome, source: SourceSpec(), width: 160, height: 100) }
    check(drawn == nil, "…and the next style's lets it go")

    // The shared video source, behind a scene that never shows it.
    let clip = CustomScenes.builtInPackageDir(id: film)!.appendingPathComponent("clips/day.mov")
    try? FileManager.default.createDirectory(at: store.mediaDir, withIntermediateDirectories: true)
    try? FileManager.default.copyItem(at: clip, to: store.mediaDir.appendingPathComponent("clip.mov"))
    var video = SourceSpec()
    video.kind = .video
    video.mediaFilename = "clip.mov"
    let look = Preset(name: "Look", effects: [EffectInstance(.halftone)])
    func source() -> VideoSource? { Mirror(reflecting: r).descendant("media", "some") as? VideoSource }
    r.apply(chrome, source: video)
    let until = Date().addingTimeInterval(10)
    repeat {
        _ = r.renderFrame(width: 160, height: 100)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    } while source()?.isPaused == false && Date() < until
    check(source()?.isPaused == true && source()?.hasFrame == true, "a video no style on screen shows rests, a frame ready")
    r.apply(look, source: video)
    _ = r.renderFrame(width: 160, height: 100)
    check(source()?.isPaused == false, "a look that shows it: it plays")
    r.setMediaPaused(true)
    check(source()?.isPaused == true, "held: it rests")
    r.setMediaPaused(false)
    // A style file with a fill mode there isn't.
    video.fillMode = Int.max
    r.apply(look, source: video)
    let odd = r.renderFrame(width: 160, height: 100)
    video.fillMode = -7
    check(odd != nil && r.renderThumbnail(preset: look, source: video, width: 160, height: 100) != nil, "an unknown fill mode draws (as Fill)")

    // Stills of a video (Exporter).
    var lib = DefaultPresets.makeLibrary()
    lib.source = video
    lib.source.fillMode = 1
    func still(_ p: Preset) -> CGImage? { Exporter.renderImage(preset: p, library: lib, store: store, width: 160, height: 100, time: 2) }
    check(still(look) != nil, "a still of a video look")
    try? Data([1, 2, 3]).write(to: store.mediaDir.appendingPathComponent("bad.mov"))
    lib.source.mediaFilename = "bad.mov"
    check(still(look) == nil, "a video that gives no frame: no still, rather than the gradient")
    check(still(chrome) != nil, "…a scene doesn't need it")
    lib.source.mediaFilename = "gone.mov"
    check(still(look) != nil, "a video whose file is gone: the gradient, as live")
}

// MARK: Exporter: which old desktop pictures go

print("old desktop pictures")
do {
    let dir = tmp.appendingPathComponent("Wallpapers"), fm = FileManager.default
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let day = 86_400.0, now = Date()
    for n in 1...40 {
        let f = dir.appendingPathComponent("Style-\(n) day.png")
        fm.createFile(atPath: f.path, contents: Data([1]))
        try? fm.setAttributes([.modificationDate: now.addingTimeInterval(-(Double(n) * 2 - 1) * day)], ofItemAtPath: f.path)
    }
    let onRecord = URL(string: dir.appendingPathComponent("Style-39 day.png").absoluteString)!     // (a saved original, as macOS spells it)
    Exporter.cleanOldWallpapers(in: dir, keeping: [onRecord], now: now)
    var left = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
    check(left == Set((1...24).map { "Style-\($0) day.png" } + ["Style-39 day.png"]), "kept: the newest 24, and one a display gets back later (\(left.count))")
    Exporter.cleanOldWallpapers(in: dir, keeping: [], newest: 2, now: now)
    left = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
    check(left == Set((1...15).map { "Style-\($0) day.png" }), "kept: anything made in the last 30 days (\(left.count))")
}

print(failures == 0 ? "all checks passed" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
