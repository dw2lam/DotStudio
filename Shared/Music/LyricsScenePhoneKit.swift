//  LyricsScenePhoneKit.swift — what is shared by the lyrics styles that are screens on a phone: Messages, Payments,
//  Walk, Notifications (LyricScene has the rules). Our own drawings: no other app's marks or maps.
//
//  All four work the same way. Everything is laid out once, in init, for the whole song. A frame
//  then poses the few lines around the cursor: whatever moves is a sum of springs released by the
//  lines' own start times, so any moment can be drawn on its own.

import AppKit
import QuartzCore
import CoreText

// MARK: - Type

/// One line of the song set in a box: its words (split further where the script has no spaces, or
/// where a word is wider than the box), their places and their times.
final class PhoneText {
    struct Piece {
        var text: String
        var start: Double, end: Double
        /// Sits against the piece before it, with no space.
        var glued: Bool
        /// How it's sung (a part of a word too).
        var voice: LyricsFeel.Voice
        var width: CGFloat = 0, x: CGFloat = 0, row = 0
    }

    /// How words arrive.
    enum Look {
        /// Faint and a little low until it's sung, then it rises into place.
        case rise
        /// Dim until it's sung.
        case light
        /// Dim until it's sung, and in the second colour while it is.
        case tint(RGBA, RGBA)
    }

    let pieces: [Piece]
    let rows: Int, size: CGSize, em: CGFloat
    private let font: CTFont, leading: CGFloat, rtl: Bool
    /// The pieces that are held notes, if any.
    private let held: [Int]
    /// Nothing moves any more from here on.
    let settled: Double
    /// How much a held word spreads as it swells, of its width.
    var spread = 0.16

    /// `em` is the size wanted: long lines and words bring it down until they fit the box.
    init(_ line: LyricsTrack.Line, voices: [LyricsFeel.Voice], em wanted: CGFloat, weight: NSFont.Weight, width: CGFloat, height: CGFloat) {
        var em = wanted, parts = Self.split(line, voices), font = LyricsText.font(.system, size: wanted, weight: weight)
        func measure() { for i in parts.indices { parts[i].width = Self.width(parts[i].text, font) } }
        func resize(_ k: CGFloat) { em *= k; font = LyricsText.font(.system, size: em, weight: weight); measure() }
        measure()
        if let w = parts.map(\.width).max(), w > width {
            // A long word brings the line's type down; one far too long breaks instead.
            resize(max(width / w, 0.6) * 0.99)
            if width / w < 0.6 {
                parts = parts.flatMap { $0.width > width ? Self.broken($0, font, width) : [$0] }
                measure()
                if let w = parts.map(\.width).max(), w > width { resize(width / w * 0.99) }
            }
        }
        var laid = Self.wrap(parts, space: em * 0.25, width: width), lead = em * 1.2
        for _ in 0..<24 where CGFloat(laid.lines.count) * lead > height {
            resize(0.92)
            lead = em * 1.2
            laid = Self.wrap(parts, space: em * 0.25, width: width)
        }
        let box = laid.lines.max() ?? 0
        rtl = Self.isRTL(line.text)
        for i in parts.indices {
            parts[i].row = laid.place[i].line
            parts[i].x = rtl ? box - laid.place[i].x - parts[i].width : laid.place[i].x
        }
        pieces = parts
        held = parts.indices.filter { parts[$0].voice.held > 0.12 }
        settled = max(parts.last?.end ?? 0, parts.last?.start ?? 0, held.map { parts[$0].voice.end }.max() ?? 0) + 1.4
        rows = max(laid.lines.count, 1)
        leading = lead
        size = CGSize(width: box, height: CGFloat(rows) * lead)
        self.em = em
        self.font = font
    }

    /// How far the line's held note has swelled (0…1).
    func swell(_ t: Double) -> Double {
        var k = 0.0
        for i in held { k = max(k, pieces[i].voice.swell(t)) }
        return k
    }
    /// How much wider than its box the line is while a word in it swells.
    func grown(_ t: Double) -> CGFloat {
        var most: CGFloat = 0
        for i in held { most = max(most, CGFloat(pieces[i].voice.swell(t) * spread) * pieces[i].width) }
        return most
    }

