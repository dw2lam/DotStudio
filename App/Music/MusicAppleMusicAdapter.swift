//  MusicAppleMusicAdapter.swift — Apple Music: its notifications, and its Apple Events (MusicScripting.swift).

import AppKit
import ScriptingBridge

struct MusicAppleMusicAdapter: MusicPlayerAdapter {
    let source = MusicSource.music
    let bundleID = "com.apple.Music"
    let notificationNames = ["com.apple.Music.playerInfo", "com.apple.iTunes.playerInfo"]

    func parse(_ userInfo: [AnyHashable: Any]?) -> MusicReport {
        var r = MusicReport(source: .music)
        guard let info = userInfo else { return r }
        r.state = MusicPlayState(text: MusicPayload.string(MusicPayload.value(info, "Player State", "PlayerState")))
        r.title = MusicPayload.text(MusicPayload.value(info, "Name"))
        r.artist = MusicPayload.text(MusicPayload.value(info, "Artist"))
        r.album = MusicPayload.text(MusicPayload.value(info, "Album"))
        if let ms = MusicPayload.number(MusicPayload.value(info, "Total Time", "TotalTime")), ms > 0 { r.duration = ms / 1000 }
        // Not in today's payload; accepted if a future Music adds it.
        r.position = MusicPayload.number(MusicPayload.value(info, "Playback Position", "Player Position", "Elapsed Time"))
        if let pid = Self.persistentHex(MusicPayload.value(info, "PersistentID", "Persistent ID")) {
            r.trackID = "music:" + pid
        }
        let store = MusicPayload.string(MusicPayload.value(info, "Store URL", "StoreURL"))
        (r.storeTrackID, r.storeAlbumID) = Self.storeIDs(store)
        let location = MusicPayload.string(MusicPayload.value(info, "Location"))
        r.isLocal = r.storeTrackID == nil && r.storeAlbumID == nil
            && (location?.lowercased().hasPrefix("file:") ?? true)
        r.hasTrackFields = r.title != nil || r.trackID != nil
        return r
    }

    /// The payload's signed Int64 (or a string) → the same 16-digit uppercase hex that
    /// AppleScript's `persistent ID` returns, so both paths agree on the track id.
    static func persistentHex(_ v: Any?) -> String? {
        switch v {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return String(format: "%016llX", UInt64(bitPattern: n.int64Value))
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return nil }
            if t.count == 16, t.allSatisfy(\.isHexDigit) { return t.uppercased() }
            if let i = Int64(t) { return String(format: "%016llX", UInt64(bitPattern: i)) }
            if let u = UInt64(t) { return String(format: "%016llX", u) }
            return t.uppercased()
        default: return nil
        }
    }

    /// itms://itunes.com/album?p=<album>&i=<track> or https://music.apple.com/…/<album>?i=<track>.
    static func storeIDs(_ raw: String?) -> (track: String?, album: String?) {
        guard let raw, let c = URLComponents(string: raw) else { return (nil, nil) }
        let items = c.queryItems ?? []
        func digits(_ s: String?) -> String? {
            guard let s, !s.isEmpty, s.allSatisfy(\.isNumber), s != "0" else { return nil }
            return s
        }
        let track = digits(items.first { $0.name == "i" }?.value)
        var album = digits(items.first { $0.name == "p" }?.value)
        if album == nil, let last = c.path.split(separator: "/").last {
            let tail = last.hasPrefix("id") ? String(last.dropFirst(2)) : String(last)
            album = digits(tail)
        }
        return (track, album)
    }

    func readSnapshot(_ app: SBApplication) -> MusicReport? {
        let a = app as MusicAppleMusicScriptable
        var r = MusicReport(source: .music, origin: .appleEvents)
        r.state = MusicPlayerStateCode.playState(a.playerState)
        guard r.state != nil else { return nil }
        if r.state != .stopped, let t = a.currentTrack {
            r.title = t.name
            r.artist = t.artist
            r.album = t.album
            if let d = t.duration, d > 0 { r.duration = d }
            if let pid = t.persistentID, !pid.isEmpty { r.trackID = "music:" + pid.uppercased() }
            (r.position, r.measuredAt, r.roundTrip) = MusicPositionRead.timed { a.playerPosition }
            r.hasTrackFields = r.title != nil || r.trackID != nil   // both nil = the reads failed
        }
        return r
    }

    func readPosition(_ app: SBApplication) -> MusicPositionRead {
        let a = app as MusicAppleMusicScriptable
        let state = MusicPlayerStateCode.playState(a.playerState)
        guard state != nil else { return MusicPositionRead() }
        let (position, at, took) = MusicPositionRead.timed { a.playerPosition }
        return MusicPositionRead(state: state, position: position, measuredAt: at, roundTrip: took)
    }

    func readArtwork(_ app: SBApplication, expectedTrackID: String?) -> MusicArtPayload? {
        let a = app as MusicAppleMusicScriptable
        guard let t = a.currentTrack else { return nil }
        let before = t.persistentID.map { "music:" + $0.uppercased() }
        if let expected = expectedTrackID, let before, before != expected { return nil }
        guard let arts = t.artworks?(), let first = arts.object(at: 0) as? SBObject else { return nil }
        let art = first as MusicAppleMusicArtworkScriptable
        var bytes: Data?
        switch art.rawData {
        case let d as Data: bytes = d
        case let desc as NSAppleEventDescriptor: bytes = desc.data
        default: break
        }
        if bytes == nil || bytes!.isEmpty, let image = art.data, image.isKind(of: NSImage.self) {
            bytes = image.tiffRepresentation
        }
        guard let data = bytes, !data.isEmpty else { return nil }
        // The art must still belong to the track we asked about (a skip mid-read).
        let after = a.currentTrack?.persistentID.map { "music:" + $0.uppercased() }
        if let before, let after, before != after { return nil }
        return .data(data)
    }

    func send(_ command: MusicCommand, to app: SBApplication) {
        let a = app as MusicAppleMusicScriptable
        switch command {
        case .playPause: a.playpause?()
        case .next: a.nextTrack?()
        case .previous: a.backTrack?()
        }
    }

    func seek(to seconds: Double, in app: SBApplication) {
        (app as MusicAppleMusicScriptable).setPlayerPosition?(max(0, seconds))
    }
}
