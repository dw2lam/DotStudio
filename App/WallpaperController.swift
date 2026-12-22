//  WallpaperController.swift — "Use as Wallpaper": a live, animated desktop wallpaper.
//
//  One borderless window per display at the desktop window level — above the system
//  wallpaper, below Finder's desktop icons — on every Space, invisible to clicks,
//  Mission Control and the window cycle. Each hosts a CAMetalLayer that the shared
//  MetalRenderer draws the chosen style into, at reduced resolution.
//
//  Frames are paced by each display's own display link (macOS 14 NSView.displayLink)
//  at an exact divisor of that display's refresh rate, so every frame is held for the
//  same number of refreshes — smooth at 30. Clocks idle on a one-shot timer aligned to
//  the second and only switch the display link on while a figure is changing. When no
//  display can show a frame (covered, locked, asleep, screensaver, user pause) every
//  link and timer is parked and the process does no work at all; the last
//  frame stays on screen, so resuming never flashes or rebuilds anything.
//
//  Displays: each display can play a style of its own (WallpaperSettings.displayStyles, or —
//  following the screensaver — the screensaver's style for that display; WallpaperPick). Pacing,
//  resolution, music and the lock-screen picture are worked out per display from its style.
//  With Settings › Displays › Customise each display (Shared/DisplaySetup.swift) a display can
//  also have the wallpaper off, its own frame rate limit, quality, music and lock-screen picture
//  (displayOverrides); "Same on every display" is exactly the shared settings.
//
//  Threads: this controller, the windows and the policy live on the main thread. All
//  per-frame work — display links, uniforms, encoding, drawables, media decode and
//  upload — runs on WallpaperRenderLoop's own thread (user-initiated while animating,
//  utility for clock ticks and idle). The main thread hands it immutable snapshots and
//  never waits on it.

import AppKit
import Combine
import QuartzCore
import SwiftUI

