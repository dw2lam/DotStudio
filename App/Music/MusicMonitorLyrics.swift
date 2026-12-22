//  MusicMonitorLyrics.swift — the active song's lyrics: looked up (MusicLyrics.swift), nudged by the
//  owner, and the position kept exact while they show.

import Foundation

extension MusicMonitor {
    // MARK: - Lyrics

    /// Keeps `lyrics` about the active song: another song (or none, or another layout) drops
    /// them before anything is composed, and a new one is looked up. Cheap when nothing changed.
    func syncLyrics() {
        guard needsLyrics, let src = activeSource, let r = records[src], let t = r.track else { dropLyrics(); return }
        let searchable = !t.isAd && !t.isPodcast && (t.duration ?? 0) > 0
            && !(t.title ?? "").isEmpty && !(t.artist ?? "").isEmpty
        if let l = lyrics, l.key == t.key, !(l.unsearchable && searchable) { return }
        let offset = lyrics?.key == t.key ? lyrics?.offset ?? 0 : 0
        dropLyrics()
        lyrics = Lyrics(key: t.key, status: searchable ? .searching : .missing, offset: offset, unsearchable: !searchable)
        if searchable { startLyrics() }
    }

    func dropLyrics() {
        lyricsTask?.cancel(); lyricsTask = nil
        lyricsRetryItem?.cancel(); lyricsRetryItem = nil
        lyricsGeneration += 1
        lyrics = nil
    }

    func startLyrics(force: Bool = false) {
        lyricsTask?.cancel(); lyricsTask = nil
        lyricsRetryItem?.cancel(); lyricsRetryItem = nil
        guard let lyricsResolver, let key = lyrics?.key,
              let r = activeSource.flatMap({ records[$0] }), let t = r.track, t.key == key else { return }
        let req = MusicLyricsRequest(title: t.title ?? "", artist: t.artist ?? "", album: t.album, duration: t.duration ?? 0,
                                     since: r.trackSince, force: force)
        lyricsGeneration += 1
        let gen = lyricsGeneration
        lyricsTask = Task { [weak self] in
            let outcome = await lyricsResolver.resolve(req)
            guard let self, !Task.isCancelled, self.lyricsGeneration == gen else { return }
            self.lyricsTask = nil
            self.lyricsResolved(outcome, key: key)
        }
    }

    private func lyricsResolved(_ outcome: MusicLyricsOutcome, key: String) {
        guard isMonitoring, var l = lyrics, l.key == key else { return }
        switch outcome {
        case .found(let r): l.result = r; l.status = r.track.timing == .word ? .word : .line
        case .instrumental: l.result = nil; l.status = .instrumental
        case .missing: l.result = nil; l.status = .missing
        case .failed(let after):
            // Words found earlier stay (a lookup asked for by hand that couldn't be made).
            l.status = l.result.map { $0.track.timing == .word ? .word : .line } ?? .offline
            if l.result == nil, l.retries < options.lyricsRetryDelays.count {
                let delay = max(options.lyricsRetryDelays[l.retries], (after ?? 0) + 0.5)
                l.retries += 1
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.isMonitoring, self.lyrics?.key == key, self.lyricsTask == nil else { return }
                        self.logger.write("lyrics: retrying the lookup")
                        self.startLyrics()
                    }
                }
                lyricsRetryItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            }
        }
        lyrics = l
        logger.write("lyrics: \(l.status.rawValue)\(l.result.map { " \($0.fileName), \($0.track.lines.count) lines" } ?? "")")
        commit(force: false)
        updateLyricsClock()
    }

    /// Moves this song's lyrics earlier (+) or later (−), up to a second (more when they're timed
    /// for another length of it: LyricsTrack.reach). Back to 0 with the next song.
    func setLyricsOffset(_ seconds: Double) {
        guard seconds.isFinite, lyrics != nil, lyrics?.key == publishedKey else { return }
        let reach = lyrics?.result?.track.reach ?? 1
        lyrics?.offset = (min(max(seconds, -reach), reach) * 1000).rounded() / 1000
        commit(force: false)
    }

    /// Looks the current song's lyrics up again now, whatever was found before.
    func retryLyrics() {
        guard isMonitoring, let l = lyrics, !l.unsearchable, lyricsTask == nil else { return }
        lyrics?.retries = 0
        if l.result == nil { lyrics?.status = .searching }
        startLyrics(force: true)
        commit(force: false)
    }

    // MARK: - Lyrics: exact position

    /// Exact reads are worth making: timed lyrics up (or on their way), the song playing, and
    /// Automation already allowed (never asked for this). A view's 1 s poll does it by itself.
    private var wantsExactPosition: Bool {
        guard isMonitoring, sleptAt == nil, let l = lyrics, l.status == .word || l.status == .line || l.status == .searching,
              let src = activeSource, records[src]?.isPlaying == true else { return false }
        return canUseAppleEvents(src)
    }

    /// The song started, resumed or jumped: read the position again once the player has settled.
    func settlePosition() {
        settleItems.forEach { $0.cancel() }
        settleItems.removeAll()
        guard lyrics != nil else { return }
        settleItems = options.lyricsSettleDelays.map { delay in
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.wantsExactPosition, let src = self.activeSource else { return }
                    self.readPosition(src)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    func updateLyricsClock() {
        let follows = isMonitoring && lyrics != nil && activeSource.flatMap { records[$0]?.isPlaying } == true
        if follows, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Lyrics follow the song")
        } else if !follows, let a = awake {
            ProcessInfo.processInfo.endActivity(a); awake = nil
        }
        let want = wantsExactPosition && pollTimer == nil
        if want, lyricsClock == nil {
            let t = Timer(timeInterval: options.lyricsClockInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.wantsExactPosition, let src = self.activeSource else { return }
                    self.lyricsClockTicks += 1
                    self.readPosition(src)
                }
            }
            t.tolerance = options.lyricsClockInterval * 0.15
            RunLoop.main.add(t, forMode: .common)
            lyricsClock = t
        } else if !want, lyricsClock != nil {
            lyricsClock?.invalidate(); lyricsClock = nil
        }
    }

    func stopLyricsClock() {
        if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        lyricsClock?.invalidate(); lyricsClock = nil
        settleItems.forEach { $0.cancel() }
        settleItems.removeAll()
    }
}
