//  song.swift — an invented song with a shape: verse, a chorus that comes back, held notes and a
//  10-second break. For judging how a style plays a whole song (--track song).

import Foundation

enum LyricsWhole {
    static let duration: Double = 84
    /// Beats a word takes, after "/" (default 1); 0.36 s a beat.
    private static let verse: [(Double, String)] = [
        (4.0, "I left the kitchen radio/2 on/3"),
        (8.0, "so the house would hear you/2 hum/4"),
        (12.4, "there's a coat still on the chair/3"),
        (16.2, "and the kettle knows/2 your name/5"),
    ]
    private static func chorus(_ t: Double) -> [(Double, String)] {
        [(t, "oh/4 leave/2 a light/6"), (t + 5.0, "leave a light for me/7"), (t + 9.6, "I'm only one more river from home/9")]
    }
    private static let second: [(Double, String)] = [
        (47.0, "now the porch is painted blue/3"), (50.6, "and the garden went/2 to seed/4"),
        (54.4, "but the key is where it was/4"),
    ]
    static let track: LyricsTrack = {
        let lines = (verse + chorus(21) + second + chorus(59.5)).map { start, text -> LyricsTrack.Line in
            var t = start
            let ws = text.split(separator: " ").map { w -> LyricsTrack.Word in
                let p = w.split(separator: "/"), d = 0.36 * (p.count > 1 ? Double(p[1])! : 1)
                defer { t += d }
                return .init(text: String(p[0]), start: t, end: t + d)
            }
            return .init(start: start, end: t, words: ws)
        }
        return LyricsTrack(lines: lines, timing: .word, source: nil).normalized()
    }()
    /// The same with 6 s more before it, so the song's title is up for a while.
    static let late: LyricsTrack = {
        let lines = track.lines.map { l -> LyricsTrack.Line in
            let words = l.words.map { LyricsTrack.Word(text: $0.text, start: $0.start + 6, end: $0.end + 6) }
            return .init(start: l.start + 6, end: l.end + 6, words: words)
        }
        return LyricsTrack(lines: lines, timing: .word, source: nil)
    }()
}
