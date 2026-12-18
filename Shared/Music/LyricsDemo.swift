//  LyricsDemo.swift — a short verse of our own, timed word by word, for previewing the styles with
//  no music on (Settings, tools/lyrics-shots). Loops every `duration` seconds.

import Foundation

enum LyricsDemo {
    static let title = "Night Windows"
    static let artist = "DotStudio"
    static let duration: Double = 30
    static let palette = [RGBA(0.98, 0.62, 0.36), RGBA(0.78, 0.27, 0.48), RGBA(0.32, 0.18, 0.52)]

    /// (line start, words with the beats each takes)
    static let track: LyricsTrack = {
        let beat = 0.26
        let verse: [(Double, [(String, Double)])] = [
            (0.8, [("Turn", 1), ("the", 0.6), ("music", 1.4), ("up", 1), ("tonight", 2.2)]),
            (3.4, [("every", 1), ("window", 1.2), ("holds", 1), ("a", 0.5), ("light", 2)]),
            (6.0, [("I", 0.6), ("watch", 1), ("the", 0.5), ("rain", 1.4), ("become", 1.2), ("the", 0.5), ("stars", 2)]),
            (9.0, [("and", 0.6), ("drive", 1.2), ("the", 0.5), ("long", 1), ("way", 1), ("home", 2.4)]),
            (12.0, [("Wait", 2)]),
            (13.2, [("wait", 1), ("another", 1.6), ("minute", 2)]),
            (15.4, [("the", 0.5), ("city", 1.2), ("knows", 1), ("your", 0.6), ("heart", 1.4), ("by", 0.6), ("name", 2)]),
            (18.6, [("so", 0.7), ("call", 1), ("me", 0.8), ("when", 0.7), ("the", 0.5), ("morning", 1.4), ("comes", 1.8)]),
            (21.8, [("we’ll", 0.8), ("dance", 1.4), ("across", 1.2), ("the", 0.5), ("water", 1.8)]),
            (24.6, [("until", 1), ("the", 0.5), ("whole", 1), ("world", 1.2), ("sings", 1), ("along", 2.6)]),
        ]
        let lines = verse.map { start, words -> LyricsTrack.Line in
            var t = start
            let ws = words.map { w, beats -> LyricsTrack.Word in
                defer { t += beats * beat }
                return .init(text: w, start: t, end: t + beats * beat)
            }
            return .init(start: start, end: t, words: ws)
        }
        return LyricsTrack(lines: lines, timing: .word, source: nil).normalized()
    }()
}
