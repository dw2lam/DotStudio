//  MusicPlayers.swift — per-player knowledge: notification names, tolerant payload parsing,
//  and the handful of Apple Events DotStudio sends (reads + play/pause/next/previous).
//
//  Payloads (verified in Spotify 1.3.8 / Music 1.7.2 on macOS 27.2):
//    Spotify  com.spotify.client.PlaybackStateChanged
//             Name, Artist, Album, Duration (ms), Track ID (spotify:…), Playback Position (s),
//             Player State (Playing|Paused|Stopped)
//    Music    com.apple.Music.playerInfo (+ legacy com.apple.iTunes.playerInfo)
//             Name, Artist, Album, Total Time (ms), Player State, PersistentID (Int64),
//             Store URL (itms://…?i=<track id>), Location (local files) — and NO position.
//  Every field is optional and may arrive with the wrong type; parsing never fails.
//
//  Here: what the two share. Each has its adapter: MusicSpotifyAdapter, MusicAppleMusicAdapter.

import Foundation
import ScriptingBridge

enum MusicPlayState: String, Equatable {
    case playing, paused, stopped

    /// "Playing", "paused", "Fast Forwarding", … — nil when unrecognised.
    init?(text: String?) {
        guard let t = text?.lowercased() else { return nil }
        if t.contains("pause") { self = .paused }
        else if t.contains("stop") { self = .stopped }
        else if t.contains("play") || t.contains("forward") || t.contains("rewind") { self = .playing }
        else { return nil }
    }
}

/// One observation of a player, from a notification or an Apple Events read.
struct MusicReport: Equatable {
    enum Origin: Equatable { case notification, appleEvents }

    var source: MusicSource
    var origin: Origin = .notification
    var state: MusicPlayState?
    /// The payload carried track fields at all (a bare state change may not).
    var hasTrackFields = false
    var title: String?
    var artist: String?
    var album: String?
    /// Seconds.
    var duration: Double?
    /// Seconds, measured when the report was made; nil = unknown (Music notifications).
    var position: Double?
    /// Unix epoch seconds the position was measured at, when that's known better than "now", and
    /// how long the player took to answer (the measurement is somewhere inside that).
    var measuredAt: Double?
    var roundTrip: Double = 0
    /// "spotify:track:…" / "music:<16-hex persistent id>".
    var trackID: String?
    /// Apple catalog ids parsed from Music's Store URL (`i=` track, `p=` album).
    var storeTrackID: String?
    var storeAlbumID: String?
    var isLocal = false
    var isAd = false
    var isEpisode = false

    var isEmptyTrack: Bool { (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Gate for an Apple Events read before it is ingested. ScriptingBridge turns a failed
    /// event into nil / 0, which would read as real values: an empty title (clears the track),
    /// a missing id (a "new" track: spurious cover lookup + cross-fade), position 0 (the bar
    /// jumps back). So a read with ANY failed event (`errorCode` ≠ 0) is dropped whole, as is
    /// one without a recognisable play state; track fields that all came back nil are dropped.
    static func acceptingAppleEventsRead(_ report: MusicReport?, errorCode: Int) -> MusicReport? {
        guard errorCode == 0, var r = report, r.state != nil else { return nil }
        if r.hasTrackFields, r.title == nil, r.trackID == nil {
            // The track's reads failed silently: keep only the play state (its position,
            // read alongside, isn't trustworthy either).
            r.hasTrackFields = false
            r.artist = nil; r.album = nil; r.duration = nil; r.position = nil
        }
        if let p = r.position, !p.isFinite || p < 0 { r.position = nil }
        if let p = r.position, let d = r.duration, d > 0, p > d + 5 { r.position = nil }
        return r
    }
}

enum MusicCommand: String { case playPause, next, previous }

// MARK: - Tolerant value parsing

enum MusicPayload {
    /// Looks a key up ignoring case, spaces and underscores ("PersistentID" = "Persistent ID").
    static func value(_ info: [AnyHashable: Any], _ keys: String...) -> Any? {
        let wanted = Set(keys.map(normalize))
        for (k, v) in info {
            guard let ks = k as? String, wanted.contains(normalize(ks)) else { continue }
            if v is NSNull { return nil }
            return v
        }
        return nil
    }

    private static func normalize(_ key: String) -> String {
        key.lowercased().filter { $0 != " " && $0 != "_" && $0 != "-" }
    }

    /// Text fields (Name/Artist/Album): strings only — a number where a title belongs is garbage.
    static func text(_ v: Any?) -> String? {
        (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func string(_ v: Any?) -> String? {
        switch v {
        case let s as String: return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case let n as NSNumber: return n.stringValue
        case let u as URL: return u.absoluteString
        default: return nil
        }
    }

    /// A finite, non-negative number from NSNumber or a numeric string.
    static func number(_ v: Any?) -> Double? {
        let d: Double?
        switch v {
        case let n as NSNumber:
            // Bools bridge to NSNumber too; a "true" duration is garbage.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            d = n.doubleValue
        case let s as String: d = Double(s.trimmingCharacters(in: .whitespaces))
        default: d = nil
        }
        guard let x = d, x.isFinite, x >= 0 else { return nil }
        return x
    }
}

// MARK: - Adapters

protocol MusicPlayerAdapter: Sendable {
    var source: MusicSource { get }
    var bundleID: String { get }
    /// Distributed notification names this player posts.
    var notificationNames: [String] { get }
    func parse(_ userInfo: [AnyHashable: Any]?) -> MusicReport

    // Apple Events — called on MusicAppleEvents.queue with a pid-addressed handle.
    /// Full state + track (~7 events). For launch/start and after permission is granted.
    func readSnapshot(_ app: SBApplication) -> MusicReport?
    /// Play state + position only (2 events) — the 1 Hz poll while a UI shows progress.
    func readPosition(_ app: SBApplication) -> MusicPositionRead
    /// The current track's artwork: bytes (Music) or a URL (Spotify). `expectedTrackID`
    /// guards against reading the NEXT track's art after a skip.
    func readArtwork(_ app: SBApplication, expectedTrackID: String?) -> MusicArtPayload?
    func send(_ command: MusicCommand, to app: SBApplication)
    func seek(to seconds: Double, in app: SBApplication)
}

/// Play state + position, and when the position was true: the middle of the event's round trip —
/// not when the answer got to the main thread, which can be much later.
struct MusicPositionRead: Sendable {
    var state: MusicPlayState?
    var position: Double?
    var measuredAt: Double?
    var roundTrip: Double = 0

    static func timed(_ read: () -> Double?) -> (position: Double?, measuredAt: Double?, roundTrip: Double) {
        let a = Date().timeIntervalSince1970
        let p = read()
        let b = Date().timeIntervalSince1970
        return (p, (a + b) / 2, max(0, b - a))
    }
}

enum MusicArtPayload: Sendable {
    case data(Data)
    case url(URL)
}
