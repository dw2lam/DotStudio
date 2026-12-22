//  MusicMonitor.swift — watches Spotify and Apple Music and publishes what's playing:
//  to SwiftUI (the @Published properties below) and to every renderer (music.json + cover,
//  via MusicStateWriter). The NotchTune approach, reimplemented for DotStudio.
//
//  Event-driven; idle costs nothing:
//  - Wake-ups are the players' own distributed notifications, observed by exact name with
//    the selector API and `.deliverImmediately` (the block API coalesces while DotStudio is
//    inactive — which it nearly always is), plus NSWorkspace launch/terminate.
//  - Notification payloads alone are enough (prompt-free baseline). Apple Events add exact
//    position, the state at launch, artwork and controls — only when the player is RUNNING
//    (pid-addressed, never launched) and Automation is allowed; always off the main thread.
//  - A 1 s position poll runs only while some UI asks for it (begin/endPositionUpdates) and
//    Apple Events are allowed; otherwise readers extrapolate `position + (now − positionAt)`.
//
//  Lifecycle (driven by MusicLifecycle, App/MusicLifecycle.swift):
//      MusicMonitor.shared.neededByStyles = …     // a Now Playing style is in use
//      MusicMonitor.shared.start(store:)          // no-op unless needsMonitoring || neededByStyles
//      MusicMonitor.shared.apply(settings:)       // on every library change (starts/stops, source pin)
//      MusicMonitor.shared.stop()                 // clears music.json (also on app quit)
//  Controls: playPause() / next() / previous() / skip(seconds:) — optimistic, with a 1.5 s
//  window in which a stale echo can't flip the play state back. A new track always wins,
//  and when the window closes without the player agreeing, its last word (or an exact
//  Apple Events read) is applied — the click never outvotes the player for long. A click
//  that never reaches the player (Automation denied, even after the window closed; an event
//  error; dropped as too late) puts back the player's last reported state.
//  The first click on a player DotStudio may not control yet asks macOS (on its own queue —
//  the prompt never stalls reads, artwork or the other player); clicks made while the prompt
//  is up are coalesced and sent once it's answered (or dropped if it's refused).
//
//  Lyrics (MusicLyrics.swift) are looked up only while some display shows music Full Screen in
//  the Lyrics layout (`needsLyrics`), for the active song. They travel in the same music.json,
//  never hold a track or its cover back, and are dropped with their song. Meanwhile the position
//  is kept to within ~0.1 s: exact re-reads shortly after a song starts or resumes and every
//  `lyricsClockInterval` after that, only where Automation is already allowed.
//
//  Sleep/wake: on wake the playing position is shifted past the sleep (players don't play
//  while the Mac sleeps) and re-read when allowed. Streams (no duration) get a heartbeat
//  rewrite of music.json so readers can tell a crashed app's leftover "playing" state.
//
//  Test hooks (environment):
//      DOTSTUDIO_MUSIC_MONITOR_LOG=1      log transitions to <store>/debug.log (and stderr)
//      DOTSTUDIO_MUSIC_NO_AE=1            never send Apple Events (payloads + lookups only)
//      DOTSTUDIO_MUSIC_NO_NETWORK=1       no artwork or lyrics lookups
//      DOTSTUDIO_MUSIC_NOTIFY_PREFIX=<p>  observe "<p><real name>" instead (synthetic tests
//                                         never disturb other apps listening to the real ones)
//
//  Here: the settings, starting and stopping, and what's published. What the players say is in
//  MusicMonitorReports.swift, asking them in …Reads, the clicks in …Controls, the lookups in
//  …Artwork and …Lyrics, what's kept about each player in …Record.

import AppKit
import Combine

