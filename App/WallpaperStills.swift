//  WallpaperStills.swift — the desktop pictures under the live wallpaper: the menu-bar still and the lock
//  screen picture, and each screen's own picture back where neither is wanted (LockScreenPicture.swift).

import AppKit
import QuartzCore

extension WallpaperController {
    /// A still of the wallpaper as the desktop picture (LockScreenPicture), on every screen the
    /// live wallpaper covers — the menu-bar still: macOS tints the menu bar from the desktop
    /// picture, not from our window, so a light picture under a dark wallpaper shows as a white
    /// band below the menu bar. "Use as lock & login screen picture" decides whether the still
    /// stays while the Mac is locked and after DotStudio quits (DesktopStills).
    /// Refreshed when the style changes (coalesced), when the Mac locks (lock-picture screens),
    /// on screen and Space changes, and every 15 minutes for a style that follows the time of
    /// day. Never rendered while the display sleeps; one render each time (≈ a few hundred ms
    /// of work, off the main thread), none at all when the still on file is still right.
    /// Stopping the wallpaper, or turning it off on a display, puts the user's own picture back.
    func setLockScreen(_ on: Bool) {
        update { $0.lockScreen = on }
    }

    /// Bring the desktop pictures in line with the wallpaper, now or after `delay` (coalescing
    /// bursts: a later call replaces a pending one).
    func syncLockPicture(_ reason: String, after delay: TimeInterval = 0) {
        guard Self.lockPictureAllowed, model != nil else { return }
        lockWork?.cancel()
        lockWork = nil
        guard delay > 0 else { lockPictureNow(reason); return }
        let w = DispatchWorkItem { [weak self] in
            self?.lockWork = nil
            self?.lockPictureNow(reason)
        }
        lockWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// The displays the live wallpaper's windows cover now.
    private func coveredKeys() -> Set<String> {
        guard settings.enabled, running, currentPreset != nil else { return [] }
        return Set(hosts.values.compactMap(\.key))
    }

    private var stillPhase: DesktopStills.Phase { running && power.state.screenLocked ? .locked : .awake }

    /// The connected screens as DesktopStills sees them.
    private func stillScreens(_ pic: LockScreenPicture) -> [DesktopStills.Screen] {
        let covered = coveredKeys()
        return pic.desktop.screens().map { s in
            let shown = pic.desktop.picture(for: s.key)
            return DesktopStills.Screen(key: s.key, covered: covered.contains(s.key), lockPicture: lockOn(s.key),
                                        shown: shown, shownIsOurs: shown.map { pic.isOurs($0.url) } ?? false)
        }
    }

    /// One line per display per change: covered?, lock picture?, original on record?, and what happened.
    private func logStill(_ s: DesktopStills.Screen, phase: DesktopStills.Phase, recorded: Bool, newRecord: Bool,
                          _ outcome: String, always: Bool = false) {
        let line = "desktop still \(s.key.prefix(8)): covered=\(s.covered ? "yes" : "no")"
            + " lockPicture=\(s.lockPicture ? "on" : "off") phase=\(phase.rawValue)"
            + " original=\(newRecord ? "recorded now" : recorded ? "on record" : "none") → \(outcome)"
        guard always || lastStillLog[s.key] != line else { return }
        lastStillLog[s.key] = line
        log(line)
    }

    private func lockPictureNow(_ reason: String) {
        guard let model else { return }
        let pic = lockPicture
        let s = power.state
        // Low Power Mode: still one frame at each lock and change, but no clock-driven refreshes.
        if reason == "timer", s.lowPowerMode { return }
        let phase = stillPhase
        let screens = stillScreens(pic)
        var saved = settings.savedDesktopPictures
        let actions = DesktopStills.plan(screens, saved: saved, phase: phase)
        let before = saved
        if actions.contains(where: { if case .restore = $0 { return true }; return false }) { lockGeneration += 1 }
        // Records and restores (records stay: another Space may still show our still).
        var (stillKeys, outcomes) = pic.apply(actions, saved: &saved)
        if saved != settings.savedDesktopPictures { update { $0.savedDesktopPictures = saved } }
        // Only files no Space can still show go (LockScreenPicture.collectGarbage).
        let files = DesktopStills.files(saved)
        let gone = pic.collectGarbage(keep: files.keep.union(screens.map(\.key)), drop: files.drop,
                                      shown: Set(screens.compactMap { $0.shown?.url }))
        if !gone.isEmpty { log("desktop stills: deleted \(gone.count) old file(s)") }
        let byKey = Dictionary(screens.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // The records aren't on disk: replaced now, the user's own picture couldn't come back after
        // a crash. Those screens keep it until a save goes through.
        if settingsUnsaved, let url = settingsURL { settingsUnsaved = !settings.save(to: url) }
        if settingsUnsaved {
            for k in stillKeys where byKey[k]?.shownIsOurs != true { outcomes[k] = "own picture (couldn't save it on record)" }
            stillKeys.removeAll { outcomes[$0] != nil }
        }
        let records = Dictionary(screens.map { ($0.key, DesktopStills.recordKey($0, saved: saved)) }, uniquingKeysWith: { a, _ in a })
        func recorded(_ k: String) -> (Bool, Bool) {
            guard let r = records[k] ?? nil else { return (false, false) }
            return (true, before[r] == nil)
        }
        for s in screens where !stillKeys.contains(s.key) {
            let (r, n) = recorded(s.key)
            logStill(s, phase: phase, recorded: r, newRecord: n, outcomes[s.key] ?? "own picture")
        }
        let preset = currentPreset
        guard !stillKeys.isEmpty, let preset else {
            lockTimer?.invalidate()
            lockTimer = nil
            if before != saved || !outcomes.isEmpty {
                log("desktop stills (\(reason)): none wanted")
            }
            return
        }
        // Each screen's still is of its own display's style.
        let library = model.library, store = model.store, settingsNow = settings
        let live = SignalService.shared.live
        // A spanned display's still is its part of the span (the same cut as its wallpaper).
        let plans = spanPlans
        // A colour or a picture (Settings › Displays) is its own still.
        let displayStills: [String: (preset: Preset, source: SourceSpec)] = Dictionary(
            stillKeys.compactMap { k in self.displayStill(k).map { (k, $0) } }, uniquingKeysWith: { a, _ in a })
        let styleOf: (String) -> Preset = { key in
            if let st = displayStills[key] { return st.preset }
            if let p = plans[key] { return SpanHosting.style(p, in: library, fallback: preset) }
            return WallpaperPick.preset(display: key, settingsNow, library, live: live) ?? preset
        }
        let sourceOf: (String) -> SourceSpec = { displayStills[$0]?.source ?? library.source }
        scheduleLockTimer(stillKeys.map(styleOf) + [preset])
        // The still on file is reused when the display's style, source, span cut and location are
        // unchanged (Space switches, unlocking, a setting that doesn't change the picture); the
        // clock (timer) and the lock draw a fresh one.
        let fresh = reason == "timer" || reason == "lock"
        var toRender: [LockScreenPicture.Screen] = []
        var styles: [String: Preset] = [:]
        var from: [String: StillSource] = [:]
        var slots: [String: URL] = [:]
        let pixelScreens = Dictionary(pic.desktop.screens().map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for key in stillKeys {
            guard let screen = byKey[key], let px = pixelScreens[key] else { continue }
            let style = styleOf(key)
            let src = StillSource(preset: style, source: sourceOf(key), span: plans[key]?.slice,
                                  lat: library.locationLat, lon: library.locationLon)
            let (r, n) = recorded(key)
            let record = (records[key] ?? nil) ?? key      // whose files it goes into
            if !fresh, let last = lastStills[record], last.from == src, let url = URL(string: last.picture.url),
               FileManager.default.fileExists(atPath: url.path) {
                if screen.shown?.url == last.picture.url {
                    logStill(screen, phase: phase, recorded: r, newRecord: n, "still kept (\(style.name))")
                    continue
                }
                if (try? pic.desktop.setPicture(last.picture, for: key)) != nil {
                    logStill(screen, phase: phase, recorded: r, newRecord: n, "still set (\(style.name), on file, \(reason))", always: true)
                    continue
                }
            }
            toRender.append(px)
            // Its other file: not the one on screen, nor (if it can) the one it showed last.
            let slot = pic.slot(for: record, avoiding: [screen.shown?.url, lastStills[record]?.picture.url])
            slots[key] = slot
            // Rewriting the file the cache points at: the cache no longer says what's in it.
            if let last = lastStills[record], URL(string: last.picture.url)?.lastPathComponent == slot.lastPathComponent {
                lastStills[record] = nil
            }
            styles[key] = style
            from[key] = src
        }
        guard !toRender.isEmpty else { return }
        if running, s.displayAsleep || s.systemAsleep { log("desktop stills: render skipped (\(reason)) — display asleep"); return }
        lockGeneration += 1
        let gen = lockGeneration
        let time = Float(MetalRenderer.wallPhase(Date().timeIntervalSince1970))   // the shared wall-clock frame
        let t0 = CACurrentMediaTime()
        let screensToRender = toRender
        lockQueue.async { [weak self] in
            let prepared = autoreleasepool {
                pic.prepare(screens: screensToRender, style: { (styles[$0.key]?.id.uuidString ?? "") + (plans[$0.key].map { "/span \($0.slice.rect)" } ?? "")
                                + (displayStills[$0.key].map { "/source \(String(describing: $0.source))" } ?? "") },
                            slot: { slots[$0.key] ?? pic.slots(for: $0.key)[0] }) { screen in
                    var lib = library
                    lib.source = sourceOf(screen.key)
                    return Exporter.renderImage(preset: styles[screen.key] ?? preset, library: lib, store: store,
                                         width: screen.pixelWidth, height: screen.pixelHeight, time: time,
                                         span: plans[screen.key]?.slice)
                }
            }
            DispatchQueue.main.async {
                guard let self, gen == self.lockGeneration, self.settings.enabled else { return }
                // Only displays that still want one (the wallpaper may have gone off on one, or the
                // Mac locked meanwhile), and still show what was planned for: another Space, or a
                // picture just picked, is planned for first (its own picture on record).
                let phase = self.stillPhase
                var wanted = Set<String>(), changed = false
                for s in self.stillScreens(pic) where DesktopStills.wantsStill(s, phase: phase) {
                    guard let planned = byKey[s.key] else { continue }
                    let same = s.shown.flatMap { now in planned.shown.map(now.isSame) } ?? (s.shown == planned.shown)
                    if same { wanted.insert(s.key) } else { changed = true }
                }
                if changed, self.lockWork == nil { self.syncLockPicture("changed", after: 1) }
                let keep = prepared.compactMap { p -> LockScreenPicture.Prepared? in
                    let keys = p.screens.filter(wanted.contains)
                    return keys.isEmpty ? nil : .init(url: p.url, screens: keys)
                }
                let done = Set(pic.set(keep))
                let ms = (CACurrentMediaTime() - t0) * 1000
                for p in keep {
                    let picture = LockScreenPicture.picture(p.url)
                    for key in p.screens {
                        guard let screen = byKey[key] else { continue }
                        let ok = done.contains(key), record = records[key] ?? nil
                        if ok, let src = from[key] { self.lastStills[record ?? key] = (src, picture) }
                        self.logStill(screen, phase: phase, recorded: record != nil, newRecord: false,
                                      ok ? String(format: "still set (%@, %@, rendered in %.0f ms)", styles[key]?.name ?? "?", reason, ms)
                                         : "still NOT set (macOS refused)", always: true)
                    }
                }
            }
        }
    }

    /// Quitting: screens whose lock-screen picture is on keep the still; every other screen gets
    /// its own picture back now (synchronously — the app is about to exit).
    func stillsAtQuit() {
        guard Self.lockPictureAllowed, model != nil else { return }
        lockWork?.cancel()
        lockWork = nil
        lockTimer?.invalidate()
        lockTimer = nil
        lockGeneration += 1     // a render still in flight is dropped
        let pic = lockPicture
        let screens = stillScreens(pic)
        var saved = settings.savedDesktopPictures
        let before = saved
        let actions = DesktopStills.plan(screens, saved: saved, phase: .quitting)
            .filter { if case .still = $0 { return false }; return true }    // no rendering on the way out
        let (_, outcomes) = pic.apply(actions, saved: &saved)   // records kept, files kept: other Spaces
        if saved != settings.savedDesktopPictures { update { $0.savedDesktopPictures = saved } }
        for s in screens {
            let kept = DesktopStills.wantsStill(s, phase: .quitting)
            let record = DesktopStills.recordKey(s, saved: saved)
            logStill(s, phase: .quitting, recorded: record != nil, newRecord: record.map { before[$0] == nil } ?? false,
                     outcomes[s.key] ?? (kept ? "still kept (lock screen picture)" : "own picture"), always: true)
        }
    }

    /// Every 15 minutes while a screen's style follows the time of day (a clock, the live
    /// weather, the real sun); no timer otherwise.
    private func scheduleLockTimer(_ presets: [Preset]) {
        guard presets.contains(where: WallpaperPacing.changesWithTimeOfDay) else {
            lockTimer?.invalidate()
            lockTimer = nil
            return
        }
        guard lockTimer == nil else { return }
        let t = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
            guard let self, !self.power.state.screenLocked else { return }   // the lock already drew it
            self.syncLockPicture("timer")
        }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        lockTimer = t
    }
}
