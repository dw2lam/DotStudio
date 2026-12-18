//  stress.swift — a track of everything awkward at once (our own nonsense), for `--track stress`.

import Foundation

enum LyricsStress {
    static let duration: Double = 70
    static let track: LyricsTrack = {
        var lines: [LyricsTrack.Line] = []
        func add(_ start: Double, _ each: Double, _ text: String) {
            let ws = text.split(separator: " ").enumerated().map {
                LyricsTrack.Word(text: String($0.element), start: start + Double($0.offset) * each, end: start + Double($0.offset + 1) * each)
            }
            lines.append(.init(start: start, end: ws.last!.end, words: ws))
        }
        add(1.0, 0.9, "Oh")                                                                             // one word
        add(2.2, 0.8, "Incomprehensibilitiesness")                                                      // 25 letters
        add(3.4, 0.22, "if every little lamp along the river went to sleep would we still find our way")  // 16 words
        add(7.2, 0.06, "quick as a spark we run and tumble over under round the moon again tonight")    // 60 ms apart
        add(8.4, 0.25, "I")
        add(8.8, 0.25, "said")
        add(9.2, 0.25, "stop!")                                                                         // lines 0.4 s apart
        // 20 s with nothing sung
        add(30.0, 0.4, "“Hello,” (hello) — jumpy glyphs quay’s")                                         // marks, descenders
        add(33.5, 3.0, "窓の外で雨が歌っているから今夜は眠らずに街の灯りを数えている")                            // one word, no spaces
        add(37.0, 0.5, "月 と 星 夜")
        add(40.0, 0.4, "القمر يغني فوق المدينة الليلة")                                                    // right to left
        add(43.0, 0.4, "שיר קטן על הירח")
        add(46.0, 0.4, "dance 💃🏽 all 🎉🎉 night 🌙")                                                        // emoji
        add(49.0, 0.4, "🎵 🎶")                                                                          // nothing but
        add(51.0, 0.3, "a a a a a a a a a a a a")
        add(55.0, 0.2, "WIDE MOUNTAIN WOMEN WARMING WATERMELON WINDMILLS")
        add(57.0, 0.0, "all at once")                                                                   // no length at all
        add(57.6, 1.6, "slow dream")
        return LyricsTrack(lines: lines, timing: .word, source: nil).normalized()
    }()
}