    // Layers, built when the line comes near.
    private(set) var layer: CALayer?
    private var words: [CALayer] = []
    private var home: [CGPoint] = []
    private var posed: [(o: Float, x: CGFloat, y: CGFloat, c: Int)] = []
    /// A held word's letters, each on its own: where it stands in the word, and what it looks like now.
    private var letters: [Int: [(layer: CAShapeLayer, x: CGFloat)]] = [:]
    private var lastT = Double.nan
    private var ramp: [CGColor] = []

    func build(color: RGBA, scale: CGFloat) -> CALayer {
        let box = CALayer()
        box.bounds = CGRect(origin: .zero, size: size)
        box.anchorPoint = .zero
        words = []; home = []; posed = []; letters = [:]; lastT = .nan; ramp = []
        for (i, p) in pieces.enumerated() {
            let g = PhoneKit.type(p.text, font: font, color: color, scale: scale)
            var l = g.layer
            if p.voice.held > 0.12, l is CAShapeLayer {
                let holder = CALayer()
                holder.bounds = l.bounds
                letters[i] = LyricsText.letters(p.text, font: font).map { letter in
                    let s = PhoneKit.shape(letter.path, fill: color, scale: scale)
                    // It swells from the middle of its foot.
                    s.bounds = CGRect(x: letter.x, y: 0, width: max(letter.width, 1), height: em)
                    s.anchorPoint = CGPoint(x: 0.5, y: 0)
                    s.position = CGPoint(x: letter.x + letter.width / 2, y: 0)
                    holder.addSublayer(s)
                    return (s, letter.x + letter.width / 2)
                }
                l = holder
            }
            let base = size.height - (CGFloat(p.row) + 0.5) * leading - em * 0.35
            l.position = CGPoint(x: p.x + l.bounds.width / 2, y: base - g.descent + l.bounds.height / 2)
            l.opacity = 0
            box.addSublayer(l)
            words.append(l); home.append(l.position); posed.append((0, 0, 0, -1))
        }
        layer = box
        return box
    }

    func drop() { layer = nil; words = []; home = []; posed = []; letters = [:] }

    func pose(_ t: Double, _ look: Look, still: Bool) {
        guard let first = pieces.first else { return }
        let early = first.start - 0.3
        if (lastT >= settled && t >= settled) || (lastT <= early && t <= early) { return }
        lastT = t
        // Words after a swelling one on its row make room for it.
        var row = -1, push: CGFloat = 0
        for i in pieces.indices {
            let p = pieces[i], at = p.start - 0.05
            if p.row != row { row = p.row; push = 0 }
            let next = i + 1 < pieces.count ? pieces[i + 1].start : settled - 0.9
            let on = LyricsEase.smooth(LyricsEase.ramp(t, from: at, 0.14)), past = LyricsEase.smooth(LyricsEase.ramp(t, from: next, 0.45))
            var o = 0.0, y: CGFloat = 0, c = -1, faint = 0.30
            switch look {
            case .rise:
                faint = 0.24
                o = faint + on * (1 - faint - 0.20 * past)
                if !still, t < at + 1.2 { y = -0.10 * em * CGFloat(1 - LyricsEase.spring(t - at, response: 0.34, damping: 0.55)) }
            case .light:
                o = faint + on * (0.70 - 0.24 * past)
                if !still, t > at, t < next + 0.45 { y = 0.07 * em * CGFloat(LyricsEase.spring(t - at, response: 0.3, damping: 0.7) * (1 - past)) }
            case .tint(let plain, let hot):
                faint = 0.36
                o = faint + on * (1 - faint)
                c = Int(((1 - past) * on * 8).rounded())
                if ramp.isEmpty { ramp = (0...8).map { plain.mixed(hot, Double($0) / 8).cg } }
            }
            let swell = letters[i] == nil || still ? 0 : p.voice.swell(t), wider = CGFloat(swell * spread) * p.width
            if let own = letters[i] {
                // Lit letter by letter as it's sung; and while the note lasts they ride a wave.
                let n = Double(own.count), sung = p.voice.sung(t) * (n + 0.6)
                for (k, l) in own.enumerated() {
                    let lit = LyricsEase.smooth(sung - Double(k)), shown = past > 0 || t >= p.voice.end ? 1 : Float(1 - on * 0.5 * (1 - lit))
                    if l.layer.opacity != shown { l.layer.opacity = shown }
                    let wave = swell > 0 ? 0.5 + 0.5 * sin((t - p.voice.start) * 2 * .pi / 1.5 - Double(k) * 0.80) : 0
                    let big = CGFloat(1 + swell * (0.08 + 0.12 * wave))
                    let to = CGPoint(x: l.x + (l.x / max(p.width, 1) - (rtl ? 1 : 0)) * wider, y: em * CGFloat(swell * 0.17 * wave))
                    if l.layer.position != to { l.layer.position = to }
                    if l.layer.transform.m11 != big { l.layer.setAffineTransform(CGAffineTransform(scaleX: big, y: big)) }
                    if c != posed[i].c, c >= 0 { l.layer.fillColor = ramp[c] }
                }
            }
            if posed[i].o != Float(o) { words[i].opacity = Float(o); posed[i].o = Float(o) }
            if posed[i].y != y || posed[i].x != push { words[i].position = CGPoint(x: home[i].x + push, y: home[i].y + y); posed[i].y = y; posed[i].x = push }
            if c != posed[i].c { (words[i] as? CAShapeLayer)?.fillColor = ramp[c]; posed[i].c = c }
            push += rtl ? -wider : wider
        }
    }

