//  RemoteHost.swift — DotStudio's end of the remote (docs/remote.md): NotchTune shows the menu bar menu's
//  controls in the notch, and every press comes here and does what the menu item does.
//
//  With nobody connected it listens on its socket and nothing else: it watches the app's state only
//  while there's someone to tell. Main thread.

import AppKit
import Combine

final class RemoteHost {
    static let shared = RemoteHost()

    /// What opens a window or ends the app. RemoteSelfTest puts notes in their place.
    struct Actions {
        var open: (String) -> Void
        var update: (UpdateController) -> Void
        var quit: () -> Void
        var setUpDisplay: (DisplayInfo) -> Void
    }

    private weak var model: AppModel?
    private var hub: RemoteHub?
    private let stills = RemoteStills()
    private var stamps: RemoteStamps?
    private var watching: [AnyCancellable] = []
    private var clockWork: DispatchWorkItem?
    lazy var actions = Actions(
        open: { [weak self] in self?.open($0) },
        update: { AppPresence.shared.checkForUpdates($0) },
        quit: { NSApp.terminate(nil) },
        setUpDisplay: { DisplaySetupCenter.shared.answer(.setUp, for: $0) })

    var isConnected: Bool { hub?.clients.isEmpty == false }
    /// (RemoteSelfTest: nobody connected, nothing watched and no wake set.)
    var isIdle: Bool { watching.isEmpty && clockWork == nil }

    func attach(model: AppModel) {
        self.model = model
        stills.attach(model: model)
    }

    /// - allows: whether the app at the other end of a connection may use it (RemoteCaller).
    func start(allows: @escaping (Int32) -> Bool = RemoteCaller.isNotchTune) {
        guard hub == nil, let model else { return }
        let info = Bundle.main.infoDictionary
        stamps = RemoteStamps(store: model.store.baseDir, build: info?["CFBundleVersion"] as? String ?? "")
        let hub = RemoteHub(store: model.store.baseDir, appVersion: info?["CFBundleShortVersionString"] as? String ?? "dev", allows: allows)
        hub.state = { [weak self] in self?.stateNow() ?? RemoteState() }
        hub.refresh = { [weak model] in model?.refreshSetupStatus() }
        hub.onRequest = { [weak self] in self?.perform($0, $1, from: $2) }
        hub.onClients = { [weak self] in self?.clientsChanged(left: $0) }
        stills.onStill = { [weak hub] in hub?.send($0, to: $1) }
        stills.stamp = { [weak self] in self?.stamp($0) ?? "" }
        if hub.start() { self.hub = hub } else { Breadcrumbs.note("remote: couldn't open its socket") }
    }

    func stop() {
        hub?.stop()
        hub = nil
        unwatch()
    }

    // MARK: State

    private func stateNow() -> RemoteState {
        guard let model else { return RemoteState() }
        let state = RemoteState(model: model, updates: UpdateController.current, stamp: stamp)
        stamps?.keep(Set(model.library.presets.map(\.id)))
        wakeAtNextChange(model.library)
        return state
    }

    private func stamp(_ preset: Preset) -> String {
        guard let model else { return "" }
        return stamps?.stamp(preset, source: model.library.source) ?? ""
    }

    private func clientsChanged(left: RemoteHub.Client?) {
        guard let hub else { return }
        if let left {
            stills.forget(client: left.id)
            Breadcrumbs.note("remote: \(left.name) hung up")
        }
        if hub.clients.isEmpty { unwatch() } else { watch() }
        MenuHold.shared.connected(!hub.clients.isEmpty, holds: hub.holdsMenu)
        if let left, left.holdsMenu, hub.clients.isEmpty { MenuHold.shared.disconnected(pid: left.pid) }
    }

    /// The publishers the menu's views watch. (A When rule taking over reaches the model too:
    /// SignalService.ruleChanged.)
    private func watch() {
        guard watching.isEmpty, let model else { return }
        var sources: [AnyPublisher<Void, Never>] = [
            model.objectWillChange.eraseToAnyPublisher(),
            WallpaperController.shared.objectWillChange.eraseToAnyPublisher(),
            DisplayRoster.shared.objectWillChange.eraseToAnyPublisher(),
            DisplaySetupCenter.shared.objectWillChange.eraseToAnyPublisher()
        ]
        if let updates = UpdateController.current { sources.append(updates.objectWillChange.eraseToAnyPublisher()) }
        // They fire before the change; the hub looks a moment later.
        watching = sources.map { $0.sink { [weak self] in self?.hub?.changed() } }
    }

    private func unwatch() {
        watching = []
        clockWork?.cancel()
        clockWork = nil
    }

