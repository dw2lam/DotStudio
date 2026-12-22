//  MusicLyricsChoice.swift — which of LRCLIB's records are the song's, and which of those to use.
//  (MusicLyrics.swift says what the service has and why it takes choosing.)

import Foundation

extension MusicLyricsResolver {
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
