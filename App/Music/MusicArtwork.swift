//  MusicArtwork.swift — finds the current track's cover, caches it on disk by track, and
//  extracts its palette.
//
//  Order of attempts (first hit wins):
//    1. Disk cache, keyed by track id (a stream's, by the song too; album searches, by artist+album).
//    2. Apple Events, only when the player is running AND Automation is allowed:
//       Spotify `artwork url` (downloaded) / Music `artworks[0]` raw bytes (all-black rejected).
//    3. Prompt-free public lookups, debounced (rapid skips only look up the track that
//       stuck) and rate limited (Apple asks for ≤ ~20 requests/min):
//       Spotify  open.spotify.com/oembed?url=<spotify:track:…> → thumbnail_url with the
//                300 px prefix ab67616d00001e02 swapped for the 640 px ab67616d0000b273
//       Music    itunes.apple.com/lookup?id=<Store URL i=…>&country=<region> → artworkUrl100
//                rewritten to 1200x1200bb; local files → search?term=<artist album>&entity=album,
//                or, with no album, search?term=<artist title>&entity=song
//  Ads and Spotify local files get no artwork (renderers draw a placeholder).

import CoreGraphics
import Foundation

struct MusicArtRequest {
    var source: MusicSource
    /// Identity of the track this art is for (the monitor drops results for stale keys).
    var trackKey: String
    var trackID: String?
    var title: String?
    var artist: String?
    var album: String?
    var storeTrackID: String?
    var storeAlbumID: String?
    var isLocal = false
    var isAd = false
    var isEpisode = false
    /// Internet radio: one trackID for every song it plays.
    var isStream = false
    /// Player running + Automation allowed ⇒ try Apple Events first (addressed by `pid`).
    var useAppleEvents = false
    var pid: pid_t?
    /// The player is paused (asked at the track change): a skip while paused is when a player
    /// can still answer the art read with the previous track's cover (staleAppleEventsArt).
    var paused = false
}

struct MusicArtResult {
    /// Stable hash of the cache key — also the shared file's name: "art-<key>.jpg".
    var key: String
    /// The cached JPEG (in the app's cache folder; the writer copies it into music/).
    var fileURL: URL
    var fileName: String { "art-\(key).jpg" }
    var palette: [RGBA]
    /// Decoded (≤ 512 px) for in-app UI such as the menu bar.
    var image: CGImage?
    /// Where it came from: cache, appleEvents, oembed, itunes-lookup, itunes-search.
    var origin: String
}

/// What a lookup came to. `failed` (offline, timeout, 5xx/429) is worth retrying later;
/// `none` is definitive (no artwork exists, an ad, a lookup that found nothing).
enum MusicArtOutcome {
    case found(MusicArtResult)
    case none
    case failed

    var result: MusicArtResult? { if case .found(let r) = self { return r }; return nil }
    var isFailure: Bool { if case .failed = self { return true }; return false }
}

/// Counters for tests and the debug log.
struct MusicArtStats {
    /// Request times within the last 60 s (the rate limiter's window) — trimmed as they age
    /// out, so a long session doesn't grow them; the totals below count every request.
    var appleRequests: [Date] = []
    var spotifyRequests: [Date] = []
    var appleRequestTotal = 0
    var spotifyRequestTotal = 0
    var downloads = 0
    var cacheHits = 0
    var appleEventFetches = 0
    /// Apple Events artwork reads abandoned for taking longer than `appleEventsTimeout` (a
    /// busy queue or a hung player) — the lookup went on to the public sources instead.
    var appleEventTimeouts = 0
    /// Apple Events reads that gave the previous track's cover (a skip while paused) — looked
    /// up publicly instead.
    var appleEventStale = 0
    /// Lookups that failed transiently (network) — never recorded as misses.
    var networkFailures = 0
}

/// Lets exactly one of several racers through (`MusicArtworkResolver.first(within:_:)`).
final class MusicOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

// MARK: - Resolver

