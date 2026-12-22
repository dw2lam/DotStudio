//  WallpaperPower.swift — the power side of the live wallpaper: the system conditions that
//  pause or slow it (WallpaperPowerMonitor). What it does about them is beside it:
//  WallpaperPacing (when a style needs frames), WallpaperBudget (what power allows) and
//  WallpaperActivity (how busy the Mac is); what the user picked is in WallpaperSettings.
//
//  The wallpaper should look smooth and cost little. The levers:
//    • Pacing   — frames come from the display link at an exact divisor of the
//                 screen's refresh (30 fps by default; Smooth = the display's own rate,
//                 up to 120 Hz on ProMotion), so every frame
//                 lasts the same time; a rate that isn't a divisor (24 on 60 Hz) reads
//                 as judder. Clocks tick once a second and only animate around a change.
//    • Scale    — rendering at reduced resolution (Balanced: 1.5 px/pt, 0.75 on Retina).
//    • Battery  — Settings › On Battery (BatteryMode): Efficient, the default, plays
//                 motion at 20 fps (an exact divisor of 60/120 Hz) at 0.6× the pixels per
//                 point Quality picks; Full plays as on power but at most 30 fps; Still
//                 holds a frame. See WallpaperBudget.
//    • Pausing  — no draws and no wake-ups at all while nobody can see it (covered,
//                 locked, display or system asleep, screensaver running), or when
//                 paused from the menu bar.
//    • Adaptive — per power source, Frame Rate Mode (FPSMode): Forced keeps the set rate;
//                 Dynamic steps down the divisor ladder (120 → 60 → 40) while the Mac's
//                 CPU or GPU is busy; Reactive steps down while you're typing or clicking in
//                 another app and comes back when you stop (ActivitySampler, LoadGovernor).
//    • Stilling — Low Power Mode, a hot Mac (and battery, set to Still) hold a frame —
//                 drawn first if there isn't one yet, so it still sets the desktop; a clock
//                 still turns over once a minute so it never lies.
//    • Threads  — every frame is built off the main thread, on a render thread at
//                 user-initiated QoS while animating, utility for clock ticks and idle
//                 (see WallpaperRenderLoop), on the GPU that
//                 drives each display, with coalescable clock-timer wake-ups.

import AppKit
import IOKit
import IOKit.ps

/// Watches everything outside the app that should pause or slow the wallpaper.
/// Main thread only; `onChange` fires on the main queue whenever `state` changes.
final class WallpaperPowerMonitor {
    struct State: Equatable {
        var screenLocked = false
        var displayAsleep = false
        var systemAsleep = false
        var screensaverRunning = false
        var lowPowerMode = false
        var thermalHot = false          // .serious or .critical
        var onBattery = false
        /// A regular app other than DotStudio or Finder is frontmost (the desktop may still
        /// show around its windows; a full-screen app or covered desktop pauses regardless).
        var otherAppFront = false
        /// How busy the Mac's CPU and GPU are (LoadGovernor) — sampled only while a Frame Rate
        /// Mode is Dynamic or Reactive, else always quiet.
        var load: ActivityLevel = .quiet
        /// Typing, clicking or scrolling in another app in the last few seconds (Reactive).
        var userActive = false
    }

    private(set) var state = State()
    var onChange: ((State) -> Void)?

    /// DEV: DOTSTUDIO_WALLPAPER_FORCE=battery,lowpower,thermal,otherapp,moderate,busy,active forces those conditions
    /// on, to verify the policy on a Mac that can't be unplugged or heated on demand;
    /// `ac` forces mains power (to measure the plugged-in default on a laptop on battery).
    private let forced: Set<String> = Set(
        (ProcessInfo.processInfo.environment["DOTSTUDIO_WALLPAPER_FORCE"] ?? "")
            .lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?

    func start() {
        guard tokens.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        let local = NotificationCenter.default

        func on(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping (inout State) -> Void) {
            let t = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.update(change)
            }
            tokens.append((center, t))
        }
        // Lock and screensaver each clear only on their own end notification — and those can be
        // missed (a sleep while the saver runs, a lock screen that ends it without didstop). A
        // wake or an unlock re-reads both, so the wallpaper never stays paused for a state that's
        // already over.
        on(dist, .init("com.apple.screenIsLocked")) { $0.screenLocked = true }
        on(dist, .init("com.apple.screenIsUnlocked")) { s in
            s.screenLocked = false
            s.screensaverRunning = Self.screensaverActive()
        }
        on(dist, .init("com.apple.screensaver.didstart")) { $0.screensaverRunning = true }
        on(dist, .init("com.apple.screensaver.didstop")) { $0.screensaverRunning = false }
        on(ws, NSWorkspace.screensDidSleepNotification) { $0.displayAsleep = true }
        on(ws, NSWorkspace.screensDidWakeNotification) { s in
            s.displayAsleep = false
            Self.resync(&s)
        }
        on(ws, NSWorkspace.willSleepNotification) { $0.systemAsleep = true }
        on(ws, NSWorkspace.didWakeNotification) { s in
            s.systemAsleep = false
            s.displayAsleep = false      // a wake always lights the displays
            Self.resync(&s)
        }
        on(local, .NSProcessInfoPowerStateDidChange) { [weak self] s in
            s.lowPowerMode = self?.readLowPower() ?? false
        }
        on(local, ProcessInfo.thermalStateDidChangeNotification) { [weak self] s in
            s.thermalHot = self?.readThermal() ?? false
        }
        on(ws, NSWorkspace.didActivateApplicationNotification) { [weak self] s in
            s.otherAppFront = self?.readOtherAppFront(was: s.otherAppFront) ?? false
        }

        // Battery ↔ AC: IOKit's power-source run-loop notification (no polling).
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<WallpaperPowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            me.update { $0.onBattery = me.readBattery() }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            powerSource = src
        }

