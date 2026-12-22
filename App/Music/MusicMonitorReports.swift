//  MusicMonitorReports.swift — what the players say, by notification or read, folded into their
//  records (`ingest`): the song, playing or paused, and where it is.

import Foundation

extension MusicMonitor {
    private func adapter(forNotification name: String) -> MusicPlayerAdapter? {
        let real = name.hasPrefix(options.notificationPrefix) ? String(name.dropFirst(options.notificationPrefix.count)) : name
        return adapters.values.first { $0.notificationNames.contains(real) }
    }

    func received(name: String, userInfo: [AnyHashable: Any]?) {
        guard isMonitoring, let adapter = adapter(forNotification: name) else { return }
        let report = adapter.parse(userInfo)
        let source = adapter.source
        logger.write("notify \(source.rawValue): state=\(report.state?.rawValue ?? "?") title=\(report.title ?? "∅") id=\(report.trackID ?? "∅") pos=\(report.position.map { String(format: "%.1f", $0) } ?? "∅") dur=\(report.duration.map { String(format: "%.1f", $0) } ?? "∅")")
        // A player that posts is running (pid comes from NSWorkspace, or the test override).
        if report.state != .stopped, records[source]?.running == false { records[source]?.running = true }
        ingest(report)

        guard report.state == .playing || report.state == .paused else { return }
        if records[source]?.automationCheckedAt.map({ Date().timeIntervalSince($0) > 30 }) ?? true {
            refreshAutomation(source) { [weak self] in self?.maybeAutoRequest(source) }
        } else {
            maybeAutoRequest(source)
        }
        // Music's payload has no position: one exact read when allowed.
        if source == .music, report.position == nil, canUseAppleEvents(source) {
            readPosition(source)
        }
        if source == activeSource { settlePosition() }
    }

    // MARK: - State machine

    func clearTrack(_ source: MusicSource) {
        artTasks[source]?.cancel(); artTasks[source] = nil
        artRetryItems.removeValue(forKey: source)?.cancel()
        pendingItems.removeValue(forKey: source)?.cancel()
        artGeneration[source, default: 0] += 1
        guard var r = records[source] else { return }
        r.track = nil; r.art = nil; r.artKey = nil; r.artRetries = 0
        r.isPlaying = false; r.pausedAt = nil; r.pending = nil; r.overruled = nil
        r.pendingClickAt = nil; r.reported = nil
        r.reports += 1
        r.position = 0; r.positionAt = 0; r.approximate = false
        records[source] = r
    }