actor MusicArtworkResolver {
    struct Config {
        var networkEnabled = true
        /// Wait this long after a track change before any network lookup (rapid skips).
        var debounce: TimeInterval = 0.45
        var appleRequestsPerMinute = 20
        var spotifyRequestsPerMinute = 30
        /// Long edge of the stored artwork.
        var maxPixels = 1200
        /// Cached covers kept on disk (LRU by modification date).
        var cacheLimit = 300
        /// iTunes storefront; nil = the user's region.
        var country: String? = nil
        /// Tests: every request fails as if offline (nothing is sent).
        var simulateOffline = false
        /// Longest the Apple Events artwork read may take before the public lookups run
        /// anyway (the read's own event timeout is 2 s; this also covers time spent waiting
        /// behind other events in the queue).
        var appleEventsTimeout: TimeInterval = 3
    }

    /// Definitive misses are retried after this long, and forgotten then.
    static let missLifetime: TimeInterval = 1800
    /// The request-time window kept in `stats` (the rate limiters' window).
    static let statsWindow: TimeInterval = 60

    let cacheDir: URL
    private(set) var config: Config
    /// Runs the Apple Events artwork read (on the AE queue) — supplied by the monitor.
    private let appleEventsFetch: @Sendable (MusicArtRequest) async -> MusicArtPayload?
    private let session: URLSession

    private var appleLimiter: MusicRateLimiter
    private var spotifyLimiter: MusicRateLimiter
    private var palettes: [String: [RGBA]] = [:]
    /// Keys with no artwork anywhere (definitive "no results"), retried after 30 min.
    private var misses: [String: Date] = [:]
    private(set) var stats = MusicArtStats()
    /// The session was invalidated (`invalidate()`, on the monitor's stop).
    private(set) var isInvalidated = false
    private let log: (String) -> Void

    init(cacheDir: URL, config: Config = Config(),
         log: @escaping (String) -> Void = { _ in },
         appleEventsFetch: @escaping @Sendable (MusicArtRequest) async -> MusicArtPayload?) {
        self.cacheDir = cacheDir
        self.config = config
        self.log = log
        self.appleEventsFetch = appleEventsFetch
        appleLimiter = MusicRateLimiter(limit: config.appleRequestsPerMinute, per: 60)
        spotifyLimiter = MusicRateLimiter(limit: config.spotifyRequestsPerMinute, per: 60)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 15
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = ["User-Agent": "DotStudio (macOS screensaver)"]
        session = URLSession(configuration: cfg)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    func currentStats() -> MusicArtStats { stats }
    var missCount: Int { misses.count }

    /// Lets in-flight requests finish, then releases the session (and its delegate queue,
    /// connection pool…). The resolver is done after this: the monitor makes a new one per start.
    func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        session.finishTasksAndInvalidate()
    }

    /// Drops request times older than the stats window and misses past their lifetime.
    func prune(now: Date = Date()) {
        stats.appleRequests.removeAll { now.timeIntervalSince($0) >= Self.statsWindow }
        stats.spotifyRequests.removeAll { now.timeIntervalSince($0) >= Self.statsWindow }
        misses = misses.filter { now.timeIntervalSince($0.value) < Self.missLifetime }
    }

    /// Records a definitive "no artwork" for `key` (pruning expired ones first).
    func noteMiss(_ key: String, at date: Date = Date()) {
        prune(now: date)
        misses[key] = date
    }
    /// Tests: toggle `Config.simulateOffline`.
    func setSimulateOffline(_ on: Bool) { config.simulateOffline = on }

    /// Resolves art for `req`. Honors Task cancellation at every step (a cancelled lookup
    /// returns `.none`; the monitor drops it anyway). Whatever is found — cache, Apple Events or
    /// a public lookup — is remembered as the cover SHOWN for this track (staleAppleEventsArt).
    func resolve(_ req: MusicArtRequest) async -> MusicArtOutcome {
        let outcome = await resolveArt(req)
        if case .found(let r) = outcome, !Task.isCancelled, let image = r.image, let look = MusicArtLook(image) {
            noteShownArt(req, look, album: Self.albumKey(req), rejected: false)
        }
        return outcome
    }

    private func resolveArt(_ req: MusicArtRequest) async -> MusicArtOutcome {
        let primary = Self.primaryKey(req)
        let albumKey = Self.albumKey(req)
        // 1. Disk cache.
        for key in [primary, albumKey].compactMap({ $0 }) {
            if let hit = cached(key) { stats.cacheHits += 1; return .found(hit) }
        }
        if req.isAd { return .none }
        // 2. Apple Events (local, cheap — no debounce).
        if req.useAppleEvents {
            stats.appleEventFetches += 1
            let fetch = appleEventsFetch
            let payload = await Self.first(within: config.appleEventsTimeout) { await fetch(req) }
            if payload.timedOut {
                stats.appleEventTimeouts += 1
                log("art: Apple Events read took over \(config.appleEventsTimeout) s — trying the public lookups")
            }
            var data: Data?
            switch payload.value {
            case .data(let d)?: data = d
            case .url(let url)?:
                if Task.isCancelled { return .none }
                data = await download(url)
            case nil: break
            }
            if Task.isCancelled { return .none }
            if let data {
                if let look = MusicArtLook(data), let prev = staleAppleEventsArt(req, look) {
                    // A player skipped while PAUSED can still answer with the previous track's cover
                    // (its "current track" names the new id before its artwork catches up) — kept, it
                    // would be cached under the new track for good (#9). Look this one up instead;
                    // the note moves to this track (the cover still the previous album's).
                    stats.appleEventStale += 1
                    noteShownArt(req, look, album: prev.album, rejected: true)
                    log("art: Apple Events gave the previous track's cover for \(req.title ?? req.trackKey) — looking it up instead")
                } else if let r = store(data, keys: [primary], origin: "appleEvents") {
                    return .found(r)
                }
            }
        }
        // 3. Public lookups, after the skip debounce.
        guard config.networkEnabled else { return .none }
        if let missed = misses[primary], Date().timeIntervalSince(missed) < Self.missLifetime { return .none }
        do { try await Task.sleep(nanoseconds: UInt64(config.debounce * 1e9)) } catch { return .none }
        // Another request may have cached it while we waited (same track re-reported).
        if let hit = cached(primary) { stats.cacheHits += 1; return .found(hit) }
        let outcome = await lookup(req, primary: primary, albumKey: albumKey)
        if outcome.isFailure, !Task.isCancelled {
            stats.networkFailures += 1
            log("art: lookup failed (network) — will retry, not recorded as a miss")
        }
        return outcome
    }

    private func lookup(_ req: MusicArtRequest, primary: String, albumKey: String?) async -> MusicArtOutcome {
        switch req.source {
        case .spotify:
            guard !req.isLocal, let uri = req.trackID, uri.hasPrefix("spotify:track:") || uri.hasPrefix("spotify:episode:") else { return .none }
            switch await spotifyArtworkURL(uri: uri) {
            case .none: return .none
            case .failed: return .failed
            case .found(let url):
                guard !Task.isCancelled else { return .none }
                guard let data = await download(url) else { return Task.isCancelled ? .none : .failed }
                return store(data, keys: [primary], origin: "oembed").map(MusicArtOutcome.found) ?? .none
            }
        case .music, .unknown:
            if req.storeTrackID != nil || req.storeAlbumID != nil {
                switch await appleLookupArtwork(trackID: req.storeTrackID, albumID: req.storeAlbumID) {
                case .found(let url):
                    guard !Task.isCancelled else { return .none }
                    guard let data = await download(url) else { return Task.isCancelled ? .none : .failed }
                    if let r = store(data, keys: [primary], origin: "itunes-lookup") { return .found(r) }
                case .failed:
                    return .failed      // offline: don't burn the search request too
                case .none:
                    break               // catalog id unknown in these storefronts: search instead
                }
                if Task.isCancelled { return .none }
            }
            // Local file (or a catalog id that didn't resolve): search by artist + album.
            guard let artist = req.artist, !artist.isEmpty else { return .none }
            if let albumKey, let hit = cached(albumKey) { stats.cacheHits += 1; return .found(hit) }
            switch await appleSearchArtwork(artist: artist, album: req.album, title: req.title) {
            case .none:
                // Definitive "no results" only — a failed request never lands here.
                if !Task.isCancelled { noteMiss(primary) }
                return .none
            case .failed:
                return .failed
            case .found(let url):
                guard !Task.isCancelled else { return .none }
                guard let data = await download(url) else { return Task.isCancelled ? .none : .failed }
                return store(data, keys: [primary, albumKey].compactMap { $0 }, origin: "itunes-search")
                    .map(MusicArtOutcome.found) ?? .none
            }
        }
    }

    // MARK: Timeout

    /// Runs `op` but stops waiting after `seconds`: `(nil, timedOut: true)` then, and `op` is
    /// cancelled (an Apple Events read stuck in its queue still finishes there, unwaited).
    /// Not a task group — a group would wait for the stuck child before returning.
    static func first<T: Sendable>(within seconds: TimeInterval,
                                   _ op: @escaping @Sendable () async -> T?) async -> (value: T?, timedOut: Bool) {
        let once = MusicOnce()
        return await withCheckedContinuation { (cont: CheckedContinuation<(value: T?, timedOut: Bool), Never>) in
            let work = Task {
                let v = await op()
                if once.claim() { cont.resume(returning: (v, false)) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1e9))
                if once.claim() { work.cancel(); cont.resume(returning: (nil, true)) }
            }
        }
    }

    // MARK: Keys

    static func primaryKey(_ req: MusicArtRequest) -> String {
        if let id = req.trackID, !id.isEmpty {
            return req.isStream ? [id, req.title ?? "", req.artist ?? ""].joined(separator: "|").lowercased() : id
        }
        return "meta:" + [req.title, req.artist, req.album].map { ($0 ?? "").lowercased() }.joined(separator: "|")
    }

    static func albumKey(_ req: MusicArtRequest) -> String? {
        guard let artist = req.artist, !artist.isEmpty, let album = req.album, !album.isEmpty else { return nil }
        return "album:" + artist.lowercased() + "|" + album.lowercased()
    }

    // MARK: Stale Apple Events artwork

    /// The cover last SHOWN for each player — from the cache, Apple Events or a public lookup —
    /// for which track (and the album it belongs to), what it looked like, and whether it was an
    /// Apple Events answer rejected as stale (then `album` is still the previous track's).
    private var lastShownArt: [MusicSource: ShownArt] = [:]
    struct ShownArt {
        var trackKey: String
        var album: String?
        var look: MusicArtLook
        var rejected: Bool
    }

    /// The Apple Events read for `req` looks like the cover shown for a DIFFERENT track — the
    /// previous track's, not this one's — when the albums are known to differ, or (album not
    /// known: internet radio, a station logo, tracks without metadata) only while paused, the
    /// one time players lag. The same album's cover again is fine; so is a playing stream's
    /// logo. Returns what it matched (nil: not stale).
    func staleAppleEventsArt(_ req: MusicArtRequest, _ look: MusicArtLook) -> ShownArt? {
        guard let prev = lastShownArt[req.source], prev.look.matches(look) else { return nil }
        if prev.trackKey == req.trackKey { return prev.rejected && req.paused ? prev : nil }
        if let album = Self.albumKey(req), let was = prev.album { return album != was ? prev : nil }
        return req.paused ? prev : nil
    }

    private func noteShownArt(_ req: MusicArtRequest, _ look: MusicArtLook, album: String?, rejected: Bool) {
        lastShownArt[req.source] = ShownArt(trackKey: req.trackKey, album: album, look: look, rejected: rejected)
    }

    /// FNV-1a 64 — stable across launches (Swift's Hasher is seeded per process).
    static func hash(_ key: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in key.utf8 { h ^= UInt64(b); h = h &* 0x100_0000_01b3 }
        return String(format: "%016llx", h)
    }

    // MARK: Cache

    private func cacheURL(_ hashKey: String) -> URL { cacheDir.appendingPathComponent(hashKey + ".jpg") }

    /// Part of every cache key: bumped when covers cached by an older build can't be trusted —
    /// 2: before it, a skip while paused could cache the previous track's cover under the new
    /// track (staleAppleEventsArt, #9); 3: 2 still did when the previous cover had come from the
    /// cache (only Apple Events answers were remembered). Old files age out of the LRU.
    static let cacheGeneration = "3|"

    private func cached(_ key: String) -> MusicArtResult? {
        let h = Self.hash(Self.cacheGeneration + key)
        let url = cacheURL(h)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)   // LRU touch
        return result(hashKey: h, url: url, origin: "cache")
    }

    private func result(hashKey: String, url: URL, origin: String) -> MusicArtResult? {
        guard let image = MusicArtImage.thumbnail(url: url, maxPixels: 512) else { return nil }
        let palette: [RGBA]
        if let p = palettes[hashKey] { palette = p } else {
            palette = MusicPalette.extract(from: image)
            if palettes.count > 256 { palettes.removeAll() }
            palettes[hashKey] = palette
        }
        return MusicArtResult(key: hashKey, fileURL: url, palette: palette, image: image, origin: origin)
    }

    /// Normalizes to JPEG ≤ maxPixels, rejects blank art, stores under every key.
    private func store(_ data: Data, keys: [String], origin: String) -> MusicArtResult? {
        guard let jpeg = MusicArtImage.normalizedJPEG(data, maxPixels: config.maxPixels) else {
            log("art: \(origin) data rejected (undecodable or blank)")
            return nil
        }
        var first: (String, URL)?
        for key in keys {
            let h = Self.hash(Self.cacheGeneration + key)
            let url = cacheURL(h)
            do { try jpeg.write(to: url, options: .atomic) } catch { continue }
            if first == nil { first = (h, url) }
        }
        pruneCache()
        guard let (h, url) = first else { return nil }
        return result(hashKey: h, url: url, origin: origin)
    }

    private func pruneCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > config.cacheLimit else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - config.cacheLimit) {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: Network

    private func waitForSlot(apple: Bool) async -> Bool {
        let wait = apple ? appleLimiter.reserve() : spotifyLimiter.reserve()
        if wait > 0 {
            log("art: rate limit — waiting \(String(format: "%.1f", wait)) s")
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return false }
        }
        let now = Date()
        prune(now: now)
        if apple { stats.appleRequests.append(now); stats.appleRequestTotal += 1 }
        else { stats.spotifyRequests.append(now); stats.spotifyRequestTotal += 1 }
        return !Task.isCancelled
    }

    /// A JSON request's result: `notFound` is a definitive answer (4xx other than 408/429);
    /// `failed` is transient (offline, timeout, 408/429/5xx, unreadable body).
    enum Fetch {
        case json([String: Any])
        case notFound
        case failed
    }

    /// A lookup's answer before the image download.
    enum Lookup {
        case found(URL)
        case none
        case failed
    }

    private func fetchJSON(_ url: URL) async -> Fetch {
        guard !config.simulateOffline else { return .failed }
        guard let (data, response) = try? await session.data(from: url),
              let code = (response as? HTTPURLResponse)?.statusCode else {
            log("art: request failed \(url.host ?? "") (network)")
            return .failed
        }
        switch code {
        case 200:
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failed }
            return .json(json)
        case 408, 429, 500...:
            log("art: \(url.host ?? "") answered \(code) — transient")
            return .failed
        default:
            return .notFound
        }
    }

    private func download(_ url: URL) async -> Data? {
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        guard !config.simulateOffline else { return nil }
        stats.downloads += 1
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              !data.isEmpty else {
            log("art: download failed \(url.host ?? "")")
            return nil
        }
        return data
    }

    /// oEmbed (no account, no token) → the 640 px cover.
    private func spotifyArtworkURL(uri: String) async -> Lookup {
        let parts = uri.split(separator: ":")
        var candidates = [uri]
        if parts.count == 3 { candidates.append("https://open.spotify.com/\(parts[1])/\(parts[2])") }
        for target in candidates {
            var c = URLComponents(string: "https://open.spotify.com/oembed")!
            c.queryItems = [URLQueryItem(name: "url", value: target)]
            guard let url = c.url, await waitForSlot(apple: false) else { return .none }
            switch await fetchJSON(url) {
            case .json(let json):
                if let thumb = json["thumbnail_url"] as? String, let big = URL(string: Self.largeSpotifyImage(thumb)) {
                    return .found(big)
                }
            case .failed:
                return .failed          // offline: the other spelling would fail too
            case .notFound:
                break
            }
            if Task.isCancelled { return .none }
        }
        return .none
    }

    /// i.scdn.co / spotifycdn image ids encode the size: 00001e02 = 300 px, 0000b273 = 640 px.
    static func largeSpotifyImage(_ url: String) -> String {
        url.replacingOccurrences(of: "ab67616d00001e02", with: "ab67616d0000b273")
    }

    private var region: String {
        let r = config.country ?? Locale.current.region?.identifier ?? "US"
        return r.count == 2 ? r.uppercased() : "US"
    }

    /// One request for both ids (`lookup?id=<track>,<album>`); the user's storefront first,
    /// then the US one only if that returned nothing.
    private func appleLookupArtwork(trackID: String?, albumID: String?) async -> Lookup {
        let ids = [trackID, albumID].compactMap { $0 }
        guard !ids.isEmpty else { return .none }
        for country in region == "US" ? ["US"] : [region, "US"] {
            var c = URLComponents(string: "https://itunes.apple.com/lookup")!
            c.queryItems = [URLQueryItem(name: "id", value: ids.joined(separator: ",")),
                            URLQueryItem(name: "country", value: country)]
            guard let url = c.url, await waitForSlot(apple: true) else { return .none }
            let json: [String: Any]
            switch await fetchJSON(url) {
            case .json(let j): json = j
            case .failed: return .failed     // network error: don't burn more requests
            case .notFound: continue
            }
            let results = json["results"] as? [[String: Any]] ?? []
            func art(_ r: [String: Any]) -> String? { r["artworkUrl100"] as? String ?? r["artworkUrl60"] as? String }
            // The track's own cover first (singles/compilations can differ from the album's).
            let track = trackID.flatMap { id in results.first { ($0["trackId"] as? NSNumber)?.stringValue == id } }
            if let a = track.flatMap(art) ?? results.lazy.compactMap(art).first, let big = URL(string: Self.largeAppleImage(a)) {
                return .found(big)
            }
        }
        return .none
    }

    private func appleSearchArtwork(artist: String, album: String?, title: String?) async -> Lookup {
        let byAlbum = !(album ?? "").isEmpty
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        let term = byAlbum ? "\(artist) \(album!)" : "\(artist) \(title ?? "")"
        c.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: byAlbum ? "album" : "song"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "country", value: region),
        ]
        guard let url = c.url, await waitForSlot(apple: true) else { return .none }
        let json: [String: Any]
        switch await fetchJSON(url) {
        case .json(let j): json = j
        case .failed: return .failed
        case .notFound: return .none
        }
        let results = json["results"] as? [[String: Any]] ?? []
        let wantArtist = Self.fold(artist)
        let wantName = Self.fold(byAlbum ? album! : (title ?? ""))
        func matches(_ r: [String: Any]) -> Bool {
            let a = Self.fold(r["artistName"] as? String ?? "")
            let n = Self.fold(r[byAlbum ? "collectionName" : "trackName"] as? String ?? "")
            let artistOK = !a.isEmpty && (a.contains(wantArtist) || wantArtist.contains(a))
            let nameOK = wantName.isEmpty || (!n.isEmpty && (n.contains(wantName) || wantName.contains(n)))
            return artistOK && nameOK
        }
        // Prefer the exact album over a deluxe/anniversary edition of it.
        let nameKey = byAlbum ? "collectionName" : "trackName"
        let wantRaw = (byAlbum ? album! : (title ?? "")).lowercased()
        let exact = results.first { matches($0) && ($0[nameKey] as? String)?.lowercased() == wantRaw }
        let folded = results.first { matches($0) && Self.fold($0[nameKey] as? String ?? "") == wantName }
        guard let best = exact ?? folded ?? results.first(where: matches),
              let art = best["artworkUrl100"] as? String ?? best["artworkUrl60"] as? String,
              let big = URL(string: Self.largeAppleImage(art)) else { return .none }
        return .found(big)
    }

    /// …/100x100bb.jpg → …/1200x1200bb.jpg (mzstatic serves any size up to the master).
    static func largeAppleImage(_ url: String) -> String {
        guard let r = url.range(of: #"/\d+x\d+(bb)?(-\d+)?\.(jpg|jpeg|png|webp)$"#, options: .regularExpression) else { return url }
        return url.replacingCharacters(in: r, with: "/1200x1200bb.jpg")
    }

    /// Case/diacritic-folded, trailing bracketed qualifiers and punctuation removed.
    static func fold(_ s: String) -> String {
        var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        // Trailing qualifiers only ("Album (Remastered)"), not a leading "(What's the Story)…".
        t = t.replacingOccurrences(of: #"\s+[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