@MainActor
final class MusicMonitor: ObservableObject {
    struct Options {
        var appleEvents = MusicAppleEvents.Config()
        var art = MusicArtworkResolver.Config()
        var lyrics = MusicLyricsResolver.Config()
        /// Tests: listen on "<prefix><real name>" so synthetic posts stay private.
        var notificationPrefix = ""
        /// NSWorkspace launch/terminate + initial running scan.
        var observeWorkspace = true
        /// Ask macOS for Automation on the first sign of playback (a "Playing" notification).
        var autoRequestsAutomation = true
        /// Tests: pretend these players run with this pid (Apple Events must be dry-run).
        var pidOverride: [MusicSource: pid_t]?
        /// Longest a new track's write waits for its cover before going out without it —
        /// restarted for each new track in a skip burst, up to `artWaitCap` overall.
        var artWait: TimeInterval = 1.2
        /// Longest any burst of changes waits for a cover, from the first unsent change.
        var artWaitCap: TimeInterval = 2.5
        /// A cover lookup that failed transiently (offline) is retried after these delays.
        var artRetryDelays: [TimeInterval] = [20, 60, 180]
        /// The same for a lyrics lookup (or later, when the service says so).
        var lyricsRetryDelays: [TimeInterval] = [20, 60, 180]
        /// A player says it's playing or paused, but not what, when it's asked: asked again after
        /// these delays, then left alone until it posts something.
        var blankRetryDelays: [TimeInterval] = [1, 4, 15]
        /// While lyrics are up: exact position reads this long after a song starts, resumes or
        /// jumps (a player buffers first), then every `lyricsClockInterval`.
        var lyricsSettleDelays: [TimeInterval] = [0.7, 2.5]
        var lyricsClockInterval: TimeInterval = 12
        /// Optimistic play/pause window.
        var pendingWindow: TimeInterval = 1.5
        /// Longest the window is held open while macOS's Automation prompt (asked by the click)
        /// waits for an answer.
        var pendingWindowWhileAsking: TimeInterval = 60
        /// Seconds between keep-alive rewrites of music.json while a stream (no duration)
        /// plays — written as `MusicState.heartbeat` (readers drop a playing stream whose
        /// `updatedAt` is ~2 heartbeats old: the app died without clearing).
        var heartbeatInterval: TimeInterval = 180
        /// Artwork cache; nil = ~/Library/Caches/com.davidlam.DotStudio/MusicArt
        /// (or <store>/music-cache when DOTSTUDIO_STORE_DIR redirects the store).
        var cacheDir: URL?
        /// Lyrics cache; nil = …/MusicLyrics beside it (or <store>/lyrics-cache).
        var lyricsCacheDir: URL?
        /// nil = DOTSTUDIO_MUSIC_MONITOR_LOG=1 or the store's debug.enabled.
        var logging: Bool?
        var logToStderr = false

        static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> Options {
            var o = Options()
            if env["DOTSTUDIO_MUSIC_NO_AE"] == "1" { o.appleEvents.enabled = false }
            if env["DOTSTUDIO_MUSIC_NO_NETWORK"] == "1" { o.art.networkEnabled = false; o.lyrics.networkEnabled = false }
            if let p = env["DOTSTUDIO_MUSIC_NOTIFY_PREFIX"], !p.isEmpty { o.notificationPrefix = p }
            if env["DOTSTUDIO_MUSIC_MONITOR_LOG"] == "1" { o.logging = true; o.logToStderr = true }
            return o
        }
    }

    static let shared = MusicMonitor()

    // MARK: Published (UI)

    /// Exactly what renderers see in music.json (`hasTrack == false` ⇒ nothing playing).
    @Published private(set) var state = MusicState()
    /// The cover `state.artwork` names (≤ 512 px) for in-app UI; nil = placeholder. Always
    /// published together with `state`, so the pair never shows one track's title with
    /// another's (or no) cover while a new cover is being looked up.
    @Published private(set) var artwork: CGImage?
    /// The current song's timed lyrics — the ones `state.lyrics` names, published with it.
    @Published private(set) var lyricsTrack: LyricsTrack?
    @Published private(set) var spotify = MusicPlayerStatus(source: .spotify)
    @Published private(set) var music = MusicPlayerStatus(source: .music)
    /// The player whose track is shown (auto = the one that most recently started playing).
    @Published private(set) var activeSource: MusicSource?
    @Published private(set) var isMonitoring = false

