//  MusicLyrics.swift — finds the current song's timed lyrics on LRCLIB (lrclib.net: open, no
//  key), and keeps them on disk by song.
//
//  What LRCLIB has (checked against the live service, 2026-12-17):
//    GET /api/get     title + artist + duration (± 2 s), album optional but matched exactly when
//                     sent (404 otherwise) → ONE record: often the album's own, often without
//                     word times although other records of the song have them.
//    GET /api/search  title + artist → up to 20 records. Word times on most of them for a
//                     popular song, on none for others.
//  So: get; done if it has word times; else one search, and the best of everything.
//
//  Records of one song and one length still disagree by SECONDS (3 of 19 were 3.5–6.3 s out: an
//  intro cut differently). Length can't tell; the others can: records whose lines start
//  together form a group, the biggest group is believed (the album's own record counts three
//  times), and the best of it is used — word times if any of it has them.
//
//  Sent: title, artist, album and length. Never more than two requests a song, none before the
//  song has stayed a moment, none while the service says to wait (429 / Retry-After).

import Foundation

struct MusicLyricsRequest: Sendable, Equatable {
    var title: String
    var artist: String
    var album: String?
    var duration: Double
    /// When the song started being the current one: lookups wait until it has stayed a moment.
    var since = Date.distantPast
    /// Asked for by hand: look again whatever is cached.
    var force = false
}

struct MusicLyricsResult: Sendable, Equatable {
    var track: LyricsTrack
    /// The track as JSON, and the file it's published as: "lyrics-<hash of the contents>.json".
    var data: Data
    var fileName: String

    init?(_ track: LyricsTrack) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard !track.lines.isEmpty, let data = try? enc.encode(track) else { return nil }
        self.track = track
        self.data = data
        fileName = "lyrics-" + MusicArtworkResolver.hash(String(decoding: data, as: UTF8.self)) + ".json"
    }
}

