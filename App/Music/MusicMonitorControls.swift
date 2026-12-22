//  MusicMonitorControls.swift — Play/Pause, Next and Previous: shown at once, sent when Automation
//  allows it, and put back when a player never got them.

import Foundation

extension MusicMonitor {
    // MARK: - Controls

    /// Play/pause the player on show (or `source`). Flips the UI at once; a contradicting
    /// report within 1.5 s is ignored. Returns false when it can't be sent (not running,
    /// Automation denied, Apple Events off).
    @discardableResult
    func playPause(_ source: MusicSource? = nil) -> Bool {
        guard let src = source ?? shownSource, var r = records[src], r.track != nil else { return false }
        guard sendable(src) else { return false }
        let now = Date().timeIntervalSince1970
        let target = !r.isPlaying
        r.position = r.elapsed(at: now); r.positionAt = now; r.jumpedAt = now
        r.isPlaying = target
        if target { r.pausedAt = nil; r.playStartedAt = now; r.lastPlayingAt = now }
        else { r.pausedAt = now; r.lastPlayingAt = now }
        r.pending = (target, Date().addingTimeInterval(options.pendingWindow))
        r.pendingClickAt = Date()
        r.overruled = nil
        records[src] = r
        schedulePendingExpiry(src)
        logger.write("control \(src.rawValue): playPause → \(target ? "playing" : "paused") (optimistic)")
        afterChange(userAction: true)
        send(.playPause, to: src)
        return true
    }