    // Setting

    private static func width(_ s: String, _ f: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f as NSFont])), nil, nil, nil))
    }

    /// Scripts written without spaces may break between any two characters.
    private static func breaks(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        switch v {
        case 0x0E00...0x0FFF, 0x1000...0x109F, 0x1780...0x17FF, 0x2E80...0x312F, 0x31A0...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF: return true
        default: return false
        }
    }
    private static let closers = Set("、。，．・：；？！）」』】〕〉》’”…ーぁぃぅぇぉっゃゅょァィゥェォッャュョ々!?,.)")
    private static let openers = Set("（「『【〔〈《‘“(")

    static func isRTL(_ s: String) -> Bool {
        for u in s.unicodeScalars where u.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(u.value) || (0xFB1D...0xFDFF).contains(u.value) || (0xFE70...0xFEFF).contains(u.value)
        }
        return false
    }

    private static func split(_ line: LyricsTrack.Line, _ voices: [LyricsFeel.Voice]) -> [Piece] {
        var out: [Piece] = []
        for (w, v) in zip(line.words, voices) {
            let text = String(w.text.map { $0.isNewline || $0 == "\t" ? " " : $0 })
            var runs: [String] = [], open = false
            for c in text {
                if breaks(c) || runs.last?.last.map(breaks) == true {
                    if !runs.isEmpty, open || closers.contains(c) { runs[runs.count - 1].append(c) } else { runs.append(String(c)) }
                } else if runs.isEmpty { runs.append(String(c)) } else { runs[runs.count - 1].append(c) }
                open = openers.contains(c)
            }
            // No space between two characters of a script that doesn't use them.
            let joins = out.last?.text.last.map(breaks) == true && text.first.map(breaks) == true
            out += spread(runs, w.start, w.end, v, glued: joins)
        }
        return out
    }

    /// A word's parts, each with its share of the word's time.
    private static func spread(_ runs: [String], _ start: Double, _ end: Double, _ voice: LyricsFeel.Voice, glued: Bool) -> [Piece] {
        if runs.count == 1 { return [Piece(text: runs[0], start: start, end: end, glued: glued, voice: voice)] }
        let total = Double(max(runs.reduce(0) { $0 + $1.count }, 1))
        var at = 0.0
        return runs.enumerated().map { i, r in
            let a = start + (end - start) * at / total
            at += Double(r.count)
            let b = start + (end - start) * at / total
            return Piece(text: r, start: a, end: b, glued: i > 0 || glued, voice: LyricsFeel.Voice(start: a, end: b, held: LyricsEase.smooth((b - a - 0.9) / 0.9)))
        }
    }

    private static func broken(_ p: Piece, _ f: CTFont, _ width: CGFloat) -> [Piece] {
        if isRTL(p.text) { return [p] }      // joined letters: it shrinks
        var runs = [""]
        for c in p.text {
            if !runs[runs.count - 1].isEmpty, Self.width(runs[runs.count - 1] + String(c), f) > width { runs.append("") }
            runs[runs.count - 1].append(c)
        }
        return spread(runs, p.start, p.end, p.voice, glued: p.glued)
    }

    /// LyricsText.wrap, minding the pieces that take no space between them.
    private static func wrap(_ parts: [Piece], space: CGFloat, width: CGFloat) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat]) {
        func lay(_ limit: CGFloat) -> (place: [(line: Int, x: CGFloat)], lines: [CGFloat]) {
            var place: [(line: Int, x: CGFloat)] = [], lines: [CGFloat] = [], x: CGFloat = 0
            for (i, p) in parts.enumerated() {
                let gap = i == 0 || x == 0 || p.glued ? 0 : space
                if x > 0, x + gap + p.width > limit { lines.append(x); x = 0; place.append((lines.count, 0)); x = p.width; continue }
                place.append((lines.count, x + gap))
                x += gap + p.width
            }
            if !parts.isEmpty { lines.append(x) }
            return (place, lines)
        }
        let loose = lay(width)
        guard loose.lines.count > 1 else { return loose }
        var lo = parts.map(\.width).max() ?? 0, hi = width
        for _ in 0..<12 { let m = (lo + hi) / 2; if lay(m).lines.count <= loose.lines.count { hi = m } else { lo = m } }
        return lay(hi)
    }
}