    /// Folds one observation into the player's record. Pure bookkeeping + scheduling.
    func ingest(_ report: MusicReport) {
        let source = report.source
        guard var r = records[source] else { return }
        let now = Date().timeIntervalSince1970

        if report.state == .stopped {
            logger.write("\(source.rawValue): stopped → clear")
            clearTrack(source)
            if report.origin == .notification { records[source]?.jumpedAt = now }
            afterChange()
            return
        }
        if report.state == nil && report.isEmptyTrack {
            // Garbage / unknown shape: no recognisable state and no title. Don't let it
            // clear a good track.
            logger.write("\(source.rawValue): ignored payload (no recognisable state or title)")
            return
        }
        // Newer information than any report the pending window held back (see pendingExpired).
        records[source]?.reports += 1
        r.reports += 1
        if report.state != nil && report.hasTrackFields && report.isEmptyTrack {
            if r.track != nil { logger.write("\(source.rawValue): empty track → nothing playing") }
            clearTrack(source)
            if report.origin == .notification { records[source]?.jumpedAt = now }
            afterChange()
            return
        }

        // When the position was true: a timed read says, a report is about now.
        let measured = min(report.measuredAt ?? now, now)
        var trackChanged = false
        let firstSighting = r.track == nil
        if report.hasTrackFields {
            let incoming = Track(report)
            // (Only a stream's own posts say what's on: read by Apple Events, it may be the station's name.)
            let nextOnStream = report.origin == .notification && r.track?.isStreamsNext(incoming) == true
            if r.track?.id != incoming.id || nextOnStream {
                r.track = incoming
                r.position = report.position.map { min($0, incoming.duration ?? $0) } ?? 0
                r.positionAt = report.position == nil ? now : measured
                r.approximate = report.position == nil
                r.trackSince = Date()
                r.art = nil; r.artKey = nil; r.artRetries = 0
                r.blankReads = 0
                artRetryItems.removeValue(forKey: source)?.cancel()
                trackChanged = true
            } else {
                r.track?.merge(incoming)
            }
        } else if r.track == nil {
            // A bare state change about a track we never saw: nothing to show yet. The player is
            // asked for it, but when that was its answer, not straight away again.
            if report.origin == .notification { r.blankReads = 0 }
            records[source] = r
            if report.origin == .appleEvents {
                retryBlankRead(source)
            } else if canUseAppleEvents(source) {
                readSnapshot(source, reason: "unknown track")
            }
            return
        }

        // Play state, honouring an optimistic play/pause click: inside the window a report
        // that contradicts the click is held back (a stale echo would flicker the button) —
        // but a NEW track always wins (an echo names the track that was playing), and an
        // overruled report is applied when the window closes (pendingExpired).
        let wasPlaying = r.isPlaying
        var playing = report.state.map { $0 == .playing } ?? wasPlaying
        var heldBack = false
        if trackChanged, r.pending != nil {
            r.pending = nil; r.overruled = nil; r.pendingClickAt = nil
            pendingItems.removeValue(forKey: source)?.cancel()
        }
        if let p = r.pending, let said = report.state {
            if Date() < p.until, (said == .playing) != p.playing {
                playing = wasPlaying
                heldBack = true
                r.overruled = (report, now)
                logger.write("\(source.rawValue): '\(said.rawValue)' held back (play/pause click pending)")
            } else {
                r.pending = nil; r.overruled = nil; r.pendingClickAt = nil
                pendingItems.removeValue(forKey: source)?.cancel()
            }
        }
        // What the player itself says, for reverting a click that never reaches it.
        let previouslyReported = r.reported

        // Position.
        var jumped = false
        if !trackChanged {
            let extrapolated = r.elapsed(at: now)
            if let pos = report.position {
                // Small differences don't show on a progress bar, so they aren't worth a write;
                // words lit at the wrong moment do. (A read is only as good as its round trip.)
                let slack = lyrics == nil ? 1.5 : report.origin == .appleEvents ? max(0.08, report.roundTrip / 2) : 0.25
                let expected = extrapolated - (wasPlaying ? now - measured : 0)
                if report.origin == .appleEvents, measured < r.jumpedAt {
                    // A snapshot from before the last change: not about this.
                } else if wasPlaying != playing || r.approximate || abs(pos - expected) > slack {
                    r.position = pos; r.positionAt = measured; r.approximate = false
                    jumped = true                                         // a seek, say
                }
            } else if wasPlaying != playing {
                r.position = extrapolated; r.positionAt = now          // freeze / resume
            } else if playing, let d = r.track?.duration, d > 0, extrapolated >= d - 1.5 {
                r.position = 0; r.positionAt = now                    // same track again (repeat one)
            }
        }

        if trackChanged || (report.origin == .notification && (jumped || wasPlaying != playing)) { r.jumpedAt = now }

        // Play / pause transitions.
        if playing {
            if !wasPlaying || trackChanged { r.playStartedAt = now }
            r.pausedAt = nil
            r.lastPlayingAt = now
        } else {
            if wasPlaying {
                r.pausedAt = now
                r.lastPlayingAt = now
            } else if firstSighting && report.origin == .appleEvents {
                // Found paused at launch: we don't know since when — don't linger it.
                r.pausedAt = now - 86_400
            } else if trackChanged || r.pausedAt == nil {
                r.pausedAt = now                                      // the user just changed it
            }
        }
        r.isPlaying = playing
        if report.state != nil { r.running = true }
        if heldBack, let said = report.state {
            let saidPlaying = said == .playing
            let implied = report.position
                ?? previouslyReported.map { $0.playing ? $0.position + max(0, now - $0.positionAt) : $0.position }
                ?? r.position
            let saidPausedAt = saidPlaying ? nil : (previouslyReported?.playing == false ? previouslyReported?.pausedAt : now)
            r.reported = (saidPlaying, implied, now, saidPausedAt)
        } else if report.state != nil || trackChanged {
            r.reported = (r.isPlaying, r.position, r.positionAt, r.pausedAt)
        }
        records[source] = r

        if trackChanged {
            logger.write("\(source.rawValue): track → \(r.track?.title ?? "") — \(r.track?.artist ?? "") [\(r.track?.trackID ?? "no id")]\(r.track?.isPodcast == true ? " (podcast)" : "")")
            startArt(source)
        } else {
            if wasPlaying != playing {
                logger.write("\(source.rawValue): \(playing ? "playing" : "paused") at \(String(format: "%.1f", r.position))s")
            }
            // Resumed with a cover that failed to load (offline): try again now rather than
            // at the next backoff step — the network is likelier back.
            if playing, !wasPlaying, r.art == nil, artRetryItems[source] != nil, artTasks[source] == nil {
                artRetryItems.removeValue(forKey: source)?.cancel()
                startArt(source)
            }
            if playing, !wasPlaying, source == activeSource, lyrics?.status == .offline, lyricsTask == nil { startLyrics() }
        }
        afterChange()
    }

    /// Asked, the player named no song (it may be between two): asked again later, a few times.
    private func retryBlankRead(_ source: MusicSource) {
        guard let r = records[source], !r.blankRetryDue, r.blankReads < options.blankRetryDelays.count else { return }
        records[source]?.blankReads += 1
        records[source]?.blankRetryDue = true
        let ae = appleEvents
        DispatchQueue.main.asyncAfter(deadline: .now() + options.blankRetryDelays[r.blankReads]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isMonitoring, ae === self.appleEvents else { return }
                self.records[source]?.blankRetryDue = false
                if self.records[source]?.track == nil { self.readSnapshot(source, reason: "unknown track") }
            }
        }
    }
}
