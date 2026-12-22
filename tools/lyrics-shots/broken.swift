//  Lyrics no song has: files timed in the wrong unit, a page on one line, a word as long as a page. No style may crash
//  or hang on them, whatever it draws. (--broken)

import CoreGraphics

enum LyricsBroken {
    typealias Track = LyricsTrack
    private static func word(_ t: String, _ a: Double, _ b: Double) -> Track.Word { .init(text: t, start: a, end: b) }
    private static func track(_ lines: [[Track.Word]]) -> Track {
        Track(lines: lines.map { ws in Track.Line(start: ws[0].start, end: ws[ws.count - 1].end, words: ws) }, timing: .word, source: nil).normalized()
    }
    private static func line(_ n: Int, at t: Double, over d: Double, _ text: (Int) -> String) -> [Track.Word] {
        (0..<n).map { i in word(text(i), t + d * Double(i) / Double(n), t + d * Double(i + 1) / Double(n)) }
    }
    private static let few = ["over", "the", "hill", "and", "home"]

    /// The song's end after one short line and a word too wide for the screen at the usual size.
    static let end: Track = track([[word("oh", 2, 2.6)], [word(String(repeating: "W", count: 40), 4, 6)]])

    static let all: [(name: String, track: Track, times: [Double])] = {
        var out: [(name: String, track: Track, times: [Double])] = []
        let song = LyricsDemo.track, stamp = 1_766_000_000.0
        let around: [Double] = [0, 1, 2, 2.5, 3, 5, 8, 12, 40, 5]
        out.append(("no words at all", Track(lines: [], timing: .word, source: nil), around))
        // Times in the wrong unit, or counted from 1970.
        var t = song
        let l = t.lines.count - 1, w = t.lines[l].words.count - 1
        t.lines[l].words[w].end = stamp; t.lines[l].end = stamp
        out.append(("last word ends years later", t.normalized(), around + [27, 60, 900]))
        t.lines[l].words[w].end = 1e300; t.lines[l].end = 1e300
        out.append(("last word never ends", t.normalized(), around + [27, 60]))
        t = song
        t.lines[l].words[w].start = stamp; t.lines[l].words[w].end = stamp + 1; t.lines[l].end = stamp + 1
        out.append(("last word years later", t.normalized(), around + [27, 60]))
        out.append(("all of it years later", track(song.lines.map { $0.words.map { word($0.text, $0.start + stamp, $0.end + stamp) } }), around))
        out.append(("all of it years before", track(song.lines.map { $0.words.map { word($0.text, $0.start - stamp, $0.end - stamp) } }), around))
        out.append(("a thousand times slower", track(song.lines.map { $0.words.map { word($0.text, $0.start * 1000, $0.end * 1000) } }), around + [2000, 9000, 24000]))
        out.append(("one word all song long", track([[word("oh", 1, 20_000)]]), around + [900]))
        // Far too much at once.
        out.append(("1000 lines in 2 s", track((0..<1000).map { [word(few[$0 % 5], 1 + 0.002 * Double($0), 1.002 + 0.002 * Double($0))] }), around + [2.99, 3.3, 4, 6]))
        out.append(("2000 lines at once", track((0..<2000).map { _ in [word("la", 3, 3)] }), around + [3.2, 4]))
        out.append(("5000 lines", track((0..<5000).map { [word(few[$0 % 5], 1 + 0.1 * Double($0), 1.1 + 0.1 * Double($0))] }), around + [250, 501, 510]))
        out.append(("a word as long as a page", track([[word("so", 1, 1.4)], [word(String(repeating: "WM", count: 1500), 2, 3)] + line(1000, at: 3, over: 5) { few[$0 % 5] }]), around + [7.9, 9, 20]))
        out.append(("a page on one line", track([[word("so", 1, 1.4)], line(1200, at: 2, over: 30) { few[$0 % 5] }]), around + [31, 45]))
        let page = String((0..<1500).map { Character(UnicodeScalar(0x4E00 + UInt32($0 * 7 % 2000))!) })
        out.append(("a page of Chinese on one line", track([[word("你好", 1, 1.4)], [word(page, 2, 30)], [word("再見", 40, 41)]]), around + [29, 41, 50]))
        out.append(("160 Chinese characters", track([[word("你好", 1, 1.4)], [word(String(page.prefix(160)), 2, 12)]]), around))
        out.append(("marks without letters", track([[word("\u{301}", 1, 2), word("\u{200D}", 2, 3)], [word("…", 3, 4), word("👩‍👩‍👧‍👦", 4, 5)]]), around))
        return out
    }()

    /// (The least a view is ever laid out at, and strips of one.)
    static let sizes: [(w: Double, h: Double)] = [(1, 1), (2, 2), (3, 2), (1200, 2), (2, 1200), (40, 1200), (1200, 40), (12, 9), (64, 40)]
}