// MARK: - Drawing

enum PhoneKit {
    /// A run of type as outlines, or as a picture where the font has only pictures (emoji).
    static func type(_ s: String, font: CTFont, color: RGBA, scale: CGFloat) -> (layer: CALayer, width: CGFloat, descent: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font as NSFont, .foregroundColor: NSColor(cgColor: color.cg) ?? .white]))
        let pictures = (CTLineGetGlyphRuns(line) as! [CTRun]).contains { run in
            let f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            return CTFontGetSymbolicTraits(f).contains(.traitColorGlyphs)
        }
        guard pictures else {
            let o = LyricsText.outline(s, font: font)
            return (LyricsText.layer(o, color: color, scale: scale), o.width, o.descent)
        }
        var a: CGFloat = 0, d: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, nil))
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: max(w, 1), height: max(a + d, 1))
        l.contentsScale = scale
        l.contents = picture(l.bounds.size, scale) { c in c.textPosition = CGPoint(x: 0, y: d); CTLineDraw(line, c) }
        return (l, w, d)
    }

    static func picture(_ size: CGSize, _ scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: max(Int((size.width * scale).rounded(.up)), 1), height: max(Int((size.height * scale).rounded(.up)), 1),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        draw(c)
        return c.makeImage()
    }

    /// Small type on one line, no wider than `width`: it shrinks a little, then loses its end.
    static func label(_ s: String, size: CGFloat, weight: NSFont.Weight, color: RGBA, scale: CGFloat, width: CGFloat = .infinity) -> CALayer {
        var text = s, font = LyricsText.font(.system, size: size, weight: weight)
        func wide() -> CGFloat { CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font as NSFont])), nil, nil, nil)) }
        let w = wide()
        if w > width {
            font = LyricsText.font(.system, size: size * max(width / w, 0.75), weight: weight)
            while wide() > width, text.count > 2 { text = String(text.dropLast(text.hasSuffix("…") ? 2 : 1)) + "…" }
        }
        return type(text, font: font, color: color, scale: scale).layer
    }

    private static let symbols = NSCache<NSString, CGImage>()

    /// A generic system symbol, centred in a square `box` wide.
    static func symbol(_ name: String, box: CGFloat, color: RGBA, scale: CGFloat) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: box, height: box)
        l.contentsScale = scale
        let key = "\(name)|\(box)|\(scale)|\(color)" as NSString
        if let i = symbols.object(forKey: key) { l.contents = i; return l }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: box * 0.8, weight: .semibold)) else { return l }
        let k = min(box / max(image.size.width, 1), box / max(image.size.height, 1), 1)
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let made = picture(l.bounds.size, scale) { c in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            image.draw(in: CGRect(x: (box - size.width) / 2, y: (box - size.height) / 2, width: size.width, height: size.height))
            NSGraphicsContext.restoreGraphicsState()
            c.setBlendMode(.sourceAtop)
            c.setFillColor(color.cg)
            c.fill(l.bounds)
        }
        if let made { symbols.setObject(made, forKey: key); l.contents = made }
        return l
    }

    static func box(_ size: CGSize, radius: CGFloat, color: RGBA) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(origin: .zero, size: size)
        l.cornerRadius = min(radius, size.width / 2, size.height / 2)
        l.cornerCurve = .continuous
        l.backgroundColor = color.cg
        return l
    }

    /// A rounded box with a radius for each corner: bottom-left, bottom-right, top-right, top-left.
    static func rounded(_ r: CGRect, _ bl: CGFloat, _ br: CGFloat, _ tr: CGFloat, _ tl: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.midY), radius: br)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.midX, y: r.maxY), radius: tr)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.midY), radius: tl)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.midX, y: r.minY), radius: bl)
        p.closeSubpath()
        return p
    }

    static func shape(_ path: CGPath, fill: RGBA?, scale: CGFloat) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.path = path
        l.fillColor = fill?.cg
        l.contentsScale = scale
        return l
    }

    /// A dark ground for small type that sits on the backdrop itself: nothing on black, and
    /// enough to read by over a picture or a light desktop.
    static func ground(_ r: CGRect, radius: CGFloat, _ c: LyricSceneContext) -> CALayer {
        let l = box(r.size, radius: radius, color: RGBA(0, 0, 0, c.overDesktop ? 0.78 : 0.42))
        l.position = CGPoint(x: r.midX, y: r.midY)
        return l
    }

    /// The song's cover cut to a rounded square; without one, its colours and a note.
    static func cover(_ c: LyricSceneContext, side: CGFloat, radius: CGFloat, round: Bool = false) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        l.contentsScale = c.scale
        l.contents = picture(l.bounds.size, c.scale) { g in
            g.addPath(CGPath(roundedRect: l.bounds, cornerWidth: round ? side / 2 : radius, cornerHeight: round ? side / 2 : radius, transform: nil))
            g.clip()
            if let art = c.artwork {
                g.interpolationQuality = .high
                let w = CGFloat(art.width), h = CGFloat(art.height), k = side / max(min(w, h), 1)
                g.draw(art, in: CGRect(x: (side - w * k) / 2, y: (side - h * k) / 2, width: w * k, height: h * k))
                return
            }
            let a = c.colors.highlight.mixed(.black, 0.25), b = (c.colors.accent ?? c.colors.highlight).mixed(.black, 0.62)
            if let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [a.cg, b.cg] as CFArray, locations: nil) {
                g.drawLinearGradient(fall, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
            }
        }
        if c.artwork == nil {
            let note = symbol("music.note", box: side * 0.5, color: RGBA(1, 1, 1, 0.92), scale: c.scale)
            note.position = CGPoint(x: side / 2, y: side / 2)
            l.addSublayer(note)
        }
        return l
    }

    /// The soft shadow of a rounded box, baked small: `spill` is how far it reaches. It's stretched with the box.
    static func shade(_ size: CGSize, radius: CGFloat, spill: CGFloat, alpha: Double) -> CALayer {
        let l = CALayer(), k = min(1, 220 / max(size.width, size.height)), full = CGSize(width: size.width + 2 * spill, height: size.height + 2 * spill)
        l.bounds = CGRect(origin: .zero, size: full)
        l.contents = picture(full, k) { g in
            // Drawn off the picture, so only its shadow is in it.
            let away = full.width * 3
            g.setShadow(offset: CGSize(width: away * k, height: 0), blur: spill * k, color: CGColor(gray: 0, alpha: alpha))
            g.setFillColor(CGColor(gray: 0, alpha: 1))
            let r = min(radius, size.width / 2, size.height / 2)
            g.addPath(CGPath(roundedRect: CGRect(x: spill - away, y: spill, width: size.width, height: size.height), cornerWidth: r, cornerHeight: r, transform: nil))
            g.fillPath()
        }
        return l
    }

    /// A box with a light falling on it from above.
    static func panel(_ size: CGSize, radius: CGFloat, top: RGBA, bottom: RGBA) -> CAGradientLayer {
        let l = CAGradientLayer()
        l.bounds = CGRect(origin: .zero, size: size)
        l.cornerRadius = min(radius, size.width / 2, size.height / 2)
        l.cornerCurve = .continuous
        l.startPoint = CGPoint(x: 0.5, y: 0); l.endPoint = CGPoint(x: 0.5, y: 1)
        l.colors = [bottom.cg, top.cg]
        return l
    }

    /// A round glow, brightest in the middle.
    static func glow(_ d: CGFloat, color: RGBA) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        l.contents = picture(CGSize(width: 128, height: 128), 1) { c in pool(c, CGPoint(x: 64, y: 64), 64, color) }
        return l
    }
    static func pool(_ c: CGContext, _ at: CGPoint, _ r: CGFloat, _ color: RGBA) {
        // Eased, so it has no edge and no hard middle.
        let stops = (0...8).map { k -> CGColor in let x = 1 - Double(k) / 8; return RGBA(color.r, color.g, color.b, color.a * x * x * (3 - 2 * x)).cg }
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: nil) else { return }
        c.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: r, options: [])
    }

    /// The scene's clock: the song begins on a late evening of its own, told the way this Mac tells the time.
    static func clock(_ t: Double, seed: UInt64) -> String {
        let m = 21 * 60 + 8 + Int(seed % 140) + Int(max(t, 0) / 60), h = m / 60 % 24
        return twelveHours ? String(format: "%d:%02d\u{202F}%@", (h + 11) % 12 + 1, m % 60, h < 12 ? "AM" : "PM") : String(format: "%d:%02d", h, m % 60)
    }
    private static let twelveHours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false

    /// What's around the words waits for the host's title card to leave.
    static func arrival(_ t: Double, first: Double) -> Double {
        first < 2 ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: first - 0.8, 0.6))
    }
}