/// A desktop-level window that never takes focus or clicks.
final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class WallpaperController: ObservableObject {
    static let shared = WallpaperController()

    @Published private(set) var settings: WallpaperSettings = WallpaperSettings()
    /// Paused from the menu bar (not persisted: a relaunch always resumes).
    @Published private(set) var userPaused = false
    /// Why it isn't animating normally right now, for the menu bar ("Paused — screen locked").
    @Published private(set) var statusText: String?

    /// The wallpaper is on and its style still exists.
    var isActive: Bool { settings.enabled && currentPreset != nil }
    /// The style on the desktop (every display without one of its own): the chosen one, or —
    /// while matching the screensaver — exactly what the screensaver would show now (rotation
    /// slot, night style).
    var currentPreset: Preset? {
        guard let lib = model?.library else { return nil }
        return WallpaperPick.shared(settings, lib, live: SignalService.shared.live)
    }

    /// The style one display shows (its own, or the shared one). A display drawing part of a span
    /// plays the group's style (else the shared pick) — never a pin of its own.
    private func preset(for h: WallpaperHost, now: Date = Date()) -> Preset? {
        preset(forKey: h.key, now: now)
    }

    private func preset(forKey key: String?, now: Date = Date()) -> Preset? {
        guard let lib = model?.library else { return nil }
        if let key, let plan = spanPlans[key] {
            guard let shared = WallpaperPick.shared(settings, lib, now: now, live: SignalService.shared.live) else { return nil }
            return SpanHosting.style(plan, in: lib, fallback: shared)
        }
        return WallpaperPick.preset(display: key, settings, lib, now: now, live: SignalService.shared.live)
    }

    // MARK: Spanning (#5)

    /// Each spanned display's part (display key → plan), for the displays connected now
    /// (SpanHosting.plan: re-keyed, solved; a missing member spans what's left).
    private(set) var spanPlans: [String: SpanHostPlan] = [:]
    /// The arrangement editor's unsaved group: drawn on the real displays in place of the saved one.
    private(set) var editingSpan: SpanGroup?
    /// What the plans were solved from (re-solved only when it changes).
    private var spanInput: (displays: [SpanDisplay], spans: [SpanGroup], editing: SpanGroup?)?

    /// The arrangement editor's live preview: the real displays follow `group` (nil: the saved one).
    func previewSpan(_ group: SpanGroup?) {
        guard group != editingSpan else { return }
        editingSpan = group
        guard running else { return }
        if resolveSpans() { spansChanged() }
    }

    /// Re-solve the spans when the displays or the groups changed; hand each host its part.
    /// Returns whether any display's part changed.
    @discardableResult
    private func resolveSpans() -> Bool {
        guard let lib = model?.library else { return false }
        let displays = SpanDisplay.current()
        let spans = lib.displaySetup(for: displays.map(\.key))?.spans ?? []
        if let i = spanInput, i.displays == displays, i.spans == spans, i.editing == editingSpan { return false }
        spanInput = (displays, spans, editingSpan)
        let next = SpanHosting.plan(lib, displays: displays, editing: editingSpan)
        pushSpans(next)
        guard next != spanPlans else { return false }
        let groups = Set(next.values.map(\.groupID)).count
        log("span: \(next.count) display(s) in \(groups) group(s)"
            + next.keys.sorted().map { " \($0.prefix(8))=\(next[$0]!.slice.rect)" }.joined())
        spanPlans = next
        return true
    }

    /// Hand the render thread each host's part (by display ID).
    private func pushSpans(_ plans: [String: SpanHostPlan]) {
        var slices: [CGDirectDisplayID: SpanSlice] = [:]
        for h in hosts.values { if let k = h.key, let p = plans[k] { slices[h.displayID] = p.slice } }
        renderLoop?.setSpans(slices)
    }

    /// The spans changed: styles, music and a fresh frame on every display.
    private func spansChanged() {
        applied = nil
        applyStyle()
        updateMusicOverlays(animated: true)
        reevaluate(forceDraw: true)
        syncLockPicture("span", after: 1)
    }

    /// One display's own settings as the current setup plays them (Settings › Displays): empty
    /// in Same on all, for a display in the picture or without settings of its own, and before a
    /// setup exists.
    func displayOverrides(_ key: String?) -> DisplayOverrides {
        guard let key, let lib = model?.library, lib.displaySetups?.isEmpty == false else { return DisplayOverrides() }
        return lib.effectiveOverrides(display: key, connected: DisplayIdentity.connectedKeys())
    }

    /// The wallpaper plays on this display (Settings › Displays can turn it off on one).
    private func wallpaperOn(_ key: String?) -> Bool { displayOverrides(key).wallpaperOn ?? true }

    /// A display whose wallpaper is a solid colour or a still picture (Settings › Displays,
    /// Library.wallpaperContent): the style and source it draws (DisplayStill — one frame, then
    /// held: WallpaperPacing `.still`); nil = a style (the usual pick), or a span covers it.
    private func displayStill(_ key: String?) -> (preset: Preset, source: SourceSpec)? {
        guard let key, spanPlans[key] == nil, let model, model.library.displaySetups?.isEmpty == false else { return nil }
        let c = model.library.wallpaperContent(display: key, connected: DisplayIdentity.connectedKeys())
        return DisplayStill.play(c, store: model.store)
    }

    /// This display's render quality: its own, else Live Wallpaper › Quality.
    private func quality(_ key: String?) -> WallpaperSettings.Quality {
        displayOverrides(key).quality.flatMap(WallpaperSettings.Quality.init) ?? settings.quality
    }

    /// This display's lock-screen picture: its own switch, else the shared one.
    private func lockOn(_ key: String?) -> Bool { displayOverrides(key).lockPicture ?? settings.lockScreen }

    /// What the per-display overrides last decided (a library change re-applies only on a change).
    private struct PerDisplay: Equatable {
        var off: Set<String> = []
        var quality: [String: String] = [:]
        var other: [String: DisplayOverrides] = [:]
    }
    private var perDisplay = PerDisplay()

    private func currentPerDisplay() -> PerDisplay {
        var p = PerDisplay()
        for key in DisplayIdentity.connectedKeys() {
            let o = displayOverrides(key)
            if o.wallpaperOn == false { p.off.insert(key) }
            if let q = o.quality { p.quality[key] = q }
            var rest = o
            rest.screensaverStyle = nil; rest.wallpaperStyle = nil; rest.wallpaperOn = nil; rest.quality = nil
            if !rest.isEmpty { p.other[key] = rest }
        }
        return p
    }

    // Music: the shared feed (MusicFeedHub), followed only while something on the desktop
    // depends on it and someone can see it. Overlays tick on the main thread at 1 Hz on
    // their own; the Metal pacing never has to speed up for them (except while the Album
    // Art backdrop moves behind Full Screen music).
    private var musicToken: MusicFeedHub.Token?
    private var musicSubscribing = false
    private var musicSnapshot = MusicSnapshot.empty
    private var musicVisible = false
    /// What MusicPresentation last said for each display (its renderer's backdrop follows it),
    /// and for a display without a host yet (the render loop's fallback).
    private var presentations: [CGDirectDisplayID: MusicPresentation] = [:]
    private var fallbackBackdrop = MusicBackdrop.none
    /// Each display's part of music's backdrop picture last handed to the render thread.
    private var appliedMusicSpans: [CGDirectDisplayID: SpanSlice] = [:]
    /// The music display drawing its own backdrop inside a span group (MetalRenderer.musicUnspanned).
    private var appliedMusicUnspanned: Set<CGDirectDisplayID> = []
    /// Re-evaluates the followed lineup at rotation slot boundaries (and each minute for the
    /// night schedule) while matching the screensaver.
    private var slotTimer: Timer?

    private weak var model: AppModel?
    private var settingsURL: URL?
    /// The last save of `settings` didn't reach the disk (lockPictureNow tries again).
    private var settingsUnsaved = false
    private var hosts: [CGDirectDisplayID: WallpaperHost] = [:]
    private let power = WallpaperPowerMonitor()
    private var observers: [NSObjectProtocol] = []
    /// Space switches (NSWorkspace's own notification center), observed for the app's lifetime.
    private var spaceObserver: NSObjectProtocol?
    /// A wallpaper session is up: the power monitor, the screen/occlusion observers and the
    /// slot timer belong to it. Tracked apart from `hosts`, which can be empty while running
    /// (no GPU for a display yet, every surface failed) — tearDown must still end the session.
    private var running = false
    private var librarySub: AnyCancellable?
    private var rosterSub: AnyCancellable?
    /// What the render loop was last handed: the shared style and each display's.
    private struct Applied {
        var fallback: Preset
        var styles: [CGDirectDisplayID: Preset]
        var source: SourceSpec
        /// Displays with a source of their own (a colour, a picture: displayStill).
        var sources: [CGDirectDisplayID: SourceSpec] = [:]
        var location: (lat: Double, lon: Double)?

        func source(_ id: CGDirectDisplayID) -> SourceSpec { sources[id] ?? source }
    }
    private var applied: Applied?
    /// Each display's pacing profile (its style's, continuous behind the Album Art backdrop).
    private var profiles: [CGDirectDisplayID: WallpaperPacing.Profile] = [:]
    private var openMainWindowAction: (() -> Void)?
    private var nextToken: UInt64 = 0
    private var lastLoggedState = ""
    /// Per display, the multiplier on Quality's pixels per point its drawable is sized with
    /// (WallpaperBudget.renderScale; reevaluate resizes them when it changes). Missing = 1.
    private var renderScales: [CGDirectDisplayID: CGFloat] = [:]
    /// Per display, what its style asks of its resolution (RenderScale.Style: a soft scene's hint,
    /// the pixel cap). Missing = native.
    private var renderStyles: [CGDirectDisplayID: RenderScale.Style] = [:]

    /// The render thread, started the first time a wallpaper turns on, then kept
    /// (an idle run loop costs nothing).
    private var renderLoop: WallpaperRenderLoop?

    /// DEV: treat every display as visible, to measure render cost on a desktop that is
    /// covered by windows (DOTSTUDIO_WALLPAPER_IGNORE_OCCLUSION=1).
    private let ignoreOcclusion = ProcessInfo.processInfo.environment["DOTSTUDIO_WALLPAPER_IGNORE_OCCLUSION"] == "1"

    // MARK: Lifecycle

    /// Called once at launch, before the app finishes launching.
    func attach(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        let url = model.store.baseDir.appendingPathComponent("wallpaper.json")
        settings = WallpaperSettings.load(from: url)
        // A damaged file that couldn't be copied is left alone: nothing is saved this session, so
        // no desktop picture is replaced either (lockPictureNow).
        if WallpaperSettings.keepIfUnread(url) { settingsURL = url } else { settingsUnsaved = true }
        librarySub = model.$library
            .receive(on: DispatchQueue.main)        // $library fires in willSet; read it after
            .sink { [weak self] _ in self?.libraryChanged() }
        rosterSub = DisplayRoster.shared.$displays
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.reconcilePins($0)
                // The wallpaper off, a display with a still on record plugged back in: its own back.
                if let self, !self.settings.enabled, !self.settings.savedDesktopPictures.isEmpty {
                    self.syncLockPicture("displays", after: 1)
                }
            }
        // Desktop pictures are per Space, and only the active Space's can be read or set. On every
        // switch (after it settles): a covered display gets its menu-bar still there too (the
        // file on hand — no render); a Space still showing our still where none is wanted (the
        // wallpaper stopped, off on that display, after a quit) gets its own picture back — also
        // while the wallpaper is off.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncLockPicture("space", after: Self.coverGrace)
        }
        // The gallery (tiles, Wallpaper card, editor) talks to WallpaperSlot; plug in.
        if DemoHooks.wallpaperStub == nil {
            WallpaperSlot.shared.connect(.init(
                styleID: { [weak self] in self?.isActive == true ? self?.currentPreset?.id : nil },
                set: { [weak self] in self?.use($0) },
                stop: { [weak self] in self?.stop() },
                changes: objectWillChange.map { _ in }.eraseToAnyPublisher(),
                pins: { [weak self] in self?.settings.displayStyles ?? [:] },
                setPin: { [weak self] key, pin in self?.setDisplayStyle(pin, display: key) },
                clearPins: { [weak self] in self?.clearDisplayStyles() },
                forget: { [weak self] id in self?.forgetDisplayStyles(of: id) },
                follows: { [weak self] in self?.settings.followsScreensaver ?? false }))
        }
    }

    /// The style wallpaper.json picks (nil: none, or no wallpaper.json yet). For migrations.
    static func pickedPresetID(storeDir: URL) -> UUID? {
        let url = storeDir.appendingPathComponent("wallpaper.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return WallpaperSettings.load(from: url).presetID
    }

    /// The styles wallpaper.json gives displays of their own. For migrations.
    static func pinnedPresetIDs(storeDir: URL) -> [UUID] {
        let url = storeDir.appendingPathComponent("wallpaper.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return WallpaperSettings.load(from: url).displayStyles.values.map(\.presetID)
    }

    /// 1.4.2 retirement (DefaultPresets.retireUntouched, run by AppModel.migrate before `attach`):
    /// a wallpaper showing a removed style moves to its replacement. Rewrites wallpaper.json in
    /// `storeDir` only when its pick was removed; returns that move.
    @discardableResult
    static func followRetirement(storeDir: URL, _ replacements: [UUID: UUID?]) -> (old: UUID, new: UUID?)? {
        let url = storeDir.appendingPathComponent("wallpaper.json")
        guard !replacements.isEmpty, FileManager.default.fileExists(atPath: url.path) else { return nil }
        var s = WallpaperSettings.load(from: url)
        let before = s
        // A display's own style moves too (no replacement: that display plays the shared pick).
        for (key, pin) in s.displayStyles {
            guard let new = replacements[pin.presetID] else { continue }
            if let new { s.displayStyles[key]?.presetID = new } else { s.displayStyles[key] = nil }
        }
        var move: (old: UUID, new: UUID?)?
        if let old = s.presetID, let new = replacements[old] {
            s.presetID = new
            move = (old, new)
        }
        if s != before { s.save(to: url) }
        return move
    }

    /// Bring back the wallpaper the user left on (applicationDidFinishLaunching).
    func restore() {
        applyDevOverrides()
        syncLibraryTimeBase()
        if settings.enabled { start() }
        // A lock-screen picture left set (or left to restore) by the last run.
        syncLockPicture("launch", after: 3)
    }

    /// The SwiftUI hook that opens the main window (captured from a view's environment).
    func registerOpenMainWindow(_ action: @escaping () -> Void) {
        openMainWindowAction = action
    }

    // MARK: Public actions

    /// Show one chosen style (stops matching the screensaver).
    func use(_ presetID: UUID) {
        update { $0.enabled = true; $0.presetID = presetID; $0.followsScreensaver = false }
        userPaused = false
        start()
    }

    /// "Match Screensaver": the wallpaper shows what the screensaver would show right now
    /// (Playback.effectivePreset), re-evaluated at rotation
    /// slot boundaries with the rotation's crossfade, on the shared wall-clock time base —
    /// and `Library.syncTimeBase` is set so the screensaver uses that time base too, starting
    /// on exactly the frame the desktop shows. Off: back to `presetID` (adopting the style on
    /// screen when none was ever picked), per-instance time. Turns the wallpaper on when
    /// switching on.
    func setFollowsScreensaver(_ on: Bool) {
        let keep = on ? nil : styleToKeep()
        update {
            $0.followsScreensaver = on
            if on { $0.enabled = true }
            if let keep { $0.presetID = keep }
        }
        if on {
            userPaused = false
            start()
        }
    }

    var followsScreensaver: Bool { settings.followsScreensaver }

    // MARK: Per display

    /// Give one display a style of its own (nil: back to the shared pick). Picking one starts
    /// the wallpaper when it's off (the other displays play the shared pick — the last one, or
    /// the screensaver's style) and, like any wallpaper pick, stops following the screensaver.
    func setDisplayStyle(_ pin: DisplayPin?, display key: String) {
        let fallback = model?.library.activeID ?? pin?.presetID
        if let pin, settings.followsScreensaver, let lib = model?.library {
            // Leaving sync this way changes nothing else on screen (WallpaperPick.leavingSync).
            let next = WallpaperPick.leavingSync(settings, lib, live: SignalService.shared.live, pin: pin, display: key)
            update { $0 = next; $0.enabled = true }
            userPaused = false
            start()
            return
        }
        update {
            $0.displayStyles[key] = pin
            guard let pin else { return }
            if !$0.enabled {
                $0.enabled = true
                if $0.presetID.flatMap({ id in self.model?.preset(id) }) == nil { $0.presetID = fallback ?? pin.presetID }
            }
        }
        if pin != nil {
            userPaused = false
            start()
        }
    }

    /// Take a choice decided elsewhere — LibraryOps (an assistant's set_wallpaper, delete_style)
    /// or a deleted style (WallpaperChoice.styleDeleted) — as use / stop / setFollowsScreensaver
    /// / setDisplayStyle would leave it: off tears down; anything picked un-pauses and starts;
    /// only taking display pins away changes the settings alone.
    func adopt(_ c: WallpaperChoice) {
        let old = settings.choice
        guard c != old else { return }
        update { $0.choice = c }
        if !c.enabled {
            if old.enabled { stop() }
        } else if !c.onlyUnpins(from: old) {
            userPaused = false
            start()
        }
    }

    /// Every display plays the shared pick again.
    func clearDisplayStyles() {
        update { $0.displayStyles = [:] }
    }

    /// A deleted style's pins go (those displays play the shared pick).
    func forgetDisplayStyles(of id: UUID) {
        guard let lib = model?.library else { return }
        let next = WallpaperPick.pruned(settings, lib)
        if next != settings { update { $0 = next } }
    }

    /// The connected displays changed (DisplayRoster): a display that came back under a new UUID
    /// adopts its pin, and old unplugged displays' pins are capped (DisplayPins.reconcile).
    private func reconcilePins(_ displays: [DisplayInfo]) {
        guard let next = DisplayPins.reconcile(settings.displayStyles, connected: displays.map { ($0.key, $0.name) })
        else { return }
        update { $0.displayStyles = next }
    }

    /// Leaving Match Screensaver: keep the chosen style if it still exists, else the style
    /// the desktop shows now (when it's a library style), else the active one.
    private func styleToKeep() -> UUID? {
        guard let lib = model?.library else { return nil }
        func exists(_ id: UUID?) -> UUID? { id.flatMap { id in lib.presets.contains { $0.id == id } ? id : nil } }
        if exists(settings.presetID) != nil { return nil }
        return exists(applied?.fallback.id) ?? exists(lib.activeID) ?? lib.presets.first?.id
    }

    /// `Library.syncTimeBase` mirrors "a wallpaper is matching the screensaver": the saver uses
    /// the wall-clock time base exactly while one is (so a lone saver keeps per-instance time).
    private func syncLibraryTimeBase() {
        guard let model else { return }
        let want: Bool? = (settings.enabled && settings.followsScreensaver) ? true : nil
        guard model.library.syncTimeBase != want else { return }
        model.library.syncTimeBase = want
        model.save()
    }

    func stop() {
        update { $0.enabled = false }
        userPaused = false
        tearDown()
    }

    func setEnabled(_ on: Bool) {
        if on, settings.followsScreensaver {
            update { $0.enabled = true }
            userPaused = false
            start()
        } else if on {
            let id = settings.presetID.flatMap { id in model?.preset(id)?.id }
                ?? model?.library.activeID ?? model?.library.presets.first?.id
            if let id { use(id) }
        } else {
            stop()
        }
    }

    func togglePause() {
        userPaused.toggle()
        log("user \(userPaused ? "paused" : "resumed")")
        reevaluate()
    }

    func update(_ change: (inout WallpaperSettings) -> Void) {
        var s = settings
        change(&s)
        guard s != settings else { return }
        let old = settings
        settings = s
        if let url = settingsURL { settingsUnsaved = !s.save(to: url) }
        syncLibraryTimeBase()
        if s.lockScreen != old.lockScreen || s.enabled != old.enabled || s.presetID != old.presetID
            || s.followsScreensaver != old.followsScreensaver || s.displayStyles != old.displayStyles {
            syncLockPicture("settings", after: s.lockScreen != old.lockScreen || !s.enabled ? 0 : 1)
        }
        guard s.enabled, !hosts.isEmpty else { return }
        power.samplesActivity = s.adaptsFrameRate     // Dynamic / Reactive need load and input readings
        if s.followsScreensaver != old.followsScreensaver {
            applyTimeBase()
            scheduleSlotTimer()
        }
        if s.presetID != old.presetID || s.followsScreensaver != old.followsScreensaver
            || s.displayStyles != old.displayStyles { applyStyle() }
        if s.quality != old.quality {
            hosts.values.forEach { configure($0) }
            reevaluate(forceDraw: true)
        } else {
            reevaluate()
        }
    }

    /// Open (or bring forward) the main DotStudio window.
    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let win = mainWindows.first {
            win.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
    }

    private var mainWindows: [NSWindow] {
        NSApp.windows.filter { w in
            !(w is WallpaperWindow) && w.styleMask.contains(.titled)
                && !(w.identifier?.rawValue.contains("Settings") ?? false)
        }
    }

    /// Quit-time cleanup: each screen's own desktop picture back (unless its lock-screen picture
    /// keeps the still), then drop the windows so the desktop picture shows immediately.
    func shutdown() {
        stillsAtQuit()
        tearDown()
    }

    // MARK: Start / stop

    private func start() {
        guard let model, settings.enabled, currentPreset != nil else { tearDown(); return }
        if !running {
            running = true
            power.onChange = { [weak self] state in
                guard let self else { return }
                // (load and input change every few seconds under Dynamic / Reactive: the state
                // line in reevaluate logs what they do to the frame rate)
                var quiet = state; quiet.load = .quiet; quiet.userActive = false
                if quiet != self.lastLoggedPower { self.lastLoggedPower = quiet; self.log("power \(state)") }
                let locking = state.screenLocked && !self.wasLocked
                let unlocking = !state.screenLocked && self.wasLocked
                self.wasLocked = state.screenLocked
                self.reevaluate()
                // Locked: screens without a lock-screen picture get their own back; unlocked: the
                // menu-bar stills return (the files on hand — no render).
                if locking { self.syncLockPicture("lock") }
                if unlocking { self.syncLockPicture("unlock") }
            }
            power.start()
            power.samplesActivity = settings.adaptsFrameRate
            wasLocked = power.state.screenLocked
            observe()
            log("start style=\(currentPreset?.name ?? "?") fps=\(settings.frameRate.rawValue) quality=\(settings.quality.rawValue)")
        }
        rebuildHosts(store: model.store)
        applyTimeBase()
        // Hand the render thread the current music before the first frame (Now Playing, and
        // Full Screen music's backdrop — already in, not easing in, on a fresh desktop).
        let snap = MusicFeedHub.shared.snapshot(store: model.store)
        musicSnapshot = snap
        renderLoop?.setMusic(snap, lingerMinutes: model.library.musicSettings.linger)
        musicVisible = snap.isVisible(settings: model.library.musicSettings)
        presentations = [:]
        updateMusicOverlays(animated: false)
        applyStyle()
        scheduleSlotTimer()
        reevaluate(forceDraw: true)
    }

    private func tearDown() {
        guard running || !hosts.isEmpty else { return }
        running = false
        log("stop")
        renderLoop?.removeAll()
        for h in hosts.values { h.close() }
        hosts.removeAll(); hiddenSince.removeAll()
        applied = nil
        spanPlans = [:]
        spanInput = nil
        profiles.removeAll()
        renderScales.removeAll()
        renderStyles.removeAll()
        musicToken = nil
        musicSnapshot = .empty
        presentations.removeAll()
        fallbackBackdrop = .none
        appliedMusicSpans = [:]                // (the render loop dropped them: re-send on start)
        appliedMusicUnspanned = []
        slotTimer?.invalidate()
        slotTimer = nil
        power.stop()
        power.onChange = nil
        for o in observers {
            NotificationCenter.default.removeObserver(o)
        }
        observers.removeAll()
        statusText = nil
        CATransaction.flush()
    }

    private func observe() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            // Only while a wallpaper is meant to be up: a change must never bring one back.
            guard let self, self.running, self.settings.enabled, let model = self.model else { return }
            self.log("screens changed (\(NSScreen.screens.count))")
            self.rebuildHosts(store: model.store)
            self.applyStyle()
            self.reevaluate(forceDraw: true)
            self.syncLockPicture("screens", after: 1)
        })
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                        object: nil, queue: .main) { [weak self] note in
            guard let self, let win = note.object as? WallpaperWindow else { return }
            if let h = self.hosts.values.first(where: { $0.window === win }) {
                let visible = win.occlusionState.contains(.visible)
                self.log("display \(h.displayID) occlusion visible=\(visible)")
                if visible {
                    self.hiddenSince[h.displayID] = nil
                    if h.showsLyrics { self.updateMusicOverlays(animated: false) }
                } else if self.hiddenSince[h.displayID] == nil {
                    // Switching Spaces reports the desktop hidden for 0.1–1 s; keep drawing
                    // through that and only pause once it has stayed covered.
                    self.hiddenSince[h.displayID] = Date()
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.coverGrace + 0.05) { [weak self] in
                        self?.reevaluate()
                    }
                }
            }
            self.reevaluate()
        })
    }

    private func makeRenderLoop(store: SharedStore) -> WallpaperRenderLoop {
        if let renderLoop { return renderLoop }
        let loop = WallpaperRenderLoop(store: store)
        loop.onFirstFrame = { [weak self] id, token in
            guard let h = self?.hosts[id], h.token == token else { return }
            h.fadeIn()
        }
        loop.onSurfaceFailed = { [weak self] id, token in
            guard let self, let h = self.hosts[id], h.token == token else { return }
            self.log("display \(id): no renderer")
            h.close()
            self.hosts.removeValue(forKey: id)
            self.forgetDisplay(id)
            self.syncLockPicture("no renderer", after: 1)   // uncovered: its own picture back
        }
        renderLoop = loop
        return loop
    }

    /// One host per connected display; existing ones follow moves and resolution changes.
    private func rebuildHosts(store: SharedStore) {
        let loop = makeRenderLoop(store: store)
        let keys = DisplayIdentity.keys(NSScreen.screens)   // identical monitors told apart
        var seen = Set<CGDirectDisplayID>()
        perDisplay = currentPerDisplay()
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            // Off on this display (Settings › Displays): no window, no work; its own desktop shows.
            guard wallpaperOn(keys[id]) else { continue }
            seen.insert(id)
            if let h = hosts[id] {
                h.key = keys[id]   // a reconnect can hand an ID to another display
                h.follow(screen)
                configure(h)
                continue
            }
            guard let device = WallpaperGPU.device(for: id) else { continue }
            nextToken += 1
            let h = WallpaperHost(screen: screen, displayID: id, device: device, token: nextToken)
            h.key = keys[id]
            hosts[id] = h
            let link = h.view.displayLink(target: WallpaperRenderLoop.linkTarget(loop, display: id),
                                          selector: WallpaperRenderLoop.linkSelector)
            loop.addDisplay(id, token: h.token, layer: h.metalLayer, link: link, device: device,
                            config: h.surfaceConfig(quality: quality(h.key), scale: renderScales[id] ?? 1,
                                                    style: renderStyles[id] ?? .native))
        }
        for (id, h) in hosts where !seen.contains(id) {
            loop.removeDisplay(id)
            h.close()
            hosts.removeValue(forKey: id)
            forgetDisplay(id)
        }
        // Spans: re-solved for the arrangement, resolutions and "looks like" sizes now; new hosts
        // get their part before their first frame (the render thread runs posts in order).
        if !resolveSpans() { pushSpans(spanPlans) }
        applied = nil   // new hosts need the style
    }

    /// A display's host went: drop what was worked out for it.
    private func forgetDisplay(_ id: CGDirectDisplayID) {
        profiles[id] = nil
        renderScales[id] = nil
        renderStyles[id] = nil
        presentations[id] = nil
        hiddenSince[id] = nil
    }

    /// Hand a display's current drawable size and refresh rate to the render thread.
    private func configure(_ h: WallpaperHost) {
        renderLoop?.configure(h.displayID, h.surfaceConfig(quality: quality(h.key),
                                                           scale: renderScales[h.displayID] ?? 1,
                                                           style: renderStyles[h.displayID] ?? .native))
    }

    // MARK: Style

    /// The When rule on screen changed (SignalService): a wallpaper matching the screensaver
    /// follows it, with the rotation's crossfade.
    func signalsChanged() {
        guard settings.enabled, running, settings.followsScreensaver else { return }
        applyStyle(fade: true)
        scheduleSlotTimer()
    }

    private func libraryChanged() {
        guard settings.enabled, running else { return }
        guard currentPreset != nil else {
            // A display still playing its own style keeps the wallpaper going.
            if let lib = model?.library,
               let id = WallpaperPick.sharedReplacement(pins: settings.displayStyles, lib,
                                                        connected: hosts.values.compactMap(\.key)) {
                log("style deleted — the other displays move to \(lib.presets.first { $0.id == id }?.name ?? "?")")
                update { $0.presetID = id }
                return
            }
            log("style deleted — stopping")
            stop()
            return
        }
        // Settings › Displays: a display turned off or on rebuilds the windows; its quality resizes
        // its drawable; its lock-screen picture follows.
        let next = currentPerDisplay()
        if next != perDisplay, let model {
            let old = perDisplay
            perDisplay = next
            if next.off != old.off {
                log("displays: wallpaper off on \(next.off.count) display(s)")
                rebuildHosts(store: model.store)
                applied = nil
            } else if next.quality != old.quality {
                hosts.values.forEach { configure($0) }
            }
            reevaluate(forceDraw: true)
            syncLockPicture("displays", after: 1)
        }
        // A span made, changed (style, fill, bezel, music display, tuning) or unlinked.
        if resolveSpans() {
            applied = nil
            reevaluate(forceDraw: true)
            syncLockPicture("span", after: 1)
        }
        // Music settings (Show music, corner, backdrop, linger) and the rotation live in the library too.
        renderLoop?.setMusic(musicSnapshot, lingerMinutes: model?.library.musicSettings.linger ?? MusicSpec().linger)
        applyStyle()
        scheduleSlotTimer()
        updateMusicOverlays(animated: true)
        updateMusicSubscription()
        // Power Saving's frame rate while plugged in: a running wallpaper follows it at once.
        if model?.library.frameRate != pacedFrameRate { reevaluate() }
    }

    /// Push each display's style + the shared source to the render thread (only when something
    /// changed).
    /// - fade: a lineup-driven switch while matching the screensaver (rotation slot, night)
    ///   crossfades like the saver — on a display whose old and new styles both animate
    ///   continuously (a held frame can't play a crossfade); edits and manual picks cut.
    private func applyStyle(fade: Bool = false) {
        guard let model, let fallback = currentPreset else { return }
        let source = model.library.source
        let location = model.locationTuple
        let now = Date()
        var styles: [CGDirectDisplayID: Preset] = [:]
        var sources: [CGDirectDisplayID: SourceSpec] = [:]
        for h in hosts.values {
            if let still = displayStill(h.key) {
                styles[h.displayID] = still.preset
                sources[h.displayID] = still.source
            } else {
                styles[h.displayID] = preset(for: h, now: now) ?? fallback
            }
        }
        // The location matters too (live sky, Universe marker): it is refreshed about daily.
        if let a = applied, a.fallback == fallback, a.styles == styles, a.source == source, a.sources == sources,
           a.location?.lat == location?.lat, a.location?.lon == location?.lon { return }
        var fades: [CGDirectDisplayID: Double] = [:]
        var changes: [String] = []
        for (id, p) in styles where applied?.styles[id]?.id != p.id || applied?.sources[id] != sources[id] {
            let next = pacingProfile(p, source: sources[id] ?? source, backdrop: presentations[id]?.backdrop ?? .none)
            var seconds = 0.0
            if fade, applied?.styles[id] != nil, profiles[id] == .motion, next == .motion, stillReason == nil {
                seconds = model.library.rotation?.transitionSeconds ?? 1.5
                fades[id] = seconds
            }
            changes.append("\(id)=\(p.name) profile=\(next)\(seconds > 0 ? " fade=\(seconds)" : "")")
        }
        renderLoop?.setStyles(styles, fallback: fallback, source: source, sources: sources, location: location, fades: fades)
        applied = Applied(fallback: fallback, styles: styles, source: source, sources: sources, location: location)
        updateProfiles()
        if !changes.isEmpty { log("style " + changes.sorted().joined(separator: ", ")) }
        syncLockPicture("style", after: 2)    // edits come in bursts: the last one wins
        reevaluate(forceDraw: true)   // an edit shows even when holding a still
        updateMusicOverlays(animated: true)
    }

    /// Each display's pacing profile, from its style and its music backdrop.
    private func updateProfiles() {
        guard let a = applied else { profiles.removeAll(); return }
        var next: [CGDirectDisplayID: WallpaperPacing.Profile] = [:]
        for id in hosts.keys {
            next[id] = pacingProfile(a.styles[id] ?? a.fallback, source: a.source(id),
                                     backdrop: presentations[id]?.backdrop ?? .none)
        }
        profiles = next
    }

    /// The styles on the desktop now, one per display.
    var shownPresets: [Preset] {
        hosts.keys.compactMap { applied?.styles[$0] ?? applied?.fallback }
    }

    private func applyTimeBase() {
        renderLoop?.setTimeBase(settings.followsScreensaver ? .wallClock : .instance)
    }

    /// While matching the screensaver with a rotation or night schedule: re-evaluate just
    /// after each slot boundary (the saver's own slots are the same wall-clock slots), and at
    /// least once a minute when a night schedule can flip at sunset.
    private func scheduleSlotTimer() {
        slotTimer?.invalidate()
        slotTimer = nil
        guard settings.enabled, settings.followsScreensaver, !hosts.isEmpty, let lib = model?.library else { return }
        let rotating = Playback.secondsUntilNextSlot(in: lib, now: Date(), live: SignalService.shared.live)
        let scheduled = lib.schedule?.enabled ?? false
        guard rotating != nil || scheduled else { return }
        let delay = min(rotating ?? 60, scheduled ? 60 : .infinity) + 0.02
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.applyStyle(fade: true)
            self?.scheduleSlotTimer()
        }
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        slotTimer = t
    }

    // MARK: Music

    /// Whether anything on the desktop depends on what's playing.
    private var needsMusic: Bool {
        guard settings.enabled, !hosts.isEmpty, let lib = model?.library else { return false }
        return shownPresets.contains(where: \.isMusicScene) || lib.musicSettings.drawsOnWallpaper
            || hosts.values.contains { displayOverrides($0.key).music.map { $0 != .off } ?? false }
    }

    /// The display-link pacing for a style — continuous while the Album Art backdrop (living
    /// art) is up behind Full Screen music, whatever the style itself needs.
    private func pacingProfile(_ preset: Preset, source: SourceSpec, backdrop: MusicBackdrop) -> WallpaperPacing.Profile {
        switch backdrop {
        case .albumArt, .artwork: return .motion          // living art / the drifting artwork
        case .black: return .still                         // black behind music: one frame, held
        case .none, .veil: return WallpaperPacing.profile(for: preset, source: source)
        }
    }

    /// Follow the feed only while it matters and someone can see the desktop: covered, asleep
    /// or locked costs nothing (the overlays keep their last state). Paused by the user, the
    /// picture holds but the music keeps following: the song, its progress and its cover.
    private func updateMusicSubscription() {
        let run = needsMusic && systemPauseReason == nil && hosts.values.contains(where: isVisible)
        if run, musicToken == nil, !musicSubscribing, let store = model?.store {
            musicSubscribing = true
            musicToken = MusicFeedHub.shared.subscribe(store: store) { [weak self] snap, changed in
                self?.musicTick(snap, changed: changed)
            }
            musicSubscribing = false
        } else if !run, musicToken != nil {
            musicToken = nil
        }
    }

    private func musicTick(_ snap: MusicSnapshot, changed: Bool) {
        guard let lib = model?.library else { return }
        let ms = lib.musicSettings
        musicSnapshot = snap
        if changed { renderLoop?.setMusic(snap, lingerMinutes: ms.linger) }
        let visible = snap.isVisible(settings: ms)
        let flipped = visible != musicVisible
        musicVisible = visible
        // A new cover — or music starting, or the paused linger running out — shows even
        // while the background holds a frame (that forced frame is drawn settled).
        let artBehind = presentations.values.contains { $0.backdrop.artPreset != nil }
        if changed || flipped, shownPresets.contains(where: \.isMusicScene) || artBehind { reevaluate(forceDraw: true) }
        updateMusicOverlays(animated: true)
    }

    /// What MusicPresentation says for the desktop (Show music, "Also on the live wallpaper",
    /// a legacy Now Playing style's own foreground): the overlays' mode, and the renderer's
    /// Full Screen backdrop — which eases in and out while frames run, and shows its end
    /// state on a held frame.
    /// Per display: a legacy Now Playing style on one display is its own background there.
    private func updateMusicOverlays(animated: Bool) {
        guard let lib = model?.library else { return }
        let ms = lib.musicSettings
        func resolve(_ preset: Preset?, _ ms: MusicSpec) -> MusicPresentation {
            settings.enabled
                ? MusicPresentation.resolve(settings: ms, music: musicSnapshot, preset: preset, surface: .wallpaper)
                : .none
        }
        let now = Date()
        var next: [CGDirectDisplayID: MusicPresentation] = [:]
        var specs: [CGDirectDisplayID: MusicSpec] = [:]
        // Where the desk places music (MusicPlacement, Library.musicRole): on one display, the
        // others continue its backdrop / the album art as their part of one picture, go black,
        // or keep playing. "Also on the live wallpaper" (and a display's own music override)
        // still decide whether music shows on the wallpaper at all: the music display's spec.
        let displays = spanInput?.displays ?? SpanDisplay.current()
        let others = lib.musicPlacement(connected: displays.map(\.key)).others
        let placedKey = lib.musicDisplayKey(displays: displays)
        let shown = placedKey.map { resolve(nil, musicSpec(ms, display: $0)) } ?? .none
        var musicSpans: [CGDirectDisplayID: SpanSlice] = [:]
        var unspanned: Set<CGDirectDisplayID> = []
        let wordSpans = WallpaperPick.lyricsSpans(spanPlans, lyrics: ms.lyricsSettings, displays: displays)
        for h in hosts.values {
            let spec = musicSpec(ms, display: h.key)
            specs[h.displayID] = spec
            let style = applied?.styles[h.displayID] ?? preset(for: h, now: now)
            let role = h.key.map { lib.musicRole(display: $0, displays: displays, surface: .wallpaper) }
                ?? .foreground(spec, span: nil)
            // (MusicRole.hostPlan — the saver's rule too: on a span with music on every display
            //  the foreground sits on one member; music placed on one display is that display's
            //  alone, its backdrop its own picture unless the others continue it, #9)
            let plan = role.hostPlan(own: resolve(style, spec), shown: shown, placed: placedKey != nil, others: others,
                                     legacyScene: style?.musicScene != nil) {
                SpanHosting.presentation($0, key: h.key, plans: $0.overlay == .lyrics ? wordSpans : spanPlans)
            }
            var p = plan.presentation
            // "Show on <display>" off: no lyrics on that desktop, whichever of us would draw them.
            if p.overlay == .lyrics, let k = h.key, ms.lyricsSettings.showsWhileUnlocked, !ms.lyricsSettings.shows(onDisplay: k) { p = .none }
            if let sl = plan.musicSpan { musicSpans[h.displayID] = sl }
            if plan.unspanned { unspanned.insert(h.displayID) }
            next[h.displayID] = p
        }
        if musicSpans != appliedMusicSpans || unspanned != appliedMusicUnspanned {
            appliedMusicSpans = musicSpans
            appliedMusicUnspanned = unspanned
            renderLoop?.setMusicSpans(musicSpans, unspanned: unspanned)
            log("music spans " + musicSpans.map { "\($0.key)=\($0.value.rect)" }.sorted().joined(separator: " ")
                + (unspanned.isEmpty ? "" : " own=\(unspanned.sorted())"))
            if applied != nil { reevaluate(forceDraw: true) }
        }
        let fallback = resolve(applied?.fallback ?? currentPreset, ms).backdrop
        let backdrops = next.mapValues(\.backdrop)
        let changed = backdrops != presentations.mapValues(\.backdrop) || fallback != fallbackBackdrop
        presentations = next
        if changed {
            fallbackBackdrop = fallback
            renderLoop?.setMusicBackdrops(backdrops, fallback: fallback, animated: animated)
            updateProfiles()
            log("music backdrop " + backdrops.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))
            // (At start the styles aren't handed over yet: applyStyle draws the first frame.)
            if applied != nil { reevaluate(forceDraw: true) }
        }
        for h in hosts.values {
            let mode = next[h.displayID]?.overlay ?? .hidden
            let canvas = mode == .lyrics && placedKey == nil
                ? h.key.flatMap { wordSpans[$0]?.layout.lyricsCanvas(for: $0, insets: SpanLayout.edges(desktop: true)) } : nil
            h.setMusic(mode: mode, canvas: canvas, music: musicSnapshot,
                       settings: specs[h.displayID] ?? ms, animated: animated)
        }
        let words = lyricsDisplays
        if words != appliedLyricsDisplays { appliedLyricsDisplays = words; onLyricsDisplays() }
    }

    /// Music on one display's wallpaper: Settings › Displays' Off / Compact / Full Screen for it
    /// (on this display's wallpaper whatever "Also on the live wallpaper" says), else the shared
    /// music settings.
    private func musicSpec(_ ms: MusicSpec, display key: String?) -> MusicSpec {
        guard let m = displayOverrides(key).music else { return ms }
        var spec = ms
        spec.setDisplay(m)
        spec.cardOnWallpaper = m != .off
        return spec
    }

    // MARK: Policy

    /// Full pauses: nobody can see it — no work at all. (Low Power Mode is NOT one: a pause
    /// draws nothing, so a wallpaper turned on in Low Power never showed a first frame. It
    /// holds a still instead — WallpaperBudget.stillReason.)
    private var hardPauseReason: String? {
        if userPaused { return "Paused" }
        return systemPauseReason
    }

    /// A pause nobody chose: asleep, locked, the screensaver up. (The user's own Pause holds the
    /// picture but not the music: the song on the desktop keeps changing — owner, 2026-11-27.)
    private var systemPauseReason: String? {
        let s = power.state
        if s.systemAsleep { return "Paused — Mac asleep" }
        if s.displayAsleep { return "Paused — display asleep" }
        if s.screenLocked { return "Paused — screen locked" }
        if s.screensaverRunning { return "Paused — screensaver running" }
        return nil
    }

    /// Holds: keep the last frame (a clock still turns over once a minute) — hot Mac, or
    /// On Battery: Pause, or Another App Focused: Pause.
    private var stillReason: String? { WallpaperBudget.stillReason(settings, power.state) }

    /// Frames per second asked of a display's link (WallpaperBudget.fps: 30, Smooth's display
    /// rate, 30 / 20 on battery; less only if its style itself asks for fewer).
    /// A display's own frame rate limit (Settings › Displays) replaces the plugged-in limit there —
    /// 0 = the display's own refresh — and caps the battery limit too.
    private func targetFPS(_ preset: Preset?, display key: String? = nil) -> Double {
        let own = displayOverrides(key).frameRateLimit
        let universal = own.map { $0 <= 0 ? 120 : Int($0.rounded()) } ?? model?.library.frameRate
        let f = WallpaperBudget.fps(settings, presetFPS: preset?.ownFPS ?? 0, onBattery: power.state.onBattery,
                                    slowed: WallpaperBudget.slowed(settings, power.state),
                                    universal: universal,
                                    level: WallpaperBudget.level(settings, power.state))
        if power.state.onBattery, let own, own > 0 { return min(f, own) }
        return f
    }

    /// How long a desktop must stay covered before the wallpaper pauses: Space switches and
    /// Mission Control report it hidden for well under this, and pausing for them shows as a
    /// cut-out mid-swipe. A real cover (a full-screen app, a maximised window) pauses after it.
    static let coverGrace: TimeInterval = 1.5
    /// When each display's wallpaper window last went from visible to hidden.
    private var hiddenSince: [CGDirectDisplayID: Date] = [:]

    private func isVisible(_ h: WallpaperHost) -> Bool {
        if ignoreOcclusion || h.window.occlusionState.contains(.visible) { return true }
        guard let since = hiddenSince[h.displayID] else { return false }
        return Date().timeIntervalSince(since) < Self.coverGrace
    }

    /// The library's frame rate limit the wallpaper last ran by (libraryChanged).
    private var pacedFrameRate: Int?

    /// Re-decide what runs, and hand the decision to the render thread as one snapshot.
    private func reevaluate(forceDraw: Bool = false) {
        pacedFrameRate = model?.library.frameRate
        guard settings.enabled, !hosts.isEmpty else { power.activityRests = true; return }
        let hard = hardPauseReason
        let visible = Set(hosts.values.filter(isVisible).map(\.displayID))
        let still = stillReason
        let onBattery = power.state.onBattery
        let slowed = WallpaperBudget.slowed(settings, power.state)

        var status: String?
        if let hard { status = hard }
        else if visible.isEmpty { status = "Paused — desktop covered" }
        else if let still { status = still }
        else {
            status = WallpaperBudget.batteryStatus(settings, onBattery: onBattery, slowed: slowed)
                ?? WallpaperBudget.adaptiveStatus(settings, power.state)
        }
        if status != statusText { statusText = status }

        // Efficient on battery draws fewer pixels (moving styles only): resize those displays'
        // drawables (the next frame — forced, so a held frame redraws at the new size too —
        // fills them). Each display's pacing follows its own style.
        var force = forceDraw
        var pacing: [CGDirectDisplayID: WallpaperFrameState.Pacing] = [:]
        for h in hosts.values {
            let id = h.displayID
            var profile = profiles[id] ?? .still
            // A film (video clips) holds a still on battery Efficient: its decoder runs at the
            // clip's own rate however few frames are drawn (Low Power / Still hold one anyway).
            if slowed || (onBattery && settings.batteryMode == .efficient),
               (applied?.styles[id] ?? applied?.fallback)?.isFilmScene == true { profile = .still }
            let scale = WallpaperBudget.renderScale(settings, onBattery: onBattery, profile: profile, slowed: slowed)
            let preset = applied?.styles[id] ?? applied?.fallback
            // A soft scene's own hint and the pixel cap (RenderScale): a moving scene, not behind
            // music's Full Screen backdrop.
            let style = RenderScale.Style(preset, moving: profile == .motion,
                                          backdrop: (presentations[id]?.backdrop ?? .none) != .none)
            if scale != (renderScales[id] ?? 1) || style != (renderStyles[id] ?? .native) {
                renderScales[id] = scale
                renderStyles[id] = style
                configure(h)
                force = true
            }
            if still != nil, let preset { profile = WallpaperPacing.held(profile, for: preset) }
            pacing[id] = .init(profile: profile, fps: targetFPS(preset, display: h.key),
                               stepFPS: preset.flatMap(WallpaperPacing.steppedFPS))
        }

        let perDisplay = pacing.keys.sorted().map { id in
            "\(id):\(pacing[id]!.fps)@\(renderScales[id] ?? 1)\((renderStyles[id] ?? .native) == .native ? "" : " \(renderStyles[id]!)")"
        }.joined(separator: ",")
        let stateLine = "hard=\(hard ?? "-") visible=\(visible.count)/\(hosts.count) still=\(still ?? "-") fps@scale=\(perDisplay)"
        if stateLine != lastLoggedState { lastLoggedState = stateLine; log("state \(stateLine)") }

        renderLoop?.update(WallpaperFrameState(canDraw: hard == nil, visible: visible, still: still != nil,
                                               displays: pacing),
                           forceDraw: force)
        updateMusicSubscription()
        // The Mac's load and input matter only while frames are drawn at a rate they can change
        // (and to the note about it: adaptiveStatus).
        power.activityRests = hard != nil || visible.isEmpty || still != nil
            || settings.fpsMode(onBattery: onBattery) == .forced
    }

    // MARK: Desktop stills (menu-bar still + lock screen picture)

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

    private lazy var lockPicture = LockScreenPicture(
        dir: (model?.store.baseDir ?? FileManager.default.temporaryDirectory).appendingPathComponent("lockscreen"),
        desktop: WorkspaceDesktopPictures())
    private let lockQueue = DispatchQueue(label: "DotStudio Lock Screen Picture", qos: .utility)
    private var lockWork: DispatchWorkItem?
    private var lockTimer: Timer?
    /// Bumped by every render and every restore: a render that finishes after either is dropped.
    private var lockGeneration = 0
    /// The power monitor's last lock state (a lock refreshes the picture once, as it starts).
    private var wasLocked = false
    private var lastLoggedPower: WallpaperPowerMonitor.State?
    /// Offscreen renders and demos never touch the real desktop picture.
    private static let lockPictureAllowed = !DemoHooks.isActive && !OffscreenCapture.isActive
        && ProcessInfo.processInfo.environment["DOTSTUDIO_SHOTS"] == nil

    /// What a display's still was drawn from: the same again needs no new render.
    private struct StillSource: Equatable {
        var preset: Preset
        var source: SourceSpec
        var span: SpanSlice?
        var lat: Double?
        var lon: Double?
    }
    /// The last still set for each record (DesktopStills.recordKey), and what it was drawn from.
    private var lastStills: [String: (from: StillSource, picture: SavedDesktopPicture)] = [:]
    /// The last line logged for each display (one line per display per change).
    private var lastStillLog: [String: String] = [:]

    /// Bring the desktop pictures in line with the wallpaper, now or after `delay` (coalescing
    /// bursts: a later call replaces a pending one).
    private func syncLockPicture(_ reason: String, after delay: TimeInterval = 0) {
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

    /// Called when `lyricsDisplays` changes: LyricsWindows takes over, or makes way.
    var onLyricsDisplays: () -> Void = {}
    private var appliedLyricsDisplays: Set<String> = []

    /// The displays whose wallpaper is showing a song's lyrics now (LyricsWindows leaves those be).
    var lyricsDisplays: Set<String> {
        guard settings.enabled, running else { return [] }
        return Set(hosts.values.filter(\.showsLyrics).compactMap(\.key))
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
    private func stillsAtQuit() {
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

    // MARK: Dev hooks + logging

    /// DOTSTUDIO_DEMO_WALLPAPER=<style name> turns the wallpaper on at launch;
    /// DOTSTUDIO_WALLPAPER_FPS=30|120 (120 = Smooth), DOTSTUDIO_WALLPAPER_QUALITY=efficient|balanced|full
    /// and DOTSTUDIO_WALLPAPER_ON_BATTERY=full|efficient|still override settings (persisted, so
    /// pair them with DOTSTUDIO_STORE_DIR); the old DOTSTUDIO_WALLPAPER_FREEZE_ON_BATTERY=1|0
    /// still works (Still / Efficient). Power itself: DOTSTUDIO_WALLPAPER_FORCE (WallpaperPowerMonitor).
    private func applyDevOverrides() {
        let env = ProcessInfo.processInfo.environment
        if let name = env["DOTSTUDIO_DEMO_WALLPAPER"],
           let p = model?.library.presets.first(where: { $0.name == name }) {
            update { $0.enabled = true; $0.presetID = p.id }
        }
        if let f = env["DOTSTUDIO_WALLPAPER_FPS"].flatMap(Int.init) {
            update { $0.frameRate = f > 30 ? .smooth : .balanced }
        }
        if let q = env["DOTSTUDIO_WALLPAPER_QUALITY"].flatMap(WallpaperSettings.Quality.init) {
            update { $0.quality = q }
        }
        if let b = env["DOTSTUDIO_WALLPAPER_FREEZE_ON_BATTERY"] {
            update { $0.batteryMode = b == "1" ? .still : .efficient }
        }
        if let m = env["DOTSTUDIO_WALLPAPER_ON_BATTERY"].flatMap(WallpaperSettings.BatteryMode.init) {
            update { $0.batteryMode = m }
        }
    }

    private func log(_ message: @autoclosure () -> String) {
        model?.store.debug("wallpaper", message())
    }
}

// MARK: - One display

/// Draws into its CAMetalLayer from the render thread; AppKit never asks it to draw.
final class WallpaperMetalView: NSView {
    let metalLayer = CAMetalLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override var isOpaque: Bool { true }
}

/// The window and Metal layer for one display (main thread). The render thread owns
/// the drawing into `metalLayer`; this side only places the window and sizes things.
final class WallpaperHost {
    let displayID: CGDirectDisplayID
    /// The display's stable identity (DisplayIdentity.key): which of its own styles it plays.
    var key: String?
    let token: UInt64
    let device: MTLDevice
    let window: WallpaperWindow
    let view: WallpaperMetalView
    let metalLayer: CAMetalLayer
    /// The window's content: the Metal view, plus the music overlay above it while shown.
    private let container: NSView
    private var overlay: MusicOverlayView?
    var showsLyrics: Bool { overlay?.overlay.mode == .lyrics }
    private var overlayRemovalPending = false

    init(screen: NSScreen, displayID: CGDirectDisplayID, device: MTLDevice, token: UInt64) {
        self.displayID = displayID
        self.device = device
        self.token = token

        let v = WallpaperMetalView(frame: CGRect(origin: .zero, size: screen.frame.size))
        v.autoresizingMask = [.width, .height]
        let layer = v.metalLayer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)   // as MTKView tagged it
        layer.framebufferOnly = true              // never read back: the cheapest drawables
        layer.isOpaque = true
        layer.displaySyncEnabled = true           // present on vsync, no tearing
        layer.presentsWithTransaction = false     // present straight from the render thread
        // Leak-guard learned in the saver: cap the drawable pool (it otherwise grows).
        // 3 = one on screen + the renderer's two in flight.
        layer.maximumDrawableCount = 3
        layer.allowsNextDrawableTimeout = true
        view = v
        metalLayer = layer

        let w = WallpaperWindow(contentRect: screen.frame, styleMask: [.borderless],
                                backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        w.ignoresMouseEvents = true
        w.isOpaque = true
        w.backgroundColor = .black
        w.hasShadow = false
        w.canHide = false                 // ⌘H hides DotStudio's windows, not the desktop
        w.hidesOnDeactivate = false
        w.isExcludedFromWindowsMenu = true
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.animationBehavior = .none
        w.tabbingMode = .disallowed
        w.title = "DotStudio Wallpaper"
        let c = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        c.wantsLayer = true
        c.autoresizingMask = [.width, .height]
        c.addSubview(v)
        container = c
        w.contentView = c
        w.setFrame(screen.frame, display: false)
        window = w

        // Ordered in transparent; the first frame fades it in over the system wallpaper,
        // so it never pops in or flashes black.
        w.alphaValue = 0
        w.orderFront(nil)
    }

    /// The display's refresh rate (120 on ProMotion, 60 on most externals).
    var refreshRate: Double {
        Double((window.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60)
    }

    func follow(_ screen: NSScreen) {
        if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
        overlay?.overlay.safeInsets = Self.insets(screen)
    }

    /// Show what's playing above the Metal view (`.hidden` removes the overlay entirely).
    /// The wallpaper's overlay has no ambient motion: no equalizer bounce, no gliding bar,
    /// so WindowServer recomposites it once a second at most.
    /// `canvas`: this display's part of lyrics that span.
    func setMusic(mode: MusicOverlayLayer.Mode, canvas: LyricsCanvas?, music: MusicSnapshot, settings: MusicSpec, animated: Bool) {
        if mode == .hidden {
            guard let ov = overlay else { return }
            if animated, ov.overlay.isShowing {
                // Let it fade out (in step with the backdrop), then drop the view.
                ov.overlay.update(mode: .hidden, music: music, settings: settings, animated: true)
                overlayRemovalPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + MusicOverlayLayer.fullFadeSeconds + 0.2) { [weak self, weak ov] in
                    guard let self else { return }
                    self.overlayRemovalPending = false
                    guard let ov, self.overlay === ov, !ov.overlay.isShowing else { return }
                    ov.removeFromSuperview()
                    self.overlay = nil
                }
            } else if !overlayRemovalPending {
                ov.removeFromSuperview()
                overlay = nil
            }
            return
        }
        let existed = overlay != nil
        let ov: MusicOverlayView
        if let o = overlay {
            ov = o
        } else {
            ov = MusicOverlayView(frame: container.bounds)
            ov.overlay.ambientMotion = false
            // Under other windows its lyrics rest (the occlusion observer has them caught up).
            ov.isCovered = { [weak window] in window.map { $0.isVisible && !$0.occlusionState.contains(.visible) } ?? false }
            if let screen = window.screen { ov.overlay.safeInsets = Self.insets(screen) }
            container.addSubview(ov, positioned: .above, relativeTo: view)
            overlay = ov
        }
        ov.overlay.lyricsCanvas = canvas
        ov.overlay.update(mode: mode, music: music, settings: settings, animated: animated && existed)
    }

    /// The menu bar and Dock, as insets from the screen edges (points).
    private static func insets(_ screen: NSScreen) -> MusicOverlayLayer.Insets {
        let f = screen.frame, v = screen.visibleFrame
        return MusicOverlayLayer.Insets(top: max(f.maxY - v.maxY, 0), left: max(v.minX - f.minX, 0),
                                        bottom: max(v.minY - f.minY, 0), right: max(f.maxX - v.maxX, 0))
    }

    /// Drawable = display points × Quality's pixel density × `scale` (WallpaperBudget.renderScale:
    /// 0.6 for Efficient on battery), then the style's soft hint and the pixel cap (`style`;
    /// WallpaperBudget.drawable); the compositor upscales it.
    /// Also sets the layer's upscale filter (a compositing property, owned here).
    func surfaceConfig(quality: WallpaperSettings.Quality, scale: CGFloat = 1,
                       style: RenderScale.Style = .native) -> WallpaperSurfaceConfig {
        let backing = window.screen?.backingScaleFactor ?? window.backingScaleFactor
        let d = WallpaperBudget.drawable(points: window.frame.size, backing: backing, quality: quality,
                                         budget: scale, style: style)
        if metalLayer.magnificationFilter != d.filter { metalLayer.magnificationFilter = d.filter }
        return WallpaperSurfaceConfig(drawableSize: d.size, refreshRate: refreshRate)
    }

    func fadeIn() {
        guard window.alphaValue < 1 else { return }
        let w = window
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            w.animator().alphaValue = 1
        }
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