enum MusicLyricsOutcome: Equatable {
    case found(MusicLyricsResult)
    case instrumental
    /// Looked, and there are none.
    case missing
    /// Couldn't look (offline, busy service); worth trying again, not before `retryAfter` seconds.
    case failed(retryAfter: TimeInterval?)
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

actor MusicLyricsResolver {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    struct Config {
        var networkEnabled = true
        /// How long a song has to stay before it's looked up (rapid skips).
        var debounce: TimeInterval = 1.0
        var requestsPerMinute = 10
        var cacheLimit = 500
        /// Tests: answers instead of the network.
        var transport: Transport?
    }

    /// How long answers are kept. A line-timed song may get word times later.
    static let wordLifetime: TimeInterval = 365 * 86_400
    static let lineLifetime: TimeInterval = 30 * 86_400
    static let missLifetime: TimeInterval = 86_400
    /// Lines only because the second request failed.
    static let provisionalLifetime: TimeInterval = 3600
    /// The furthest a record's length may be from the player's.
    static let tolerance = 2.05
    /// …unless none is that close. Spotify's DJ and Automix play songs cut short (a 220 s one as
    /// 190 s) and report the cut one's length, which no record has. Then the song's other
    /// lengths will do: up to this share of the record missing, or a few seconds either way.
    static let cut = 0.3, slack = 10.0

    let cacheDir: URL
    private let config: Config
    private let session: URLSession
    private let log: @Sendable (String) -> Void
    private var limiter: MusicRateLimiter
    /// The service asked us to wait (429): nothing is sent before this.
    private var blockedUntil = Date.distantPast
    private var refusals = 0
    private(set) var requests = 0
    private(set) var cacheHits = 0

    init(cacheDir: URL, config: Config = Config(), log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.cacheDir = cacheDir
        self.config = config
        self.log = log
        limiter = MusicRateLimiter(limit: config.requestsPerMinute, per: 60)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = false
        cfg.httpAdditionalHeaders = ["User-Agent": "DotStudio (macOS screensaver)"]
        session = URLSession(configuration: cfg)
    }

    func invalidate() { session.finishTasksAndInvalidate() }

    // MARK: Lookup

    /// Honours Task cancellation at every step (the caller drops a cancelled answer).
    func resolve(_ req: MusicLyricsRequest) async -> MusicLyricsOutcome {
        let key = Self.key(req)
        let kept = cached(key)
        if !req.force, let kept, kept.current, kept.until > Date().timeIntervalSince1970, let o = kept.outcome {
            cacheHits += 1
            return o
        }
        // An answer past its time still beats none when the service can't be asked.
        func failed(_ after: TimeInterval?) -> MusicLyricsOutcome {
            if let old = kept?.outcome, case .found = old { return old }
            return .failed(retryAfter: after)
        }
        guard config.networkEnabled else { return failed(nil) }
        let wait = min(config.debounce, req.since.addingTimeInterval(config.debounce).timeIntervalSinceNow)
        if wait > 0 { do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return .failed(retryAfter: nil) } }
        guard !Task.isCancelled else { return .failed(retryAfter: nil) }

        // 1. The record for this very release.
        var records: [LyricsRecord] = []
        var q = [URLQueryItem(name: "track_name", value: req.title), URLQueryItem(name: "artist_name", value: req.artist)]
        if let a = req.album, !a.isEmpty { q.append(URLQueryItem(name: "album_name", value: a)) }
        q.append(URLQueryItem(name: "duration", value: String(Int(req.duration.rounded()))))
        switch await fetch("get", q) {
        case .failed(let after): return failed(after)
        case .notFound: break
        case .json(let j):
            if let r = LyricsRecord(j, exact: true), Self.matches(r, req) {
                if r.track?.timing == .word || r.instrumental { return keep(Self.outcome([r]), key) }
                records.append(r)
            }
        }
        guard !Task.isCancelled else { return .failed(retryAfter: nil) }

        // 2. Every record of the song.
        let found = await fetch("search", [URLQueryItem(name: "track_name", value: Self.searchTitle(req.title)),
                                           URLQueryItem(name: "artist_name", value: Self.artists(req.artist).first ?? req.artist)])
        switch found {
        case .failed(let after):
            let o = Self.outcome(records)
            if case .found = o, !Task.isCancelled { return keep(o, key, lifetime: Self.provisionalLifetime) }
            return failed(after)
        case .notFound: break
        case .json(let j):
            let all = (j as? [Any] ?? []).prefix(50).compactMap { LyricsRecord($0) }
            for r in all where Self.matches(r, req) && !records.contains(where: { $0.id == r.id }) { records.append(r) }
            let anyLength = all.filter { Self.matches($0, req, anyLength: true) }
            // None of this length: the timing most of the song's records agree on.
            if records.isEmpty, var t = Self.best(anyLength, album: req.album) {
                t = Self.withWords(t, from: anyLength)
                t.otherLength = true
                if let r = MusicLyricsResult(t) {
                    log("lyrics: none \(Int(req.duration.rounded())) s long — using another length's")
                    return keep(.found(r), key, lifetime: Self.lineLifetime)
                }
            }
            // Lines only: another release of the song may have its words.
            if case .found(let lines) = Self.outcome(records, album: req.album, duration: req.duration), lines.track.timing == .line,
               let r = MusicLyricsResult(Self.withWords(lines.track, from: anyLength)) {
                return keep(.found(r), key)
            }
        }
        return keep(Self.outcome(records, album: req.album, duration: req.duration), key)
    }

    // MARK: Choosing

    /// The same recording: title and artist (folded as covers are), length, and nothing that
    /// says it's another version (live, remix…).
    static func matches(_ r: LyricsRecord, _ req: MusicLyricsRequest, anyLength: Bool = false) -> Bool {
        guard let d = r.duration else { return false }
        let missing = d - req.duration
        guard anyLength ? missing >= -slack && missing <= max(slack, d * cut) : abs(missing) <= tolerance else { return false }
        let a = foldTitle(r.title), b = foldTitle(req.title)
        guard a == b, !a.isEmpty || r.title.lowercased() == req.title.lowercased() else { return false }
        guard sameArtist(r.artist, req.artist) else { return false }
        let ours = versions(title: req.title), theirs = versions(title: r.title)
        let ourAlbum = versions(album: req.album ?? ""), theirAlbum = versions(album: r.album ?? "")
        // A live album's songs needn't say so in their titles.
        let all = ours.union(ourAlbum), allTheirs = theirs.union(theirAlbum)
        return ours.isSubset(of: allTheirs) && allTheirs.isSubset(of: all)
            && all.contains("live") == allTheirs.contains("live")
    }