/// Figures that change every frame: one path, put together from glyphs kept ready.
final class PhoneFigures {
    let layer = CAShapeLayer()
    private let glyphs: [Character: (path: CGPath, width: CGFloat)]
    private let fromRight: Bool
    private var shown = ""

    init(size: CGFloat, weight: NSFont.Weight, color: RGBA, scale: CGFloat, fromRight: Bool, extra: String = "") {
        let font: CTFont = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        var g: [Character: (CGPath, CGFloat)] = [:]
        for c in "0123456789$.,-" + extra { let o = LyricsText.outline(String(c), font: font); g[c] = (o.path, o.width) }
        glyphs = g
        self.fromRight = fromRight
        layer.fillColor = color.cg
        layer.contentsScale = scale
    }

    func set(_ s: String) {
        guard s != shown else { return }
        shown = s
        let p = CGMutablePath()
        var x: CGFloat = fromRight ? -s.reduce(0) { $0 + (glyphs[$1]?.width ?? 0) } : 0
        for c in s { if let g = glyphs[c] { p.addPath(g.path, transform: CGAffineTransform(translationX: x, y: 0)); x += g.width } }
        layer.path = p
    }
}

/// The lines near the cursor, in order, built as they come and dropped as they go.
final class PhoneDeck<Node> {
    let layer = CALayer()
    private(set) var nodes: [Int: (node: Node, layer: CALayer)] = [:]
    /// Later lines over earlier ones, or under them.
    private let newestOnTop: Bool
    private let make: (Int) -> (Node, CALayer)
    private let drop: (Node) -> Void

