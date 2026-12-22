//  LyricsSelfTest.swift — the lyrics half of the music self-test: parsers, which record is
//  chosen, requests / cache / 429, and what reaches music.json. All words are invented, and a
//  stand-in answers for lrclib.net: nothing is sent.

import AppKit

/// Answers instead of the service, and remembers what it was asked.
final class FakeLyricsService: @unchecked Sendable {
    struct Reply { var status = 200; var headers: [String: String] = [:]; var body: Any = [:] as [String: Any]; var delay = 0.0; var offline = false }
    private let lock = NSLock()
    private var log: [URL] = []
    private var answer: (String, [String: String]) -> Reply

    init(_ answer: @escaping (String, [String: String]) -> Reply) { self.answer = answer }

    func set(_ a: @escaping (String, [String: String]) -> Reply) { lock.lock(); answer = a; lock.unlock() }
    var asked: [URL] { lock.lock(); defer { lock.unlock() }; return log }
    var endpoints: [String] { asked.map(\.lastPathComponent) }
    static func query(_ u: URL) -> [String: String] {
        Dictionary((URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }
    private func take(_ u: URL) -> Reply {
        lock.lock(); defer { lock.unlock() }
        log.append(u)
        return answer(u.lastPathComponent, Self.query(u))
    }

    var transport: MusicLyricsResolver.Transport {
        { [self] req in
            let r = take(req.url!)
            if r.delay > 0 { try await Task.sleep(nanoseconds: UInt64(r.delay * 1e9)) }
            if r.offline { throw URLError(.notConnectedToInternet) }
            let data = try JSONSerialization.data(withJSONObject: r.body, options: .fragmentsAllowed)
            return (data, HTTPURLResponse(url: req.url!, statusCode: r.status, httpVersion: nil, headerFields: r.headers)!)
        }
    }
}

extension MusicSelfTest {
    // MARK: Fixtures

    /// `lines` invented lines, 5 s apart from `first`, every word 0.5 s; `words` false = line times only.
    nonisolated static func record(_ id: Int, _ title: String, by artist: String = "The Fixtures", album: String = "Test Album", duration: Double = 200,
                                   first: Double = 10, words: Bool = true, lines: Int = 6, instrumental: Bool = false, timed: Bool = true) -> [String: Any] {
        let stem = title.lowercased().filter(\.isLetter)
        var yaml = "version: '1.0'\nmetadata:\n  title: \(title)\n  duration_ms: \(Int(duration * 1000))\nlines:\n"
        var lrc = ""
        for i in 0..<lines {
            let t = first + Double(i) * 5, ws = [stem, "paper", "kites", "number\(i)"]
            yaml += "- text: '\(ws.joined(separator: " "))'\n  start_ms: \(Int((t * 1000).rounded()))\n"
            lrc += String(format: "[%02d:%05.2f]", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) + ws.joined(separator: " ") + "\n"
            if words {
                yaml += "  words:\n"
                for (j, w) in ws.enumerated() { yaml += "  - text: '\(w)\(j < ws.count - 1 ? " " : "")'\n    start_ms: \(Int(((t + Double(j) * 0.5) * 1000).rounded()))\n" }
            }
        }
        var r: [String: Any] = ["id": id, "trackName": title, "name": title, "artistName": artist, "albumName": album, "duration": duration,
                                "instrumental": instrumental, "plainLyrics": "paper kites", "hasWordSync": words && timed && !instrumental]
        r["lyricsfile"] = timed && !instrumental ? yaml : NSNull()
        r["syncedLyrics"] = timed && !instrumental ? lrc : NSNull()
        return r
    }

    nonisolated static func notFound() -> FakeLyricsService.Reply { .init(status: 404, body: ["statusCode": 404, "name": "TrackNotFound"] as [String: Any]) }

    private static func request(_ title: String = "Paper Song", album: String? = "Test Album", duration: Double = 200.04) -> MusicLyricsRequest {
        MusicLyricsRequest(title: title, artist: "The Fixtures", album: album, duration: duration)
    }

    private static func found(_ o: MusicLyricsOutcome?) -> LyricsTrack? { if case .found(let r)? = o { return r.track }; return nil }

    static func runLyrics(store: SharedStore) {
        let outer = prefix                            // each monitor here listens on its own
        defer { prefix = outer }
        lyricsParsers()
        lyricsOverlap()
        lyricsTimes()
        lyricsSize()
        lyricsChoice()
        lyricsResolver()
        lyricsBorrowedTimes()
        lyricsPublishing(store: store)
        lyricsOffline(store: store)
        lyricsPosition(store: store)
        lyricsAsMusic()
        playerReads(store: store)
        playerStream(store: store)
        playerShown(store: store)
    }

    // MARK: Parsers

    private static func lyricsParsers() {
        say("\n[L1] Lyricsfile (YAML subset)")
        let yaml = #"""
        # a comment
        version: "1.0"
        metadata:
            title: 'It''s: a “test”'
            extra: {a: 1}
        unknown_list:
          - 1
          - two
        lines:
        -   text: "Say \"kites\" \u2014 caf\u00e9 \ud83c\udf88 now "
            start_ms: 1000
            voice: 2
            words:
              - text: "Say "
                start_ms: 1000
                end_ms: 1200
              - start_ms: 1300
                text: "\"kites\" \u2014 "
              - text: 'café 🎈 '
                start_ms: 1800
              - text: now
                start_ms: 2400.0
                end_ms: 2900

        - text: It's plain, isn't it
          start_ms: 5000
          end_ms: 7000
        - start_ms: 8000
          text: half timed words here
          words:
          - text: half
            start_ms: 8000
          - text: "here"
            start_ms: 8600
        - text: "a long line that was
            folded by its writer"
          start_ms: 12000
          words: []
        - text: no time at all
        - text: ''
          start_ms: 15000
        plain: |
          [lines]: not
          lines:
          - text: a trap
            start_ms: 1
        """#
        for (name, text) in [("LF", yaml), ("CRLF", yaml.replacingOccurrences(of: "\n", with: "\r\n"))] {
            let raw = MusicLyricsParser.lyricsfile(text)
            check(raw.map(\.start) == [1, 5, 8, 12, 15], "\(name): 5 lines with a time, in order; the plain block isn't read as lines (\(raw.map(\.start)))")
            guard raw.count == 5 else { continue }
            check(raw[0].text == "Say \"kites\" — café 🎈 now", "\(name): escapes, accents and a surrogate pair")
            check(raw[0].tokens.map(\.start) == [1, 1.3, 1.8, 2.4] && raw[0].tokens[0].end == 1.2 && raw[0].tokens[1].end == nil, "\(name): word times, with and without ends, keys in any order")
            check(raw[1].text == "It's plain, isn't it" && raw[3].text == "a long line that was folded by its writer", "\(name): plain and folded text")
            let t = MusicLyricsParser.track(raw, duration: 20)
            check(t?.lines.count == 4 && t?.lines[0].words.map(\.text) == ["Say", "\"kites\"", "—", "café", "🎈", "now"], "\(name): the first line's words, spelt as the line has them")
            check(t?.lines[0].words.first { $0.text == "café" }?.start == 1.8 && t?.lines[0].words.last?.end == 2.9, "\(name): …at their tokens' times")
            check(t?.lines[2].words.map(\.text) == ["half", "timed", "words", "here"] && t?.lines[2].words.last?.start != 8.6, "\(name): words that don't cover the line → that line is estimated")
            check(t?.timing == .line, "\(name): mostly estimated ⇒ .line")
        }
        for junk in ["", "lines:", "lines: 3", "- - - -", "lines:\n- \n- text", "\"unclosed", "lines:\n- text: \"open\n  start_ms: 4", String(repeating: "- ", count: 4000), "a:\n b:\n  c:\n", "\u{FEFF}lines:\n- {text: x}", "lines:\n- text: |\n- text: 'a\\"] {
            check(MusicLyricsParser.track(lyricsfile: junk, lrc: junk, duration: 100) == nil, "junk is survived (\(junk.count) characters)")
        }

        say("\n[L2] LRC")
        let lrc = "\u{FEFF}[ar:Someone]\r\n[offset: +500]\r\n[00:10.50][01:10.500] paper   kites \r\n[00:12.5]\r\n[00:20:25]round and round\r\nno stamp\r\n[00:30.00]<00:30.00>one <00:30.40>two <00:31.00>three<00:31.60>\r\n[00:40.00][Chorus] a < b\r\n[00:41.00]♪\r\n[99:99.00]bad\r\n"
        let r = MusicLyricsParser.lrc(lrc)
        check(r.map(\.start) == [10, 70, 12, 19.75, 29.5, 39.5, 40.5], "stamps: several on a line, 1–3 digits, ':' fractions, [offset:] (+ = sooner), bad ones skipped (\(r.map(\.start)))")
        let lt = MusicLyricsParser.track(r, duration: 100)
        check(lt?.lines.map(\.text) == ["paper kites", "round and round", "one two three", "[Chorus] a < b", "paper kites"], "lines in time order; empty ones and ♪ only end the line before")
        check((lt?.lines[0].end ?? 99) <= 12, "a blank stamp ends the line (\(lt?.lines[0].end ?? -1))")
        let three = (lt?.lines.count ?? 0) > 2 ? lt!.lines[2].words : []
        check(three.map(\.start) == [29.5, 29.9, 30.5] && three.last?.end == 31.1, "<word> tags: starts, and the closing tag as the last word's end")
        check(MusicLyricsParser.track(lyricsfile: nil, lrc: "[00:01.00]<00:01.00>one <00:02.00>two", duration: 9)?.timing == .word, "an enhanced LRC is word-timed")
        check(MusicLyricsParser.track(lyricsfile: nil, lrc: "just words\nno times", duration: 9) == nil, "text without times is no track")

        say("\n[L3] Words from tokens")
        func line(_ text: String, _ tokens: [(String, Double)], end: Double? = nil) -> LyricsTrack.Line? {
            MusicLyricsParser.line(.init(start: tokens[0].1, end: end, text: text, tokens: tokens.map { .init(text: $0.0, start: $0.1) }), next: 60)
        }
        let syl = line("paper balloons", [("pa", 1), ("per ", 1.2), ("bal", 2), ("loons", 2.5)], end: 3)
        check(syl?.words.map(\.text) == ["paper", "balloons"] && syl?.words.map(\.start) == [1, 2] && syl?.words.last?.end == 3, "syllables join into words")
        let phrase = line("paper kites fly", [("paper kites ", 1), ("fly", 2)], end: 3)
        check(phrase?.words.map(\.text) == ["paper", "kites", "fly"] && near(phrase?.words[1].start, 1.5, 0.01), "a phrase is shared out over its words")
        let han = line("纸风筝 飞", [("纸", 1), ("风", 1.3), ("筝", 1.6), ("飞", 2)], end: 3)
        check(han?.words.map(\.text) == ["纸", "风", "筝", "飞"] && han?.words.map(\.start) == [1, 1.3, 1.6, 2], "scripts without spaces are cut where their times are")
        check(line("paper kites", [("paper", 1), ("boats", 2)]) == nil && line("paper kites", [("paper", 2), ("kites", 1)]) == nil, "other words, or times running backwards ⇒ not trusted")
        let tail = line("paper kites", [("paper", 1), ("kites", 2)])
        check((tail?.words.last?.end ?? 99) < 3.2, "a last word without an end isn't stretched to the next line")
        let t = MusicLyricsParser.track(lyricsfile: record(1, "Order")["lyricsfile"] as? String, lrc: nil, duration: 200)
        let flat = t?.flatWords.map(\.word) ?? []
        check(t?.timing == .word && flat.count == 24 && zip(flat, flat.dropFirst()).allSatisfy { $0.start <= $1.start && $0.end <= $1.start + 1e-9 } && flat.allSatisfy { $0.end > $0.start }, "words in order, none overlapping")
    }

    private static func lyricsOverlap() {
        let t = MusicLyricsParser.track([.init(start: 1, text: "paper kites fly", tokens: [.init(text: "paper", start: 1), .init(text: "kites", start: 2), .init(text: "fly", start: 3.5)]),
                                         .init(start: 3, text: "over", tokens: [.init(text: "over", start: 3)])], duration: 9)
        let w = t?.flatWords.map(\.word) ?? []
        check(w.map(\.start) == [1, 2, 3, 3] && w.map(\.end).prefix(3) == [2, 3, 3] && t?.lines[0].end == 3, "a line sung over the next one ends, words and all, where that one starts (\(w.map(\.start)))")
    }

    /// A line of a lyricsfile, times in ms as text (so that they can be nonsense).
    nonisolated private static func yamlLine(_ text: String, at start: String, end: String? = nil, _ words: [(String, String, String?)] = []) -> String {
        "- text: '\(text)'\n  start_ms: \(start)\n" + (end.map { "  end_ms: \($0)\n" } ?? "") + (words.isEmpty ? "" : "  words:\n")
            + words.map { "  - text: '\($0.0) '\n    start_ms: \($0.1)\n" + ($0.2.map { "    end_ms: \($0)\n" } ?? "") }.joined()
    }

    private static func lyricsTimes() {
        say("\n[L3b] Times no song can have")
        func track(_ lines: String..., duration: Double? = 200) -> LyricsTrack? {
            MusicLyricsParser.track(lyricsfile: "lines:\n" + lines.joined(), lrc: nil, duration: duration)
        }
        /// Every time inside the song, and none backwards.
        func sound(_ t: LyricsTrack?, _ length: Double = 200) -> Bool {
            guard let t, !t.lines.isEmpty, t.isSane else { return false }
            return t.lines.allSatisfy { l in l.end <= length && !l.words.isEmpty && l.words.allSatisfy { $0.end <= length } }
        }
        let first = yamlLine("paper kites", at: "1000", [("paper", "1000", "1400"), ("kites", "1500", "2000")])
        for (name, end) in [("a date", "1790000000000"), ("a huge number", "1e300"), ("ten minutes too late", "800000")] {
            let t = track(first, yamlLine("over town", at: "5000", [("over", "5000", "5400"), ("town", "5500", end)]))
            check(sound(t) && t?.timing == .word && t?.lines.last?.words.last?.start == 5.5 && (t?.lines.last?.words.last?.end ?? 99) < 8, "the last word ends at \(name) ⇒ as long as it takes to sing (\(t?.lines.last?.words.last?.end ?? -1))")
            let u = track(first, yamlLine("over town", at: "5000", end: end, [("over", "5000", "5400"), ("town", "5500", nil)]))
            check(sound(u) && (u?.lines.last?.end ?? 99) < 8, "…a line's end is no better")
            let w = track(first, yamlLine("over town", at: "5000", [("over", "5000", nil), ("town", end, nil)]))
            check(sound(w) && w?.lines.last?.words.map(\.text) == ["over", "town"], "…a word that starts there: its line is timed by its length")
        }
        check(sound(track(first, yamlLine("over town", at: "1790000000000"), duration: nil)) && track(first, yamlLine("over town", at: "1790000000000"), duration: nil)?.lines.count == 1, "a line that starts there is left out, with no length to go by either")
        check(track(yamlLine("over town", at: "5000", [("over", "5000", nil), ("town", "5500", "200900")]))?.lines.last?.end == 200.9, "a last word held to the very end stays")

        // Whatever a track says, tidied up it can be drawn.
        let bad: [Double] = [.nan, .infinity, -.infinity, -5, 1.79e9, 1e300, 3, 0]
        var broken = 0, lost = 0
        for a in bad { for b in bad { for c in bad {
            let t = LyricsTrack(lines: [.init(start: 1, end: 2, words: [.init(text: "paper", start: 1, end: 2)]),
                                        .init(start: a, end: b, words: [.init(text: "over", start: 4, end: 4.5), .init(text: "town", start: c, end: a)]),
                                        .init(start: 6, end: c, words: [.init(text: "kites", start: 6, end: b)])], timing: .word, source: nil, otherLength: true).normalized()
            if !t.isSane { broken += 1 }
            if !t.lines.contains(where: { $0.words.contains { $0.text == "paper" } }) || t.otherLength != true { lost += 1 }
        } } }
        check(broken == 0 && lost == 0, "NaN, infinite, negative and reversed times, in any place (\(broken) broken, \(lost) lost)")
        let good = LyricsRecord(record(1, "Order"))?.track
        check(good?.isSane == true && good?.normalized() == good, "a good track isn't touched")
    }

    private static func lyricsSize() {
        say("\n[L3c] Small files that would grow")
        func quick(_ what: String, _ body: () -> Bool) {
            let t = Date()
            let ok = body(), took = Date().timeIntervalSince(t)
            check(ok && took < 5, "\(what) (\(String(format: "%.2f", took)) s)")
        }
        let stamps = String(repeating: "[00:01.00]", count: 10_000)
        quick("10 000 stamps before 10 000 timed words: turned down, not copied out") { MusicLyricsParser.lrc(stamps + String(repeating: "<00:01.00>paper ", count: 10_000)).isEmpty }
        quick("…nor over many rows") { MusicLyricsParser.lrc(String(repeating: String(repeating: "[00:01.00]", count: 100) + String(repeating: "paper ", count: 500) + "\n", count: 400)).isEmpty }
        quick("a row full of “<”") { MusicLyricsParser.lrc("[00:01.00]" + String(repeating: "<", count: 1_000_000)).count == 1 }
        quick("one line of 60 000 timed words") {
            let r = MusicLyricsParser.lrc("[00:01.00]" + String(repeating: "<00:01.00>paper ", count: 60_000))
            return MusicLyricsParser.track(r, duration: 200)?.lines.first?.words.count == 60_000
        }
        quick("100 000 lines aren't a song") { MusicLyricsParser.track(lyricsfile: nil, lrc: String(repeating: "[00:01.00]paper\n", count: 100_000), duration: 200) == nil }
        let chorus = MusicLyricsParser.track(lyricsfile: nil, lrc: (0..<12).map { String(format: "[%02d:10.00]", $0) }.joined() + "<00:10.00>paper <00:10.50>kites", duration: 800)
        check(chorus?.lines.count == 12 && chorus?.timing == .word && chorus?.lines[7].words.last?.start == 430.5, "a chorus stamped twelve times is sung twelve times")
    }

    // MARK: Choice

    private static func lyricsChoice() {
        say("\n[L4] Which record")
        func recs(_ r: [[String: Any]], exact: Int? = nil) -> [LyricsRecord] { r.compactMap { j in LyricsRecord(j, exact: (j["id"] as? Int) == exact) } }
        func best(_ r: [LyricsRecord]) -> LyricsTrack? { MusicLyricsResolver.best(r, album: "Test Album", duration: 200) }
        // As seen live: same length, one album's own line-timed record, word-timed ones that mostly
        // agree with it, and two that are 6 s off.
        let pack = best(recs([record(1, "S", first: 10, words: false), record(2, "S", album: "Rock Now", first: 16.3), record(3, "S", album: "Hits", first: 10.2),
                              record(4, "S", album: "Other", first: 16.3), record(5, "S", album: "More", first: 9.9), record(6, "S", album: "Most", first: 10.3)], exact: 1))
        check(pack?.timing == .word && (9.8...10.35).contains(pack?.lines.first?.start ?? 0), "word times win, from the records that agree on the timing (first line \(pack?.lines.first?.start ?? -1))")
        let outliers = best(recs([record(1, "S", first: 10, words: false), record(2, "S", first: 16.3), record(4, "S", first: 16.3)], exact: 1))
        check(outliers?.timing == .line && outliers?.lines.first?.start == 10, "words at the wrong time lose to the release's own lines")
        check(best(recs([record(7, "S", first: 12)]))?.lines.first?.start == 12, "a single record is used as it is")

        func ok(_ title: String, _ album: String, _ d: Double, _ artist: String = "The Fixtures", for req: MusicLyricsRequest) -> Bool {
            MusicLyricsResolver.matches(LyricsRecord(record(1, title, by: artist, album: album, duration: d))!, req)
        }
        let plain = request("Paper Song")
        check(ok("Paper Song", "Hits", 202, for: plain) && !ok("Paper Song", "Hits", 203, for: plain) && !ok("Paper Song", "Hits", 197, for: plain), "length within 2 s")
        // Titles as Spotify writes them, against a record with the plain one, and searched without the rest.
        for t in ["Paper Song - 2011 Remaster", "Paper Song - Remastered 2011", "Paper Song (feat. Guest)", "Paper Song (with Guest)", "Paper Song - From \"The Film\"",
                  "Paper Song - From The Film / Soundtrack Version", "Paper Song (From \"The Film\")", "Paper Song - Radio Edit", "Paper Song - Single Version", "Paper Song - Mono / Remastered",
                  "Paper Song (feat. Guest) - 2011 Remaster", "Paper Song - Bonus Track", "Paper Song (Deluxe)"] {
            check(ok("Paper Song", "Hits", 200, for: request(t)) && MusicLyricsResolver.searchTitle(t) == "Paper Song", "“\(t)” is Paper Song (searched as “\(MusicLyricsResolver.searchTitle(t))”)")
        }
        check(ok("PAPER SONG (2011 Remaster)", "Hits", 200, for: plain) && ok("Paper Song ft. Guest", "Hits", 200, for: plain), "…and the other way round")
        for t in ["Paper Song (Live)", "Paper Song - Live at the Hall", "Paper Song - Guest Remix", "Paper Song - Acoustic", "Paper Song - Spanish Version", "Paper Song - Sped Up", "Paper Song (Instrumental)", "Paper Song - Demo"] {
            check(!ok(t, "Hits", 200, for: plain) && !ok("Paper Song", "Hits", 200, for: request(t)) && ok(t, "Hits", 200, for: request(t)), "“\(t)” is another version, either way round")
        }
        check(!ok("Paper Song", "Live at the Hall", 200, for: plain) && !ok("Paper Song", "Karaoke Night", 200, for: plain), "live and karaoke albums aren't the song either")
        check(ok("Paper Song (Live)", "Any", 200, for: request("Paper Song - Live at the Hall")) && ok("Live Forever", "Hits", 200, for: request("Live Forever"))
              && ok("Paper - Song", "Hits", 200, for: request("Paper - Song")) && !ok("Paper", "Hits", 200, for: request("Paper - Song")), "…unless that's what plays; a word or a dash in a name is only that")
        check(!ok("Paper Songs", "Hits", 200, for: plain) && !ok("Paper Song", "Hits", 200, "Somebody Else", for: plain), "another title or artist never")
        var several = plain; several.artist = "The Fixtures, Guest, Third"
        check(["The Fixtures", "Guest & The Fixtures", "The Fixtures feat. Guest", "Fixtures", "Third; Guest"].allSatisfy { ok("Paper Song", "Hits", 200, $0, for: several) }
              && !ok("Paper Song", "Hits", 200, "Nobody", for: several), "several artists in one field, in any order or only some")
        check(MusicLyricsResolver.artists("A, B & C feat. D") == ["A", "B", "C", "D"] && MusicLyricsResolver.artists("Lil Nas X") == ["Lil Nas X"], "a field of artists, taken apart")
    }

    // MARK: Requests, cache, 429

    private static func lyricsResolver() {
        say("\n[L5] Requests, cache, 429")
        var n = 0
        func make(_ f: FakeLyricsService, debounce: Double = 0, dir: URL? = nil) -> (MusicLyricsResolver, URL) {
            n += 1
            let d = dir ?? out.appendingPathComponent("lyrics-cache-\(n)", isDirectory: true)
            var c = MusicLyricsResolver.Config()
            c.debounce = debounce; c.transport = f.transport; c.requestsPerMinute = 100
            return (MusicLyricsResolver(cacheDir: d, config: c), d)
        }
        func ask(_ r: MusicLyricsResolver, _ q: MusicLyricsRequest) -> MusicLyricsOutcome? { awaitValue { await r.resolve(q) } }
        func until(_ dir: URL) -> Double? {
            let d = try? Data(contentsOf: dir.appendingPathComponent(MusicLyricsResolver.key(request()) + ".json"))
            return (d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["until"] as? Double
        }

        let full = FakeLyricsService { _, _ in .init(body: record(1, "Paper Song")) }
        let (a, dirA) = make(full)
        check(found(ask(a, request()))?.timing == .word && full.endpoints == ["get"], "get has word times ⇒ one request, no search")
        check(FakeLyricsService.query(full.asked[0]) == ["track_name": "Paper Song", "artist_name": "The Fixtures", "album_name": "Test Album", "duration": "200"]
              && full.asked[0].host == "lrclib.net" && full.asked[0].scheme == "https", "only title, artist, album and length are sent")
        check(found(ask(a, request())) != nil && full.asked.count == 1, "asked again: from the cache")
        let (a2, _) = make(full, dir: dirA)
        check(found(ask(a2, request())) != nil && full.asked.count == 1, "…on disk, after a relaunch too")
        var forced = request(); forced.force = true
        check(found(ask(a2, forced)) != nil && full.asked.count == 2, "by hand: looked up again")

        let both = FakeLyricsService { e, _ in e == "get" ? .init(body: record(1, "Paper Song", words: false))
            : .init(body: [record(1, "Paper Song", words: false), record(2, "Paper Song", album: "Hits", first: 10.1), "junk", ["id": 3]] as [Any]) }
        let (b, _) = make(both)
        var rock = request("Paper Song - 2011 Remaster"); rock.artist = "The Fixtures, Guest + Co"
        check(found(ask(b, rock))?.timing == .word && both.endpoints == ["get", "search"], "get has lines only ⇒ one search, which has the words")
        check(FakeLyricsService.query(both.asked[0])["track_name"] == "Paper Song - 2011 Remaster" && both.asked[0].query?.contains("%2B") == true
              && FakeLyricsService.query(both.asked[1]) == ["track_name": "Paper Song", "artist_name": "The Fixtures"], "get asks for the release as Spotify names it, search for the plain title and first artist")

        let none = FakeLyricsService { e, _ in e == "get" ? notFound() : .init(body: [] as [Any]) }
        let (c, dirC) = make(none)
        check(ask(c, request()) == .missing && none.asked.count == 2, "nothing anywhere ⇒ .missing, two requests")
        check(ask(c, request()) == .missing && none.asked.count == 2, "a miss is remembered")
        check(near(until(dirC), Date().timeIntervalSince1970 + 86_400, 60), "…for a day")
        let file = dirC.appendingPathComponent(MusicLyricsResolver.key(request()) + ".json")
        try? JSONSerialization.data(withJSONObject: ["kind": "missing", "until": Date().timeIntervalSince1970 - 1] as [String: Any]).write(to: file)
        none.set { _, _ in .init(body: record(1, "Paper Song")) }
        check(found(ask(c, request())) != nil && none.asked.count == 3, "then looked for again")

        let inst = FakeLyricsService { _, _ in .init(body: record(1, "Paper Song", instrumental: true)) }
        check(ask(make(inst).0, request()) == .instrumental && inst.asked.count == 1, "an instrumental")
        let text = FakeLyricsService { e, _ in e == "get" ? .init(body: record(1, "Paper Song", timed: false)) : .init(body: [record(1, "Paper Song", timed: false)]) }
        check(ask(make(text).0, request()) == .missing, "words without any times ⇒ .missing")
        func only(_ r: [[String: Any]]) -> LyricsTrack? { found(ask(make(FakeLyricsService { e, _ in e == "get" ? notFound() : .init(body: r) }).0, request())) }
        check(only([record(1, "Paper Song (Live)", duration: 230), record(2, "Paper Song - Guest Remix", duration: 230), record(3, "Paper Songs", duration: 230), record(4, "Paper Song", by: "Nobody", duration: 230)]) == nil,
              "only a live one, a remix, another title or artist ⇒ .missing, whatever their length")
        // Spotify's DJ plays a song cut short, and says the cut one's length.
        let cut = only([record(1, "Paper Song (Live)", duration: 230, first: 3), record(2, "Paper Song", album: "A", duration: 240, first: 18), record(3, "Paper Song", album: "B", duration: 230),
                        record(4, "Paper Song", album: "C", duration: 230, first: 10.2), record(5, "Paper Song", album: "D", duration: 230, first: 9.9, words: false)])
        check(cut?.otherLength == true && cut?.timing == .word && (9.8...10.3).contains(cut?.lines.first?.start ?? 0) && cut?.reach == 30, "only other lengths ⇒ the timing most agree on, marked")
        let near3 = only([record(1, "Paper Song", album: "A", duration: 230, first: 18), record(2, "Paper Song", album: "B", duration: 230, first: 18), record(3, "Paper Song", album: "C", duration: 201)])
        check(near3?.otherLength == nil && near3?.lines.first?.start == 10 && near3?.reach == 1, "one of the right length ⇒ that one, however many others there are")
        check(only([record(1, "Paper Song", duration: 291)]) == nil && only([record(1, "Paper Song", duration: 189)]) == nil && only([record(1, "Paper Song", duration: 285)]) != nil, "…but not any length")

        // Lines only at this length: the words come from another release whose lines are the same.
        let lines = record(1, "Paper Song", words: false)
        let long = only([lines, record(2, "Paper Song", album: "Long", duration: 212)])
        check(long?.timing == .word && long?.otherLength == nil && long?.reach == 1 && long?.lines.map(\.start) == [10, 15, 20, 25, 30, 35]
              && near(long?.lines[1].words[2].start, 16, 0.01), "lines only ⇒ word times from another length with the same lines")
        let late = only([lines, record(2, "Paper Song", album: "Intro", duration: 212, first: 17.5)])
        check(late?.timing == .word && late?.lines.first?.start == 10 && near(late?.lines[1].words[2].start, 16, 0.01), "…moved onto ours when it starts later")
        check(only([lines, record(2, "Paper Song", album: "Other", duration: 212, lines: 3)])?.timing == .line, "…not from one with half the lines")
        var slow = record(2, "Paper Song", album: "Slow", duration: 212)
        slow["lyricsfile"] = "version: '1.0'\nlines:\n" + (0..<6).map { i in
            "- text: 'papersong paper kites number\(i)'\n  start_ms: \(10_000 + i * 6_000)\n  words:\n" + ["papersong ", "paper ", "kites ", "number\(i)"].enumerated()
                .map { "  - text: '\($1)'\n    start_ms: \(10_000 + i * 6_000 + $0 * 500)\n" }.joined() }.joined()
        check(LyricsRecord(slow)?.track?.timing == .word && only([lines, slow])?.timing == .line, "…nor from one sung at another pace")
        check(only([lines, record(2, "Paper Song - Guest Remix", duration: 212)])?.timing == .line, "…nor from another version")
        // Kept by an older build: lines are looked up again, and still used when they can't be.
        let again = FakeLyricsService { e, _ in e == "get" ? notFound() : .init(body: [lines, record(2, "Paper Song", album: "Long", duration: 212)]) }
        let (aged, dirAged) = make(again)
        check(found(ask(aged, request()))?.timing == .word && again.asked.count == 2, "looked up")
        let keptAt = dirAged.appendingPathComponent(MusicLyricsResolver.key(request()) + ".json")
        func plant() {
            guard let t = LyricsRecord(lines)?.track, let e = try? JSONEncoder().encode(t), let o = try? JSONSerialization.jsonObject(with: e) else { return check(false, "an older answer") }
            try? JSONSerialization.data(withJSONObject: ["kind": "lyrics", "until": Date().timeIntervalSince1970 + 9_999, "track": o] as [String: Any]).write(to: keptAt)
        }
        plant()
        check(found(ask(aged, request()))?.timing == .word && again.asked.count == 4, "an older build's line times are looked up again")
        plant(); again.set { _, _ in .init(status: 500) }
        check(found(ask(aged, request()))?.timing == .line, "…and still used while the service can't be asked")

        let busy = FakeLyricsService { _, _ in .init(status: 429, headers: ["Retry-After": "1"]) }
        let (d, _) = make(busy)
        if case .failed(let after?)? = ask(d, request()) { check(near(after, 1, 0.1) && busy.asked.count == 1, "429 ⇒ failed, try after \(after) s, and no second request") } else { check(false, "429 ⇒ failed with a time") }
        if case .failed(let after?)? = ask(d, request("Other Song")) { check(after <= 1 && busy.asked.count == 1, "meanwhile nothing is sent, for any song") } else { check(false, "blocked while the service says so") }
        busy.set { _, _ in .init(body: record(1, "Paper Song")) }
        check(wait(3) { found(ask(d, request())) != nil } && busy.asked.count == 2, "after it, the same song is looked up (a refusal isn't a miss)")
        let date = Date(timeIntervalSince1970: 1_792_567_680)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        check(MusicLyricsResolver.retryAfter(f.string(from: date.addingTimeInterval(30)), now: date) == 30 && MusicLyricsResolver.retryAfter("soon") == nil, "Retry-After as a date")

        let down = FakeLyricsService { _, _ in .init(offline: true) }
        let (e, dirE) = make(down)
        check(ask(e, request()) == .failed(retryAfter: nil) && until(dirE) == nil, "offline ⇒ failed, nothing remembered")
        let half = FakeLyricsService { e, _ in e == "get" ? .init(body: record(1, "Paper Song", words: false)) : .init(status: 500) }
        let (h, dirH) = make(half)
        check(found(ask(h, request()))?.timing == .line && near(until(dirH), Date().timeIntervalSince1970 + 3600, 60), "search failed ⇒ the lines meanwhile, kept an hour only")

        let skip = FakeLyricsService { _, _ in .init(body: record(1, "Paper Song")) }
        let (s, _) = make(skip, debounce: 0.5)
        let gone: Bool? = awaitValue {
            var q = request(); q.since = Date()
            let asked = q
            let task = Task { await s.resolve(asked) }
            try? await Task.sleep(nanoseconds: 100_000_000)
            task.cancel()
            _ = await task.value
            return true
        }
        check(gone == true && skip.asked.isEmpty, "skipped within the wait ⇒ nothing sent")
        var old = request(); old.since = Date().addingTimeInterval(-30)
        let t0 = Date()
        check(found(ask(s, old)) != nil && Date().timeIntervalSince(t0) < 0.4, "a song that's been on for a while isn't made to wait")
    }

    /// Word times from another release are only times: whose words are shown never changes.
    private static func lyricsBorrowedTimes() {
        say("\n[L5b] Another release's times, our words")
        /// Ours by the line; theirs by the word, a longer cut. Lines 5 s apart, words 0.7 s.
        var before: LyricsTrack?
        func borrow(_ ours: [String], _ theirs: [[String]]) -> LyricsTrack? {
            var a = record(1, "Paper Song", words: false), b = record(2, "Paper Song", album: "Long", duration: 212)
            a["syncedLyrics"] = ours.enumerated().map { String(format: "[00:%02d.00]", 10 + $0 * 5) + $1 }.joined(separator: "\n")
            a["lyricsfile"] = NSNull()
            b["lyricsfile"] = "lines:\n" + theirs.enumerated().map { i, ws in
                yamlLine(ws.joined(separator: " "), at: "\(10_000 + i * 5000)", ws.enumerated().map { ($1, "\(10_000 + i * 5000 + $0 * 700)", nil) })
            }.joined()
            guard let x = LyricsRecord(a, exact: true)?.track, let r = LyricsRecord(b), r.track?.timing == .word else { check(false, "fixtures"); return nil }
            before = x
            return MusicLyricsResolver.withWords(x, from: [r])
        }
        let rest = [["silver", "boats", "drift"], ["under", "the", "bridge"], ["nobody", "waves", "back"], ["we", "count", "them", "all"]]
        let ours = ["I know (stay)"] + rest.map { $0.joined(separator: " ") }
        let t = borrow(ours, [["I", "know", "(go)"]] + rest)
        check(t?.timing == .word && t?.lines.map(\.text) == ours, "“(stay)” stays “(stay)” where the other release sings “(go)” (\(t?.lines.first?.text ?? "∅"))")
        check(t?.lines.first != nil && t?.lines.first == before?.lines.first, "…with the times it had")
        check(near(t?.lines[1].words[2].start, 16.4, 0.001) && near(t?.lines[4].words[3].start, 32.1, 0.001), "…and the others get theirs")
        let more = borrow(ours, [["I", "know"]] + rest)
        check(more?.lines.first?.text == ours[0] && more?.timing == .word, "a word the other release hasn't got isn't lost")
        let written = ["Élan, it's PAPER!", "Silver Boats — drift…", "under the bridge?", "Nobody waves, back", "We count them all"]
        let u = borrow(written, [["elan", "its", "paper"]] + rest)
        check(u?.lines.map(\.text) == written && u?.timing == .word, "capitals, accents and punctuation: still ours")
        check(near(u?.lines[0].words[2].start, 11.4, 0.001) && near(u?.lines[1].words.last?.start, 16.4, 0.001), "…at their times")
        let han = borrow(["纸风筝飞"] + ours.dropFirst(), [["纸", "风", "筝", "飞"]] + rest)
        check(han?.lines.first?.words.map(\.text) == ["纸", "风", "筝", "飞"] && near(han?.lines.first?.words[2].start, 11.4, 0.001), "scripts without spaces are cut at the words' times")
        let other = borrow(["a (one)", "b (two)", "c (three)", "d (four)", "we count"], [["a", "(five)"], ["b", "(six)"], ["c", "(seven)"], ["d", "(eight)"], ["we", "count"]])
        check(other?.timing == .line && other?.lines.map(\.text) == ["a (one)", "b (two)", "c (three)", "d (four)", "we count"], "mostly other words: left as it was")

        // What's kept on disk: times that can't be, and words an older build may have swapped.
        let service = FakeLyricsService { _, _ in .init(body: record(1, "Paper Song")) }
        var c = MusicLyricsResolver.Config()
        c.debounce = 0; c.transport = service.transport; c.requestsPerMinute = 100
        let dir = out.appendingPathComponent("lyrics-cache-kept", isDirectory: true)
        let r = MusicLyricsResolver(cacheDir: dir, config: c)
        func ask() -> LyricsTrack? { found(awaitValue { await r.resolve(request()) }) }
        func plant(end: Double, rules: Int?) {
            guard var t = LyricsRecord(record(3, "Kept Song"))?.track else { return check(false, "a track to keep") }
            t.lines[t.lines.count - 1].end = end
            t.lines[t.lines.count - 1].words[3].end = end
            guard let d = try? JSONEncoder().encode(t), let o = try? JSONSerialization.jsonObject(with: d) else { return check(false, "a track to keep") }
            var kept: [String: Any] = ["kind": "lyrics", "until": Date().timeIntervalSince1970 + 9_999, "track": o]
            kept["rules"] = rules
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: kept).write(to: dir.appendingPathComponent(MusicLyricsResolver.key(request()) + ".json"))
        }
        plant(end: 37, rules: 2)
        check(ask()?.lines.first?.text.hasPrefix("keptsong") == true && service.asked.isEmpty, "kept words are used as they are")
        plant(end: 37, rules: nil)
        check(ask()?.lines.first?.text.hasPrefix("keptsong") == true && service.asked.isEmpty, "…from before any were borrowed too")
        plant(end: 37, rules: 1)
        check(ask()?.lines.first?.text.hasPrefix("papersong") == true && service.asked.count == 1, "kept while they could be another release's: looked up again")
        plant(end: 1.79e9, rules: 2)
        check(ask()?.lines.first?.text.hasPrefix("papersong") == true && service.asked.count == 2, "kept with a word that ends in years: looked up again")
        plant(end: 1.79e9, rules: 2); service.set { _, _ in .init(offline: true) }
        let offline = ask()
        check(offline?.lines.first?.text.hasPrefix("keptsong") == true && offline?.isSane == true && (offline?.lines.last?.end ?? 99) < 40, "…and put right when that can't be (\(offline?.lines.last?.end ?? -1))")
    }

    // MARK: music.json

    private static func lyricsOptions(_ service: FakeLyricsService, _ tag: String) -> MusicMonitor.Options {
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).\(tag)."
        var o = MusicMonitor.Options()
        o.appleEvents.dryRun = true
        o.notificationPrefix = prefix
        o.observeWorkspace = false
        o.logging = true
        o.art.networkEnabled = false
        o.cacheDir = out.appendingPathComponent("cache-\(tag)", isDirectory: true)
        o.lyricsCacheDir = out.appendingPathComponent("lyrics-\(tag)", isDirectory: true)
        o.lyrics.transport = service.transport
        o.lyrics.debounce = 0.4
        o.lyrics.requestsPerMinute = 100
        return o
    }

    /// Spotify's payload: the length in ms, the position in s, the track as a URI.
    private static func song(_ name: String, _ state: String = "Playing", at pos: Double = 5, duration: Int = 200_040, uri: String? = nil) -> [String: Any] {
        ["Name": name, "Artist": "The Fixtures", "Album": "Test Album", "Duration": duration, "Playback Position": pos, "Player State": state,
         "Track ID": uri ?? "spotify:track:FIXTURE" + name.filter(\.isLetter)]
    }

    private static var lyricsLayout: MusicSpec {
        var m = MusicSpec(); m.setDisplay(.fullScreen); m.fullLayout = .lyrics
        return m
    }

    private static func lyricsFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: feed.artDir.path)) ?? []).filter { $0.hasPrefix("lyrics-") }
    }

    private static func lyricsPublishing(store: SharedStore) {
        say("\n[L6] What renderers see")
        // Every title gets a track whose first word is the title: whose lyrics they are can be read.
        let service = FakeLyricsService { e, q in
            let t = q["track_name"] ?? ""
            if t.hasPrefix("Silent") { return e == "get" ? notFound() : .init(body: [] as [Any]) }
            return .init(body: record(1, t), delay: 0.15)
        }
        let m = MusicMonitor(options: lyricsOptions(service, "l1"))
        var corner = MusicSpec(); corner.setDisplay(.corner); corner.fullLayout = .lyrics
        check(m.start(store: store, settings: corner), "start (Compact; the Lyrics layout stored but not shown)")
        // Every version of music.json, checked as a renderer would find it.
        var versions: [(title: String, status: LyricsStatus?, words: String?)] = []
        var wrong: [String] = []
        var last: Data?
        func sample() {
            guard let d = try? Data(contentsOf: feed.fileURL), d != last, let s = try? JSONDecoder().decode(MusicState.self, from: d) else { return }
            last = d
            var words: String?
            if let f = s.lyrics {
                let t = (try? Data(contentsOf: feed.artDir.appendingPathComponent(f))).flatMap { try? JSONDecoder().decode(LyricsTrack.self, from: $0) }
                words = t?.lines.first?.words.first?.text
                // Only while it's still the current version: an old one's file may be gone.
                if words == nil, (try? Data(contentsOf: feed.fileURL)) == d { wrong.append("\(s.title ?? "∅"): \(f) isn't there") }
                if let words, words != (s.title ?? "").lowercased().filter(\.isLetter) { wrong.append("\(s.title ?? "∅") shows \(words)") }
            }
            versions.append((s.title ?? "", s.lyricsStatus, words))
        }
        func until(_ t: TimeInterval, _ cond: () -> Bool) -> Bool { wait(t) { sample(); return cond() } }

        spotify(song("Alpha"))
        check(until(3) { current?.title == "Alpha" } && current?.lyricsStatus == nil && m.lyricsTrack == nil, "not the Lyrics layout ⇒ no status")
        pump(0.6)
        check(service.asked.isEmpty && !m.holdsOffAppNap, "…and nothing looked up")
        let t0 = Date()
        m.apply(settings: lyricsLayout)
        check(m.state.lyricsStatus == .searching, "switched to Lyrics while a song plays: .searching at once")
        check(until(2) { current?.lyricsStatus == .word } && Date().timeIntervalSince(t0) < 0.4, "…and its lyrics without the new-song wait (\(String(format: "%.2f", Date().timeIntervalSince(t0))) s)")
        check(m.lyricsTrack?.lines.first?.words.first?.text == "alpha" && feed.lyrics == m.lyricsTrack, "lyricsTrack is what MusicFeed reads")
        check(m.holdsOffAppNap, "App Nap is held off while they follow the song (a locked screen would bring it on)")

        // …and all the way to the screen, from the files: every style, on a screensaver's overlay.
        let files = feed.snapshot
        if files.state != nil {
            for style in LyricsStyle.allCases {
                var spec = lyricsLayout; spec.lyrics = LyricsSpec(style: style)
                let p = MusicPresentation.resolve(settings: spec, music: files, preset: nil)
                let overlay = MusicOverlayLayer()
                overlay.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
                overlay.contentsScale = 1
                overlay.update(mode: p.overlay, music: files, settings: spec, animated: false)
                func picture(_ t: Double) -> Data? {
                    let s = files.state!
                    // Laid out first: a layout pass while it's drawn would move the song on by the time gone since.
                    overlay.layoutIfNeeded()
                    overlay.lyricsFrame(now: Date(timeIntervalSince1970: (s.positionAt ?? 0) + t - (s.position ?? 0) - (s.lyricsOffset ?? 0)))
                    guard let c = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 2560,
                                            space: MusicArtImage.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                    c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
                    overlay.render(in: c)
                    return c.data.map { Data(bytes: $0, count: 2560 * 400) }
                }
                let line = files.lyrics?.lines.first, start = line?.start ?? 0, end = line?.end ?? 1
                // Both while the line is sung: the title's fade must not pass for the words.
                let early = picture(start + 0.1 * (end - start)), late = picture(start + 0.9 * (end - start))
                let again = picture(start + 0.1 * (end - start))
                func off(_ a: Data?, _ b: Data?) -> Int { zip(a ?? Data(), b ?? Data()).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 24 ? 1 : 0) } }
                let moved = off(early, late), jitter = off(early, again)
                check(p.overlay == .lyrics && overlay.wantsFrames && early != nil && moved > 3000 && jitter * 4 < moved,
                      "\(style.label): from the files to a moving picture (\(moved) bytes change over a line, \(jitter) on drawing a moment again)")
            }
        } else { check(false, "the feed has a snapshot") }

        m.setLyricsOffset(0.35)
        check(until(2) { current?.lyricsOffset == 0.35 } && current?.lyrics != nil, "setLyricsOffset reaches music.json")
        m.setLyricsOffset(7); check(m.state.lyricsOffset == 1, "clamped to 1 s")
        m.setLyricsOffset(-7); check(m.state.lyricsOffset == -1, "…and −1 s")
        m.setLyricsOffset(.nan); check(m.state.lyricsOffset == -1, "not a number: ignored")
        m.apply(settings: corner)
        check(m.state.lyrics == nil && m.state.lyricsStatus == nil && m.state.lyricsOffset == nil && m.lyricsTrack == nil && m.state.title == "Alpha", "another layout ⇒ the lyrics fields go, the song stays")
        m.apply(settings: lyricsLayout)
        let asked0 = service.asked.count
        check(until(2) { current?.lyricsStatus == .word } && service.asked.count == asked0 && m.state.lyricsOffset == nil, "back: from the cache")
        m.setLyricsOffset(0.5)

        versions = []
        spotify(song("Beta", at: 0))
        check(until(3) { current?.title == "Beta" && current?.lyricsStatus == .word }, "next song: its own lyrics")
        check(versions.contains { $0.title == "Beta" && $0.status == .searching && $0.words == nil }, "…after a version that says .searching")
        check(m.state.lyricsOffset == nil, "…and the offset is back to 0")

        // A burst of skips, sampled throughout.
        versions = []
        let asked1 = service.asked.count
        for n in ["Gamma", "Delta", "Epsilon", "Zeta", "Eta"] { spotify(song(n, at: 0)); _ = until(0.12) { false } }
        check(until(3) { current?.title == "Eta" && current?.lyricsStatus == .word }, "a burst of five skips lands with its lyrics")
        check(service.asked.count == asked1 + 1 && FakeLyricsService.query(service.asked.last!)["track_name"] == "Eta", "…for one request, about the song that stayed (\(service.asked.count - asked1))")
        for n in ["Alpha", "Beta", "Eta", "Alpha", "Eta"] { spotify(song(n, at: 0)); _ = until(0.15) { false } }   // all cached
        check(until(3) { current?.title == "Eta" && current?.lyricsStatus == .word }, "back and forth between known songs")
        check(versions.count > 5 && wrong.isEmpty, "no version ever named another song's lyrics, or a file that wasn't there (\(versions.count) versions)\(wrong.isEmpty ? "" : " — " + wrong.joined(separator: "; "))")
        m.flushWrites()
        check((1...2).contains(lyricsFiles().count), "old lyrics files are pruned (\(lyricsFiles().count) left)")

        let asked2 = service.asked.count
        spotify(song("Long Talk", duration: 3_600_000, uri: "spotify:episode:FIXTURE"))
        check(until(2) { current?.title == "Long Talk" } && current?.lyricsStatus == .missing && current?.lyrics == nil, "a podcast ⇒ .missing")
        music(["Name": "Night Radio", "Artist": "Live", "Player State": "Playing", "PersistentID": NSNumber(value: Int64(771))])
        check(until(2) { current?.title == "Night Radio" } && current?.lyricsStatus == .missing, "a stream ⇒ .missing")
        pump(0.6)
        check(service.asked.count == asked2, "…without asking anyone")
        music(["Player State": "Stopped"])

        spotify(song("Silent Song"))
        check(until(3) { current?.title == "Silent Song" && current?.lyricsStatus == .missing }, "no lyrics ⇒ .missing")
        service.set { _, q in .init(body: record(1, q["track_name"] ?? "")) }
        m.retryLyrics()
        check(m.state.lyricsStatus == .searching && until(2) { current?.lyricsStatus == .word }, "retryLyrics() looks again, past the remembered miss")
        m.stop()
        check(current?.hasTrack == false && current?.lyrics == nil && m.lyricsTrack == nil && lyricsFiles().isEmpty && !m.holdsOffAppNap, "stop ⇒ nothing left")
    }

    private static func lyricsOffline(store: SharedStore) {
        say("\n[L7] Offline; nothing held up; who needs lyrics")
        let net = FakeLyricsService { _, _ in .init(offline: true) }
        func online(delay: Double = 0) { net.set { _, q in .init(body: record(1, q["track_name"] ?? ""), delay: delay) } }
        var o = lyricsOptions(net, "l2")
        o.lyricsRetryDelays = [0.4]
        let w = MusicMonitor(options: o)
        check(w.start(store: store, settings: lyricsLayout), "start")
        spotify(song("Alpha"))
        check(wait(3) { current?.lyricsStatus == .offline }, "offline ⇒ .offline")
        check(wait(2) { net.asked.count == 2 && w.state.lyricsStatus == .offline }, "retried by itself")
        online()
        spotify(song("Alpha", "Paused"))
        check(wait(2) { current?.isPlaying == false } && current?.lyricsStatus == .offline, "paused: still .offline")
        spotify(song("Alpha"))
        check(wait(2) { current?.lyricsStatus == .word }, "resumed: looked up again, though it had given up retrying")
        online(delay: 3)
        let t1 = Date()
        spotify(song("Slow Song", at: 0))
        check(wait(2) { current?.title == "Slow Song" } && Date().timeIntervalSince(t1) < 1, "a slow lookup doesn't hold the song back (\(String(format: "%.2f", Date().timeIntervalSince(t1))) s)")
        w.stop()

        // One display set to Full Screen, the shared setting Off.
        var lib = Library()
        var shared = MusicSpec(); shared.setDisplay(.off); shared.fullLayout = .lyrics
        lib.music = shared
        var own = DisplayOverrides(); own.music = .fullScreen
        lib.displaySetups = [DisplaySetup(displays: ["A", "B"], mode: .custom)]
        lib.knownDisplays = [KnownDisplay(key: "A", name: "A", own: own), KnownDisplay(key: "B", name: "B")]
        let specs = lib.musicDisplaySpecs(connected: ["A", "B"])
        check(specs.contains(where: \.needsLyrics) && !shared.needsLyrics, "a display with its own Full Screen is seen (\(specs.count) spec(s))")
        check(lib.musicDisplaySpecs(connected: ["B"]).isEmpty, "…not when it isn't connected")
        online()
        let p = MusicMonitor(options: lyricsOptions(net, "l3"))
        check(!p.start(store: store, settings: shared), "shared Off alone: not watching")
        p.displaySpecs = specs
        p.apply(settings: shared)
        check(p.isMonitoring && p.needsLyrics, "with that display: watching, with lyrics")
        spotify(song("Kappa"))
        check(wait(3) { current?.title == "Kappa" && current?.lyricsStatus == .word }, "…and they're looked up")
        p.displaySpecs = []
        p.apply(settings: shared)
        check(!p.isMonitoring, "display back to the shared settings ⇒ stopped")
        // The app's own windows (lock screen / while unlocked), Show music Off.
        for set in [{ (l: inout LyricsSpec) in l.onLockScreen = true }, { $0.whileUnlocked = true }] {
            var windows = shared, l = LyricsSpec()
            set(&l)
            windows.lyrics = l
            p.apply(settings: windows)
            check(p.isMonitoring && p.needsLyrics, "lyrics windows with Show music Off: watching, with lyrics")
            spotify(song("Kappa"))
            check(wait(3) { current?.title == "Kappa" && current?.lyricsStatus == .word }, "…and they're found")
            p.apply(settings: shared)
            check(!p.isMonitoring && p.lyricsTrack == nil, "…until they're off")
        }
    }

    // MARK: Position

    private static func lyricsAsMusic() {
        say("\n[L9] Lyrics as a choice of its own, and what's behind the words")
        var m = MusicSpec()
        check(m.show == .corner && MusicSpec.Show.allCases.map(\.label) == ["Off", "Compact", "Full Screen", "Lyrics"], "Off, Compact, Full Screen, Lyrics; Compact to begin with")
        m.setShow(.lyrics)
        check(m.show == .lyrics && m.displayMode == .fullScreen && m.layout == .lyrics && m.needsLyrics, "Lyrics: stored as Full Screen's layout")
        m.setShow(.fullScreen)
        check(m.show == .fullScreen && m.layout == .album && !m.needsLyrics, "Full Screen from Lyrics: Album, and no lookups")
        m.fullLayout = .stage; m.setShow(.corner); m.setShow(.fullScreen)
        check(m.layout == .stage, "…its own layout kept through Compact")

        func drawing(_ color: CGFloat) -> CGImage {
            let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(srgbRed: color, green: color, blue: color, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            return c.makeImage()!
        }
        check(LyricsGround.darkening(drawing(1)) > LyricsGround.darkening(drawing(0)) + 0.2, "a bright cover is darkened more")
        var st = MusicState(); st.title = "Alpha"; st.trackID = "ground"; st.isPlaying = true; st.duration = 200; st.position = 0
        st.positionAt = Date().timeIntervalSince1970; st.updatedAt = st.positionAt; st.lyricsStatus = .word
        let line = LyricsTrack(lines: [.init(start: 100, end: 102, words: [.init(text: "paper", start: 100, end: 102)])], timing: .word, source: nil)
        let snap = MusicSnapshot(state: st, artwork: drawing(1), lyrics: line, revision: 1)
        func corner(_ b: LyricsSpec.Backdrop, _ style: LyricsStyle = .stack) -> Int {
            var m = MusicSpec(); m.setShow(.lyrics); m.lyrics = LyricsSpec(style: style, backdrop: b)
            let p = MusicPresentation.resolve(settings: m, music: snap, preset: nil)
            check(p.overlay == .lyrics && (b == .cover ? p.backdrop == .black : true), "\(b.label): \(p.backdrop)")
            let o = MusicOverlayLayer(); o.frame = CGRect(x: 0, y: 0, width: 160, height: 100); o.contentsScale = 1
            o.update(mode: p.overlay, music: snap, settings: m, animated: false)
            let c = CGContext(data: nil, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 640, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
            o.render(in: c)
            return Int(c.data!.load(fromByteOffset: 4 * 640 + 4 * 4, as: UInt8.self))
        }
        let cover = corner(.cover), black = corner(.black)
        check((60...130).contains(cover) && black == 0, "Album Cover fills the screen behind the words, darkened (\(cover)/255); Black is black (\(black))")
        check(corner(.cover, .terminal) > 0, "…behind every style that isn't the cover itself")
    }

    private static func lyricsPosition(store: SharedStore) {
        say("\n[L8] Spotify's position within 0.1 s")
        let service = FakeLyricsService { _, q in .init(body: record(1, q["track_name"] ?? "")) }
        var o = lyricsOptions(service, "l4")
        o.pidOverride = [.spotify: getpid()]          // dry-run: never addressed
        o.lyricsSettleDelays = [0.15, 0.3]
        o.lyricsClockInterval = 0.5
        let m = MusicMonitor(options: o)
        check(m.start(store: store, settings: MusicSpec()), "start (Compact)")
        check(wait(3) { m.spotify.automation == .allowed }, "Automation allowed (dry-run)")
        func elapsed() -> Double { m.state.elapsed() }
        /// How far the shown position is from a player that was at `pos` at `t`.
        func off(_ pos: Double, _ t: Date) -> Double { abs(elapsed() - (pos + Date().timeIntervalSince(t))) }
        var t = Date()
        spotify(song("Alpha", at: 30))
        check(wait(3) { m.state.title == "Alpha" } && m.state.duration == 200.04 && m.state.trackID == "spotify:track:FIXTUREAlpha", "a song at 30 s (length from ms, the URI as its id)")
        check(off(30, t) < 0.1, "a notification's position is \(String(format: "%.0f", off(30, t) * 1000)) ms off when shown")
        func read(_ error: Double, late: Double = 0, trip: Double = 0.004) {
            let now = Date().timeIntervalSince1970
            let truth = m.state.elapsed(at: Date(timeIntervalSince1970: now - late)) + error
            m.positionRead((.playing, truth), errorCode: 0, source: .spotify, measuredAt: now - late, roundTrip: trip)
        }
        pump(0.1)
        var before = (m.state.position, m.state.positionAt)
        read(0.9)
        check(m.state.position == before.0 && m.state.positionAt == before.1, "without lyrics a read 0.9 s off changes nothing (as ever)")
        let ticks = m.lyricsClockTicks
        m.apply(settings: lyricsLayout)
        check(wait(3) { m.state.lyricsStatus == .word }, "lyrics on")
        var e = elapsed()
        t = Date()
        read(0.9)
        check(off(e + 0.9, t) < 0.01, "now the same read is applied")
        before = (m.state.position, m.state.positionAt)
        read(0.05)
        check(m.state.position == before.0 && m.state.positionAt == before.1, "0.05 s off: not worth a write")
        read(0.12, trip: 0.5)
        check(m.state.position == before.0, "0.12 s off in an answer that took 0.5 s: within its own error")
        // Nothing has changed for longer than the answer is late.
        _ = wait(2) { Date().timeIntervalSince1970 - (m.state.positionAt ?? 0) > 0.4 }
        e = elapsed(); t = Date()
        read(0.2, late: 0.3)
        check(off(e + 0.2, t) < 0.01, "an answer handled 0.3 s late is dated when it was true")
        let a0 = m.appleEvents.attempts(.spotify)
        check(wait(3) { m.lyricsClockTicks >= ticks + 2 && m.appleEvents.attempts(.spotify) >= a0 + 2 }, "re-read regularly while playing")

        // A seek: Spotify reports it as Playing at another position.
        t = Date()
        spotify(song("Alpha", at: 120))
        check(wait(2) { elapsed() > 119 } && off(120, t) < 0.1, "a seek forward")
        check(!m.positionRead((.playing, 40), errorCode: 0, source: .spotify, measuredAt: t.timeIntervalSince1970 - 0.01, roundTrip: 0.004) && elapsed() > 119, "…a read from before it doesn't undo it")
        let a2 = m.appleEvents.attempts(.spotify)
        check(wait(2) { m.appleEvents.attempts(.spotify) >= a2 + 2 }, "…and it's read again once the player has settled")
        pump(0.3)
        t = Date()
        let shown = elapsed()
        spotify(song("Alpha", at: shown - 0.6))
        check(wait(2) { elapsed() < shown + Date().timeIntervalSince(t) - 0.4 } && off(shown - 0.6, t) < 0.1, "a nudge of 0.6 s back counts too")

        spotify(song("Alpha", "Paused", at: 40))
        check(wait(2) { m.state.isPlaying == false } && m.state.position == 40 && !m.holdsOffAppNap, "paused, where Spotify says")
        pump(0.4)                                     // the settling reads planned before are over
        let a1 = m.appleEvents.attempts(.spotify), k1 = m.lyricsClockTicks
        pump(0.8)
        check(m.lyricsClockTicks == k1 && m.appleEvents.attempts(.spotify) == a1 && elapsed() == 40, "nothing is read while paused")
        t = Date()
        spotify(song("Alpha", at: 40))
        check(wait(2) { m.state.isPlaying == true } && off(40, t) < 0.1, "resumed from there")
        check(wait(2) { m.appleEvents.attempts(.spotify) >= a1 + 2 }, "…and read again once the player has settled")
        let stale = Date().timeIntervalSince1970 - 0.01
        t = Date()
        spotify(song("Beta", at: 0))
        check(wait(2) { m.state.title == "Beta" }, "the next song")
        check(!m.positionRead((.playing, 199), errorCode: 0, source: .spotify, measuredAt: stale, roundTrip: 0.004) && off(0, t) < 1.5 && elapsed() < 3, "a read from before the change (199 s) isn't taken for the new song's")
        m.stop()
        check(m.appleEvents.permissionRequests(.spotify) == 0, "never asked for permission")
    }

    // MARK: Players

    /// What Apple Events would have read (the events are a dry run: nothing is ever sent).
    private static func snapshot(_ source: MusicSource, _ state: MusicPlayState, _ name: String? = nil, artist: String = "The Fixtures", id: String? = nil, duration: Double? = 200) -> MusicReport {
        var r = MusicReport(source: source, origin: .appleEvents)
        r.state = state
        guard let name else { return r }
        r.hasTrackFields = true
        r.title = name; r.artist = artist; r.album = "Test Album"; r.duration = duration; r.position = 5
        r.trackID = id ?? "spotify:track:FIXTURE" + name.filter(\.isLetter)
        return r
    }

    private static func playerOptions(_ tag: String) -> MusicMonitor.Options {
        var o = lyricsOptions(FakeLyricsService { _, _ in .init(offline: true) }, tag)
        o.pidOverride = [.spotify: getpid(), .music: getpid()]          // dry-run: never addressed
        return o
    }

    private static func playerReads(store: SharedStore) {
        say("\n[L10] What Apple Events read, and when")
        var o = playerOptions("p1")
        o.blankRetryDelays = [0.3, 0.5]
        let m = MusicMonitor(options: o)
        check(m.start(store: store, settings: MusicSpec()) && wait(3) { m.spotify.automation == .allowed && m.music.automation == .allowed }, "start, Automation allowed (dry-run)")
        pump(0.2)
        func now() -> Double { Date().timeIntervalSince1970 }
        /// (What it changes shows once its cover has been looked for.)
        func read(_ r: MusicReport, from t: Double) { m.snapshotRead(r, errorCode: 0, source: r.source, reason: "test", startedAt: t); if r.hasTrackFields || r.state == .stopped { pump(0.2) } }

        // No song named: not asked again there and then, only later, and not for ever.
        var a = m.appleEvents.attempts(.spotify)
        read(snapshot(.spotify, .paused), from: now())
        pump(0.15)
        check(m.appleEvents.attempts(.spotify) == a, "paused, on nothing it names: not asked again at once")
        check(wait(1) { m.appleEvents.attempts(.spotify) == a + 1 }, "…but in a while")
        read(snapshot(.spotify, .paused), from: now()); read(snapshot(.spotify, .paused), from: now())
        pump(0.3)
        check(m.appleEvents.attempts(.spotify) == a + 1 && wait(1) { m.appleEvents.attempts(.spotify) == a + 2 }, "…later still the next time")
        read(snapshot(.spotify, .paused), from: now())
        pump(0.8)
        check(m.appleEvents.attempts(.spotify) == a + 2, "…and then left alone")
        a = m.appleEvents.attempts(.spotify)
        spotify(["Player State": "Paused"])
        check(wait(1) { m.appleEvents.attempts(.spotify) > a }, "until it says something itself: asked at once")
        read(snapshot(.spotify, .paused, "Alpha"), from: now())
        check(m.state.title == "Alpha", "a song it names is taken")

        // A read that began before the last change is about what was.
        var t = now()
        pump(0.02)
        spotify(song("Beta", at: 0))
        check(wait(2) { m.state.title == "Beta" }, "the next song")
        read(snapshot(.spotify, .playing, "Alpha"), from: t)
        check(m.state.title == "Beta", "a read from before it doesn't bring the last one back")
        read(snapshot(.spotify, .stopped), from: t)
        check(m.state.title == "Beta" && m.state.isPlaying == true, "…nor clear it")
        t = now()
        pump(0.02)
        spotify(["Player State": "Stopped"])
        check(wait(2) { !m.state.hasTrack }, "stopped")
        read(snapshot(.spotify, .playing, "Beta"), from: t)
        check(!m.state.hasTrack, "…and a read from before that doesn't start it again")
        read(snapshot(.spotify, .playing, "Gamma"), from: now())
        check(m.state.title == "Gamma", "a new one does")
        t = now()
        pump(0.02)
        m.playerQuit(.spotify)
        read(snapshot(.spotify, .playing, "Gamma"), from: t)
        check(!m.state.hasTrack, "nor one from a player that has quit since")
        m.stop()
    }

    private static func playerStream(store: SharedStore) {
        say("\n[L11] Internet radio: one ID, song after song")
        let m = MusicMonitor(options: playerOptions("p2"))
        check(m.start(store: store, settings: MusicSpec()), "start")
        func station(_ name: String, _ artist: String? = "Someone", _ state: String = "Playing", length: Int? = nil) {
            var i: [String: Any] = ["Name": name, "Player State": state, "PersistentID": NSNumber(value: Int64(9001))]
            i["Artist"] = artist; i["Total Time"] = length
            music(i)
        }
        station("Night Radio", nil)
        check(wait(2) { m.state.title == "Night Radio" }, "a station")
        station("Night Radio", "Someone")
        check(wait(2) { m.state.artist == "Someone" }, "its artist comes later")
        let since = m.state.positionAt
        pump(0.1)
        station("Night Radio ", " Someone")
        pump(0.3)
        check(m.state.title == "Night Radio" && m.state.positionAt == since, "the same again: nothing changes")
        station("Second Kite", "Another")
        check(wait(2) { m.state.title == "Second Kite" && m.state.artist == "Another" }, "its next song shows, under the same ID (\(m.state.title ?? "∅"))")
        station("Third Kite", "Another")
        check(wait(2) { m.state.title == "Third Kite" && current?.title == "Third Kite" }, "…and the one after")
        let id = m.state.trackID ?? ""
        m.snapshotRead(snapshot(.music, .playing, "Station Name", id: id, duration: nil), errorCode: 0, source: .music, reason: "test")
        check(m.state.title == "Third Kite", "the station's name, read by Apple Events, isn't a song")
        station("Third Kite", "Another", length: 200_000)
        check(wait(2) { m.state.duration == 200 } && m.state.title == "Third Kite", "a length that comes late is the same song's")
        station("Third Kite (Deluxe)", "Another", length: 200_000)
        pump(0.3)
        check(m.state.title == "Third Kite", "a song with a length and the same ID is the same song, as ever")
        m.stop()
        func key(_ title: String, stream: Bool) -> String {
            var r = MusicArtRequest(source: .music, trackKey: "k")
            r.trackID = "music:1"; r.title = title; r.isStream = stream
            return MusicArtworkResolver.primaryKey(r)
        }
        check(key("A", stream: true) != key("B", stream: true) && key("A", stream: false) == "music:1", "covers are kept by song on a stream, by ID as ever otherwise")
    }

    private static func playerShown(store: SharedStore) {
        say("\n[L12] The controls are for the song on show")
        var o = playerOptions("p3")
        o.art.networkEnabled = true; o.art.simulateOffline = true       // a cover lookup that takes a while and finds nothing
        o.art.debounce = 5
        o.artWait = 1.5; o.artWaitCap = 1.5
        let m = MusicMonitor(options: o)
        check(m.start(store: store, settings: MusicSpec()) && wait(3) { m.spotify.automation == .allowed && m.music.automation == .allowed }, "start")
        spotify(song("Alpha", "Paused", at: 40))
        check(wait(3) { m.state.title == "Alpha" }, "Spotify, paused, is on show")
        func other() { music(["Name": "Beta", "Artist": "The Fixtures", "Album": "Other", "Total Time": 180_000, "Player State": "Playing", "PersistentID": NSNumber(value: Int64(41))]) }
        other()
        check(wait(1) { m.music.isPlaying } && m.state.title == "Alpha" && m.activeSource == .music, "Music starts another; Alpha is on show while its cover is looked for")
        check(m.playPause() && m.spotify.isPlaying && m.music.isPlaying, "Play is for Alpha, not for what comes next")
        check(m.isControlPending && m.state.title == "Alpha" && m.state.isPlaying == true, "…and it plays, on show")
        m.stop()
    }
}
