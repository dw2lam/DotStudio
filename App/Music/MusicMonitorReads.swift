//  MusicMonitorReads.swift — Apple Events to the players: reading the song and the position, and
//  the Automation permission they need.

import AppKit

extension MusicMonitor {
    // MARK: - Apple Events reads

    func readSnapshot(_ source: MusicSource, reason: String) {
        guard isMonitoring, canUseAppleEvents(source), let pid = pid(for: source), let adapter = adapters[source] else { return }
        let ae = appleEvents
        ae.queue.async { [weak self] in
            var err = 0
            let startedAt = Date().timeIntervalSince1970
            let report = ae.performOnQueue(source, pid: pid, errorCode: &err) { adapter.readSnapshot($0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isMonitoring, ae === self.appleEvents else { return }
                    self.snapshotRead(report, errorCode: err, source: source, reason: reason, startedAt: startedAt)
                }
            }
        }
    }

    /// A snapshot read came back (also a test entry point). Ingested only if every event in
    /// it succeeded — see MusicReport.acceptingAppleEventsRead — and nothing changed since it
    /// began (the next song, a click): it would bring back the one before.
    func snapshotRead(_ raw: MusicReport?, errorCode err: Int, source: MusicSource, reason: String, startedAt: Double? = nil) {
        guard isMonitoring else { return }
        noteAppleEventError(err, source: source)
        if let startedAt, let r = records[source], startedAt < r.jumpedAt {
            logger.write("AE snapshot \(source.rawValue) (\(reason)) dropped: something changed meanwhile")
            return
        }
        guard let report = MusicReport.acceptingAppleEventsRead(raw, errorCode: err) else {
            if raw != nil { logger.write("AE snapshot \(source.rawValue) (\(reason)) dropped: an event failed (\(err))") }
            return
        }
        logger.write("AE snapshot \(source.rawValue) (\(reason)): \(report.state?.rawValue ?? "?") \(report.title ?? "∅")")
        ingest(report)
    }

    /// One exact read of play state + position. `completion(true)` when it produced a state.
    func readPosition(_ source: MusicSource, completion: (@MainActor (Bool) -> Void)? = nil) {
        guard isMonitoring, canUseAppleEvents(source), let pid = pid(for: source), let adapter = adapters[source] else {
            completion?(false); return
        }
        let ae = appleEvents
        ae.queue.async { [weak self] in
            var err = 0
            let read = ae.performOnQueue(source, pid: pid, errorCode: &err) { adapter.readPosition($0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    var got = false
                    defer { completion?(got) }
                    guard let self else { return }
                    got = self.positionRead(read.map { ($0.state, $0.position) }, errorCode: err, source: source,
                                            measuredAt: read?.measuredAt, roundTrip: read?.roundTrip ?? 0)
                }
            }
        }
    }

    /// A play state + position read came back (also a test entry point). Returns whether it
    /// was ingested (dropped when any event in it failed).
    @discardableResult
    func positionRead(_ read: (MusicPlayState?, Double?)?, errorCode err: Int, source: MusicSource,
                      measuredAt: Double? = nil, roundTrip: Double = 0) -> Bool {
        guard isMonitoring else { return false }
        noteAppleEventError(err, source: source)
        // Measured before the last change (a seek, a click, the next song): about what was.
        if let measuredAt, let r = records[source], measuredAt < r.jumpedAt { return false }
        var raw: MusicReport?
        if let (state, position) = read {
            var r = MusicReport(source: source, origin: .appleEvents)
            r.state = state
            r.position = position
            r.measuredAt = measuredAt
            r.roundTrip = roundTrip
            raw = r
        }
        guard let report = MusicReport.acceptingAppleEventsRead(raw, errorCode: err) else {
            if raw != nil { logger.write("AE position \(source.rawValue) dropped: an event failed (\(err))") }
            return false
        }
        ingest(report)
        return true
    }

    func noteAppleEventError(_ code: Int, source: MusicSource) {
        guard code != 0 else { return }
        let status: MusicAutomationStatus?
        switch code {
        case Int(errAEEventNotPermitted): status = .denied
        case Int(errAEEventWouldRequireUserConsent): status = .notDetermined
        default: status = nil
        }
        logger.write("AE \(source.rawValue) error \(code)")
        if let status, records[source]?.automation != status {
            records[source]?.automation = status
            publishStatuses()
            updatePollTimer()
            updateLyricsClock()
        }
    }

    // MARK: - Automation permission

    /// Re-checks without prompting (paced to once per 20 s unless `force`).
    func refreshAutomationStatus() { refreshAutomationForRunning(force: true) }

    func refreshAutomationForRunning(force: Bool) {
        guard isMonitoring else { return }
        for source in [MusicSource.spotify, .music] where pid(for: source) != nil {
            refreshAutomation(source, force: force)
        }
    }

