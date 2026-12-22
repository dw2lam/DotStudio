//  MusicLyricsParser.swift — timed lyrics text → LyricsTrack. Two formats, both read tolerantly
//  (they're made by people and many tools): LRCLIB's `lyricsfile` (a small YAML subset: lines,
//  each with its words' times) and LRC (line stamps, optionally <word> stamps). Nothing here
//  fails hard: what can't be read is skipped, and a line whose words can't be trusted gets
//  estimated ones.

import Foundation

enum MusicLyricsParser {
    /// Anything bigger isn't one song's lyrics.
    static let maxBytes = 2_000_000
    static let maxLines = 5000
    /// A song's words may end this much after the length its record gives, seconds.
    static let outro = 60.0

    struct Token: Equatable {
        var text: String
        var start: Double
        var end: Double?
    }

    /// One line as the source has it. Empty text = the previous line ends here.
    struct RawLine: Equatable {
        var start: Double
        var end: Double?
        var text: String
        var tokens: [Token] = []
    }

    // MARK: - Track

    static func track(lyricsfile: String?, lrc: String?, duration: Double?, source: String? = nil) -> LyricsTrack? {
        if let y = lyricsfile, let t = track(Self.lyricsfile(y), duration: duration, source: source) { return t }
        if let l = lrc, let t = track(Self.lrc(l), duration: duration, source: source) { return t }
        return nil
    }