    static func outcome(_ records: [LyricsRecord], album: String? = nil, duration: Double? = nil) -> MusicLyricsOutcome {
        if let best = best(records, album: album, duration: duration), let r = MusicLyricsResult(best) { return .found(r) }
        return records.contains(where: \.instrumental) ? .instrumental : .missing
    }

    /// Lines up to this far apart (the median over a pair's lines) are the same timing.
    static let agreement = 0.6

    static func best(_ records: [LyricsRecord], album: String? = nil, duration: Double? = nil) -> LyricsTrack? {
        let timed = records.filter { $0.track != nil }
        guard timed.count > 1 else { return timed.first?.track }
        let starts = timed.map { r in r.track!.lines.map { (MusicArtworkResolver.fold($0.text), $0.start) } }
        // How far apart each pair is; nil = can't be compared (other words).
        var gap = [[Double?]](repeating: Array(repeating: 0, count: timed.count), count: timed.count)
        for i in timed.indices {
            for j in timed.indices where j > i {
                let d = distance(starts[i], starts[j])
                gap[i][j] = d; gap[j][i] = d
            }
        }
        let want = album.map(MusicArtworkResolver.fold) ?? ""
        let own = timed.map { $0.exact || (!want.isEmpty && MusicArtworkResolver.fold($0.album ?? "") == want) }
        let votes = timed.map { $0.exact ? 3.0 : 1.0 }
        func group(_ i: Int) -> [Int] { timed.indices.filter { gap[i][$0].map { $0 <= agreement } ?? false } }
        func weight(_ i: Int) -> Double { group(i).reduce(0) { $0 + votes[$1] } }
        let centre = timed.indices.max { a, b in
            let x = weight(a), y = weight(b)
            return x != y ? x < y : (own[a] ? 1 : 0, -a) < (own[b] ? 1 : 0, -b)
        }!
        let believed = group(centre)
        // In the group: word times, then the one nearest all the others (and to the player's length).
        func score(_ i: Int) -> Double {
            let others = believed.filter { $0 != i }
            let mean = others.isEmpty ? 0 : others.reduce(0) { $0 + (gap[i][$1] ?? agreement) * votes[$1] } / others.reduce(0) { $0 + votes[$1] }
            let off = duration.flatMap { d in timed[i].duration.map { abs($0 - d) } } ?? 0
            return (timed[i].track!.timing == .word ? 0 : 100) + mean + off * 0.05 - (own[i] ? 0.1 : 0)
        }
        return believed.min { (score($0), $0) < (score($1), $1) }.flatMap { timed[$0].track }
    }

    /// `t`, timed by the line, with word times from another release of the song (a longer cut, a
    /// compilation) when its lines are the same ones, sung at the same pace: nearly all of them a
    /// steady distance from ours. Only times are taken: our lines stay where they are, in our words,
    /// and one the other release hasn't got, or sings in other words, keeps the estimate. Unchanged
    /// when no record fits.
    static func withWords(_ t: LyricsTrack, from records: [LyricsRecord]) -> LyricsTrack {
        guard t.timing == .line, t.lines.count >= 4 else { return t }
        let texts = t.lines.map { MusicArtworkResolver.fold($0.text) }
        let nexts = t.lines.indices.map { $0 + 1 < t.lines.count ? t.lines[$0 + 1].start : nil }
        var found: (count: Int, lines: [LyricsTrack.Line?])?
        for r in records {
            guard let other = r.track, other.timing == .word else { continue }
            var at: [String: [LyricsTrack.Line]] = [:]
            for l in other.lines { at[MusicArtworkResolver.fold(l.text), default: []].append(l) }
            func near(_ i: Int, _ shift: Double) -> LyricsTrack.Line? {
                texts[i].isEmpty ? nil : at[texts[i]]?.min { abs($0.start + shift - t.lines[i].start) < abs($1.start + shift - t.lines[i].start) }
            }
            let gaps = t.lines.indices.compactMap { i in near(i, 0).map { t.lines[i].start - $0.start } }.sorted()
            guard !gaps.isEmpty else { continue }
            let shift = gaps[gaps.count / 2]
            let fits = t.lines.indices.map { i in near(i, shift).flatMap { abs($0.start + shift - t.lines[i].start) <= steady ? $0 : nil } }
            guard Double(fits.lazy.filter { $0 != nil }.count) >= 0.8 * Double(t.lines.count) else { continue }
            let timed = t.lines.indices.map { i in fits[i].flatMap { Self.timed(t.lines[i], like: $0, next: nexts[i]) } }
            let n = timed.lazy.filter { $0 != nil }.count
            if n * 2 >= t.lines.count, n > found?.count ?? 0 { found = (n, timed) }
        }
        guard let found else { return t }
        var out = t
        for (i, l) in found.lines.enumerated() { if let l { out.lines[i] = l } }
        out.timing = .word
        out = out.normalized()
        out.otherLength = t.otherLength
        return out
    }

