//  MusicFeedHub.swift — one MusicFeed for the whole app (main thread): the live wallpaper,
//  in-app previews, the full-screen preview and the thumbnailer all listen to it, so
//  music.json is stat'ed once a second and each new cover decoded once, however many
//  views show it. The timer runs only while someone listens, and rests between songs: with
//  nothing playing or lingering, the hub waits for the file to change instead (pace).

import Foundation
import QuartzCore

final class MusicFeedHub {
    static let shared = MusicFeedHub()

    /// A listener registration; dropping (or `cancel()`ing) it unsubscribes.
    final class Token {
        fileprivate let id = UUID()
        fileprivate weak var hub: MusicFeedHub?
        fileprivate init(_ hub: MusicFeedHub) { self.hub = hub }
        func cancel() { hub?.remove(id) }
        deinit { cancel() }
    }

    private var feed: MusicFeed?
    private var timer: Timer?
    private var lastPoll: CFTimeInterval = -.infinity
    /// (snapshot, changed) — `changed` = music.json or the artwork changed since the last tick.
    private var listeners: [UUID: (MusicSnapshot, Bool) -> Void] = [:]

    /// Offscreen UI shots only (MusicDemo): every listener sees this instead of music.json, so
    /// one run can render "nothing playing" and "playing" screens side by side.
    private(set) var demoSnapshot: MusicSnapshot?
    private var demoRevision = 1_000_000

    func setDemo(_ snap: MusicSnapshot?) {
        guard var snap else { demoSnapshot = nil; return }
        demoRevision += 1
        snap.revision = demoRevision
        demoSnapshot = snap
    }

    private var current: MusicSnapshot { demoSnapshot ?? feed?.snapshot ?? .empty }

    /// The latest snapshot (polls first if the last poll is older than a quarter second).
    func snapshot(store: SharedStore) -> MusicSnapshot {
        ensureFeed(store)
        poll()
        return current
    }

    /// Call `handler` about once a second (and now) with the current snapshot. Main thread.
    func subscribe(store: SharedStore, _ handler: @escaping (MusicSnapshot, _ changed: Bool) -> Void) -> Token {
        ensureFeed(store)
        let t = Token(self)
        listeners[t.id] = handler
        poll()
        handler(current, true)
        pace()
        return t
    }

    private func remove(_ id: UUID) {
        listeners.removeValue(forKey: id)
        if listeners.isEmpty { pace() }
    }

    // MARK: Pace

    /// Looks a second apart while a song plays or a paused one may still be on screen.
    private static let playingInterval: TimeInterval = 1
    /// At rest the folder tells; a look now and then is only a safety net.
    private static let restingInterval: TimeInterval = 15
    /// The longest a paused song stays up, in minutes (Settings › Music, "Keep a paused song for").
    private static let longestLinger = 15.0

    /// Whether listeners have nothing to follow until music.json changes: no song, one paused
    /// longer than any screen keeps it, or one a dead player left "playing".
    static func rests(_ state: MusicState?, at now: Date = Date()) -> Bool {
        state?.isVisible(at: now, lingerMinutes: longestLinger) != true
    }

    /// The timer for what there is to follow now; none without listeners.
    private func pace() {
        guard !listeners.isEmpty else {
            timer?.invalidate()
            timer = nil
            unwatch()
            return
        }
        let resting = demoSnapshot == nil && Self.rests(current.state) && watch()
        if !resting { unwatch() }
        let interval = resting ? Self.restingInterval : Self.playingInterval
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let tm = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        tm.tolerance = interval * (resting ? 0.5 : 0.15)
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    /// music.json's folder while at rest: the file is replaced, never written in place
    /// (MusicStateWriter), so every new song changes the folder.
    private var watcher: DispatchSourceFileSystemObject?

    /// Watching (false: the folder can't be opened — keep looking every second).
    private func watch() -> Bool {
        if watcher != nil { return true }
        guard let dir = feed?.fileURL.deletingLastPathComponent().path else { return false }
        let fd = open(dir, O_EVTONLY)
        guard fd >= 0 else { return false }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src, src === self.watcher else { return }
            if !src.data.isDisjoint(with: [.delete, .rename]) { self.unwatch() }     // (pace opens the new one)
            self.lastPoll = -.infinity
            self.poll()
            // (the folder holds the library and the settings too: only the song matters here)
            if self.current.revision != self.deliveredRevision || self.watcher == nil { self.tick() }
        }
        src.setCancelHandler { close(fd) }
        watcher = src
        src.resume()
        return true
    }

    private func unwatch() {
        watcher?.cancel()
        watcher = nil
    }

    private func ensureFeed(_ store: SharedStore) {
        if feed == nil { feed = MusicFeed(baseDir: store.baseDir) }
    }

    @discardableResult
    private func poll() -> Bool {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.25 else { return false }
        lastPoll = now
        return feed?.poll() ?? false
    }

    private func tick() {
        Perf.count("tick:MusicFeedHub")
        poll()
        let snap = current
        // Compare revisions rather than trusting this poll: a `snapshot(store:)` call between
        // ticks may have been the one that saw the change.
        let changed = snap.revision != deliveredRevision
        deliveredRevision = snap.revision
        for l in Array(listeners.values) { l(snap, changed) }
        pace()
    }
    private var deliveredRevision = -1
}
