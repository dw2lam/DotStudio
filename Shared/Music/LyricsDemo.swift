//  LyricsDemo.swift — a short verse of our own, timed word by word, for previewing the styles with
//  no music on (Settings, tools/lyrics-shots). Loops every `duration` seconds.

import Foundation
import CoreGraphics

enum LyricsDemo {
    static let title = "Night Windows"
    static let artist = "DotStudio"
    static let duration: Double = 30
    static let palette = [RGBA(0.98, 0.62, 0.36), RGBA(0.78, 0.27, 0.48), RGBA(0.32, 0.18, 0.52)]

    /// A cover of our own for it: lit windows under a low sun.
    static let artwork: CGImage? = {
        let n = 1000, s = CGFloat(n), space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let sky = CGGradient(colorsSpace: space, colors: [palette[2].cg, palette[1].cg, palette[0].cg] as CFArray, locations: [0, 0.55, 1])!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0.2 * s), options: [.drawsAfterEndLocation])
        c.setFillColor(RGBA(1, 0.86, 0.62).cg)
        c.fillEllipse(in: CGRect(x: 0.34 * s, y: 0.36 * s, width: 0.32 * s, height: 0.32 * s))
        var r = LyricsSeed(LyricsSeed.of(title))
        var x: CGFloat = 0
        while x < s {
            let w = CGFloat(r.range(0.09, 0.17)) * s, h = CGFloat(r.range(0.22, 0.52)) * s
            c.setFillColor(RGBA(0.10, 0.06, 0.17).cg)
            c.fill(CGRect(x: x, y: 0, width: w, height: h))
            var y = h - 0.05 * s
            while y > 0.02 * s {
                var wx = x + 0.018 * s
                while wx + 0.018 * s < x + w - 0.008 * s {
                    if r.next() < 0.45 {
                        c.setFillColor(RGBA(1, 0.78, 0.42).mixed(palette[0], r.next()).cg)
                        c.fill(CGRect(x: wx, y: y, width: 0.018 * s, height: 0.024 * s))
                    }
                    wx += 0.034 * s
                }
                y -= 0.046 * s
            }
            x += w
        }
        return c.makeImage()
    }()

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
