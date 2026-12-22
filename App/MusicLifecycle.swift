//  MusicLifecycle.swift — when the monitor (App/Music) runs: from launch while the library's
//  music settings, or a Now Playing style in use (lineup, wallpaper, editor, full-screen
//  Preview), need it; stopped at quit. It never keeps the app or its menu-bar item up:
//  that's menu-bar mode's job (AppPresence).

import Combine
import Foundation

/// Starts / re-applies / stops MusicMonitor as the library changes. Main thread.
final class MusicLifecycle {
    static let shared = MusicLifecycle()

    private weak var model: AppModel?
    private var subs: [AnyCancellable] = []
    private var started = false

    /// App.init.
    func attach(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        // $library / objectWillChange fire before the change: read it on the next turn.
        subs = [
            model.$library.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reevaluate() },
            model.$editingID.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reevaluate() },
            WallpaperController.shared.objectWillChange.receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.reevaluate() },
            ScreensaverPreviewController.shared.$musicScene.receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.reevaluate() },
        ]
    }

    /// applicationDidFinishLaunching.
    func start() {
        started = true
        reevaluate()
    }

    /// applicationWillTerminate: clears music.json so the saver shows nothing stale.
    func stop() {
        started = false
        MainActor.assumeIsolated { MusicMonitor.shared.stop() }
    }

    private func reevaluate() {
        Perf.count("MusicLifecycle.reevaluate")
        guard let model else { return }
        let spec = model.library.musicSettings
        let styles = Self.stylesNeedMusic(model)
        let displays = model.library.musicDisplaySpecs(connected: DisplayIdentity.connectedKeys())
        let needed = spec.needsMonitoring || styles || displays.contains(where: \.needsMonitoring)
        MainActor.assumeIsolated {
            MusicNow.shared.lingerMinutes = spec.linger
            // A demo (DOTSTUDIO_DEMO_MUSIC) stands in for the players: never watch the real ones.
            guard started, DemoHooks.musicDemo == nil else { return }
            let monitor = MusicMonitor.shared
            monitor.neededByStyles = styles
            monitor.displaySpecs = displays
            if needed && !monitor.isMonitoring {
                monitor.start(store: model.store, settings: spec)
            } else {
                monitor.apply(settings: spec)   // stops it, or re-picks the source
            }
        }
    }

    /// A Now Playing style plays on the screensaver (playlist or night), on the wallpaper, is
    /// open in the editor, or fills the screen in a Preview (a gallery tile's, the editor's) —
    /// it shows what's playing whatever Show music says.
    static func stylesNeedMusic(_ model: AppModel) -> Bool {
        let lineup = model.screensaverLineup
        let ids = Set(lineup.playlist + [lineup.night].compactMap { $0 })
        if model.library.presets.contains(where: { ids.contains($0.id) && $0.isMusicScene }) { return true }
        let wallpaper = WallpaperController.shared
        if wallpaper.isActive, wallpaper.currentPreset?.isMusicScene == true { return true }
        if let id = model.editingID, model.preset(id)?.isMusicScene == true { return true }
        if ScreensaverPreviewController.shared.musicScene { return true }
        return false
    }
}