    var players: [MusicPlayerStatus] { [spotify, music] }
    func status(for source: MusicSource) -> MusicPlayerStatus { source == .music ? music : spotify }
    /// The player whose song is on show, the one the controls are for. (`activeSource` is already
    /// the next one while a new song waits for its cover.)
    var shownSource: MusicSource? { state.hasTrack ? state.source : activeSource }
    /// True while a play/pause click waits for the player to agree.
    var isControlPending: Bool { shownSource.flatMap { records[$0]?.pending }.map { Date() < $0.until } ?? false }

    // MARK: Internals

    private(set) var options: Options
    private(set) var settings = MusicSpec()
    private var store: SharedStore?
    private var installed: [MusicSource: Bool] = [:]
    private(set) var writer: MusicStateWriter?
    private(set) var resolver: MusicArtworkResolver?
    private(set) var lyricsResolver: MusicLyricsResolver?
    private(set) var appleEvents: MusicAppleEvents
    let adapters: [MusicSource: MusicPlayerAdapter] = [
        .spotify: MusicSpotifyAdapter(), .music: MusicAppleMusicAdapter(),
    ]
    var records: [MusicSource: Record] = [.spotify: Record(source: .spotify), .music: Record(source: .music)]
    private var receiver: MusicNotificationReceiver?
    private var observerTokens: [(NotificationCenter, NSObjectProtocol)] = []
    var artTasks: [MusicSource: Task<Void, Never>] = [:]
    var artGeneration: [MusicSource: Int] = [:]
    private var lastWritten: MusicState?
    /// Art wait: the track being waited for, and when the first unsent change happened.
    private var artWaitKey: String?
    private var artWaitStarted: Date?
    /// A track already published without its cover: never held back again (a later pause
    /// report shouldn't sit out another wait just because the lookup is still running).
    private var artWaitGaveUp: String?
    private var artWaitItem: DispatchWorkItem?
    var artRetryItems: [MusicSource: DispatchWorkItem] = [:]
    var pendingItems: [MusicSource: DispatchWorkItem] = [:]
    /// The active song's lyrics (nil: not wanted, or nothing playing).
    var lyrics: Lyrics?
    var lyricsTask: Task<Void, Never>?
    var lyricsGeneration = 0
    var lyricsRetryItem: DispatchWorkItem?
    /// The track `state` shows (a new one may be waiting for its cover).
    var publishedKey: String?
    private var lyricsTrackName: String?
    var settleItems: [DispatchWorkItem] = []
    var lyricsClock: Timer?
    var lyricsClockTicks = 0
    /// Held while lyrics follow a song: behind a locked screen macOS would otherwise nap the app,
    /// and its timers and lookups would run seconds late. The Mac still sleeps when it wants to.
    var awake: NSObjectProtocol?
    var holdsOffAppNap: Bool { awake != nil }
    var positionClients = 0
    var pollTimer: Timer?
    var pollInFlight = false
    var pollTicks = 0
    private var heartbeatTimer: Timer?
    private(set) var heartbeats = 0
    /// When the Mac went to sleep (willSleep), until it wakes.
    var sleptAt: Date?
    var logger = MusicLog(enabled: false, url: nil, stderr: false)

    init(options: Options = .fromEnvironment()) {
        self.options = options
        appleEvents = MusicAppleEvents(config: options.appleEvents)
    }

    // MARK: - Lifecycle

    /// The app's own reason to watch beyond the settings' features: a Now Playing style is in
    /// use (on the screensaver or wallpaper, or open in the editor) — it shows what's playing
    /// even with Show music off. Set before `start` / `apply` (MusicLifecycle).
    var neededByStyles = false

