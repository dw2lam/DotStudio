//  LyricScene.swift — CONTRACT for a lyrics style: a layer tree posed by ONE pure function of the
//  song's time. The host (LyricsLayer) calls `render(at:)` up to 60 times a second while the
//  song plays, once when it's paused, and at any time after a seek.
//
//  Rules every scene keeps:
//    • `render(at:)` depends only on its argument (and what init prepared): no clocks, no
//      randomness (use `LyricsSeed`), no CAAnimations, no state carried from the last call beyond
//      caches. Seeking backwards, skipping 30 s or drawing one frame for a still must just work.
//    • Cheap: under 1 ms a frame on the main thread. Build paths once, move layers after; keep
//      only the lines near the cursor in the tree; set a property only when it changed.
//    • Draws in `layer.render(in:)` as on screen (stills, miniatures): plain CALayer and
//      CAShapeLayer, affine transforms, opacity, contents. NO 3-D transforms (project paths
//      instead), masks, filters, blend modes or backdrops.
//    • Everything stays inside `context.safe` — long words and lines shrink or wrap, never clip.
//    • Core Animation's own coordinates: origin bottom-left, y up.
//  Main thread only.

import AppKit
import QuartzCore
import CoreText

struct LyricSceneContext: Equatable {
    var size: CGSize
    /// Where words may go: the screen less its margins, the notch, the menu bar and the Dock.
    var safe: CGRect
    /// Device pixels per point.
    var scale: CGFloat
    var colors: LyricsColors
    var font: LyricsFont
    /// The owner's Size (0.6…1.6): multiplies type, not the layout's margins.
    var typeScale: CGFloat
    /// Word icons beside the words (styles that take them).
    var icons: Bool
    /// No travel, drift or bounce: words fade or change colour in place.
    var reduceMotion: Bool
    /// Same song ⇒ same picture, on every display.
    var seed: UInt64
    var title: String
    var artist: String
    /// The song's cover, for the styles that use it (`LyricsStyle.takesArtwork`); nil for the
    /// others, and until it's known: draw a stand-in from `palette`.
    var artwork: CGImage? = nil
    /// The cover's colours (may be empty).
    var palette: [RGBA] = []
    /// Floating over the owner's desktop: never fill the screen — leave out full-screen pictures
    /// and grounds (a cover stays a modest card), and keep the words legible over anything.
    var overDesktop = false

    /// Type and spacing are multiples of this (MusicGeometry.unit: the height of a 16:10 box).
    var unit: CGFloat { MusicGeometry.unit(size) }
    /// Far wider than a screen (two displays side by side): styles spread out instead of keeping
    /// a column in the middle, where the displays meet.
    var isWide: Bool { safe.width > 2.6 * safe.height }
}

class LyricScene {
    let track: LyricsTrack
    let context: LyricSceneContext
    /// The size of `context.size`, origin zero. Scenes add everything to it.
    let root = CALayer()
    /// Held notes, the chorus, the breaks.
    private(set) lazy var feel = LyricsFeel(track)

    /// `track` is normalized.
    init(track: LyricsTrack, context: LyricSceneContext) {
        self.track = track
        self.context = context
        root.frame = CGRect(origin: .zero, size: context.size)
        root.contentsScale = context.scale
        root.masksToBounds = true
    }

    /// Pose everything for `t` seconds into the song. The host has implicit actions off.
    func render(at t: Double) {}

    static func make(_ style: LyricsStyle, track: LyricsTrack, context: LyricSceneContext) -> LyricScene {
        guard !track.lines.isEmpty else { return LyricScene(track: track, context: context) }
        let track = bounded(track)
        switch style {
        case .drift: return DriftLyricScene(track: track, context: context)
        case .lens: return LensLyricScene(track: track, context: context)
        case .stack: return StackLyricScene(track: track, context: context)
        case .zoom: return ZoomLyricScene(track: track, context: context)
        case .expand: return ExpandLyricScene(track: track, context: context)
        case .tiles: return TilesLyricScene(track: track, context: context)
        case .roam: return RoamLyricScene(track: track, context: context)
        case .slices: return SlicesLyricScene(track: track, context: context)
        case .orbit: return OrbitLyricScene(track: track, context: context)
        case .terminal: return TerminalLyricScene(track: track, context: context)
        case .branch: return BranchLyricScene(track: track, context: context)
        case .web: return WebLyricScene(track: track, context: context)
        case .constellation: return ConstellationLyricScene(track: track, context: context)
        case .sky: return SkyLyricScene(track: track, context: context)
        case .thread: return ThreadLyricScene(track: track, context: context)
        case .payments: return PaymentsLyricScene(track: track, context: context)
        case .walk: return WalkLyricScene(track: track, context: context)
        case .notices: return NoticesLyricScene(track: track, context: context)
        }
    }
}

