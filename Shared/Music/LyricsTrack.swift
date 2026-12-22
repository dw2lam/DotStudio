//  LyricsTrack.swift — CONTRACT between the app's lyrics fetcher (writer) and every renderer:
//  one song's timed lyrics, stored as <SharedStore.baseDir>/music/lyrics-<key>.json and named by
//  `MusicState.lyrics`. Times are seconds from the start of the song.
//
//  Word timings are real where the source has them (`timing == .word`); where it only times
//  lines, `LyricsTrack.estimatingWords` spreads a line's words over the time it's sung in, by
//  length (`timing == .line`), and the app says so.

import Foundation

struct LyricsTrack: Codable, Equatable {
    struct Word: Codable, Equatable {
        var text: String
        var start: Double
        var end: Double
    }

    struct Line: Codable, Equatable {
        var start: Double
        var end: Double
        /// Never empty in a track that went through `normalized`.
        var words: [Word]
        var text: String { words.map(\.text).joined(separator: " ") }
    }

    enum Timing: String, Codable, Equatable { case word, line }

    /// Sorted by start, never overlapping (`normalized`).
    var lines: [Line]
    var timing: Timing
    /// Where the words came from, for the app ("LRCLIB").
    var source: String?
    /// Timed for a longer or shorter cut of the song than the one playing: the words may be early
    /// or late by what was cut before them.
    var otherLength: Bool?
    /// How far the owner may move the words, in seconds either way.
    var reach: Double { otherLength == true ? 30 : 1 }

    /// No song's words come later than this: a time past it is a slip in the file, not a time.
    static let latest = 3600.0
    /// A time a song can have. (NaN and the infinities can't.)
    static func isTime(_ t: Double) -> Bool { t >= 0 && t <= latest }
    /// Every time in it is one, and none runs backwards.
    var isSane: Bool {
        lines.allSatisfy { l in
            Self.isTime(l.start) && Self.isTime(l.end) && l.end >= l.start
                && l.words.allSatisfy { Self.isTime($0.start) && Self.isTime($0.end) && $0.end >= $0.start }
        }
    }

    /// Lines in order with words inside them, no empty words or lines, every word at least a
    /// moment long and ending by the next one's start, every line (its words too) ending by the
    /// next line's start. A time no song can have counts as not given.
    func normalized() -> LyricsTrack {
        var out: [Line] = []
        for l in lines.filter({ $0.start <= Self.latest && $0.start.isFinite }).sorted(by: { $0.start < $1.start }) {
            var ws = l.words.filter { $0.start <= Self.latest && $0.start.isFinite && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { $0.start < $1.start }
            guard !ws.isEmpty else { continue }
            let lineEnd = Self.isTime(l.end) ? l.end : 0
            for i in ws.indices {
                ws[i].start = max(ws[i].start, 0)
                let next = i + 1 < ws.count ? max(ws[i + 1].start, 0) : max(lineEnd, ws[i].start + 0.12)
                let end = Self.isTime(ws[i].end) && ws[i].end > ws[i].start ? ws[i].end : next
                ws[i].end = max(min(end, next), ws[i].start)
            }
            out.append(Line(start: min(max(l.start, 0), ws[0].start), end: max(lineEnd, ws[ws.count - 1].end), words: ws))
        }
        for i in out.indices.dropLast() {
            out[i].end = max(min(out[i].end, out[i + 1].start), out[i].start)
            // A line sung over the next one: its last words come by the time that one starts.
            for j in out[i].words.indices.reversed() {
                guard out[i].words[j].end > out[i].end else { break }
                out[i].words[j].end = out[i].end
                out[i].words[j].start = min(out[i].words[j].start, out[i].end)
            }
        }
        return LyricsTrack(lines: out, timing: timing, source: source, otherLength: otherLength)
    }

    /// Word times for a line that only has its own start: its words, by length, over the time it
    /// takes to sing them — the whole gap to the next line, but no slower than people sing.
    static func estimatingWords(_ text: String, start: Double, next: Double) -> Line {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let weights = parts.map { Double(min($0.count, 12)) + 2 }
        let total = max(weights.reduce(0, +), 1)
        let sung = max(min(next - start, total * 0.085 + 0.35), 0.2)
        var t = start
        let words = zip(parts, weights).map { p, w -> Word in
            let d = sung * w / total
            defer { t += d }
            return Word(text: p, start: t, end: t + d)
        }
        return Line(start: start, end: start + sung, words: words)
    }
}

/// Where a song is in its lyrics at one moment.
struct LyricsCursor: Equatable {
    /// The last line that has started (nil before the first).
    var line: Int?
    /// The last word of it that has started (nil: the line has, its first word hasn't).
    var word: Int?
}

extension LyricsTrack {
    func cursor(at t: Double) -> LyricsCursor {
        var lo = 0, hi = lines.count            // first line starting after t
        while lo < hi { let m = (lo + hi) / 2; if lines[m].start <= t { lo = m + 1 } else { hi = m } }
        guard lo > 0 else { return LyricsCursor() }
        let words = lines[lo - 1].words
        return LyricsCursor(line: lo - 1, word: words.lastIndex { $0.start <= t })
    }

    /// Every word in song order, with the line it belongs to (scenes that run across lines).
    var flatWords: [(line: Int, index: Int, word: Word)] {
        lines.enumerated().flatMap { l, line in line.words.enumerated().map { (l, $0.offset, $0.element) } }
    }
}

/// What the app knows about the current song's lyrics (MusicState.lyricsStatus).
enum LyricsStatus: String, Codable, Equatable {
    /// Being looked up.
    case searching
    /// Found, timed word by word / line by line.
    case word, line
    /// The song has no words / none were found / the lookup couldn't be made (offline).
    case instrumental, missing, offline

    init(from decoder: Decoder) throws {
        self = LyricsStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .missing
    }
}