    /// The music settings of displays that have their own (Library.musicDisplaySpecs): one set to
    /// Full Screen needs the players watched, and lyrics, whatever the shared settings say. Set
    /// before `start` / `apply`, like `neededByStyles`.
    var displaySpecs: [MusicSpec] = []

    private func wanted(_ settings: MusicSpec) -> Bool {
        settings.needsMonitoring || neededByStyles || displaySpecs.contains(where: \.needsMonitoring)
    }

    /// Lyrics are on some screen's layout.
    var needsLyrics: Bool { isMonitoring && (settings.needsLyrics || displaySpecs.contains(where: \.needsLyrics)) }

    /// Starts watching when the library's music settings need it (Show music Corner or Full
    /// Screen) or `neededByStyles`. Returns whether monitoring is on. Safe to call repeatedly.
    @discardableResult
    func start(store: SharedStore, settings: MusicSpec? = nil) -> Bool {
        let settings = settings ?? store.load()?.musicSettings ?? MusicSpec()
        self.settings = settings
        self.store = store
        guard wanted(settings) else {
            if isMonitoring { stop() }
            return false
        }
        guard !isMonitoring else { updateActive(); commit(force: false); return true }
        logger = MusicLog(enabled: options.logging ?? (ProcessInfo.processInfo.environment["DOTSTUDIO_MUSIC_MONITOR_LOG"] == "1" || store.debugEnabled),
                          url: store.writableDir.appendingPathComponent("debug.log"),
                          stderr: options.logToStderr)
        let log = logger
        writer = MusicStateWriter(baseDir: store.baseDir, log: { log.write($0) })
        appleEvents = MusicAppleEvents(config: options.appleEvents)
        let ae = appleEvents
        let adapters = self.adapters
        resolver = MusicArtworkResolver(cacheDir: options.cacheDir ?? Self.defaultCacheDir(store: store),
                                        config: options.art, log: { log.write($0) }) { req in
            guard let pid = req.pid, let adapter = adapters[req.source] else { return nil }
            return await withCheckedContinuation { cont in
                ae.queue.async {
                    var err = 0
                    let payload = ae.performOnQueue(req.source, pid: pid, errorCode: &err) { app in
                        adapter.readArtwork(app, expectedTrackID: req.trackID)
                    }
                    cont.resume(returning: err == 0 ? payload : nil)   // a failed event: no art from here
                }
            }
        }
        lyricsResolver = MusicLyricsResolver(cacheDir: options.lyricsCacheDir ?? Self.defaultLyricsDir(store: store),
                                             config: options.lyrics, log: { log.write($0) })
        records = [.spotify: Record(source: .spotify), .music: Record(source: .music)]
        lastWritten = nil
        installed.removeAll()
        isMonitoring = true
        observe()
        log.write("monitor: start (source \(settings.sourcePreference.rawValue), AE \(options.appleEvents.enabled ? (options.appleEvents.dryRun ? "dry-run" : "on") : "off"), prefix '\(options.notificationPrefix)')")

        // Players already running: learn their state (needs Automation; never prompts here).
        for source in [MusicSource.spotify, .music] {
            if let pid = options.pidOverride?[source] {
                records[source]?.pid = pid; records[source]?.running = true
            } else if options.observeWorkspace, let app = NSRunningApplication.runningApplications(withBundleIdentifier: adapters[source]!.bundleID).first(where: { !$0.isTerminated }) {
                records[source]?.pid = app.processIdentifier; records[source]?.running = true
            }
            if records[source]?.running == true {
                refreshAutomation(source, snapshot: "start")
            }
        }
        publishStatuses()
        commit(force: true)   // clears whatever a previous session left in music.json
        return true
    }

