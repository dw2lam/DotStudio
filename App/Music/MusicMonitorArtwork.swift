//  MusicMonitorArtwork.swift — asks for the song's cover (MusicArtwork.swift), and again when that failed.

import Foundation

extension MusicMonitor {
    // MARK: - Artwork

    func startArt(_ source: MusicSource) {
        artTasks[source]?.cancel()
        artTasks[source] = nil
        artRetryItems.removeValue(forKey: source)?.cancel()
        guard let resolver, let r = records[source], let t = r.track else { return }
        var req = MusicArtRequest(source: source, trackKey: t.key)
        req.trackID = t.trackID; req.title = t.title; req.artist = t.artist; req.album = t.album
        req.storeTrackID = t.storeTrackID; req.storeAlbumID = t.storeAlbumID
        req.isLocal = t.isLocal; req.isAd = t.isAd; req.isEpisode = t.isEpisode; req.isStream = t.isStream
        req.useAppleEvents = canUseAppleEvents(source)
        req.pid = pid(for: source)
        req.paused = !r.isPlaying
        let gen = artGeneration[source, default: 0] + 1
        artGeneration[source] = gen
        let key = t.key
        artTasks[source] = Task { [weak self] in
            let outcome = await resolver.resolve(req)
            guard let self, !Task.isCancelled, self.artGeneration[source] == gen else { return }
            self.artTasks[source] = nil
            self.artResolved(outcome, source: source, key: key)
        }
    }

    private func artResolved(_ outcome: MusicArtOutcome, source: MusicSource, key: String) {
        guard var r = records[source], r.track?.key == key else { return }
        let result = outcome.result
        // A retry that failed again keeps whatever the track already had.
        if result != nil || r.artKey != key { r.art = result }
        r.artKey = key
        records[source] = r
        logger.write("\(source.rawValue): art \(result.map { "\($0.origin) \($0.fileName), \($0.palette.count) colours" } ?? (outcome.isFailure ? "lookup failed — placeholder for now" : "none (placeholder)"))")
        if outcome.isFailure, r.art == nil { scheduleArtRetry(source, key: key) }
        updateActive()
        commit(force: false)
    }

    /// Offline (Wi-Fi still reconnecting after wake/login): retry with backoff while the same
    /// track stays current — and at once if it's resumed meanwhile (see ingest).
    private func scheduleArtRetry(_ source: MusicSource, key: String) {
        guard let r = records[source], r.artRetries < options.artRetryDelays.count else {
            logger.write("\(source.rawValue): cover lookups keep failing — placeholder for this track")
            return
        }
        let delay = options.artRetryDelays[r.artRetries]
        records[source]?.artRetries += 1
        artRetryItems[source]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isMonitoring else { return }
                self.artRetryItems[source] = nil
                guard let r = self.records[source], r.track?.key == key, r.art == nil, self.artTasks[source] == nil else { return }
                self.logger.write("\(source.rawValue): retrying the cover lookup")
                self.startArt(source)
            }
        }
        artRetryItems[source] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
