//  MusicMonitorRecord.swift — what MusicMonitor keeps about each player: its song, where it is in
//  it, the click waiting for an answer; and about the active song's lyrics.

import Foundation

extension MusicMonitor {
    struct Track: Equatable {
        /// The player's ID for it (or what it's called, without one).
        var id: String
        /// One per song: a stream keeps its ID from song to song, so there it's the song's name too.
        var key: String
        var title: String?
        var artist: String?
        var album: String?
        var duration: Double?
        var trackID: String?
        var storeTrackID: String?
        var storeAlbumID: String?
        var isLocal = false
        var isAd = false
        var isEpisode = false
        /// NotchTune's heuristic: anything over 15 minutes is long-form.
        var isPodcast: Bool { isEpisode || (duration ?? 0) > 15 * 60 }

        init(_ r: MusicReport) {
            title = r.title; artist = r.artist; album = r.album; duration = r.duration
            trackID = r.trackID; storeTrackID = r.storeTrackID; storeAlbumID = r.storeAlbumID
            isLocal = r.isLocal; isAd = r.isAd; isEpisode = r.isEpisode
            id = r.trackID.map { "\(r.source.rawValue)|\($0)" }
                ?? "\(r.source.rawValue)|meta|\(r.title ?? "")|\(r.artist ?? "")|\(r.album ?? "")"
            key = id
            if isStream { key += "|\(title ?? "")|\(artist ?? "")" }
        }

        /// Internet radio: an ID, but no length.
        var isStream: Bool { trackID != nil && (duration ?? 0) <= 0 }

        /// `o`, reported under the same ID, is a stream's next song: another title or artist, not
        /// just one that was missing.
        func isStreamsNext(_ o: Track) -> Bool {
            func differ(_ a: String?, _ b: String?) -> Bool {
                let x = (a ?? "").trimmingCharacters(in: .whitespaces), y = (b ?? "").trimmingCharacters(in: .whitespaces)
                return !x.isEmpty && !y.isEmpty && x != y
            }
            return isStream && o.isStream && (differ(title, o.title) || differ(artist, o.artist))
        }

        /// Later reports may fill in fields an earlier one lacked (AE snapshot vs payload).
        mutating func merge(_ o: Track) {
            if duration == nil || (o.duration ?? 0) > 0 { duration = o.duration ?? duration }
            if (artist ?? "").isEmpty { artist = o.artist }
            if (album ?? "").isEmpty { album = o.album }
            storeTrackID = storeTrackID ?? o.storeTrackID
            storeAlbumID = storeAlbumID ?? o.storeAlbumID
        }
    }

    struct Record {
        let source: MusicSource
        var pid: pid_t?
        var running = false
        var track: Track?
        var isPlaying = false
        var position: Double = 0
        var positionAt: Double = 0
        var approximate = false
        /// When the song, its play state or its position last changed by a notification or a
        /// click (or the player quit): what Apple Events read before that is about what was.
        var jumpedAt: Double = 0
        /// When this became the player's track.
        var trackSince = Date.distantPast
        var pausedAt: Double?
        /// Last transition into playing (auto source = most recent wins).
        var playStartedAt: Double = 0
        /// Last moment seen playing (auto source fallback when nothing plays).
        var lastPlayingAt: Double = 0
        var art: MusicArtResult?
        var artKey: String?
        /// Transient cover-lookup failures for this track (drives the retry backoff).
        var artRetries = 0
        var pending: (playing: Bool, until: Date)?
        /// When the open play/pause window started (caps holding it open while asking).
        var pendingClickAt: Date?
        /// The player's own last word on play state (with the position it implied) — what a
        /// click that never reaches the player is reverted to, window or not.
        var reported: (playing: Bool, position: Double, positionAt: Double, pausedAt: Double?)?
        /// The player's last report that the pending window overruled (and when it came) —
        /// applied when the window closes unless the player agreed (or was read) meanwhile.
        var overruled: (report: MusicReport, at: Double)?
        /// Bumped on every ingested report (a replay must not overwrite a newer one).
        var reports = 0
        /// Reads in a row that named no song, and whether another is due (Options.blankRetryDelays).
        var blankReads = 0
        var blankRetryDue = false
        var automation: MusicAutomationStatus = .unknown
        var automationCheckedAt: Date?
        var askedAutomation = false
        /// macOS's Automation prompt for this player is up (one at a time).
        var permissionAsking = false
        /// Clicks made while the prompt is up, coalesced: the last Next/Previous, and whether
        /// the play/pause clicks add up to a toggle.
        var deferredSkip: MusicCommand?
        var deferredToggle = false

        init(source: MusicSource) { self.source = source }

        /// No click waits for the player any more (and no report was held back for it).
        mutating func forgetClick() { pending = nil; overruled = nil; pendingClickAt = nil }

        func elapsed(at t: Double) -> Double {
            var p = position
            if isPlaying { p += max(0, t - positionAt) }
            if let d = track?.duration, d > 0 { p = min(p, d) }
            return max(0, p)
        }
    }

    struct Lyrics {
        /// Track.key: lyrics are only ever published with the track they belong to.
        var key: String
        var status: LyricsStatus = .searching
        var result: MusicLyricsResult?
        var offset = 0.0
        var retries = 0
        /// Had no title, artist or length to look up by (they may still come).
        var unsearchable = false
    }
}