    /// One wake at the next moment the clock alone changes what plays (RemoteClock), if there is one.
    private func wakeAtNextChange(_ library: Library) {
        clockWork?.cancel()
        clockWork = nil
        let now = Date()
        guard isConnected, let next = RemoteClock.nextChange(in: library, now: now, live: SignalService.shared.live) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let model = self.model else { return }
            self.hub?.changed()
            self.wakeAtNextChange(model.library)    // (nothing is sent, so nothing else would set it)
        }
        clockWork = work
        // The wall clock's: it's right after the Mac has slept.
        let wait = max(next.timeIntervalSince(now), 0) + 0.25
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + wait, execute: work)
    }

    // MARK: Ops

    private func perform(_ op: RemoteOp, _ request: RemoteRequest, from client: RemoteHub.Client) {
        guard let model else { return }
        let wallpaper = WallpaperController.shared
        switch op {
        case .hello, .holdMenu, .refresh:
            break       // (RemoteHub's)
        case .stills:
            stills.want(request.styles ?? [], for: client.id)
        case .playScreensaver:
            if let id = style(request, op, client) { model.playAsScreensaver(id) }
        case .setWallpaper:
            if let id = style(request, op, client) { WallpaperSlot.shared.set(id) }
        case .followScreensaver:
            guard let on = request.on, on != wallpaper.isInStep else { return }
            wallpaper.setFollowsScreensaver(on)
        case .pauseWallpaper:
            guard let on = request.on, wallpaper.isActive, on != wallpaper.userPaused else { return }
            wallpaper.togglePause()
        case .stopWallpaper:
            if wallpaper.isActive { wallpaper.stop() }
        case .lyrics:
            lyrics(request, model)
        case .lyricsDisplay:
            guard let key = request.display, let on = request.on, model.library.musicSettings.lyricsSettings.usesWindows else { return }
            model.updateLyrics { LyricsMenuEdits.show(&$0, on, display: key) }
        case .answer:
            answer(request)
        case .open:
            actions.open(request.page ?? "main")
        case .update:
            guard let updates = UpdateController.current, updates.canCheck || updates.isReady else {
                hub?.fail(op, "DotStudio can't check for updates right now.", to: client.id)
                return
            }
            actions.update(updates)
        case .quit:
            actions.quit()
        }
    }

    /// The style an op names, if it's (still) in the library; its sender is told when it isn't.
    private func style(_ request: RemoteRequest, _ op: RemoteOp, _ client: RemoteHub.Client) -> UUID? {
        if let id = request.styleID, model?.preset(id) != nil { return id }
        hub?.fail(op, "That style isn't in DotStudio any more.", to: client.id)
        return nil
    }

    /// The Lyrics menu's switches; what the menu greys out does nothing.
    private func lyrics(_ r: RemoteRequest, _ model: AppModel) {
        if let on = r.onScreensaver { model.setLyricsOnScreensaver(on) }
        var l = model.library.musicSettings.lyricsSettings
        let before = l
        if let style = r.style.flatMap(LyricsStyle.init(rawValue:)) { l.style = style }
        if let on = r.onLockScreen, LyricsWindows.lockScreenSupported { l.onLockScreen = on }
        if let on = r.onDesktop { l.whileUnlocked = on }
        if let on = r.overWindows, l.showsWhileUnlocked { l.overWindows = on ? true : nil }
        if let on = r.keepsAwake, l.usesWindows { l.keepAwake = on }
        if let size = r.size, size.isFinite {
            l.size = size
            LyricsMenuEdits.resize(&l, by: 0)       // clamped, as Smaller and Larger are
            if l.scale == 1 { l.size = nil }        // as Reset
        }
        if l != before { model.updateLyrics { $0 = l } }
    }

    /// A new display's three answers, if it's still the one being asked about.
    private func answer(_ request: RemoteRequest) {
        let center = DisplaySetupCenter.shared
        guard let d = center.newDisplay, request.notice == RemoteState.Notice.newDisplayPrefix + d.key else { return }
        switch request.button {
        case "setUp": actions.setUpDisplay(d)
        case "sameAsOthers": center.answer(.sameAsOthers, for: d)
        case "notNow": center.answer(.notNow, for: d)
        default: break
        }
    }

    private func open(_ page: String) {
        switch page {
        case "settings": AppPresence.shared.showSettings()
        case "lyrics": AppPresence.shared.showSettings(.music)
        case "setup": MainActor.assumeIsolated { SetupGuidePanel.shared.show(model: model) }   // as Help ▸ Set Up Screensaver…
        default: AppPresence.shared.showMainWindow()
        }
    }
}