private extension LyricScene {
    /// What there's room and time for of a track from a broken file. Styles set every letter and work their motion out
    /// second by second to the end, so times years away come back to within ten minutes of the last word, and a page on
    /// one line stops where a screen would be full. A song's own words and times are as they came.
    static func bounded(_ track: LyricsTrack) -> LyricsTrack {
        let first = -600.0, last = max(min(track.lines.last?.words.last?.start ?? 0, 6 * 3600), 0) + 600
        func near(_ x: Double) -> Double { x < last ? max(x, first) : last }
        var out = track
        for i in out.lines.indices {
            var room = 1500, words: [LyricsTrack.Word] = []
            for w in out.lines[i].words.prefix(300) where room > 0 {
                let long = w.text.unicodeScalars.count, most = min(300, room)
                words.append(.init(text: long > most ? String(String.UnicodeScalarView(w.text.unicodeScalars.prefix(most))) : w.text, start: near(w.start), end: near(w.end)))
                room -= long
            }
            out.lines[i] = .init(start: near(out.lines[i].start), end: near(out.lines[i].end), words: words)
        }
        return out
    }
}

// MARK: - Shared tools

/// Deterministic randomness: the same song draws the same picture on every display.
struct LyricsSeed {
    private var s: UInt64
    init(_ seed: UInt64, _ index: Int = 0) { s = seed &+ UInt64(bitPattern: Int64(index)) &* 0x9E37_79B9_7F4A_7C15 }
    /// 0..<1
    mutating func next() -> Double {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }

    static func of(_ text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }
}

enum LyricsEase {
    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    /// 0→1 over `duration` from `start`.
    static func ramp(_ t: Double, from start: Double, _ duration: Double) -> Double {
        duration > 0 ? clamp((t - start) / duration) : (t >= start ? 1 : 0)
    }
    static func smooth(_ x: Double) -> Double { let k = clamp(x); return k * k * (3 - 2 * k) }
    static func outCubic(_ x: Double) -> Double { let k = 1 - clamp(x); return 1 - k * k * k }
    /// A damped spring from 0 to 1, `t` seconds after release.
    static func spring(_ t: Double, response: Double = 0.4, damping: Double = 0.75) -> Double {
        guard t > 0 else { return 0 }
        let w = 2 * Double.pi / response, z = min(max(damping, 0.05), 0.999), wd = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))
    }
}

extension RGBA {
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    func mixed(_ o: RGBA, _ k: Double) -> RGBA {
        RGBA(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k, a + (o.a - a) * k)
    }
}

/// Type as outlines: crisp at any scale, and free to warp.
enum LyricsText {
    struct Outline {
        /// Baseline at y 0, the first glyph's origin at x 0, y up.
        let path: CGPath
        let width: CGFloat, ascent: CGFloat, descent: CGFloat
        var height: CGFloat { ascent + descent }
    }

    static func font(_ f: LyricsFont, size: CGFloat, weight: NSFont.Weight = .bold) -> CTFont {
        func named(_ family: String) -> NSFont? {
            NSFontManager.shared.font(withFamily: family, traits: weight.rawValue >= NSFont.Weight.semibold.rawValue ? .boldFontMask : [],
                                      weight: weight.rawValue >= NSFont.Weight.semibold.rawValue ? 9 : 5, size: size)
        }
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        func design(_ d: NSFontDescriptor.SystemDesign) -> NSFont? {
            system.fontDescriptor.withDesign(d).flatMap { NSFont(descriptor: $0, size: size) }
        }
        switch f {
        case .system: return system
        case .rounded: return design(.rounded) ?? system
        case .newYork: return design(.serif) ?? system
        case .helvetica: return named("Helvetica Neue") ?? system
        case .avenir: return named("Avenir Next") ?? system
        case .futura: return named("Futura") ?? system
        case .didot: return named("Didot") ?? system
        }
    }

    static func mono(size: CGFloat, weight: NSFont.Weight = .medium) -> CTFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// The text's outline, its missing glyphs from the fonts macOS would pick.
    static func outline(_ s: String, font: CTFont) -> Outline {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font as NSFont]))
        var a: CGFloat = 0, d: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, nil))
        let out = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let f = attrs[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &pos)
            for i in 0..<n {
                var m = CGAffineTransform(translationX: pos[i].x, y: pos[i].y)
                if let p = CTFontCreatePathForGlyph(f, glyphs[i], &m) { out.addPath(p) }
            }
        }
        return Outline(path: out, width: w, ascent: a, descent: d)
    }

    /// A shape layer of an outline: its bounds are the type's box (so `position` with the default
    /// anchor is the box's centre), filled with `color`.
    static func layer(_ o: Outline, color: RGBA, scale: CGFloat) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.bounds = CGRect(x: 0, y: -o.descent, width: o.width, height: o.height)
        l.path = o.path
        l.fillColor = color.cg
        l.contentsScale = scale
        return l
    }

    /// Words laid into centred or left-set lines no wider than `width`, balanced; returns each
    /// word's line and x (from the line's left) and the lines' widths.
    static func wrap(_ widths: [CGFloat], space: CGFloat, width: CGFloat) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat]) {
        func lay(_ limit: CGFloat) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat]) {
            var place: [(line: Int, x: CGFloat)] = [], lines: [CGFloat] = [], x: CGFloat = 0
            for w in widths {
                if x > 0, x + w > limit { lines.append(x - space); x = 0 }
                place.append((lines.count, x))
                x += w + space
            }
            if !widths.isEmpty { lines.append(x - space) }
            return (place, lines)
        }
        let loose = lay(width)
        guard loose.lines.count > 1 else { return loose }
        var lo: CGFloat = widths.max() ?? 0, hi = width
        for _ in 0..<12 { let m = (lo + hi) / 2; if lay(m).lines.count <= loose.lines.count { hi = m } else { lo = m } }
        return lay(hi)
    }
}