        state = State(screenLocked: Self.sessionLocked(),
                      screensaverRunning: Self.screensaverActive(),
                      lowPowerMode: readLowPower(),
                      thermalHot: readThermal(),
                      onBattery: readBattery(),
                      otherAppFront: readOtherAppFront(was: false))
    }

    func stop() {
        samplesActivity = false
        for (center, t) in tokens { center.removeObserver(t) }
        tokens.removeAll()
        if let src = powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode) }
        powerSource = nil
    }

    deinit { stop() }

    private func update(_ change: (inout State) -> Void) {
        var s = state
        change(&s)
        guard s != state else { return }
        state = s
        onChange?(s)
    }

    // MARK: Activity (Dynamic / Reactive)

    /// Sample load and input once a second — only while a Frame Rate Mode needs it (the
    /// controller turns it on and off with the setting). Off, `load` and `userActive` rest.
    var samplesActivity = false {
        didSet {
            guard samplesActivity != oldValue else { return }
            sampleTimer?.invalidate(); sampleTimer = nil
            sampler = ActivitySampler()
            governor = LoadGovernor()
            if samplesActivity {
                if !activityRests { startSampling() }
            } else {
                update { $0.load = .quiet; $0.userActive = false }
            }
        }
    }
    /// No frame follows the readings now — the desktop covered, asleep or locked, a held picture,
    /// this power source's mode Forced (the controller says) — so none are taken: `load` and
    /// `userActive` keep what they last were, and the readings start again with the frames.
    var activityRests = false {
        didSet {
            guard activityRests != oldValue, samplesActivity else { return }
            if activityRests { sampleTimer?.invalidate(); sampleTimer = nil }
            else { startSampling() }
        }
    }
    private var sampleTimer: Timer?
    /// Readings are being taken (tests).
    var isSampling: Bool { sampleTimer != nil }
    private var sampler = ActivitySampler()
    private var governor = LoadGovernor()

    private func startSampling() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        sampleTimer = t
        // (the CPU reading is since the last one: never over the time without readings)
        sampler = ActivitySampler()
        governor.resume()
        sample()
    }

    private func sample() {
        let reading = sampler.read()
        var load = reading.cpu.map { governor.feed(cpu: $0, gpu: reading.gpu, now: Date()) } ?? governor.level
        if forced.contains("busy") { load = .busy } else if forced.contains("moderate") { load = max(load, .moderate) }
        let active = forced.contains("active") || (reading.idleSeconds < ActivitySampler.activeWindow && state.otherAppFront)
        update { $0.load = load; $0.userActive = active }
    }

    private func readLowPower() -> Bool {
        forced.contains("lowpower") || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func readThermal() -> Bool {
        if forced.contains("thermal") { return true }
        let t = ProcessInfo.processInfo.thermalState
        return t == .serious || t == .critical
    }

    private func readBattery() -> Bool {
        if forced.contains("battery") { return true }
        if forced.contains("ac") { return false }
        guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snap)?.takeUnretainedValue() as String?
        else { return false }
        return type == kIOPMBatteryPowerKey
    }

    /// Finder (the desktop itself) and DotStudio count as the desktop. A menu-bar or panel app
    /// (Spotlight, Raycast, a menu extra) coming forward changes nothing: it covers next to
    /// nothing and leaves in a moment — the answer stays what the last regular app made it.
    private func readOtherAppFront(was: Bool) -> Bool {
        if forced.contains("otherapp") { return true }
        guard let app = NSWorkspace.shared.frontmostApplication else { return was }
        guard app.activationPolicy == .regular else { return was }
        return app.bundleIdentifier != "com.apple.finder"
            && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }

    /// For a host that mustn't outlive the lock (LyricsWindows): if the session isn't locked any
    /// more but the unlock was never announced, say so now.
    func recheckUnlocked() {
        guard state.screenLocked, !Self.sessionLocked() else { return }
        update { $0.screenLocked = false; $0.screensaverRunning = Self.screensaverActive() }
    }

    /// After a wake: the lock and screensaver as they are now, not as the last notification said.
    private static func resync(_ s: inout State) {
        s.screenLocked = sessionLocked()
        s.screensaverRunning = screensaverActive()
    }

    /// Whether the screensaver is up right now: its engine process is running.
    private static func screensaverActive() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ScreenSaver.Engine").isEmpty
    }

    /// Whether the login session is locked right now (the notifications only report changes).
    private static func sessionLocked() -> Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? ((d["CGSSessionScreenIsLocked"] as? Int) == 1)
    }
}