    static func track(_ raw: [RawLine], duration: Double?, source: String? = nil) -> LyricsTrack? {
        guard raw.count <= maxLines else { return nil }
        let all = raw.enumerated().filter { $0.element.start.isFinite && $0.element.start >= 0 }
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        let limit = min(duration.flatMap { $0 > 0 ? $0 + outro : nil } ?? .infinity, LyricsTrack.latest)
        // Where the line after each one starts (two texts may share a stamp).
        var nexts = [Double?](repeating: nil, count: all.count)
        for i in all.indices.dropLast().reversed() { nexts[i] = all[i + 1].start > all[i].start ? all[i + 1].start : nexts[i + 1] }
        var lines: [LyricsTrack.Line] = []
        var real = 0
        for (i, given) in all.enumerated() {
            // "♪" and the like mark a break, as an empty line does.
            guard given.text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if let d = duration, d > 0, given.start > d + 2 { continue }
            guard given.start <= limit else { continue }
            let l = plausible(given, limit: limit), next = nexts[i]
            let stop = min(next ?? .infinity, l.end.map { $0 > l.start ? $0 : .infinity } ?? .infinity)
            if let timed = line(l, next: next) {
                real += 1
                lines.append(timed)
            } else {
                // Two texts on one stamp (a translation under the original): the first is sung.
                if let last = lines.last, last.start == l.start { continue }
                let until = stop.isFinite ? stop : max(duration ?? 0, l.start + 6)
                lines.append(LyricsTrack.estimatingWords(l.text, start: l.start, next: until))
            }
        }
        guard !lines.isEmpty else { return nil }
        var t = LyricsTrack(lines: lines, timing: real * 2 >= lines.count ? .word : .line, source: source).normalized()
        func ms(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
        for i in t.lines.indices {
            t.lines[i].start = ms(t.lines[i].start); t.lines[i].end = ms(t.lines[i].end)
            for j in t.lines[i].words.indices {
                t.lines[i].words[j].start = ms(t.lines[i].words[j].start)
                t.lines[i].words[j].end = ms(t.lines[i].words[j].end)
            }
        }
        return t
    }

    /// The line without times the song can't have (a file with years in it): an end that isn't one
    /// is left for what comes next to say, and words starting past the song get estimated times.
    private static func plausible(_ line: RawLine, limit: Double) -> RawLine {
        var l = line
        func end(_ t: Double?) -> Double? { t.flatMap { $0 <= limit ? $0 : nil } }
        l.end = end(l.end)
        if l.tokens.contains(where: { $0.start > limit }) { l.tokens = [] }
        for i in l.tokens.indices { l.tokens[i].end = end(l.tokens[i].end) }
        return l
    }

    // MARK: - One line's words

    /// The line's words with the times of its tokens, or nil when the tokens don't spell out the
    /// line's text in order (some missing, others' words, times running backwards). Tokens may be
    /// words, syllables or phrases: both sides are compared letter by letter, and a word starts
    /// and ends where its letters do.
    static func line(_ l: RawLine, next: Double?) -> LyricsTrack.Line? {
        guard !l.tokens.isEmpty else { return nil }
        var tokens: [(range: Range<Int>, start: Double, end: Double)] = []
        var spoken: [String] = []
        var owner: [Int] = []                                  // each letter's token
        let written = l.tokens.map { (letters: $0.text.compactMap(letter), start: $0.start, end: $0.end) }.filter { !$0.letters.isEmpty }
        for (i, t) in written.enumerated() {
            let letters = t.letters
            guard t.start.isFinite, t.start >= 0, t.start >= (tokens.last?.start ?? 0) else { return nil }
            let after = i + 1 < written.count ? written[i + 1].start : nil
            var end = t.end.flatMap { $0 > t.start ? $0 : nil } ?? after ?? l.end ?? .infinity
            // Nothing says when the last word ends: as long as it takes to sing, up to the next line.
            if !(end > t.start) || end == .infinity {
                end = min(t.start + Double(letters.count) * 0.085 + 0.35, max(next ?? .infinity, t.start + 0.12))
            }
            tokens.append((spoken.count..<(spoken.count + letters.count), t.start, end))
            spoken += letters
            owner += repeatElement(i, count: letters.count)
        }
        guard !tokens.isEmpty else { return nil }

        func time(_ p: Int, ending: Bool) -> Double {
            let at = ending ? p - 1 : p
            let t = tokens[owner.indices.contains(at) ? owner[at] : tokens.count - 1]
            return t.start + (t.end - t.start) * Double(p - t.range.lowerBound) / Double(t.range.count)
        }
        let starts = Set(tokens.map(\.range.lowerBound))
        var words: [LyricsTrack.Word] = []
        var p = 0
        for part in l.text.split(whereSeparator: \.isWhitespace) {
            let from = p
            // Where this word is cut: between tokens, in scripts written without spaces.
            var pieces: [(text: String, from: Int)] = [("", p)]
            var before: Character?
            for ch in part {
                if let a = letter(ch) {
                    guard p < spoken.count, spoken[p] == a else { return nil }
                    if p > from, starts.contains(p), unspaced(ch) || before.map(unspaced) == true { pieces.append(("", p)) }
                    p += 1
                    before = ch
                }
                pieces[pieces.count - 1].text.append(ch)
            }
            for (i, piece) in pieces.enumerated() {
                let to = i + 1 < pieces.count ? pieces[i + 1].from : p
                if to > piece.from {
                    words.append(.init(text: piece.text, start: time(piece.from, ending: false), end: time(to, ending: true)))
                } else {                                       // a lone dash: lit with the word before
                    let at = words.last?.end ?? min(l.start, tokens[0].start)
                    words.append(.init(text: piece.text, start: at, end: at))
                }
            }
        }
        guard p == spoken.count, !words.isEmpty else { return nil }
        return .init(start: min(l.start, words[0].start), end: max(l.end ?? 0, words[words.count - 1].end), words: words)
    }

    /// A character as it's compared (case and accents aside), nil for punctuation and spaces.
    private static func letter(_ c: Character) -> String? {
        guard c.isLetter || c.isNumber else { return nil }
        return String(c).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Scripts that don't put spaces between words (Han, kana, Thai, Lao, Khmer, Burmese).
    private static func unspaced(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0x0E00...0x0EFF).contains(v) || (0x1780...0x17FF).contains(v) || (0x1000...0x109F).contains(v)
            || (0x20000...0x3FFFF).contains(v)
    }

    // MARK: - LRC

    /// "[mm:ss.xx]text": several stamps on a line, 1–3 digit fractions (or a colon before them),
    /// "[offset:±ms]" (+ = sooner), "<mm:ss.xx>" before each word, other tags ignored.
    static func lrc(_ text: String) -> [RawLine] {
        guard text.utf8.count <= maxBytes else { return [] }
        var out: [RawLine] = []
        var offset = 0.0
        var size = 0
        for row in text.split(whereSeparator: \.isNewline) {
            var rest = row.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
            var stamps: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let t = stamp(tag) {
                    stamps.append(t)
                } else if stamps.isEmpty {
                    let kv = tag.split(separator: ":", maxSplits: 1)
                    if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "offset",
                       let ms = Double(kv[1].trimmingCharacters(in: .whitespaces)), ms.isFinite { offset = ms / 1000 }
                } else { break }                               // "[Chorus]" after the stamp: text
                rest = rest[rest.index(after: close)...].drop { $0 == " " || $0 == "\t" }
            }
            guard let first = stamps.first else { continue }
            // Every stamp is a copy of the row, its words too: they count towards the limits.
            size += stamps.count * (rest.utf8.count + 1)
            guard size <= maxBytes, out.count + stamps.count <= maxLines else { return [] }
            let (plain, tokens, end) = wordTags(rest)
            for s in stamps {
                let shift = s - first
                out.append(RawLine(start: s, end: end.map { $0 + shift }, text: plain,
                                   tokens: tokens.map { Token(text: $0.text, start: $0.start + shift, end: $0.end.map { $0 + shift }) }))
            }
        }
        guard offset != 0 else { return out }
        func move(_ t: Double) -> Double { max(0, t - offset) }
        return out.map { l in
            RawLine(start: move(l.start), end: l.end.map(move), text: l.text,
                    tokens: l.tokens.map { Token(text: $0.text, start: move($0.start), end: $0.end.map(move)) })
        }
    }