    /// Our line with the times another release has for its words; nil when they aren't the same
    /// words (capitals, accents and punctuation aside).
    private static func timed(_ ours: LyricsTrack.Line, like other: LyricsTrack.Line, next: Double?) -> LyricsTrack.Line? {
        let d = ours.start - other.start
        let tokens = other.words.map { MusicLyricsParser.Token(text: $0.text, start: max($0.start + d, 0), end: $0.end + d) }
        let raw = MusicLyricsParser.RawLine(start: ours.start, end: other.end + d, text: ours.text, tokens: tokens)
        return MusicLyricsParser.line(raw, next: next)
    }

    /// Lines this close to a steady distance from another record's are the same performance.
    static let steady = 0.35

    /// The median distance between two records' starts of the same lines.
    private static func distance(_ a: [(String, Double)], _ b: [(String, Double)]) -> Double? {
        var at: [String: [Double]] = [:]
        for (text, t) in b where !text.isEmpty { at[text, default: []].append(t) }
        // Signed, so that jitter around the same timing cancels out.
        let d = a.compactMap { text, t in at[text]?.map { $0 - t }.min { abs($0) < abs($1) } }.sorted()
        guard d.count >= min(3, a.count, b.count), !d.isEmpty else { return nil }
        return abs(d[d.count / 2])
    }

    // MARK: Names