    private func schedulePendingExpiry(_ source: MusicSource) {
        pendingItems[source]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.pendingExpired(source) }
        }
        pendingItems[source] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + options.pendingWindow + 0.05, execute: item)
    }

    /// The optimistic window closed and the player never agreed (an agreeing report clears
    /// `pending`). Re-sync: an exact Apple Events read when possible (controls need them
    /// anyway); failing that, apply the player's last overruled report.
    private func pendingExpired(_ source: MusicSource) {
        pendingItems[source] = nil
        guard isMonitoring, var r = records[source], let p = r.pending else { return }
        if Date() < p.until { schedulePendingExpiry(source); return }
        // The click is waiting on macOS's Automation prompt: keep the window open until it's
        // answered (capped) — the player can't have agreed yet, and its reports are stale.
        if r.permissionAsking, r.deferredToggle,
           Date().timeIntervalSince(r.pendingClickAt ?? .distantPast) < options.pendingWindowWhileAsking {
            r.pending = (p.playing, Date().addingTimeInterval(options.pendingWindow))
            records[source] = r
            schedulePendingExpiry(source)
            return
        }
        let overruled = r.overruled
        let seen = r.reports
        r.pending = nil; r.overruled = nil; r.pendingClickAt = nil
        records[source] = r
        logger.write("\(source.rawValue): play/pause window closed without the player agreeing — re-syncing")
        readPosition(source) { [weak self] gotState in
            guard let self, !gotState, self.isMonitoring, let (report, at) = overruled,
                  let r = self.records[source], r.reports == seen else { return }
            var replay = report
            if replay.state == .playing, let pos = replay.position {
                replay.position = pos + max(0, Date().timeIntervalSince1970 - at)   // measured `at`
            }
            self.logger.write("\(source.rawValue): applying the player's last report ('\(replay.state?.rawValue ?? "?")')")
            self.ingest(replay)
        }
    }

    @discardableResult
    func next(_ source: MusicSource? = nil) -> Bool { command(.next, source) }

    @discardableResult
    func previous(_ source: MusicSource? = nil) -> Bool { command(.previous, source) }

    /// Podcasts: jump by ± seconds (the UI's 15 s buttons).
    @discardableResult
    func skip(seconds: Double, _ source: MusicSource? = nil) -> Bool {
        guard let src = source ?? shownSource, var r = records[src], r.track != nil, sendable(src),
              let pid = pid(for: src), let adapter = adapters[src] else { return false }
        let now = Date().timeIntervalSince1970
        let target = max(0, min(r.elapsed(at: now) + seconds, (r.track?.duration ?? .infinity) - 1))
        r.position = target; r.positionAt = now; r.jumpedAt = now
        records[src] = r
        afterChange(userAction: true)
        settlePosition()
        let ae = appleEvents
        ae.queue.async { _ = ae.performOnQueue(src, pid: pid, timeout: ae.config.commandTimeout) { adapter.seek(to: target, in: $0) } }
        return true
    }

    private func command(_ cmd: MusicCommand, _ source: MusicSource?) -> Bool {
        guard let src = source ?? shownSource, records[src]?.track != nil, sendable(src) else { return false }
        logger.write("control \(src.rawValue): \(cmd.rawValue)")
        // Whatever the player reports next is about the new track: no click to honour.
        records[src]?.pending = nil; records[src]?.overruled = nil; records[src]?.pendingClickAt = nil
        pendingItems.removeValue(forKey: src)?.cancel()
        send(cmd, to: src)
        return true
    }

    private func sendable(_ source: MusicSource) -> Bool {
        isMonitoring && options.appleEvents.enabled && pid(for: source) != nil && records[source]?.automation != .denied
    }

    private func send(_ cmd: MusicCommand, to source: MusicSource) {
        guard pid(for: source) != nil, var r = records[source] else { return }
        guard r.automation == .allowed else {
            // A click is consent to ask. The command waits for the answer — coalesced with any
            // other clicks meanwhile — instead of sitting in the Apple Events queue behind it.
            switch cmd {
            case .playPause: r.deferredToggle.toggle()
            case .next, .previous: r.deferredSkip = cmd
            }
            records[source] = r
            logger.write("control \(source.rawValue): \(cmd.rawValue) waits for Automation")
            requestAutomation(for: source)   // no-op while the prompt is already up
            return
        }
        enqueueCommand(cmd, to: source)
    }

    /// Hands `cmd` to the Apple Events queue. One still queued `commandMaxQueueDelay` after
    /// the click (a hung player held the queue) is dropped rather than fired late.
    func enqueueCommand(_ cmd: MusicCommand, to source: MusicSource) {
        guard let pid = pid(for: source), let adapter = adapters[source] else { return }
        let ae = appleEvents
        let queuedAt = Date()
        ae.queue.async { [weak self] in
            var err = 0
            let late = Date().timeIntervalSince(queuedAt) > ae.config.commandMaxQueueDelay
            if !late {
                _ = ae.performOnQueue(source, pid: pid, timeout: ae.config.commandTimeout, errorCode: &err) { app -> Bool? in
                    adapter.send(cmd, to: app)
                    return true
                }
                if err == 0, ae.config.enabled { ae.noteCommand(cmd, to: source) }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isMonitoring, ae === self.appleEvents else { return }
                    if late {
                        self.logger.write("control \(source.rawValue): \(cmd.rawValue) dropped — waited too long in the queue")
                        if cmd == .playPause { self.revertOptimistic(source) }
                        return
                    }
                    self.noteAppleEventError(err, source: source)
                    if err != 0 {
                        self.logger.write("control \(source.rawValue): \(cmd.rawValue) failed (\(err))")
                        if cmd == .playPause { self.revertOptimistic(source) }
                    } else if source == .music {
                        // Music's notifications carry no position: re-read it once things settle.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            MainActor.assumeIsolated { self.readPosition(source) }
                        }
                    }
                }
            }
        }
    }

    /// A play/pause click that never reached the player (Automation refused — possibly long
    /// after the optimistic window closed —, an event error, dropped as too late): show what
    /// the player itself last said, whether or not the window is still open.
    func revertOptimistic(_ source: MusicSource) {
        guard var r = records[source], r.track != nil else { return }
        let hadPending = r.pending != nil
        r.pending = nil; r.overruled = nil; r.pendingClickAt = nil
        pendingItems.removeValue(forKey: source)?.cancel()
        let now = Date().timeIntervalSince1970
        if let said = r.reported {
            guard said.playing != r.isPlaying else { records[source] = r; afterChange(); return }
            r.isPlaying = said.playing
            if said.playing {
                var p = said.position + max(0, now - said.positionAt)
                if let d = r.track?.duration, d > 0 { p = min(p, d) }
                r.position = p; r.positionAt = now
                r.pausedAt = nil; r.lastPlayingAt = now
            } else {
                r.position = said.position; r.positionAt = now
                r.pausedAt = said.pausedAt ?? now
            }
        } else if hadPending {
            r.position = r.elapsed(at: now); r.positionAt = now
            r.isPlaying.toggle()
            if r.isPlaying { r.pausedAt = nil } else { r.pausedAt = now }
        } else {
            records[source] = r
            return
        }
        records[source] = r
        logger.write("\(source.rawValue): play/pause didn't reach the player — back to its last report (\(r.isPlaying ? "playing" : "paused"))")
        afterChange()
    }
}