    init(newestOnTop: Bool = true, make: @escaping (Int) -> (Node, CALayer), drop: @escaping (Node) -> Void) {
        self.newestOnTop = newestOnTop; self.make = make; self.drop = drop
    }

    func show(_ range: Range<Int>) {
        for (i, n) in nodes where !range.contains(i) { n.layer.removeFromSuperlayer(); drop(n.node); nodes[i] = nil }
        for i in range where nodes[i] == nil {
            let (n, l) = make(i)
            let under = nodes.keys.filter { newestOnTop ? $0 < i : $0 > i }.count
            layer.insertSublayer(l, at: UInt32(under))
            nodes[i] = (n, l)
        }
    }
}

extension CALayer {
    func fade(_ o: Double) {
        let f = Float(min(max(o, 0), 1))
        if opacity != f { opacity = f }
        if isHidden != (f <= 0) { isHidden = f <= 0 }
    }
    func put(_ p: CGPoint) { if position != p { position = p } }
    func size(_ x: CGFloat, _ y: CGFloat) {
        let m = CGAffineTransform(scaleX: x, y: y)
        if affineTransform() != m { setAffineTransform(m) }
    }
}

/// Without motion the screens don't scroll: they fill from the top, then start afresh.
struct PhonePages {
    var page: [Int] = [], offset: [CGFloat] = []
    /// `advance` is what each item pushes the next by, `full` what it needs itself.
    init(advance: [CGFloat], full: [CGFloat], room: CGFloat) {
        var p = 0, y: CGFloat = 0
        for i in advance.indices {
            if y > 0, y + full[i] > room { p += 1; y = 0 }
            page.append(p); offset.append(y)
            y += advance[i]
        }
    }
}

/// How many lines have started by `t`.
func started(_ starts: [Double], _ t: Double) -> Int {
    var lo = 0, hi = starts.count
    while lo < hi { let m = (lo + hi) / 2; if starts[m] <= t { lo = m + 1 } else { hi = m } }
    return lo
}