    /// `snapshot`: the caller wants the player's full state read afterwards (start, launch) —
    /// read exactly once here, instead of also via automationChanged's "newly allowed" read.
    func refreshAutomation(_ source: MusicSource, force: Bool = false, snapshot reason: String? = nil,
                                   then: (@MainActor () -> Void)? = nil) {
        let finish: @MainActor () -> Void = { [weak self] in
            if let reason { self?.readSnapshot(source, reason: reason) }
            then?()
        }
        guard isMonitoring, options.appleEvents.enabled, let pid = pid(for: source) else { finish(); return }
        if !force, let at = records[source]?.automationCheckedAt, Date().timeIntervalSince(at) < 20 { finish(); return }
        records[source]?.automationCheckedAt = Date()
        let ae = appleEvents
        ae.queue.async { [weak self] in
            let status = ae.permissionStatusOnQueue(source, pid: pid)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isMonitoring else { return }
                    self.automationChanged(source, to: status, snapshot: reason == nil)
                    finish()
                }
            }
        }
    }

    /// First sign of playback (a player reported Playing) and macOS hasn't asked yet: ask
    /// once per session, so the card gets exact progress and art from then on.
    func maybeAutoRequest(_ source: MusicSource) {
        guard options.autoRequestsAutomation, let r = records[source], r.isPlaying,
              r.automation == .notDetermined, !r.askedAutomation, pid(for: source) != nil else { return }
        requestAutomation(for: source)
    }

    /// Asks macOS for permission to control `source` — shows the system prompt if the user
    /// hasn't answered yet. Only for a running player; never launches it.
    /// The prompt blocks its thread until answered, so it runs on `permissionQueue`: reads,
    /// artwork and controls (both players) keep using `queue` meanwhile. One at a time per
    /// player; controls clicked meanwhile wait, coalesced, for the answer (flushDeferred).
    func requestAutomation(for source: MusicSource) {
        guard isMonitoring, options.appleEvents.enabled, let pid = pid(for: source) else { return }
        records[source]?.askedAutomation = true
        guard records[source]?.permissionAsking == false else { return }
        records[source]?.permissionAsking = true
        logger.write("automation: asking for \(source.rawValue)")
        let ae = appleEvents
        ae.permissionQueue.async { [weak self] in
            let status = ae.requestPermissionOnQueue(source, pid: pid)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isMonitoring, ae === self.appleEvents else { return }
                    self.records[source]?.permissionAsking = false
                    self.records[source]?.automationCheckedAt = Date()
                    self.logger.write("automation: \(source.rawValue) answered \(status.rawValue)")
                    self.automationChanged(source, to: status)
                    self.flushDeferred(source, allowed: status == .allowed)
                }
            }
        }
    }

    /// True while macOS's Automation prompt for `source` waits for an answer.
    func isAskingAutomation(_ source: MusicSource) -> Bool { records[source]?.permissionAsking ?? false }

    /// The prompt was answered: send what was clicked meanwhile (coalesced), or — refused —
    /// drop it and put back what the player last said.
    private func flushDeferred(_ source: MusicSource, allowed: Bool) {
        guard var r = records[source] else { return }
        let skip = r.deferredSkip, toggle = r.deferredToggle
        r.deferredSkip = nil; r.deferredToggle = false
        records[source] = r
        guard skip != nil || toggle else { return }
        if allowed {
            if let skip { enqueueCommand(skip, to: source) }
            if toggle { enqueueCommand(.playPause, to: source) }
        } else {
            logger.write("control \(source.rawValue): dropped (Automation \(records[source]?.automation.rawValue ?? "?"))")
            if toggle { revertOptimistic(source) }
        }
    }

    private func automationChanged(_ source: MusicSource, to status: MusicAutomationStatus, snapshot: Bool = true) {
        guard var r = records[source] else { return }
        let old = r.automation
        r.automation = status
        records[source] = r
        guard old != status else { return }
        logger.write("automation \(source.rawValue): \(old.rawValue) → \(status.rawValue)")
        publishStatuses()
        updatePollTimer()
        updateLyricsClock()
        if status == .allowed {
            // Newly allowed: exact state now (unless the caller reads it anyway), and upgrade
            // a missing cover.
            if snapshot { readSnapshot(source, reason: "allowed") }
            if r.track != nil, r.art == nil, artTasks[source] == nil { startArt(source) }
        }
    }

    /// Opens System Settings → Privacy & Security → Automation.
    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Position updates (UI-driven)

    /// A view that shows live progress calls this on appear (counted: overlapping views during
    /// a cross-fade are fine). Polls the exact position once a second, only while Apple
    /// Events are allowed for the active player; otherwise views extrapolate from `state`.
    func beginPositionUpdates() {
        positionClients += 1
        updatePollTimer()
        updateLyricsClock()
    }

    func endPositionUpdates() {
        positionClients = max(0, positionClients - 1)
        updatePollTimer()
        updateLyricsClock()
    }

    var isPollingPosition: Bool { pollTimer != nil }

    func updatePollTimer() {
        let want = isMonitoring && positionClients > 0
            && activeSource.map { canUseAppleEvents($0) && records[$0]?.track != nil } ?? false
        if want, pollTimer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pollTick() }
            }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            pollTimer = t
            pollTick()
        } else if !want, let t = pollTimer {
            t.invalidate()
            pollTimer = nil
        }
    }

    private func pollTick() {
        guard !pollInFlight, let source = activeSource else { return }
        pollInFlight = true
        pollTicks += 1
        readPosition(source) { [weak self] _ in self?.pollInFlight = false }
    }
}
