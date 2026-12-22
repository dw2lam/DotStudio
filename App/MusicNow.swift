//  MusicNow.swift — what the app's own chrome shows of the music: MusicMonitor's published state,
//  or — under UI shots and DOTSTUDIO_DEMO_MUSIC — a fixture (MusicDemo), so every screen
//  renders without a player.

import Combine
import CoreGraphics
import Foundation

/// The app UI's view of the music players: MusicMonitor, or a demo stand-in (UI shots,
/// DOTSTUDIO_DEMO_MUSIC). Views observe this, never the monitor directly.
@MainActor
final class MusicNow: ObservableObject {
    static let shared = MusicNow()

    /// What the monitor would publish, for renders without a player.
    struct Demo {
        var state = MusicState()
        var artwork: CGImage?
        var spotify = MusicPlayerStatus(source: .spotify)
        var music = MusicPlayerStatus(source: .music)
        var monitoring = true
    }

    @Published private(set) var demo: Demo?
    /// The library's paused linger (MusicLifecycle keeps it current): when a paused track's
    /// time is up, views refresh so it disappears like it does on the screensaver.
    var lingerMinutes: Double = MusicSpec().linger {
        didSet { if lingerMinutes != oldValue { scheduleExpiry() } }
    }

    private let monitor = MusicMonitor.shared
    private var subs: Set<AnyCancellable> = []
    private var expiry: Timer?

    private init() {
        demo = MusicDemo.fromEnvironment()
        monitor.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.scheduleExpiry() } }
            }
            .store(in: &subs)
    }

    func setDemo(_ d: Demo?) {
        demo = d
        scheduleExpiry()
    }

    // MARK: State

    var state: MusicState { demo?.state ?? monitor.state }
    var artwork: CGImage? {
        if let demo { return demo.artwork }
        return monitor.artwork
    }
    var spotify: MusicPlayerStatus { demo?.spotify ?? monitor.spotify }
    var music: MusicPlayerStatus { demo?.music ?? monitor.music }
    var isMonitoring: Bool { demo?.monitoring ?? monitor.isMonitoring }
    var players: [MusicPlayerStatus] { [spotify, music] }

    func status(for source: MusicSource) -> MusicPlayerStatus { source == .music ? music : spotify }

    /// The player the shown track comes from.
    var source: MusicSource? {
        let s = state
        guard s.hasTrack else { return nil }
        return s.source == .music ? .music : .spotify
    }
    var player: MusicPlayerStatus? { source.map(status(for:)) }
    /// "Spotify" / "Apple Music" — the player's name in DotStudio's UI.
    var sourceName: String { source?.displayName ?? "Music" }

    /// Playing, or paused within the linger — exactly when the screensaver shows it.
    func isVisible(_ settings: MusicSpec) -> Bool { state.isVisible(lingerMinutes: settings.linger) }
    var isPlaying: Bool { state.isPlaying == true }
    var title: String { state.title ?? "" }
    var artist: String { state.artist ?? "" }
    /// "Song — Artist".
    var trackLine: String { artist.isEmpty ? title : "\(title) \u{2014} \(artist)" }

    var canControl: Bool { player?.canControl ?? false }
    /// The shown track's player refused Automation: controls are off until it's allowed.
    var needsAutomationFix: Bool { player?.needsAutomationFix ?? false }

    // MARK: Actions

    func playPause() {
        if var d = demo {
            let now = Date().timeIntervalSince1970
            d.state.position = d.state.elapsed(); d.state.positionAt = now
            d.state.isPlaying = !(d.state.isPlaying ?? false)
            d.state.pausedAt = d.state.isPlaying == true ? nil : now
            setDemo(d)
            return
        }
        monitor.playPause()
    }

    func next() { if demo == nil { monitor.next() } }
    func previous() { if demo == nil { monitor.previous() } }

    /// The fix-it: refused before → System Settings › Privacy & Security › Automation;
    /// never asked → macOS's own prompt (only for a running player; nothing is launched).
    func allowControl(_ source: MusicSource) {
        guard demo == nil else { return }
        if status(for: source).automation == .denied {
            monitor.openAutomationSettings()
        } else {
            monitor.requestAutomation(for: source)
        }
    }

    /// Re-check permissions without prompting (Settings › Music appearing).
    func refreshAutomation() { if demo == nil { monitor.refreshAutomationStatus() } }

    func beginPositionUpdates() { if demo == nil { monitor.beginPositionUpdates() } }
    func endPositionUpdates() { if demo == nil { monitor.endPositionUpdates() } }

    // MARK: Paused linger

    private func scheduleExpiry() {
        expiry?.invalidate()
        expiry = nil
        let s = state
        guard s.hasTrack, s.isPlaying != true, let at = s.pausedAt ?? s.updatedAt else { return }
        let wait = at + lingerMinutes * 60 + 0.5 - Date().timeIntervalSince1970
        guard wait > 0, wait.isFinite else { return }
        let t = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        expiry = t
    }
}
