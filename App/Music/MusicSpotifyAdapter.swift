//  MusicSpotifyAdapter.swift — Spotify: its notification, and its Apple Events (MusicScripting.swift).

import Foundation
import ScriptingBridge

struct MusicSpotifyAdapter: MusicPlayerAdapter {
    let source = MusicSource.spotify
    let bundleID = "com.spotify.client"
    let notificationNames = ["com.spotify.client.PlaybackStateChanged"]

    func parse(_ userInfo: [AnyHashable: Any]?) -> MusicReport {
        var r = MusicReport(source: .spotify)
        guard let info = userInfo else { return r }
        r.state = MusicPlayState(text: MusicPayload.string(MusicPayload.value(info, "Player State", "PlayerState")))
        r.title = MusicPayload.text(MusicPayload.value(info, "Name"))
        r.artist = MusicPayload.text(MusicPayload.value(info, "Artist"))
        r.album = MusicPayload.text(MusicPayload.value(info, "Album"))
        if let ms = MusicPayload.number(MusicPayload.value(info, "Duration")), ms > 0 { r.duration = ms / 1000 }
        r.position = MusicPayload.number(MusicPayload.value(info, "Playback Position", "Player Position"))
        r.trackID = Self.normalizedURI(MusicPayload.text(MusicPayload.value(info, "Track ID", "TrackID", "Spotify URL")))
        r.hasTrackFields = r.title != nil || r.trackID != nil
        Self.classify(&r)
        return r
    }

    /// "spotify:track:ID", also accepting https://open.spotify.com/track/ID links.
    static func normalizedURI(_ raw: String?) -> String? {
        guard let s = raw, !s.isEmpty else { return nil }
        if s.lowercased().hasPrefix("spotify:") { return s }
        if let u = URLComponents(string: s), u.host?.hasSuffix("spotify.com") == true {
            let parts = u.path.split(separator: "/").map(String.init).filter { !$0.hasPrefix("intl-") }
            if parts.count >= 2 { return "spotify:\(parts[parts.count - 2]):\(parts[parts.count - 1])" }
        }
        return s
    }

    static func classify(_ r: inout MusicReport) {
        let id = (r.trackID ?? "").lowercased()
        r.isLocal = id.hasPrefix("spotify:local:")
        r.isAd = id.hasPrefix("spotify:ad:")
        r.isEpisode = id.hasPrefix("spotify:episode:")
        if r.isAd, r.isEmptyTrack { r.title = "Advertisement"; r.artist = r.artist ?? "Spotify" }
    }

    func readSnapshot(_ app: SBApplication) -> MusicReport? {
        let a = app as MusicSpotifyScriptable
        var r = MusicReport(source: .spotify, origin: .appleEvents)
        r.state = MusicPlayerStateCode.playState(a.playerState)
        guard r.state != nil else { return nil }   // the very first event failed: give up
        if r.state != .stopped, let t = a.currentTrack {
            r.title = t.name
            r.artist = t.artist
            r.album = t.album
            if let ms = t.duration, ms > 0 { r.duration = Double(ms) / 1000 }
            r.trackID = Self.normalizedURI(t.id?())
            (r.position, r.measuredAt, r.roundTrip) = MusicPositionRead.timed { a.playerPosition }
            r.hasTrackFields = r.title != nil || r.trackID != nil   // both nil = the reads failed
            Self.classify(&r)
        }
        return r
    }

    func readPosition(_ app: SBApplication) -> MusicPositionRead {
        let a = app as MusicSpotifyScriptable
        let state = MusicPlayerStateCode.playState(a.playerState)
        guard state != nil else { return MusicPositionRead() }
        let (position, at, took) = MusicPositionRead.timed { a.playerPosition }
        return MusicPositionRead(state: state, position: position, measuredAt: at, roundTrip: took)
    }

    func readArtwork(_ app: SBApplication, expectedTrackID: String?) -> MusicArtPayload? {
        guard let t = (app as MusicSpotifyScriptable).currentTrack else { return nil }
        if let expected = expectedTrackID, let now = Self.normalizedURI(t.id?()), now != expected { return nil }
        guard let s = t.artworkUrl, let url = URL(string: s), url.scheme?.hasPrefix("http") == true else { return nil }
        return .url(url)
    }

    func send(_ command: MusicCommand, to app: SBApplication) {
        let a = app as MusicSpotifyScriptable
        switch command {
        case .playPause: a.playpause?()
        case .next: a.nextTrack?()
        case .previous: a.previousTrack?()
        }
    }

    func seek(to seconds: Double, in app: SBApplication) {
        (app as MusicSpotifyScriptable).setPlayerPosition?(max(0, seconds))
    }
}