    private static let qualifier = #"(feat|ft|featuring|with|remaster|remastered|remasterizado|mono|stereo|deluxe|bonus|explicit|clean|version|edit|mix|from|soundtrack|anniversary)"#
    private static let versionWords: [(String, String)] = [
        ("live", #"\blive\b|\bunplugged\b|\bin concert\b"#), ("remix", #"\bremix(ed|es)?\b|\brmx\b|\bbootleg\b"#),
        ("acoustic", #"\bacoustic\b|\bunplugged\b|\bstripped\b"#), ("instrumental", #"\binstrumentals?\b"#), ("karaoke", #"\bkaraoke\b"#),
        ("demo", #"\bdemos?\b"#), ("slowed", #"\bslowed\b"#), ("sped", #"\bsped[ -]?up\b|\bnightcore\b"#),
        ("session", #"\bsessions?\b"#), ("cover", #"\bcover\b"#), ("rerecorded", #"\bre-?record(ed|ing)\b|\btaylor.?s version\b"#),
        ("reprise", #"\breprise\b"#), ("extended", #"\bextended\b|\b12"? (mix|version)\b"#), ("orchestral", #"\borchestral\b"#),
        ("language", #"\b(spanish|french|german|italian|portuguese|japanese|korean|chinese|mandarin|cantonese|hindi|arabic|russian|turkish|english|español|française?|deutsch)( version| ver\.?| mix)?\s*[\)\]]?$"#),
    ]

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The bracketed and dashed parts of a title: "Song (Live)", "Song - Live at …".
    private static func extras(_ title: String) -> String {
        var out = ""
        var rest = title[...]
        while let r = rest.range(of: #"[\(\[][^\)\]]*[\)\]]"#, options: .regularExpression) {
            out += " " + rest[r]; rest = rest[r.upperBound...]
        }
        if let d = title.range(of: " - ") { out += " " + title[d.upperBound...] }
        return out
    }

    static func versions(title: String) -> Set<String> {
        let x = extras(title)
        return x.isEmpty ? [] : Set(versionWords.filter { matches(x, $0.1) }.map(\.0))
    }

    /// An album of another kind of recording ("Live at …", "The Remixes"). "Live" alone could be
    /// part of any name, so it has to read like one.
    static func versions(album: String) -> Set<String> {
        guard !album.isEmpty else { return [] }
        var out = versions(title: album).subtracting(["session", "demo", "cover", "extended"])
        if matches(album, #"^live\b(?! (and|your|fast|forever))|\blive (at|from|in|on)\b|\(live\)|\blive$|\bin concert\b|\bunplugged\b"#) { out.insert("live") }
        for (tag, p) in versionWords where ["karaoke", "instrumental", "remix", "acoustic"].contains(tag) && matches(album, p) { out.insert(tag) }
        if matches(album, #"\bdrumless\b"#) { out.insert("instrumental") }
        return out
    }

    static func foldTitle(_ title: String) -> String {
        var t = title
        let words = versionWords.map(\.1).joined(separator: "|")
        if let r = t.range(of: " - "), matches(String(t[r.upperBound...]), #"\b"# + qualifier + #"\b|"# + words) { t = String(t[..<r.lowerBound]) }
        t = t.replacingOccurrences(of: #"\s+(feat\.?|ft\.?|featuring)\s.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return MusicArtworkResolver.fold(t)
    }

    /// The title to search for: without what players add to it ("- Remastered 2011", "(feat. …)").
    static func searchTitle(_ title: String) -> String {
        var t = title.replacingOccurrences(of: #"\s+[\(\[][^\)\]]*\b"# + qualifier + #"\b[^\)\]]*[\)\]]"#, with: "",
                                           options: [.regularExpression, .caseInsensitive])
        if let r = t.range(of: " - "), matches(String(t[r.upperBound...]), #"\b"# + qualifier + #"\b"#) { t = String(t[..<r.lowerBound]) }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? title : t
    }

    /// "A, B & C feat. D" → [A, B, C, D].
    static func artists(_ s: String) -> [String] {
        s.replacingOccurrences(of: #"\s*(,|;|/|&|\s(feat\.?|ft\.?|featuring|with|x|and|vs\.?)\s)\s*"#, with: "\n",
                               options: [.regularExpression, .caseInsensitive])
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func sameArtist(_ a: String, _ b: String) -> Bool {
        let x = MusicArtworkResolver.fold(a), y = MusicArtworkResolver.fold(b)
        guard !x.isEmpty, !y.isEmpty else { return a.lowercased() == b.lowercased() }
        if x.contains(y) || y.contains(x) { return true }
        let one = Set(artists(a).map(MusicArtworkResolver.fold)), two = Set(artists(b).map(MusicArtworkResolver.fold))
        return !one.subtracting([""]).isDisjoint(with: two)
    }

    // MARK: Cache

    private struct Kept: Codable {
        enum Kind: String, Codable { case lyrics, instrumental, missing }
        var kind: Kind
        /// Unix seconds it's good until.
        var until: Double
        var track: LyricsTrack?
        /// `rules` when it was kept.
        var rules: Int?
        /// Kept by an older version and maybe not what this one would choose, so looked up again (and
        /// used meanwhile if that can't be): lines kept before word times were taken from other
        /// releases (no `rules`), and words kept while those could bring the other release's (1).
        static let rules = 2
        var current: Bool {
            switch track?.timing {
            case .line: return rules != nil
            case .word: return rules != 1
            case nil: return true
            }
        }

        var outcome: MusicLyricsOutcome? {
            switch kind {
            case .lyrics: return track.flatMap { MusicLyricsResult($0) }.map(MusicLyricsOutcome.found)
            case .instrumental: return .instrumental
            case .missing: return .missing
            }
        }
    }

    /// Bumped when what's kept can't be trusted any more (another way of choosing or parsing).
    private static let generation = "2"

    /// By song, not by player: Spotify's and Music's copies share it.
    static func key(_ req: MusicLyricsRequest) -> String {
        MusicArtworkResolver.hash([generation, req.title, req.artist, req.album ?? "", String(Int(req.duration.rounded()))]
            .joined(separator: "|").lowercased())
    }

    private func url(_ key: String) -> URL { cacheDir.appendingPathComponent(key + ".json") }

    private func cached(_ key: String) -> Kept? {
        guard let data = try? Data(contentsOf: url(key)), var k = try? JSONDecoder().decode(Kept.self, from: data) else { return nil }
        // Kept before times were checked: looked up again, and put right for use if that can't be.
        if let t = k.track, !t.isSane { k.track = t.normalized(); k.until = 0 }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(key).path)   // LRU
        return k
    }

    private func keep(_ outcome: MusicLyricsOutcome, _ key: String, lifetime: TimeInterval? = nil) -> MusicLyricsOutcome {
        var k: Kept
        switch outcome {
        case .found(let r):
            k = Kept(kind: .lyrics, until: r.track.timing == .word ? Self.wordLifetime : Self.lineLifetime, track: r.track)
        case .instrumental: k = Kept(kind: .instrumental, until: Self.lineLifetime)
        case .missing: k = Kept(kind: .missing, until: Self.missLifetime)
        case .failed: return outcome
        }
        k.until = Date().timeIntervalSince1970 + (lifetime ?? k.until)
        k.rules = Kept.rules
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(k) { try? data.write(to: url(key), options: .atomic) }
        prune()
        return outcome
    }

    private func prune() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > config.cacheLimit else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - config.cacheLimit) { try? fm.removeItem(at: url) }
    }

    // MARK: Network

    private enum Fetch {
        case json(Any)
        case notFound
        case failed(TimeInterval?)
    }

    private func fetch(_ endpoint: String, _ items: [URLQueryItem]) async -> Fetch {
        let blocked = blockedUntil.timeIntervalSinceNow
        guard blocked <= 0 else { return .failed(blocked) }
        let wait = limiter.reserve()
        if wait > 0 {
            log("lyrics: rate limit — waiting \(String(format: "%.1f", wait)) s")
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return .failed(nil) }
        }
        var c = URLComponents(string: "https://lrclib.net/api/" + endpoint)!
        c.queryItems = items
        // "+" is a space to the service, and URLComponents leaves it as it is.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url, !Task.isCancelled else { return .failed(nil) }
        requests += 1
        let request = URLRequest(url: url)
        let answer: (Data, URLResponse)
        do {
            if let ask = config.transport { answer = try await ask(request) } else { answer = try await session.data(for: request) }
        } catch {
            if !Task.isCancelled { log("lyrics: \(endpoint) failed (network)") }
            return .failed(nil)
        }
        guard let http = answer.1 as? HTTPURLResponse else { return .failed(nil) }
        switch http.statusCode {
        case 200:
            refusals = 0
            guard answer.0.count <= 8_000_000, let json = try? JSONSerialization.jsonObject(with: answer.0) else { return .failed(nil) }
            return .json(json)
        case 429, 503:
            refusals += 1
            let asked = http.value(forHTTPHeaderField: "Retry-After").flatMap { Self.retryAfter($0) }
            let delay = min(max(asked ?? 30 * pow(2, Double(min(refusals, 6) - 1)), 1), 3600)
            blockedUntil = Date().addingTimeInterval(delay)
            log("lyrics: \(endpoint) answered \(http.statusCode) — nothing sent for \(Int(delay)) s")
            return .failed(delay)
        case 408, 500...:
            log("lyrics: \(endpoint) answered \(http.statusCode) — transient")
            return .failed(nil)
        default:
            return .notFound
        }
    }

    /// Seconds, or an HTTP date.
    static func retryAfter(_ s: String, now: Date = Date()) -> TimeInterval? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let n = Double(t) { return n.isFinite && n >= 0 ? n : nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: t).map { max(0, $0.timeIntervalSince(now)) }
    }
}

/// One LRCLIB record, read and parsed. Fields may be missing or of another type.
struct LyricsRecord {
    var id: Int?
    var title: String
    var artist: String
    var album: String?
    var duration: Double?
    var instrumental: Bool
    /// The answer to `get`: the release asked for.
    var exact = false
    var track: LyricsTrack?

    init?(_ json: Any, exact: Bool = false) {
        guard let j = json as? [String: Any], let title = (j["trackName"] ?? j["name"]) as? String,
              let artist = j["artistName"] as? String else { return nil }
        id = (j["id"] as? NSNumber)?.intValue
        self.title = title
        self.artist = artist
        album = j["albumName"] as? String
        duration = (j["duration"] as? NSNumber)?.doubleValue
        self.exact = exact
        track = MusicLyricsParser.track(lyricsfile: j["lyricsfile"] as? String, lrc: j["syncedLyrics"] as? String,
                                        duration: duration, source: "LRCLIB")
        instrumental = (j["instrumental"] as? Bool ?? false) && track == nil
    }
}
