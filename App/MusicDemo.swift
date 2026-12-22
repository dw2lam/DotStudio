//  MusicDemo.swift — the music a render shows without a player.

import CoreGraphics
import Foundation
import ImageIO

/// Fixture-driven music for renders without a player:
///   • UI shots (Shots.swift) call `apply(_:)` per screen;
///   • DOTSTUDIO_DEMO_MUSIC=idle|playing|paused|denied|ask|off (with DOTSTUDIO_MUSIC_FAKE=<fixture
///     .json>, see tools/music-fixtures/make.sh) makes a GUI instance's UI show that state —
///     the renderers read the same fixture through MusicFeed.
/// Without a fixture, a built-in sample track (no artwork) stands in.
enum MusicDemo {
    enum Scenario: String, CaseIterable {
        /// Watching; Spotify open with nothing playing, Music installed but closed.
        case idle
        /// A track plays; its player allows control.
        case playing
        case paused
        /// A track plays, but its player refused Automation (controls off, fix-it shown).
        case denied
        /// A track plays; macOS hasn't asked about Automation yet.
        case ask
        /// Every music option off: not watching.
        case off
    }

    static var fixtureURL: URL? {
        ProcessInfo.processInfo.environment["DOTSTUDIO_MUSIC_FAKE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }

    @MainActor static func fromEnvironment() -> MusicNow.Demo? {
        guard let raw = ProcessInfo.processInfo.environment["DOTSTUDIO_DEMO_MUSIC"],
              let scenario = Scenario(rawValue: raw.lowercased()) else { return nil }
        return make(scenario).demo
    }

    /// Sets what the UI (MusicNow) and every in-app renderer (MusicFeedHub) see. Main thread.
    static func apply(_ scenario: Scenario) {
        MainActor.assumeIsolated {
            let (demo, snap) = make(scenario)
            MusicNow.shared.setDemo(demo)
            MusicFeedHub.shared.setDemo(snap)
        }
    }

    /// The fixture's track with fresh times (a fixture written a while ago would read as a
    /// stale, long-finished song), or the built-in sample.
    static func track(playing: Bool) -> (MusicState, CGImage?) {
        var state: MusicState
        var art: CGImage?
        if let url = fixtureURL, let data = try? Data(contentsOf: url),
           let s = try? JSONDecoder().decode(MusicState.self, from: data), s.hasTrack {
            state = s
            if let name = s.artwork { art = decode(url.deletingLastPathComponent().appendingPathComponent(name)) }
        } else {
            state = MusicState(source: .spotify, title: "Weightless", artist: "Marconi Union",
                               album: "Ambient Transmissions", duration: 488, position: 131,
                               palette: [RGBA(0.95, 0.66, 0.36), RGBA(0.55, 0.30, 0.18), RGBA(0.16, 0.08, 0.06)],
                               trackID: "demo:weightless")
        }
        let now = Date().timeIntervalSince1970
        state.isPlaying = playing
        state.positionAt = playing ? now : now - 30
        state.pausedAt = playing ? nil : now - 30
        state.updatedAt = now
        if state.source == nil || state.source == .unknown { state.source = .spotify }
        return (state, art)
    }

    @MainActor static func make(_ scenario: Scenario) -> (demo: MusicNow.Demo, snapshot: MusicSnapshot) {
        var spotify = MusicPlayerStatus(source: .spotify)
        spotify.isInstalled = true; spotify.isRunning = true; spotify.automation = .allowed
        var music = MusicPlayerStatus(source: .music)
        music.isInstalled = true
        switch scenario {
        case .idle, .off:
            var d = MusicNow.Demo(spotify: spotify, music: music)
            if scenario == .off {
                d.monitoring = false
                d.spotify = MusicPlayerStatus(source: .spotify)
                d.music = MusicPlayerStatus(source: .music)
            }
            return (d, .empty)
        case .playing, .paused, .denied, .ask:
            let (state, art) = track(playing: scenario != .paused)
            var p = state.source == .music ? music : spotify
            p.isInstalled = true; p.isRunning = true; p.hasTrack = true
            p.isPlaying = state.isPlaying == true
            p.automation = scenario == .denied ? .denied : scenario == .ask ? .notDetermined : .allowed
            if state.source == .music { music = p } else { spotify = p }
            let d = MusicNow.Demo(state: state, artwork: art, spotify: spotify, music: music)
            return (d, MusicSnapshot(state: state, artwork: art))
        }
    }

    private static func decode(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1400,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}
