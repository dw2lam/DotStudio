//  MusicLyricsBridge.swift — the app UI's way to the lyrics fetcher (App/Music, MusicMonitor):
//  the song's timed lyrics, what's known about them, its timing nudge and Try Again. Under UI
//  shots and the music demo it acts on the fixture, as the rest of MusicNow does.

import Foundation

extension MusicNow {
    /// UI shots: the fixture song's lyrics.
    static var demoLyrics: LyricsTrack?

    /// The shown song's timed lyrics (nil: none, or not found yet).
    var lyricsTrack: LyricsTrack? {
        if demo != nil { return Self.demoLyrics }
        // STAND-IN until the fetcher is merged. Replace with:
        //     return MusicMonitor.shared.lyricsTrack
        return nil
    }

    /// What's known about them (nil: not looked for).
    var lyricsStatus: LyricsStatus? { state.lyricsStatus }
    /// Seconds this song's words come sooner (+) or later (−).
    var lyricsOffset: Double { state.lyricsOffset ?? 0 }

    func setLyricsOffset(_ seconds: Double) {
        if var d = demo {
            d.state.lyricsOffset = seconds
            setDemo(d)
            return
        }
        // STAND-IN (no-op) until the fetcher is merged. Replace with:
        //     MusicMonitor.shared.setLyricsOffset(seconds)
    }

    func retryLyrics() {
        guard demo == nil else { return }
        // STAND-IN (no-op) until the fetcher is merged. Replace with:
        //     MusicMonitor.shared.retryLyrics()
    }
}