    /// "mm:ss", "mm:ss.xx", "mm:ss:xx" → seconds.
    private static func stamp(_ s: Substring) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == ":" || $0 == "." || $0 == "," })
        guard (2...3).contains(p.count), s.contains(":"),
              p.allSatisfy({ !$0.isEmpty && $0.count <= 4 && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let m = Double(p[0]), let sec = Double(p[1]), sec < 60 else { return nil }
        let f = p.count == 3 ? Double("0." + p[2]) ?? 0 : 0
        return m * 60 + sec + f
    }

    private static func wordTags(_ s: Substring) -> (text: String, tokens: [Token], end: Double?) {
        func clean(_ t: String) -> String { t.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        guard s.contains("<") else { return (clean(String(s)), [], nil) }
        var text = "", tokens: [Token] = [], end: Double?
        var open: Double?
        var rest = s
        func take(_ t: Substring) {
            text += t
            guard let start = open else { return }
            if t.contains(where: { !$0.isWhitespace }) { tokens.append(Token(text: String(t), start: start)); end = nil }
            else { end = start }
        }
        while let lt = rest.firstIndex(of: "<") {
            // (A stamp is short: a row full of "<" isn't searched to its end for each.)
            guard let gt = rest[lt...].prefix(32).firstIndex(of: ">"), let t = stamp(rest[rest.index(after: lt)..<gt]) else {
                let after = rest.index(after: lt)              // a plain "<"
                text += rest[..<after]
                if open != nil, !tokens.isEmpty { tokens[tokens.count - 1].text += rest[..<after] }
                rest = rest[after...]
                continue
            }
            take(rest[..<lt])
            if !tokens.isEmpty, tokens[tokens.count - 1].end == nil { tokens[tokens.count - 1].end = t }
            open = t
            rest = rest[rest.index(after: gt)...]
        }
        take(rest)
        return (clean(text), tokens, end)
    }

    // MARK: - Lyricsfile

    static func lyricsfile(_ text: String) -> [RawLine] {
        guard text.utf8.count <= maxBytes, let root = MusicYAML.parse(text), let lines = root["lines"]?.items else { return [] }
        func seconds(_ n: MusicYAML?, _ key: String) -> Double? {
            guard let s = n?[key]?.string, let ms = Double(s.trimmingCharacters(in: .whitespaces)), ms.isFinite, ms >= 0 else { return nil }
            return ms / 1000
        }
        func clean(_ t: String) -> String { t.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return lines.compactMap { l in
            var bad = false
            let tokens = (l["words"]?.items ?? []).compactMap { w -> Token? in
                guard let t = w["text"]?.string else { return nil }
                guard let s = seconds(w, "start_ms") else { bad = true; return nil }
                return Token(text: t, start: s, end: seconds(w, "end_ms"))
            }
            guard let start = seconds(l, "start_ms") ?? tokens.first?.start else { return nil }
            let text = l["text"]?.string ?? tokens.map(\.text).joined()
            return RawLine(start: start, end: seconds(l, "end_ms"), text: clean(text), tokens: bad ? [] : tokens)
        }
    }
}

// MARK: - YAML (the subset lyricsfiles use)

/// Block maps and lists, plain / 'single' / "double" quoted scalars (folded over lines too) and
/// | and > blocks. Unreadable rows are skipped; no anchors, tags or flow collections.
indirect enum MusicYAML: Equatable {
    case scalar(String)
    case list([MusicYAML])
    case map([String: MusicYAML])

    subscript(key: String) -> MusicYAML? { if case .map(let m) = self { return m[key] }; return nil }
    var items: [MusicYAML]? { if case .list(let l) = self { return l }; return nil }
    var string: String? { if case .scalar(let s) = self { return s }; return nil }

    static func parse(_ text: String) -> MusicYAML? {
        var p = Parser(text)
        return p.block(minIndent: 0, depth: 0)
    }

    private struct Parser {
        var rows: [(indent: Int, text: Substring)]
        var i = 0

        init(_ text: String) {
            // "\r\n" is one Character, and a newline: CRLF files split like any other.
            rows = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { r in
                let body = r.drop { $0 == " " || $0 == "\t" || $0 == "\u{FEFF}" }
                return (r.count - body.count, body)
            }
        }

        private func isDash(_ t: Substring) -> Bool { t == "-" || t.hasPrefix("- ") || t.hasPrefix("-\t") }

        /// Past empty rows, comments and document markers.
        private mutating func skip() {
            while i < rows.count {
                let t = rows[i].text
                guard t.allSatisfy(\.isWhitespace) || t.hasPrefix("#") || t.hasPrefix("%")
                        || (rows[i].indent == 0 && (t.hasPrefix("---") || t.hasPrefix("..."))) else { return }
                i += 1
            }
        }

        mutating func block(minIndent: Int, depth: Int) -> MusicYAML? {
            skip()
            guard i < rows.count, rows[i].indent >= minIndent, depth < 12 else { return nil }
            let ind = rows[i].indent
            return isDash(rows[i].text) ? list(ind, depth) : map(ind, depth)
        }

        private mutating func list(_ ind: Int, _ depth: Int) -> MusicYAML {
            var out: [MusicYAML] = []
            while true {
                skip()
                guard i < rows.count, rows[i].indent >= ind else { break }
                guard rows[i].indent == ind else { i += 1; continue }
                guard isDash(rows[i].text) else { break }
                let rest = rows[i].text.dropFirst().drop { $0 == " " || $0 == "\t" }
                if rest.isEmpty {
                    i += 1
                    if let n = block(minIndent: ind + 1, depth: depth + 1) { out.append(n) }
                } else if Self.key(rest) != nil || isDash(rest) {
                    // "- key: value" is a map that starts after the dash.
                    rows[i] = (ind + rows[i].text.count - rest.count, rest)
                    if let n = block(minIndent: ind + 1, depth: depth + 1) { out.append(n) } else { i += 1 }
                } else {
                    i += 1
                    out.append(.scalar(scalar(rest, parent: ind)))
                }
            }
            return .list(out)
        }

        private mutating func map(_ ind: Int, _ depth: Int) -> MusicYAML {
            var out: [String: MusicYAML] = [:]
            while true {
                skip()
                guard i < rows.count, rows[i].indent >= ind else { break }
                guard rows[i].indent == ind else { i += 1; continue }
                guard !isDash(rows[i].text) else { break }
                guard let (key, value) = Self.key(rows[i].text) else { i += 1; continue }
                i += 1
                if value.isEmpty || value.hasPrefix("#") {
                    skip()
                    // A list may sit at its key's own indent.
                    let same = i < rows.count && rows[i].indent == ind && isDash(rows[i].text)
                    let node = block(minIndent: same ? ind : ind + 1, depth: depth + 1)
                    if out[key] == nil { out[key] = node ?? .scalar("") }
                } else {
                    let s = scalar(value, parent: ind)
                    if out[key] == nil { out[key] = .scalar(s) }
                }
            }
            return .map(out)
        }

        /// "key: value" / "key:" (the key may be quoted).
        static func key(_ t: Substring) -> (String, Substring)? {
            var at = t.startIndex
            if let q = t.first, q == "\"" || q == "'" {
                guard let close = t.dropFirst().firstIndex(of: q) else { return nil }
                at = t.index(after: close)
            }
            while let c = t[at...].firstIndex(of: ":") {
                let after = t.index(after: c)
                if after == t.endIndex || t[after] == " " || t[after] == "\t" {
                    let k = t[..<c].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
                    guard !k.isEmpty, k.count <= 64 else { return nil }
                    return (k, t[after...].drop { $0 == " " || $0 == "\t" })
                }
                at = after
            }
            return nil
        }

        private mutating func scalar(_ first: Substring, parent: Int) -> String {
            switch first.first {
            case "\"", "'": return quoted(first)
            case "|", ">": return literal(first, parent: parent)
            default:
                var s = first
                if let c = s.range(of: " #") { s = s[..<c.lowerBound] }
                var out = s.trimmingCharacters(in: .whitespaces)
                // A plain value carried on over deeper rows.
                while i < rows.count, rows[i].indent > parent, !rows[i].text.isEmpty,
                      !rows[i].text.hasPrefix("#"), !isDash(rows[i].text), Self.key(rows[i].text) == nil {
                    out += " " + rows[i].text.trimmingCharacters(in: .whitespaces)
                    i += 1
                }
                return out
            }
        }

        /// A | or > block: every deeper row.
        private mutating func literal(_ head: Substring, parent: Int) -> String {
            var lines: [String] = [], base: Int?
            while i < rows.count {
                let blank = rows[i].text.isEmpty
                guard blank || rows[i].indent > parent else { break }
                if !blank, base == nil { base = rows[i].indent }
                lines.append(blank ? "" : String(repeating: " ", count: max(0, rows[i].indent - (base ?? 0))) + rows[i].text)
                i += 1
            }
            while lines.last == "" { lines.removeLast() }
            return lines.joined(separator: head.first == ">" ? " " : "\n") + (head.contains("-") ? "" : "\n")
        }

        /// A quoted value; one left open runs on over the next rows (a line break folds to a space).
        private mutating func quoted(_ first: Substring) -> String {
            let q = first.first!
            var out = "", high: UInt32?
            var chars = Array(first.dropFirst()), k = 0, joined = 0
            func scalarText(_ v: UInt32) -> String {
                if (0xD800..<0xDC00).contains(v) { high = v; return "" }
                if (0xDC00..<0xE000).contains(v), let h = high {
                    high = nil
                    return Unicode.Scalar(0x10000 + ((h - 0xD800) << 10) + (v - 0xDC00)).map { String(Character($0)) } ?? ""
                }
                return Unicode.Scalar(v).map { String(Character($0)) } ?? ""
            }
            while true {
                guard k < chars.count else {
                    guard i < rows.count, joined < 64 else { return out }
                    while out.last == " " { out.removeLast() }
                    out += rows[i].text.isEmpty ? "\n" : (out.last == "\n" || out.isEmpty ? "" : " ")
                    chars = Array(rows[i].text); k = 0
                    i += 1; joined += 1
                    continue
                }
                let c = chars[k]
                k += 1
                if c == q {
                    if q == "'", k < chars.count, chars[k] == "'" { out.append("'"); k += 1; continue }
                    return out
                }
                guard c == "\\", q == "\"" else { out.append(c); continue }
                guard k < chars.count else {                  // an escaped line break: nothing
                    guard i < rows.count else { return out }
                    chars = Array(rows[i].text); k = 0; i += 1; joined += 1
                    continue
                }
                let e = chars[k]
                k += 1
                switch e {
                case "n", "N", "L", "P": out.append("\n")
                case "t", "\t": out.append("\t")
                case "r": out.append("\r")
                case "_": out.append("\u{A0}")
                case "0", "a", "b", "e", "f", "v": break
                case "x", "u", "U":
                    let n = e == "x" ? 2 : e == "u" ? 4 : 8
                    if k + n <= chars.count, let v = UInt32(String(chars[k..<(k + n)]), radix: 16) {
                        out += scalarText(v)
                        k += n
                    }
                default: out.append(e)
                }
            }
        }
    }
}