    /// Stops watching and clears music.json (renderers show nothing).
    func stop() {
        guard isMonitoring else { return }
        unobserve()
        for t in artTasks.values { t.cancel() }
        artTasks.removeAll()
        artWaitItem?.cancel(); artWaitItem = nil; artWaitKey = nil; artWaitStarted = nil
        for item in Array(artRetryItems.values) + Array(pendingItems.values) { item.cancel() }
        artRetryItems.removeAll(); pendingItems.removeAll()
        pollTimer?.invalidate(); pollTimer = nil
        heartbeatTimer?.invalidate(); heartbeatTimer = nil
        sleptAt = nil
        if let resolver { Task { await resolver.invalidate() } }   // release its URLSession
        resolver = nil
        dropLyrics()
        if let lyricsResolver { Task { await lyricsResolver.invalidate() } }
        lyricsResolver = nil
        stopLyricsClock()
        lyricsTrack = nil; lyricsTrackName = nil; publishedKey = nil
        records = [.spotify: Record(source: .spotify), .music: Record(source: .music)]
        activeSource = nil
        artwork = nil
        state = MusicState()
        writer?.write(MusicState(updatedAt: Date().timeIntervalSince1970), artSource: nil)
        writer?.flush()
        logger.write("monitor: stop")
        isMonitoring = false
        publishStatuses()
    }

    /// Call whenever the library's music settings change: starts/stops monitoring and
    /// re-picks the source (Automatic / Spotify / Apple Music).
    func apply(settings: MusicSpec) {
        let old = self.settings
        self.settings = settings
        if wanted(settings), !isMonitoring, let store {
            start(store: store, settings: settings)
        } else if !wanted(settings), isMonitoring {
            stop()
        } else if old.sourcePreference != settings.sourcePreference {
            logger.write("monitor: source preference → \(settings.sourcePreference.rawValue)")
            updateActive()
            commit(force: false)
            updateLyricsClock()
        } else if isMonitoring, needsLyrics != (lyrics != nil) {
            // The layout became Lyrics (the song already playing is looked up now), or no longer is.
            updateActive()
            commit(force: false)
            updateLyricsClock()
            if lyrics != nil { settlePosition() }
        }
    }

    static func defaultCacheDir(store: SharedStore) -> URL {
        if ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] != nil {
            return store.baseDir.appendingPathComponent("music-cache", isDirectory: true)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? store.baseDir
        return caches.appendingPathComponent("com.davidlam.DotStudio/MusicArt", isDirectory: true)
    }

    static func defaultLyricsDir(store: SharedStore) -> URL {
        let art = defaultCacheDir(store: store)
        return art.deletingLastPathComponent()
            .appendingPathComponent(art.lastPathComponent == "music-cache" ? "lyrics-cache" : "MusicLyrics", isDirectory: true)
    }

    // MARK: - Observation

    private func observe() {
        let receiver = MusicNotificationReceiver { [weak self] name, info in
            MainActor.assumeIsolated { self?.received(name: name, userInfo: info) }
        }
        self.receiver = receiver
        let dnc = DistributedNotificationCenter.default()
        for adapter in adapters.values {
            for name in adapter.notificationNames {
                dnc.addObserver(receiver, selector: #selector(MusicNotificationReceiver.received(_:)),
                                name: Notification.Name(options.notificationPrefix + name), object: nil,
                                suspensionBehavior: .deliverImmediately)
            }
        }
        if options.observeWorkspace {
            let wnc = NSWorkspace.shared.notificationCenter
            let launch = wnc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.workspace(launched: app) }
            }
            let quit = wnc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.workspace(terminated: app) }
            }
            observerTokens += [(wnc, launch), (wnc, quit)]
        }
        // Coming back from System Settings → re-check Automation (the grant has no event), and
        // whether the players are installed (one may have been installed since).
        let active = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.installed.removeAll()
                self?.publishStatuses()
                self?.refreshAutomationForRunning(force: true)
            }
        }
        // Quitting (⌘Q, menu bar Quit, Sparkle relaunch): clear music.json synchronously, so
        // the saver goes idle instead of showing a stale "playing" card (a stream without a
        // duration would never go stale on its own). Posted on the main thread inside
        // -terminate:, before the process exits; queue nil = run right there, in-line.
        let quit = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            let clear = { MainActor.assumeIsolated { self?.appWillTerminate() } }
            if Thread.isMainThread { clear() } else { DispatchQueue.main.sync(execute: clear) }
        }
        observerTokens += [(NotificationCenter.default, active), (NotificationCenter.default, quit)]
        // Sleep/wake: system-wide, so observed even without workspace launch/terminate.
        let wnc = NSWorkspace.shared.notificationCenter
        let sleep = wnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemWillSleep() }
        }
        let wake = wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        }
        observerTokens += [(wnc, sleep), (wnc, wake)]
    }

    /// The Mac is going to sleep (also a test entry point).
    func systemWillSleep(at now: Date = Date()) {
        guard isMonitoring else { return }
        sleptAt = now
        logger.write("system: sleep")
    }

    /// Back from sleep: extrapolation must not count the sleep (no player plays through it —
    /// the bar would sit at the end, and a track "long over" reads as stale and hides the
    /// card). Shift each playing record's measuring point past the sleep, write that at once,
    /// then read the exact state where Automation allows (the player may have paused).
    func systemDidWake(at now: Date = Date()) {
        guard isMonitoring else { return }
        let slept = sleptAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        sleptAt = nil
        logger.write("system: wake after \(String(format: "%.0f", slept)) s")
        if slept > 0 {
            for source in [MusicSource.spotify, .music] {
                guard var r = records[source], r.track != nil, r.isPlaying else { continue }
                r.positionAt += slept
                if let said = r.reported, said.playing { r.reported?.positionAt = said.positionAt + slept }
                records[source] = r
            }
        }
        afterChange(userAction: true)   // rewrite music.json now (fresh positionAt + updatedAt)
        for source in [MusicSource.spotify, .music] where canUseAppleEvents(source) {
            readSnapshot(source, reason: "wake")
        }
    }

    private func appWillTerminate() {
        guard isMonitoring else { return }
        logger.write("monitor: app terminating → clear")
        stop()   // writes the empty state and waits for it to reach disk
    }

    private func unobserve() {
        if let receiver { DistributedNotificationCenter.default().removeObserver(receiver) }
        receiver = nil
        for (center, token) in observerTokens { center.removeObserver(token) }
        observerTokens.removeAll()
    }

    private func workspace(launched app: NSRunningApplication?) {
        guard isMonitoring, let app, let source = source(forBundle: app.bundleIdentifier) else { return }
        records[source]?.pid = app.processIdentifier
        records[source]?.running = true
        records[source]?.automationCheckedAt = nil
        installed[source] = true      // it runs, so it's installed (maybe since we last looked)
        logger.write("workspace: \(source.rawValue) launched (pid \(app.processIdentifier))")
        publishStatuses()
        // Give the player a moment to finish launching before the first event.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshAutomation(source, snapshot: "launch")
            }
        }
    }

    private func workspace(terminated app: NSRunningApplication?) {
        guard isMonitoring, let app, let source = source(forBundle: app.bundleIdentifier) else { return }
        playerQuit(source, pid: app.processIdentifier)
    }

    /// The player quit: forget its handle and clear its track.
    func playerQuit(_ source: MusicSource, pid: pid_t? = nil) {
        guard isMonitoring, var r = records[source] else { return }
        logger.write("workspace: \(source.rawValue) quit")
        if let pid = pid ?? r.pid { appleEvents.queue.async { [ae = appleEvents] in ae.forgetOnQueue(pid: pid) } }
        r.pid = nil
        r.running = false
        r.automation = .unknown
        r.jumpedAt = Date().timeIntervalSince1970
        r.blankReads = 0
        records[source] = r
        clearTrack(source)
        afterChange()
    }

    private func source(forBundle id: String?) -> MusicSource? {
        adapters.values.first { $0.bundleID == id }?.source
    }

    func pid(for source: MusicSource) -> pid_t? {
        if let o = options.pidOverride { return o[source] }
        return records[source]?.pid
    }

    func canUseAppleEvents(_ source: MusicSource) -> Bool {
        options.appleEvents.enabled && pid(for: source) != nil && records[source]?.automation == .allowed
    }

    /// `userAction`: a control click — show its effect now, even while a new track's cover is
    /// still being looked up (feedback beats avoiding one placeholder frame).
    func afterChange(userAction: Bool = false) {
        updateActive()
        publishStatuses()
        commit(force: userAction)
        updatePollTimer()
        updateLyricsClock()
    }

    func updateActive() {
        let withTrack = [MusicSource.spotify, .music].compactMap { s -> Record? in
            guard let r = records[s], r.track != nil else { return nil }
            return r
        }
        let chosen: MusicSource?
        switch settings.sourcePreference {
        case .spotify: chosen = withTrack.contains { $0.source == .spotify } ? .spotify : nil
        case .music: chosen = withTrack.contains { $0.source == .music } ? .music : nil
        case .auto:
            if let p = withTrack.filter(\.isPlaying).max(by: { $0.playStartedAt < $1.playStartedAt }) {
                chosen = p.source
            } else {
                chosen = withTrack.max(by: { $0.lastPlayingAt < $1.lastPlayingAt })?.source
            }
        }
        if chosen != activeSource {
            logger.write("active source → \(chosen?.rawValue ?? "none")")
            activeSource = chosen
        }
        syncLyrics()
        // `artwork` is published by commit(), together with the state that names it.
    }

    func publishStatuses() {
        for source in [MusicSource.spotify, .music] {
            let r = records[source] ?? Record(source: source)
            var s = status(for: source)
            // Cached; reset on start() and whenever DotStudio becomes active, and set by a launch.
            if installed[source] == nil {
                installed[source] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: adapters[source]!.bundleID) != nil
            }
            s.isInstalled = (installed[source] ?? false) || r.running
            s.isRunning = r.running && isMonitoring
            s.isPlaying = r.isPlaying && r.track != nil
            s.hasTrack = r.track != nil
            s.automation = r.automation
            if source == .spotify { if s != spotify { spotify = s } } else if s != music { music = s }
        }
    }

    // MARK: - Commit (publish + write)

    private func compose() -> (state: MusicState, art: URL?, image: CGImage?) {
        guard let src = activeSource, let r = records[src], let t = r.track else { return (MusicState(), nil, nil) }
        var s = MusicState()
        s.source = src
        s.title = t.title
        s.artist = t.artist
        s.album = t.album
        s.duration = t.duration
        s.position = (r.position * 1000).rounded() / 1000
        s.positionAt = (r.positionAt * 1000).rounded() / 1000
        s.positionIsApproximate = r.approximate
        s.isPlaying = r.isPlaying
        s.pausedAt = r.isPlaying ? nil : r.pausedAt
        s.trackID = t.trackID
        s.isPodcast = t.isPodcast
        s.heartbeat = options.heartbeatInterval
        var artURL: URL?
        var image: CGImage?
        if r.artKey == t.key, let art = r.art {
            s.artwork = art.fileName
            s.palette = art.palette
            artURL = art.fileURL
            image = art.image
        }
        if let l = lyrics, l.key == t.key {
            s.lyricsStatus = l.status
            s.lyrics = l.result?.fileName
            s.lyricsOffset = l.offset == 0 ? nil : l.offset
        }
        return (s, artURL, image)
    }

    /// The active track's key while it is new and its cover is still being looked up.
    private var awaitedArtKey: String? {
        guard let src = activeSource, let r = records[src], let t = r.track,
              r.artKey != t.key, artTasks[src] != nil else { return nil }
        return t.key
    }

    /// Publishes (`state` + `artwork` together) and writes the composed state if it changed.
    /// A brand-new track waits up to `artWait` for its cover so neither the card nor the
    /// in-app UI flashes a placeholder. Each new track in a skip burst restarts that wait
    /// (the track the player lands on gets its full wait), capped at `artWaitCap` from the
    /// first unsent change so a never-ending burst still goes out — and coalesces to one write.
    func commit(force: Bool) {
        if !force, let key = awaitedArtKey, key != artWaitGaveUp {
            let now = Date()
            let started = artWaitStarted ?? now
            artWaitStarted = started
            if key != artWaitKey {
                artWaitKey = key
                let deadline = min(now.addingTimeInterval(options.artWait), started.addingTimeInterval(options.artWaitCap))
                artWaitItem?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.artWaitItem = nil
                        self.logger.write("art wait over — publishing without the cover")
                        self.commit(force: true)
                    }
                }
                artWaitItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSince(now)), execute: item)
            }
            return
        }
        artWaitItem?.cancel(); artWaitItem = nil; artWaitKey = nil; artWaitStarted = nil
        var (s, artURL, image) = compose()
        let words = s.lyrics == nil ? nil : lyrics?.result
        if words?.fileName != lyricsTrackName { lyricsTrackName = words?.fileName; lyricsTrack = words?.track }
        publishedKey = activeSource.flatMap { records[$0]?.track?.key }
        if s != state { state = s }
        if image !== artwork { artwork = image }
        artWaitGaveUp = awaitedArtKey
        updateHeartbeat()
        guard force || s != lastWritten else { return }
        lastWritten = s
        s.updatedAt = (Date().timeIntervalSince1970 * 1000).rounded() / 1000
        writer?.write(s, artSource: artURL, lyrics: words?.data)
    }

    // MARK: - Heartbeat

    /// While a stream (no duration) plays, rewrite music.json every `heartbeatInterval` so
    /// its `updatedAt` stays fresh: readers treat a playing stream ~2 heartbeats old as left
    /// over from a crash (a track with a length goes stale by itself). Nothing else changes,
    /// so it costs one small write every few minutes, only then.
    private func updateHeartbeat() {
        let want = isMonitoring && state.hasTrack && state.isPlaying == true && (state.duration ?? 0) <= 0
        if want, heartbeatTimer == nil {
            let t = Timer(timeInterval: options.heartbeatInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.heartbeatTick() }
            }
            t.tolerance = min(30, options.heartbeatInterval * 0.1)
            RunLoop.main.add(t, forMode: .common)
            heartbeatTimer = t
        } else if !want, let t = heartbeatTimer {
            t.invalidate()
            heartbeatTimer = nil
        }
    }

    private func heartbeatTick() {
        guard isMonitoring, sleptAt == nil, state.isPlaying == true else { return }
        heartbeats += 1
        commit(force: true)
    }

    // MARK: - Test support

    /// Waits for queued file writes (tests, stop()).
    func flushWrites() { writer?.flush() }
    func artStats() async -> MusicArtStats? { await resolver?.currentStats() }
}

extension Library {
    /// The music settings in effect on the displays that have their own (Settings › Displays),
    /// for both surfaces: the app watches players and looks up lyrics for them too.
    func musicDisplaySpecs(connected: [String]) -> [MusicSpec] {
        guard displaySetups?.isEmpty == false else { return [] }
        var out: [MusicSpec] = []
        for key in connected {
            for surface in [DisplaySurface.screensaver, .wallpaper] {
                let s = musicSpec(display: key, connected: connected, surface: surface)
                if s != musicSettings, !out.contains(s) { out.append(s) }
            }
        }
        return out
    }
}
