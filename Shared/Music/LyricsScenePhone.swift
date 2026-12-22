//  LyricsScenePhone.swift — the lyrics styles that are screens on a phone: Messages, Payments,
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
private final class PhoneText {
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

private enum PhoneKit {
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

    /// The scene's clock: the song begins on a late evening of its own.
    static func clock(_ t: Double, seed: UInt64) -> String {
        let m = 21 * 60 + 8 + Int(seed % 140) + Int(max(t, 0) / 60)
        return String(format: "%d:%02d", m / 60 % 24, m % 60)
    }

    /// What's around the words waits for the host's title card to leave.
    static func arrival(_ t: Double, first: Double) -> Double {
        first < 2 ? 1 : LyricsEase.smooth(LyricsEase.ramp(t, from: first - 0.8, 0.6))
    }
}

/// Figures that change every frame: one path, put together from glyphs kept ready.
private final class PhoneFigures {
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
private final class PhoneDeck<Node> {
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
    fileprivate func fade(_ o: Double) {
        let f = Float(min(max(o, 0), 1))
        if opacity != f { opacity = f }
        if isHidden != (f <= 0) { isHidden = f <= 0 }
    }
    fileprivate func put(_ p: CGPoint) { if position != p { position = p } }
    fileprivate func size(_ x: CGFloat, _ y: CGFloat) {
        let m = CGAffineTransform(scaleX: x, y: y)
        if affineTransform() != m { setAffineTransform(m) }
    }
}

/// Without motion the screens don't scroll: they fill from the top, then start afresh.
private struct PhonePages {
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
private func started(_ starts: [Double], _ t: Double) -> Int {
    var lo = 0, hi = starts.count
    while lo < hi { let m = (lo + hi) / 2; if starts[m] <= t { lo = m + 1 } else { hi = m } }
    return lo
}

// MARK: - Messages

final class ThreadLyricScene: LyricScene {
    private enum Ink {
        static let text = RGBA(1, 1, 1), small = RGBA(0.56, 0.57, 0.62), dots = RGBA(1, 1, 1)
        // The colours belong to the screen, not the bubble: lighter high up, deeper low down.
        static let mine = (top: RGBA(0.27, 0.62, 1.0), bottom: RGBA(0.03, 0.33, 0.95))
        static let theirs = (top: RGBA(0.245, 0.255, 0.295), bottom: RGBA(0.140, 0.148, 0.180))
    }

    private struct Bubble {
        var text: PhoneText
        var size: CGSize
        var mine: Bool
        /// Last of its run: it has the tail.
        var speaks: Bool
        /// A line of the chorus, said loud.
        var loud: Bool
        var reaction: String?, reactAt: Double
        var delivered: Bool
        var stamp: String?
        /// Where its top is in the thread, and what it adds to the thread's length.
        var top: CGFloat, advance: CGFloat
        var at: Double
        /// When the dots show before it.
        var typing: Double?
        var stampAt: Double
        var stampHeight: CGFloat
        var line: LyricsTrack.Line
        /// Its corners, and the size of its tail.
        var radius: CGFloat, curl: CGFloat, pad: CGSize
    }

    private final class Node {
        let box: CALayer, body: CAGradientLayer, words: CALayer, text: PhoneText
        var tail: CAShapeLayer?, stamp: CALayer?, reaction: CALayer?, delivered: CALayer?
        var tone = (-1, -1)
        init(box: CALayer, body: CAGradientLayer, words: CALayer, text: PhoneText) { self.box = box; self.body = body; self.words = words; self.text = text }
    }

    private var bubbles: [Bubble] = []
    private var starts: [Double] = []
    private var deck: PhoneDeck<Node>!
    private let header = CALayer(), headerBack = CALayer(), typing = CALayer()
    private var typingBody: CAGradientLayer!, typingTail: [CAShapeLayer] = []
    private var dots: [CALayer] = [], ready: [CALayer] = []
    private var column = CGRect.zero, floor: CGFloat = 0, dotsHeight: CGFloat = 0, small: CGFloat = 0, lid: CGFloat = 0, clear: CGFloat = 0
    private var pages: PhonePages?
    private var tones: (mine: [CGColor], theirs: [CGColor]) = ([], [])
    /// The song itself, sent when it's over.
    private var coda: (size: CGSize, top: CGFloat, advance: CGFloat, at: Double, mine: Bool, alone: Bool)?
    private var codaLayer: CALayer?
    private static let lead = 0.16

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        let u = c.unit, s = c.safe
        small = min(max(c.typeScale, 0.8), 1.25) * 0.025 * u
        let plain = (c.isWide ? 0.098 : 0.074) * u * c.typeScale
        // On a desk of displays one side of the conversation is on each half.
        let wide = c.isWide ? min(s.width * 0.80, 3.4 * u) : min(s.width * 0.98, 1.44 * u)
        column = CGRect(x: s.midX - wide / 2, y: s.minY, width: wide, height: s.height)
        floor = s.minY + 0.030 * s.height
        dotsHeight = plain * 1.84
        lid = 0.078 * u * min(max(c.typeScale, 0.85), 1.15)
        clear = lid + (c.overDesktop ? small * 0.6 : 0)      // the header's ground hangs a little lower
        tones = ((0..<64).map { Ink.mine.bottom.mixed(Ink.mine.top, Double($0) / 63).cg }, (0..<64).map { Ink.theirs.bottom.mixed(Ink.theirs.top, Double($0) / 63).cg })

        var coin = LyricsSeed(c.seed, 1)
        var side = coin.next() < 0.5, left = 0, lastReaction = -3, lastStamp = 0, y: CGFloat = 0
        let lines = track.lines
        // Whose each line is: runs of one to three.
        var mine: [Bool] = []
        for i in lines.indices {
            if left == 0 {
                side.toggle()
                var r = LyricsSeed(c.seed, 1000 + i)
                let k = r.next()
                left = k < 0.42 ? 1 : k < 0.86 ? 2 : 3
            }
            left -= 1
            mine.append(side)
        }
        for (i, line) in lines.enumerated() {
            var r = LyricsSeed(c.seed, 5000 + i)
            let loud = feel.chorus[i], em = plain * (loud ? 1.30 : 1), pad = CGSize(width: 0.52 * em, height: 0.32 * em)
            let most = (c.isWide ? wide * 0.47 : wide * min((loud ? 0.84 : 0.78) * max(c.typeScale, 1), 0.92)) - 2 * pad.width
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: most, height: s.height * 0.58 - 2 * pad.height)
            let row = 1.84 * text.em
            let size = CGSize(width: max(text.size.width + 2 * pad.width, row * 1.05), height: text.size.height + 2 * pad.height)
            let before = i > 0 ? lines[i - 1].end : 0, quiet = line.start - before
            let at = max(line.start - Self.lead, i > 0 ? lines[i - 1].start + 0.05 : 0)
            let ends = i + 1 < lines.count ? lines[i + 1].start : .infinity
            let dots: Double? = i == 0 ? (line.start > 1.2 ? max(line.start - 2.4, line.start < 2 ? 0.1 : line.start - 0.8) : nil)
                : quiet > 1.1 ? before + 0.45 : nil
            var stamp: String?
            if i > 0, quiet > 4 || (i - lastStamp > 7 && r.next() < 0.4) { stamp = "Today \(PhoneKit.clock(line.start, seed: c.seed))"; lastStamp = i }
            var reaction: String?, reactAt = line.end + 0.35
            if i - lastReaction > 2, line.words.count > 2, r.next() < 0.34 {
                reaction = ["heart.fill", "hand.thumbsup.fill", "star.fill", "sparkles", "exclamationmark.2"][Int(r.next() * 5)]
                lastReaction = i
            }
            if loud {        // it comes while the last word still rings
                reaction = reaction ?? ["heart.fill", "heart.fill", "sparkles", "star.fill"][Int(r.next() * 4)]
                reactAt = min((line.words.last?.start ?? line.start) + 0.45, line.end + 0.35)
            }
            let speaks = i + 1 == lines.count || mine[i + 1] != mine[i]
            let delivered = mine[i] && speaks && ends - line.end > 0.9 && r.next() < 0.75
            let stampHeight = stamp == nil ? 0 : small * 2.6
            var gap = i == 0 ? 0 : (stamp != nil ? 0.004 * u : mine[i] == mine[i - 1] ? 0.009 * u : 0.036 * u)
            if reaction != nil { gap += 0.026 * u }
            let advance = stampHeight + gap + size.height
            bubbles.append(Bubble(text: text, size: size, mine: mine[i], speaks: speaks, loud: loud, reaction: reaction, reactAt: reactAt, delivered: delivered, stamp: stamp,
                                  top: y + stampHeight + gap, advance: advance, at: at, typing: dots, stampAt: dots ?? at, stampHeight: stampHeight, line: line,
                                  radius: 0.60 * text.em, curl: 0.78 * text.em, pad: pad))
            y += advance + (delivered ? small * 1.7 : 0)
            starts.append(dots ?? at)
        }
        if let r = feel.rests.last, r.isLast, let last = bubbles.last {
            // This picture stays up, so the last line rests whole above the song, or goes when there's no room for both.
            let gap = 0.036 * u, room = s.maxY - clear - (last.reaction == nil ? 0.012 : 0.036) * u - floor - last.size.height - (last.delivered ? small * 1.7 : 0) - gap - small * 4.4
            let most = min(0.36 * u, s.height * 0.42, wide * 0.5), art = room > most * 0.62 ? min(most, room) : most
            let size = CGSize(width: art, height: art + small * 4.4)
            coda = (size, y + gap, size.height + gap, r.start + 2.2, !last.mine, art > room)
        }
        if c.reduceMotion {
            var sizes = bubbles.map { $0.advance + ($0.delivered ? small * 1.7 : 0) }
            if let coda { sizes.append(coda.advance) }
            pages = PhonePages(advance: sizes, full: sizes, room: s.maxY - lid - 0.02 * u - s.minY)
        }

        // Symbols come from disk the first time, too slow for a frame: they're read now.
        ready = Set(bubbles.compactMap(\.reaction)).map { reactionMark($0, blue: true) }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)

        // Whose thread it is: the song.
        let d = lid * 0.92, disc: CALayer
        if c.artwork != nil { disc = PhoneKit.cover(c, side: d, radius: d / 2, round: true) } else {
            disc = PhoneKit.panel(CGSize(width: d, height: d), radius: d / 2, top: Ink.mine.top.mixed(.black, 0.12), bottom: Ink.mine.bottom.mixed(.black, 0.30))
            disc.cornerCurve = .circular
            let initial = PhoneKit.label(String((c.artist.isEmpty ? c.title : c.artist).first ?? "♪").uppercased(), size: d * 0.5, weight: .bold, color: Ink.text, scale: c.scale)
            initial.position = CGPoint(x: d / 2, y: d / 2)
            disc.addSublayer(initial)
        }
        let name = PhoneKit.label(c.title, size: small * 1.22, weight: .semibold, color: RGBA(0.94, 0.94, 0.96), scale: c.scale, width: wide * 0.6)
        let who = c.artist.isEmpty ? nil : PhoneKit.label(c.artist, size: small, weight: .medium, color: Ink.small.mixed(.white, 0.12), scale: c.scale, width: wide * 0.6)
        let words = max(name.bounds.width, who?.bounds.width ?? 0), all = d + small * 0.75 + words, y0 = s.maxY - d / 2, x = s.midX - all / 2
        disc.position = CGPoint(x: x + d / 2, y: y0)
        name.position = CGPoint(x: x + all - words + name.bounds.width / 2, y: who == nil ? y0 : y0 + small * 0.68)
        who?.position = CGPoint(x: x + all - words + (who?.bounds.width ?? 0) / 2, y: y0 - small * 0.72)
        headerBack.addSublayer(PhoneKit.ground(CGRect(x: x - small * 0.3, y: s.maxY - d - small * 0.3, width: all + small * 1.4, height: d + small * 0.6), radius: d, c))
        for l in [disc, name, who] { if let l { header.addSublayer(l) } }
        // On its own stage the thread runs over the header's ground, which would nibble a passing reaction; over the desktop the name needs it on top.
        root.insertSublayer(headerBack, at: c.overDesktop ? UInt32(root.sublayers?.count ?? 0) : 0)
        root.addSublayer(header)

        let h = dotsHeight
        typing.bounds = CGRect(x: 0, y: 0, width: h * 1.42, height: h)
        typing.anchorPoint = .zero
        typingTail = [false, true].map { right in PhoneKit.shape(Self.tail(typing.bounds.size, h * 0.44, right: right), fill: .white, scale: c.scale) }
        typingBody = PhoneKit.panel(typing.bounds.size, radius: h / 2, top: .white, bottom: .white)
        typingBody.cornerCurve = .circular
        typingBody.position = CGPoint(x: h * 0.71, y: h / 2)
        for l in typingTail + [typingBody!] { typing.addSublayer(l) }
        for k in 0..<3 {
            let dot = PhoneKit.box(CGSize(width: h * 0.17, height: h * 0.17), radius: h, color: Ink.dots)
            dot.cornerCurve = .circular
            dot.position = CGPoint(x: h * (0.71 + 0.29 * CGFloat(k - 1)), y: h / 2)
            typing.addSublayer(dot)
            dots.append(dot)
        }
        typing.isHidden = true
        root.addSublayer(typing)
    }

    /// The curl a bubble speaks from: it leaves the side, runs out to a point and comes back under the bubble's foot.
    private static func tail(_ size: CGSize, _ r: CGFloat, right: Bool) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: 1.05 * r))
        p.addCurve(to: CGPoint(x: 0.36 * r, y: 0.005 * r), control1: CGPoint(x: -0.01 * r, y: 0.50 * r), control2: CGPoint(x: 0.10 * r, y: 0.17 * r))
        p.addCurve(to: CGPoint(x: -0.60 * r, y: 0.030 * r), control1: CGPoint(x: 0.06 * r, y: -0.030 * r), control2: CGPoint(x: -0.20 * r, y: 0.090 * r))
        p.addLine(to: CGPoint(x: -0.95 * r, y: 0.10 * r))
        p.addLine(to: CGPoint(x: -0.95 * r, y: 1.05 * r))
        p.closeSubpath()
        var m = right ? CGAffineTransform(translationX: size.width, y: 0) : CGAffineTransform(scaleX: -1, y: 1)
        return p.copy(using: &m) ?? p
    }
    /// How far the tail reaches past the bubble's side.
    private func reach(_ r: CGFloat) -> CGFloat { 0.36 * r }

    private func make(_ i: Int) -> (Node, CALayer) {
        let b = bubbles[i], c = context, holder = CALayer(), box = CALayer()
        box.bounds = CGRect(origin: .zero, size: b.size)
        // It grows out of the corner it speaks from.
        box.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
        let body = PhoneKit.panel(b.size, radius: b.radius, top: .black, bottom: .black)
        body.anchorPoint = .zero
        let words = b.text.build(color: Ink.text, scale: c.scale), n = Node(box: box, body: body, words: words, text: b.text)
        if b.speaks {
            let t = PhoneKit.shape(Self.tail(b.size, b.curl, right: b.mine), fill: nil, scale: c.scale)
            box.addSublayer(t); n.tail = t
        }
        box.addSublayer(body); box.addSublayer(words)
        holder.addSublayer(box)
        if let s = b.reaction {
            let d = reactionSize * (b.loud ? 1.2 : 1)
            // Whoever didn't write it reacts, in their colour.
            let disc = PhoneKit.box(CGSize(width: d, height: d), radius: d, color: b.mine ? RGBA(0.26, 0.275, 0.32) : RGBA(0.08, 0.38, 0.92))
            disc.cornerCurve = .circular
            disc.borderColor = RGBA.black.cg
            disc.borderWidth = d * 0.07
            let mark = reactionMark(s, blue: !b.mine)
            mark.position = CGPoint(x: d / 2, y: d / 2)
            mark.setAffineTransform(CGAffineTransform(scaleX: d / reactionSize, y: d / reactionSize))
            disc.addSublayer(mark)
            box.addSublayer(disc)
            n.reaction = disc
        }
        if let s = b.stamp {
            let l = onGround(PhoneKit.label(s, size: small, weight: .medium, color: Ink.small, scale: c.scale), small)
            holder.addSublayer(l); n.stamp = l
        }
        if b.delivered {
            let l = onGround(PhoneKit.label("Delivered", size: small * 0.9, weight: .medium, color: Ink.small, scale: c.scale), small * 0.9)
            holder.addSublayer(l); n.delivered = l
        }
        return (n, holder)
    }

    /// The song as a message: its cover, its name and who it's by.
    private func makeCoda(_ size: CGSize, mine: Bool) -> CALayer {
        let c = context, l = CALayer(), r = small * 1.1, foot = size.height - size.width
        let type = small * min(1, size.width / (0.27 * c.unit)), pad = type * 0.9      // a small card has small print, not a cut title
        l.bounds = CGRect(origin: .zero, size: size)
        l.anchorPoint = CGPoint(x: mine ? 1 : 0, y: 0)
        let tone = mine ? Ink.mine : Ink.theirs
        l.addSublayer(PhoneKit.shape(Self.tail(size, r, right: mine), fill: tone.bottom.mixed(tone.top, 0.10), scale: c.scale))
        let body = PhoneKit.panel(size, radius: r, top: tone.bottom.mixed(tone.top, 0.45), bottom: tone.bottom.mixed(tone.top, 0.10))
        body.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // The cover's lower corners are square: it sits on its caption.
        let art = PhoneKit.cover(c, side: size.width, radius: 0)
        art.cornerRadius = r; art.cornerCurve = .continuous; art.masksToBounds = true
        art.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        art.position = CGPoint(x: size.width / 2, y: foot + size.width / 2)
        l.addSublayer(body); l.addSublayer(art)
        let name = PhoneKit.label(c.title, size: type * 1.22, weight: .semibold, color: Ink.text, scale: c.scale, width: size.width - 2 * pad)
        let who = PhoneKit.label(c.artist, size: type, weight: .medium, color: RGBA(1, 1, 1, 0.66), scale: c.scale, width: size.width - 2 * pad)
        name.position = CGPoint(x: pad + name.bounds.width / 2, y: foot / 2 + (c.artist.isEmpty ? 0 : type * 0.70))
        who.position = CGPoint(x: pad + who.bounds.width / 2, y: foot / 2 - type * 0.78)
        l.addSublayer(name); if !c.artist.isEmpty { l.addSublayer(who) }
        return l
    }

    private var reactionSize: CGFloat { 0.074 * context.unit * min(max(context.typeScale, 0.8), 1.2) }
    private func reactionMark(_ s: String, blue: Bool) -> CALayer {
        PhoneKit.symbol(s, box: reactionSize * 0.52, color: s == "heart.fill" ? (blue ? RGBA(1, 0.72, 0.78) : RGBA(1, 0.44, 0.50)) : RGBA(1, 0.82, 0.38), scale: context.scale)
    }

    private func onGround(_ type: CALayer, _ em: CGFloat) -> CALayer {
        let l = CALayer(), b = CGRect(x: 0, y: 0, width: type.bounds.width + em * 1.1, height: em * 1.5)
        l.bounds = b
        l.addSublayer(PhoneKit.ground(b, radius: em, context))
        type.position = CGPoint(x: b.midX, y: b.midY)
        l.addSublayer(type)
        return l
    }

    private func spring(_ x: Double, _ response: Double, _ damping: Double) -> Double {
        x <= 0 ? 0 : x > 2.5 ? 1 : LyricsEase.spring(x, response: response, damping: damping)
    }
    private func tone(_ y: CGFloat) -> Int { min(max(Int((y - context.safe.minY) / max(context.safe.height, 1) * 63), 0), 63) }
    /// When the item after the lines before it starts to come (the song's own bubble is the last).
    private func comes(_ i: Int) -> Double { i < bubbles.count ? bubbles[i].stampAt : coda?.at ?? .infinity }

    override func render(at t: Double) {
        guard !bubbles.isEmpty else { return }
        let c = context, u = c.unit, s = c.safe, still = c.reduceMotion
        let n = started(starts, t), now = n - 1
        let arrived = PhoneKit.arrival(t, first: track.lines[0].start)
        header.fade(arrived); headerBack.fade(arrived)
        // How far the thread has been pushed up, for the bubble `i`: each arrival shoves the one
        // above it, and the shove takes a moment to travel up the stack.
        let from = max(n - 9, 0), last = bubbles[..<n].last
        let sent = coda.map { n == bubbles.count && t >= $0.at } ?? false
        // A held note: its bubble gives, and leans on the ones above.
        let swell = last.map { still ? 0 : $0.text.swell(t) } ?? 0, taller = CGFloat(swell) * 0.17 * (last?.text.em ?? 0)
        // A loud line lands far too big, then sits down; the ones above make room for that too.
        let burst = last.map { b -> Double in
            guard b.loud, !still else { return 1 }
            let most = min(1.42, Double((column.width - reach(b.curl)) / b.size.width), Double(s.height * 0.5 / b.size.height)), x = t - b.at
            return 1 + max(most - 1, 0) * (1 - LyricsEase.smooth((x - 0.20) / 0.62)) * LyricsEase.smooth(x / 0.22)
        } ?? 1, boom = CGFloat(burst - 1) * (last?.size.height ?? 0)
        func scroll(_ i: Int) -> CGFloat {
            guard let last else { return 0 }
            var y = bubbles[from].top - (bubbles[from].advance - bubbles[from].size.height)
            for j in from..<n {
                let b = bubbles[j]
                if t - b.at > 3, !b.delivered || t - b.line.end > 3 { y += b.advance + (b.delivered ? small * 1.7 : 0); continue }
                let back = Double(min(max(j - i, 0), 7)), late = 0.022 * back, soft = 0.43 + 0.012 * back
                y += b.stampHeight * CGFloat(spring(t - b.stampAt - late, 0.5, 0.95))
                y += (b.advance - b.stampHeight) * CGFloat(spring(t - b.at - late, soft, b.loud ? 0.58 : 0.64))
                if b.delivered { y += small * 1.7 * CGFloat(spring(t - b.line.end - 0.35 - late, 0.5, 0.95)) }
            }
            if let d = last.typing {
                let late = 0.022 * Double(min(max(now - i, 0), 7))
                y += (dotsHeight + 0.036 * u) * CGFloat(spring(t - d - late, 0.46, 0.80) - spring(t - last.at - late, 0.43, 0.64))
            }
            if sent, let coda { y += coda.advance * CGFloat(spring(t - coda.at - 0.022 * Double(min(n - i, 7)), 0.55, 0.72)) }
            return i < now ? y + taller + boom : y
        }
        let pushed = scroll(now)
        // The lines that still show.
        var seen = now
        if pages == nil { while seen > 0, floor + pushed - bubbles[seen - 1].top < s.maxY + 0.05 * u, now - seen < 24 { seen -= 1 } }
        let newest = sent ? bubbles.count : max(now, 0)
        if let pages { while seen > 0, pages.page[seen - 1] >= pages.page[newest] - 1 { seen -= 1 }; while seen < now, pages.page[seen] < pages.page[newest] - 1 { seen += 1 } }
        deck.show(n == 0 ? 0..<0 : max(seen, 0)..<n)
        // While nobody sings the thread sits back, and the dots are what's lit.
        let quiet = 1 - 0.30 * feel.calm(at: t) * (sent ? 0 : 1)

        for (i, e) in deck.nodes {
            let b = bubbles[i], node = e.node
            var top: CGFloat, shade = 1.0
            if let pages {
                let p = pages.page[i], next = pages.page.firstIndex(of: p + 1)
                top = s.maxY - lid - 0.02 * u - pages.offset[i] - (b.advance - b.size.height)
                if let next { shade = 1 - LyricsEase.ramp(t, from: comes(next), 0.14) }
            } else {
                top = floor + scroll(i) - b.top
                shade = LyricsEase.smooth(1 + Double((s.maxY - clear - (b.reaction == nil ? 0.008 : 0.014) * u - top) / (0.034 * u)))
                if sent, let coda, coda.alone { shade *= 1 - LyricsEase.ramp(t, from: coda.at, 0.4) }
            }
            e.layer.fade(shade * quiet)
            guard shade > 0 else { continue }
            let x = t - b.at, side = b.mine ? column.maxX - reach(b.curl) : column.minX + reach(b.curl)
            var foot = top - b.size.height, sx: CGFloat = 1, sy: CGFloat = 1
            if !still, x < 2.5 {
                // Sent: it comes up from the edge, stretched by its own speed, and settles.
                let w = 2 * Double.pi / 0.44, speed = x > 0 ? exp(-0.62 * w * x) * sin(0.785 * w * x) : 0
                let first = b.typing == nil ? 0.45 : min(max(Double(dotsHeight / b.size.height), Double(typing.bounds.width / b.size.width)), 0.85)
                let grow = (first + (1 - first) * spring(x, 0.40, 0.60)) * (i == now ? burst : 1)
                sx = CGFloat(grow * (1 - 0.10 * speed)); sy = CGFloat(grow * (1 + 0.24 * speed))
                if b.typing == nil { foot -= min(0.075 * u, foot - s.minY) * CGFloat(1 - spring(x, 0.40, 0.75)) }
            }
            node.box.put(CGPoint(x: side, y: foot))
            node.box.size(sx, sy)
            node.box.fade(LyricsEase.ramp(t, from: b.at, still ? 0.25 : 0.10))
            // What it's lit by, where it is; and how much its held note stretches it.
            let wider = i == now && swell > 0 ? max(b.text.grown(t) - 0.2 * b.pad.width, 0) : 0, up = i == now ? taller : 0
            let body = CGRect(x: b.mine ? -wider : 0, y: 0, width: b.size.width + wider, height: b.size.height + up)
            if node.body.bounds.size != body.size { node.body.bounds = CGRect(origin: .zero, size: body.size) }
            node.body.put(body.origin)
            let lit = (tone(foot), tone(top + up))
            if lit != node.tone {
                node.tone = lit
                let ramp = b.mine ? tones.mine : tones.theirs
                node.body.colors = [ramp[lit.0], ramp[lit.1]]
                node.tail?.fillColor = ramp[lit.0]
            }
            let inset = PhoneText.isRTL(b.line.text) ? b.size.width - b.text.size.width - b.pad.width : min(b.pad.width, (b.size.width - b.text.size.width) / 2)
            node.words.put(CGPoint(x: inset - (b.mine ? wider : 0), y: (b.size.height - b.text.size.height) / 2 + up * 0.35))
            b.text.pose(t, .rise, still: still)
            if let r = node.reaction {
                let k = still ? 1 : spring(t - b.reactAt, 0.36, 0.50), d = r.bounds.width
                r.fade(LyricsEase.ramp(t, from: b.reactAt, still ? 0.25 : 0.08))
                r.put(CGPoint(x: b.mine ? body.minX + d * 0.02 : body.maxX - d * 0.02, y: body.maxY + d * 0.04))
                r.size(CGFloat(0.3 + 0.7 * k), CGFloat(0.3 + 0.7 * k))
            }
            if let l = node.stamp {      // it runs ahead of its bubble, so it's gone before it reaches the song's name
                let y = top + (b.advance - b.size.height) - b.stampHeight * 0.55
                l.put(CGPoint(x: s.midX, y: y))
                l.fade(LyricsEase.ramp(t, from: b.stampAt, 0.3) * (pages == nil ? LyricsEase.smooth(Double((s.maxY - clear - small * 0.8 - y) / (0.03 * u))) : 1))
            }
            if let l = node.delivered {
                l.put(CGPoint(x: side - l.bounds.width / 2 - small * 0.2, y: top - b.size.height - small * 0.95))
                l.fade(LyricsEase.ramp(t, from: b.line.end + 0.4, 0.3))
            }
        }

        if let b = last, let d = b.typing, t < b.at + 0.12 {
            var foot = floor + pushed - b.top - dotsHeight
            if let pages { foot = s.maxY - lid - 0.02 * u - pages.offset[now] - (b.advance - b.size.height) - dotsHeight }
            // Over a break the dots fill one after another; as the last does, the bubble is about to be sent.
            let rest = feel.rest(at: t), count = rest?.next == now ? rest : nil
            let share = count.map { ($0.end - 0.35 - d) > 0 ? (t - d) / ($0.end - 0.35 - d) * 3 : 3 } ?? -1
            let near = count == nil ? 0 : LyricsEase.smooth(LyricsEase.ramp(t, from: b.at - 0.75, 0.7)), big = still ? 1 : CGFloat(1 + (count == nil ? 0 : 0.10 * feel.calm(at: t, lead: 0)) + 0.14 * near)
            let out = reach(dotsHeight * 0.44)
            typing.anchorPoint = CGPoint(x: b.mine ? 1 : 0, y: 0)
            typing.put(CGPoint(x: b.mine ? column.maxX - out : column.minX + out, y: foot))
            typing.size(big, big)
            typingTail[0].isHidden = b.mine; typingTail[1].isHidden = !b.mine
            let low = tone(foot), high = tone(foot + dotsHeight), ramp = b.mine ? tones.mine : tones.theirs
            typingBody.colors = [ramp[low], ramp[high]]
            typingTail[b.mine ? 1 : 0].fillColor = ramp[low]
            typing.fade(LyricsEase.ramp(t, from: d, 0.2) * (1 - LyricsEase.ramp(t, from: b.at, 0.1)))
            for (k, dot) in dots.enumerated() {
                let wave = max(0, sin((t - d) * 2 * .pi / (1.15) - Double(k) * 0.85)), full = share < 0 ? 0 : LyricsEase.smooth(share - Double(k))
                dot.fade(max(0.34 + 0.40 * wave, full))
                let k0 = still ? 1 : CGFloat(1 + 0.30 * full + 0.10 * wave)
                dot.size(k0, k0)
                dot.put(CGPoint(x: dotsHeight * (0.71 + 0.29 * CGFloat(k - 1)), y: dotsHeight * (0.5 + (still ? 0 : 0.075 * CGFloat(wave)))))
            }
        } else { typing.fade(0) }

        guard sent, let coda else { codaLayer?.removeFromSuperlayer(); codaLayer = nil; return }
        let l = codaLayer ?? makeCoda(coda.size, mine: coda.mine)
        if codaLayer == nil { codaLayer = l; root.insertSublayer(l, above: deck.layer) }
        let x = t - coda.at, r = reach(small * 1.1)
        var y = floor + scroll(n) - coda.top - coda.size.height
        if let pages { y = s.maxY - lid - 0.02 * u - pages.offset[bubbles.count] - coda.advance }
        l.put(CGPoint(x: coda.mine ? column.maxX - r : column.minX + r, y: y))
        let k = still ? 1 : CGFloat(0.5 + 0.5 * spring(x, 0.46, 0.66))
        l.size(k, k)
        l.fade(LyricsEase.ramp(x, from: 0, still ? 0.3 : 0.12))
    }
}

// MARK: - Payments

final class PaymentsLyricScene: LyricScene {
    /// A card's colour and what's printed on it.
    private static let cards: [(face: RGBA, ink: RGBA)] = [
        (RGBA(0.11, 0.35, 0.27), RGBA(1, 1, 1)), (RGBA(0.95, 0.71, 0.26), RGBA(0.12, 0.08, 0.02)),
        (RGBA(0.43, 0.17, 0.36), RGBA(1, 1, 1)), (RGBA(0.14, 0.26, 0.53), RGBA(1, 1, 1)),
        (RGBA(0.80, 0.32, 0.22), RGBA(1, 1, 1)), (RGBA(0.93, 0.90, 0.83), RGBA(0.11, 0.10, 0.09)),
        (RGBA(0.09, 0.44, 0.48), RGBA(1, 1, 1)),
    ]
    /// What it went on, and what that costs (in cents).
    private static let kinds: [(symbol: String, name: String, low: Double, high: Double)] = [
        ("cup.and.saucer.fill", "Late coffee", 320, 890), ("tram.fill", "Night tram", 275, 640), ("fork.knife", "Supper", 1450, 6200),
        ("music.note", "Jukebox", 100, 450), ("ticket.fill", "Two tickets", 1800, 7400), ("book.fill", "Second-hand books", 650, 2800),
        ("leaf.fill", "Flowers", 900, 3600), ("gift.fill", "A small present", 1200, 5200), ("umbrella.fill", "Umbrella", 1100, 2600),
        ("bolt.fill", "Electricity", 1900, 4800), ("cart.fill", "Corner shop", 480, 3100), ("bicycle", "Bike hire", 350, 1200),
        ("camera.fill", "Film and prints", 1300, 3900), ("moon.stars.fill", "Night porter", 500, 2000),
    ]

    private struct Payment {
        var text: PhoneText
        var line: LyricsTrack.Line
        var top: CGFloat, strip: CGFloat
        var at: Double
        var cents: Int
        /// The total before it.
        var before: Int
        var card: Int, kind: Int
        /// What each word adds, of the whole: long notes run the meter up.
        var meter: [(voice: LyricsFeel.Voice, share: Double)]
        /// In the chorus the cards land hard and lie fanned.
        var loud: Bool, tilt: CGFloat
        /// How much higher the pile rests with this one the newest, to sit in the middle of its room.
        var rise: CGFloat = 0
    }
    private final class Node {
        let card: CALayer, text: PhoneText, amount: PhoneFigures, foot: CALayer
        init(card: CALayer, text: PhoneText, amount: PhoneFigures, foot: CALayer) { self.card = card; self.text = text; self.amount = amount; self.foot = foot }
    }
    /// What a break prints: the lines so far, what they came to, and a barcode that fills until the next one.
    private final class Receipt {
        let clip = CALayer(), paper = CALayer(), ink = CALayer(), rest: LyricsFeel.Rest, rows: Int
        var code = CGSize.zero
        init(rest: LyricsFeel.Rest, rows: Int) { self.rest = rest; self.rows = rows }
    }

    private var payments: [Payment] = [], starts: [Double] = []
    private var deck: PhoneDeck<Node>!
    private var pages: PhonePages?
    private var area = CGRect.zero, floor: CGFloat = 0, foot: CGFloat = 0, pad: CGFloat = 0, tile: CGFloat = 0, minor: CGFloat = 0, spill: CGFloat = 0
    private let panel = CALayer()
    private var total: PhoneReels!, count: PhoneFigures!
    private let paid = CAShapeLayer(), paying = CALayer()
    private var ready: [CALayer] = [], under = false, dusk: CGImage?
    private var bars = CGRect.zero, barsFor = -1, highest = 1
    private var receipt: Receipt?

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25), still = c.reduceMotion
        minor = 0.027 * u * small
        let em = (c.isWide ? 0.084 : 0.070) * u * c.typeScale
        pad = 0.038 * u; tile = 0.084 * u * small; foot = minor * 1.5 + pad; spill = 0.040 * u
        // The total across the top, the payments under it. On a desk of displays: one on each half.
        let mid = 0.10 * u, wide = min(s.width * 0.97, 1.42 * u), panelWidth = c.isWide ? min(1.10 * u, s.width / 2 - mid) : wide
        let left = c.isWide ? s.midX - mid - panelWidth : s.midX - wide / 2, narrow = s.width < 1.15 * u
        let big = (c.isWide ? 0.30 : narrow ? 0.155 : 0.205) * u, head = minor * 1.6, panelHeight = c.isWide ? 0.62 * u : head + big * 0.95 + 0.010 * u
        area = c.isWide ? CGRect(x: s.midX + mid, y: s.minY, width: min(1.35 * u, s.width / 2 - mid), height: s.height)
            : CGRect(x: left, y: s.minY, width: wide, height: s.height - panelHeight - 0.040 * u)
        floor = s.minY + (c.isWide ? 0.08 * area.height : 0.024 * u)
        // Large type needs the whole width: the amount moves down beside the name.
        under = c.typeScale > 1.2 || narrow
        let textWidth = area.width - 2 * pad - tile - 0.028 * u - (under ? 0 : 0.27 * u * small)

        // What every line costs.
        var y: CGFloat = 0, sum = 0, card = Int(c.seed % UInt64(Self.cards.count)), kind = Int(c.seed / 7 % UInt64(Self.kinds.count))
        for (i, line) in track.lines.enumerated() {
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: textWidth, height: area.height * 0.46)
            text.spread = 0.10
            var r = LyricsSeed(LyricsSeed.of(line.text), 0)
            kind = (kind + 1 + Int(r.next() * Double(Self.kinds.count - 1))) % Self.kinds.count
            let k = Self.kinds[kind], low = k.low / 100, high = k.high / 100, end = [0, 0, 50, 95, 99, 25, 40, 75, 80, 60][Int(r.next() * 10)]
            let voices = feel.voices[i], extra = voices.reduce(0) { $0 + $1.held * min($1.end - $1.start, 6) * 3 }
            let cents = (Int(low + (high - low) * pow(r.next(), 1.6)) + Int(extra)) * 100 + end
            let parts = voices.map { max($0.end - $0.start, 0.05) * (1 + 1.4 * $0.held) }, all = max(parts.reduce(0, +), 0.01)
            let strip = pad * 0.85 + max(text.size.height, tile) + pad * 0.75
            let at = max(line.start - 0.20, i > 0 ? track.lines[i - 1].start + 0.05 : 0), loud = feel.chorus[i]
            payments.append(Payment(text: text, line: line, top: y, strip: strip, at: at, cents: cents, before: sum, card: card, kind: kind, meter: zip(voices, parts).map { ($0, $1 / all) },
                                    loud: loud, tilt: loud ? CGFloat((i % 2 == 0 ? 1 : -1) * r.range(1.3, 2.1) * .pi / 180) : 0))
            starts.append(at)
            y += strip; sum += cents; highest = max(highest, cents)
            // Never the colour of either of the last two.
            let recent = payments.suffix(2).map(\.card)
            card = (card + 1 + Int(r.next() * Double(Self.cards.count))) % Self.cards.count
            while recent.contains(card) { card = (card + 1) % Self.cards.count }
        }
        for n in payments.indices {
            var tall = foot + payments[n].strip, i = n - 1
            while i >= 0, tall + payments[i].strip <= area.maxY - floor + 0.012 * u { tall += payments[i].strip; i -= 1 }
            payments[n].rise = max(area.maxY - floor - tall, 0) * 0.42
        }
        if still { pages = PhonePages(advance: payments.map(\.strip), full: payments.map { $0.strip + foot }, room: area.height) }
        ready = payments.map { self.mark($0) }
        dusk = PhoneKit.shade(CGSize(width: area.width, height: 0.24 * u), radius: 0.040 * u, spill: spill, alpha: 0.60).contents.map { $0 as! CGImage }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)

        // What it has come to.
        let grey = RGBA(0.62, 0.63, 0.68), edge = c.overDesktop ? 0.020 * u : 0, topY = (c.isWide ? s.midY + panelHeight / 2 : s.maxY) - edge * 0.6      // over a desktop it stands on a ground of its own
        let title = PhoneKit.label("Spent tonight", size: minor * 1.1, weight: .medium, color: grey, scale: c.scale, width: panelWidth * 0.6)
        total = PhoneReels(size: big, width: c.isWide ? panelWidth : wide * 0.60, most: sum, color: .white, scale: c.scale, still: still)
        count = PhoneFigures(size: minor * 1.1, weight: .medium, color: grey, scale: c.scale, fromRight: true, extra: "payments of")
        title.position = CGPoint(x: left + edge + title.bounds.width / 2, y: topY - title.bounds.height / 2)
        // The figures stand on the same line as the bars.
        total.layer.position = CGPoint(x: left + edge - total.height * 0.02, y: topY - head - total.height)
        let base = total.layer.position.y + total.base
        bars = c.isWide ? CGRect(x: left + edge, y: base - 0.27 * u, width: panelWidth - 2 * edge, height: 0.17 * u)
            : CGRect(x: left + wide * 0.66, y: base, width: wide * 0.34 - edge, height: total.height * 0.76)
        count.layer.position = CGPoint(x: left + panelWidth - edge, y: title.position.y - minor * 0.38)
        let n = payments.count, step = bars.width / CGFloat(max(n, 12)), low = min(bars.minY, total.layer.position.y)
        panel.addSublayer(PhoneKit.ground(CGRect(x: left, y: low, width: panelWidth, height: topY + edge * 0.6 - low).insetBy(dx: -0.018 * u, dy: -0.014 * u), radius: 0.036 * u, c))
        let stubs = CGMutablePath()
        for i in 0..<n { stubs.addRect(CGRect(x: bars.minX + CGFloat(i) * step, y: bars.minY, width: step * 0.66, height: max(0.003 * u, 0.5))) }
        panel.addSublayer(PhoneKit.shape(stubs, fill: RGBA(1, 1, 1, 0.20), scale: c.scale))
        paid.fillColor = RGBA(1, 1, 1, 0.42).cg
        paid.contentsScale = c.scale
        paying.anchorPoint = .zero
        for l in [paid, paying, title, total.layer, count.layer] { panel.addSublayer(l) }
        root.addSublayer(panel)
    }

    private func mark(_ p: Payment) -> CALayer {
        PhoneKit.symbol(Self.kinds[p.kind].symbol, box: tile * 0.56, color: Self.cards[p.card].ink, scale: context.scale)
    }

    private func bar(_ i: Int) -> CGRect {
        let step = bars.width / CGFloat(max(payments.count, 12))
        return CGRect(x: bars.minX + CGFloat(i) * step, y: bars.minY, width: step * 0.66,
                      height: bars.height * CGFloat(0.10 + 0.90 * Double(payments[i].cents) / Double(highest)))
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let p = payments[i], c = context, u = c.unit, look = Self.cards[p.card], kind = Self.kinds[p.kind]
        let size = CGSize(width: area.width, height: p.strip + foot), holder = CALayer(), card = CALayer(), r = 0.040 * u, hair = max(0.0018 * u, 0.5)
        card.bounds = CGRect(origin: .zero, size: size)
        let shade = CALayer()
        shade.contents = dusk
        shade.frame = card.bounds.insetBy(dx: -spill, dy: -spill)
        // Lit from above, with a light along the upper edge.
        let edge = PhoneKit.panel(size, radius: r, top: look.face.mixed(.white, 0.46), bottom: look.face.mixed(.white, 0.04))
        edge.locations = [0, 0.8, 1]; edge.colors = [look.face.mixed(.white, 0.02).cg, look.face.mixed(.white, 0.10).cg, look.face.mixed(.white, 0.46).cg]
        let face = PhoneKit.panel(CGSize(width: size.width - 2 * hair, height: size.height - 2 * hair), radius: r - hair, top: look.face.mixed(.white, 0.075), bottom: look.face.mixed(.black, 0.13))
        for l in [edge, face] { l.position = CGPoint(x: size.width / 2, y: size.height / 2) }
        for l in [shade, edge, face] { card.addSublayer(l) }
        let top = size.height - pad * 0.85, text = max(p.text.size.height, tile)
        let t = PhoneKit.box(CGSize(width: tile, height: tile), radius: tile * 0.28, color: RGBA(look.ink.r, look.ink.g, look.ink.b, 0.15))
        t.position = CGPoint(x: pad + tile / 2, y: top - (p.text.rows == 1 ? text / 2 : tile / 2))
        let mark = self.mark(p)
        mark.position = CGPoint(x: tile / 2, y: tile / 2)
        t.addSublayer(mark); card.addSublayer(t)
        let words = p.text.build(color: look.ink, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(p.line.text) ? size.width - pad - (under ? 0 : 0.27 * u * min(max(c.typeScale, 0.8), 1.25)) - p.text.size.width : pad + tile + 0.028 * u, y: top - (text + p.text.size.height) / 2)
        card.addSublayer(words)
        let big = 0.054 * u * min(max(c.typeScale, 0.8), 1.25)
        let amount = PhoneFigures(size: big, weight: .semibold, color: look.ink, scale: c.scale, fromRight: true)
        amount.layer.position = CGPoint(x: size.width - pad, y: (under ? foot * 0.5 + pad * 0.1 : t.position.y) - big * 0.35)
        card.addSublayer(amount.layer)
        let faint = RGBA(look.ink.r, look.ink.g, look.ink.b, 0.72)
        let what = PhoneKit.label(kind.name, size: minor, weight: .medium, color: faint, scale: c.scale)
        what.position = CGPoint(x: pad + tile + 0.028 * u + what.bounds.width / 2, y: foot * 0.5 + pad * 0.1)
        let when = PhoneKit.label(PhoneKit.clock(p.line.start, seed: c.seed), size: minor, weight: .medium, color: faint, scale: c.scale)
        when.position = CGPoint(x: size.width - pad - when.bounds.width / 2, y: what.position.y)
        let foot = CALayer()
        foot.addSublayer(what)
        if !under { foot.addSublayer(when) }
        card.addSublayer(foot)
        holder.addSublayer(card)
        return (Node(card: card, text: p.text, amount: amount, foot: foot), holder)
    }

    /// How much of a line has been paid: every word adds its part as it's sung, a held one for as long as it lasts.
    private func paidShare(_ p: Payment, _ t: Double) -> Double {
        var k = 0.0
        for m in p.meter where t > m.voice.start { k += m.share * LyricsEase.clamp((t - m.voice.start) / max(m.voice.end - m.voice.start, 0.05)) }
        return min(k, 1)
    }

    private func print(_ rest: LyricsFeel.Rest, count n: Int) -> Receipt {
        let c = context, u = c.unit, small = min(max(c.typeScale, 0.85), 1.2), ink = RGBA(0.13, 0.125, 0.12), faint = RGBA(0.13, 0.125, 0.12, 0.62)
        let width = min(0.94 * u, area.width * 0.90), line = 0.0365 * u * small, pitch = 0.053 * u * small, edge = 0.044 * u
        let tall = min(area.height, 0.80 * u), codeHeight = 0.080 * u, fixed = 0.066 * u + pitch * 1.5 + 0.058 * u + codeHeight + edge * 0.9
        // As many of the last lines as fit; the ones before them in one row.
        let fit = max(Int((tall - fixed) / pitch), 1), shown = n <= fit ? n : max(fit - 1, 1), rows = shown + (n > shown ? 1 : 0)
        let r = Receipt(rest: rest, rows: rows + 4), size = CGSize(width: width, height: fixed + CGFloat(rows) * pitch)
        r.paper.bounds = CGRect(origin: .zero, size: size)
        let sheet = CGMutablePath(), teeth = max(Int(width / (0.020 * u)), 8), step = width / CGFloat(teeth)
        sheet.move(to: .zero)
        for k in 0...teeth {
            sheet.addLine(to: CGPoint(x: CGFloat(k) * step, y: size.height - 0.011 * u))
            if k < teeth { sheet.addLine(to: CGPoint(x: (CGFloat(k) + 0.5) * step, y: size.height)) }
        }
        sheet.addLine(to: CGPoint(x: width, y: 0)); sheet.closeSubpath()
        r.paper.addSublayer(PhoneKit.shape(sheet, fill: RGBA(0.925, 0.910, 0.870), scale: c.scale))
        func put(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: RGBA, x: CGFloat, y: CGFloat, right: Bool = false, width: CGFloat = .infinity) -> CGFloat {
            let l = PhoneKit.label(s, size: size, weight: weight, color: color, scale: c.scale, width: width)
            l.position = CGPoint(x: right ? x - l.bounds.width / 2 : x + l.bounds.width / 2, y: y)
            r.paper.addSublayer(l)
            return l.bounds.width
        }
        func rule(_ y: CGFloat) {
            let p = CGMutablePath(); p.move(to: CGPoint(x: edge, y: y)); p.addLine(to: CGPoint(x: width - edge, y: y))
            let l = PhoneKit.shape(p, fill: nil, scale: c.scale)
            l.strokeColor = faint.cg; l.lineWidth = max(0.0018 * u, 0.5); l.lineDashPattern = [0.009 * u, 0.007 * u].map { NSNumber(value: Double($0)) }
            r.paper.addSublayer(l)
        }
        var y = size.height - 0.052 * u
        let clock = put(PhoneKit.clock(rest.start, seed: c.seed), minor, .medium, faint, x: width - edge, y: y, right: true)
        _ = put(c.title, line * 1.08, .bold, ink, x: edge, y: y, width: width - 2 * edge - clock - 0.03 * u)
        y -= 0.034 * u; rule(y); y -= pitch * 0.62
        if n > shown {
            let w = put(PhoneReels.money(payments[n - shown].before), line, .medium, faint, x: width - edge, y: y, right: true)
            _ = put("\(n - shown) earlier", line, .medium, faint, x: edge, y: y, width: width - 2 * edge - w)
            y -= pitch
        }
        for p in payments[(n - shown)..<n] {
            let w = put(PhoneReels.money(p.cents), line, .medium, ink, x: width - edge, y: y, right: true)
            _ = put(p.line.text, line, .medium, ink, x: edge, y: y, width: width - 2 * edge - w - 0.03 * u)
            y -= pitch
        }
        y += pitch * 0.38; rule(y); y -= 0.040 * u
        _ = put(PhoneReels.money(payments[n - 1].before + payments[n - 1].cents), line * 1.3, .bold, ink, x: width - edge, y: y, right: true)
        _ = put("Total", line * 1.3, .bold, ink, x: edge, y: y)
        // The barcode: it's there from the start, and inked over while the song plays on.
        let code = CGMutablePath(); r.code = CGSize(width: width - 2 * edge, height: codeHeight - 0.010 * u)
        var seed = LyricsSeed(c.seed, n), x: CGFloat = 0
        while x < r.code.width { let w = CGFloat([0.0028, 0.0028, 0.0056, 0.0084][Int(seed.next() * 4)]) * u; code.addRect(CGRect(x: x, y: 0, width: min(w, r.code.width - x), height: r.code.height)); x += w + CGFloat([0.0032, 0.0048, 0.0064][Int(seed.next() * 3)]) * u }
        let ghost = PhoneKit.shape(code, fill: RGBA(0.13, 0.125, 0.12, 0.17), scale: c.scale), full = PhoneKit.shape(code, fill: ink, scale: c.scale)
        ghost.position = CGPoint(x: edge, y: edge * 0.9)
        r.ink.anchorPoint = .zero; r.ink.position = ghost.position; r.ink.masksToBounds = true
        r.ink.addSublayer(full)
        r.paper.addSublayer(ghost); r.paper.addSublayer(r.ink)
        r.clip.addSublayer(r.paper)
        r.clip.masksToBounds = true
        return r
    }

    override func render(at t: Double) {
        guard !payments.isEmpty else { return }
        let c = context, u = c.unit, still = c.reduceMotion, n = started(starts, t), now = n - 1
        panel.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        var scroll: CGFloat = foot
        let from = max(n - 8, 0)
        if n > 0 { scroll += payments[from].top + payments[max(from - 1, 0)].rise }
        for i in from..<n {
            let p = payments[i], x = t - p.at
            scroll += (p.strip + p.rise - payments[max(i - 1, 0)].rise) * CGFloat(x > 2.5 ? 1 : p.loud ? LyricsEase.spring(x, response: 0.36, damping: 0.62) : LyricsEase.spring(x, response: 0.50, damping: 0.80))
        }
        let head = floor + scroll
        var seen = max(now, 0)
        if let pages { while seen > 0, pages.page[seen - 1] >= pages.page[now] - 1 { seen -= 1 } }
        else { while seen > 0, head - payments[seen - 1].top - payments[seen - 1].strip < area.maxY { seen -= 1 } }
        deck.show(n == 0 ? 0..<0 : seen..<n)
        let hush = showReceipt(t, n)
        deck.layer.fade(1 - 0.86 * hush)
        for (i, e) in deck.nodes {
            let p = payments[i], height = p.strip + foot, x = t - p.at
            var top = head - p.top, shade = 1.0, wait = 0.0
            if let pages {
                top = area.maxY - pages.offset[i]
                if i > 0, pages.offset[i] == 0 { wait = 0.12 }
                if let next = pages.page.firstIndex(of: pages.page[i] + 1) { shade = 1 - LyricsEase.ramp(t, from: payments[next].at, 0.14) }
            } else { shade = LyricsEase.smooth(1 + Double((area.maxY + 0.012 * u - top) / (0.060 * u))) }
            e.layer.fade(shade)
            guard shade > 0 else { continue }
            let land = still || x > 2.5 ? 1 : p.loud ? LyricsEase.spring(x, response: 0.36, damping: 0.62) : LyricsEase.spring(x, response: 0.46, damping: 0.74)
            // The next one landing hard makes this one jump.
            var jolt: CGFloat = 0
            if !still, i < now, payments[now].loud { let y = t - payments[now].at - 0.10 - 0.03 * Double(now - i); if y > 0, y < 1 { jolt = 0.012 * u * CGFloat(sin(y * 15) * exp(-6 * y)) } }
            e.node.card.put(CGPoint(x: area.midX, y: top - height / 2 + (p.loud ? p.strip : -0.16 * u) * CGFloat(1 - land) - jolt))
            let k = p.loud ? CGFloat(1.10 - 0.10 * land) : CGFloat(0.93 + 0.07 * min(land, 1)), a = still ? 0 : p.tilt * CGFloat(p.loud ? 1 + 1.6 * (1 - land) : 1)
            let m = CGAffineTransform(rotationAngle: a).scaledBy(x: k, y: k)
            if e.node.card.affineTransform() != m { e.node.card.setAffineTransform(m) }
            e.node.card.fade(LyricsEase.ramp(x, from: wait, still ? 0.2 : 0.10))
            // What's under the next card can't peep out beside it.
            e.node.foot.fade(i < now && pages == nil ? 1 - LyricsEase.ramp(t, from: payments[i + 1].at, 0.16) : 1)
            p.text.pose(t, .light, still: still)
            e.node.amount.set(PhoneReels.money(Int((Double(p.cents) * paidShare(p, t)).rounded())))
            // A held note: the amount runs up, and grows as it does.
            let swell = still ? 0 : CGFloat(p.text.swell(t))
            let big = 1 + (under ? 0.24 : 0.42) * swell
            e.node.amount.layer.size(big, big)
        }
        // The total rolls with the payment being made.
        guard n > 0 else { total.set(0); count.set(""); paid.path = nil; paying.isHidden = true; barsFor = -1; return }
        let p = payments[now], share = paidShare(p, t), x = t - p.at, lift = feel.lift(at: t)
        total.set(Double(p.before) + (still ? (Double(p.cents) * share).rounded() : Double(p.cents) * share), spin: p.loud && !still ? 1 - LyricsEase.outCubic(x / 1.1) : 0)
        // In the chorus it takes the colour of what it's spent on.
        func bright(_ i: Int) -> RGBA { let f = Self.cards[payments[max(i, 0)].card].face; return f.mixed(.white, f.r + f.g + f.b < 1.2 ? 0.48 : 0.22) }
        total.tint(RGBA.white.mixed(bright(now - 1).mixed(bright(now), (LyricsEase.smooth(x / 0.35) * 8).rounded() / 8), (lift * 8).rounded() / 8))
        count.set(n == 1 ? "1 payment" : "\(n) payments")
        if barsFor != now {
            barsFor = now
            let path = CGMutablePath()
            for i in 0..<now { path.addRect(bar(i)) }
            paid.path = path
            let face = Self.cards[p.card].face
            paying.backgroundColor = (face.r + face.g + face.b < 1.2 ? face.mixed(.white, 0.35) : face).cg
            paying.isHidden = false
        }
        var r = bar(now); r.size.height *= CGFloat(share)
        paying.put(r.origin)
        if paying.bounds.size != r.size { paying.bounds = CGRect(origin: .zero, size: r.size) }
    }

    /// The receipt over a break. Returns how far it has taken over from the cards.
    private func showReceipt(_ t: Double, _ n: Int) -> Double {
        let r = n > 0 ? feel.rest(at: t) : nil, begun = r.map { t - $0.start - 0.8 } ?? -1, left = r.map { $0.end - 0.30 - t } ?? 0
        guard let r, begun > 0, left > 0 else { receipt?.clip.removeFromSuperlayer(); receipt = nil; return 0 }
        if receipt?.rest != r {
            receipt?.clip.removeFromSuperlayer()
            let made = print(r, count: n)
            root.insertSublayer(made.clip, below: panel)
            receipt = made
        }
        guard let receipt else { return 0 }
        let u = context.unit, still = context.reduceMotion, size = receipt.paper.bounds.size, long = min(2.6, (r.end - r.start) * 0.36)
        // It comes out of the bottom edge a row at a time.
        let rows = Double(receipt.rows), at = LyricsEase.clamp(begun / long) * rows, k = still ? 1 : min((at.rounded(.down) + LyricsEase.smooth((at - at.rounded(.down)) * 1.7)) / rows, 1)
        // Torn off as the next line comes: it drops.
        let torn = pow(LyricsEase.clamp(1 - left / 0.50), 2), top = area.maxY - max(area.height - size.height, 0) * 0.45, low = area.minY
        let bounds = CGRect(x: area.midX - size.width / 2 - 0.05 * u, y: low, width: size.width + 0.10 * u, height: context.size.height - low)
        if receipt.clip.frame != bounds { receipt.clip.frame = bounds }
        let y = (top - size.height / 2) - low - (top - low) * CGFloat(1 - k) - (still ? 0 : (size.height + 0.08 * u) * CGFloat(torn))
        receipt.paper.put(CGPoint(x: bounds.width / 2, y: y))
        receipt.paper.setAffineTransform(CGAffineTransform(rotationAngle: still ? 0 : -0.10 * CGFloat(torn)))
        // Where nothing moves they take turns: the cards go before it comes, and it goes before they're back.
        let away = LyricsEase.clamp(1 - left / 0.50)
        receipt.paper.fade(still ? LyricsEase.smooth((begun - 0.25) / 0.4) * (1 - LyricsEase.smooth(away * 2)) : 1)
        let done = r.end.isFinite ? LyricsEase.clamp((t - r.start) / (r.end - 0.45 - r.start)) : LyricsEase.smooth(begun / 3)
        receipt.ink.bounds = CGRect(x: 0, y: 0, width: receipt.code.width * CGFloat(done), height: receipt.code.height)
        return still ? LyricsEase.smooth(begun / 0.3) * (1 - LyricsEase.smooth(away * 2 - 1)) : LyricsEase.smooth(begun / 0.7) * (1 - torn)
    }
}

/// An amount of money on reels, like a meter: each figure rolls the next one over.
private final class PhoneReels {
    let layer = CALayer(), height: CGFloat
    /// The figures' foot, above the layer's own.
    var base: CGFloat { size * 0.12 }
    private let size: CGFloat, digit: CGFloat, mark: CGFloat, still: Bool
    private let strips: [CAShapeLayer], cells: [CALayer], commas: [CAShapeLayer], point: CAShapeLayer, sign: CAShapeLayer
    private var last = -1.0, turned = 0.0, ink = RGBA.white

    static func money(_ cents: Int) -> String {
        let d = cents / 100, r = cents % 100
        return "$" + (d >= 1000 ? "\(d / 1000),\(String(format: "%03d", d % 1000))" : "\(d)") + "." + (r < 10 ? "0" : "") + "\(r)"
    }

    /// As large as `size` while the most it will show fits `width`.
    init(size wanted: CGFloat, width: CGFloat, most: Int, color: RGBA, scale: CGFloat, still: Bool) {
        func face(_ s: CGFloat) -> CTFont { NSFont.monospacedDigitSystemFont(ofSize: s, weight: .semibold) }
        let whole = LyricsText.outline(Self.money(most), font: face(wanted)).width
        size = wanted * min(1, width / max(whole, 1))
        let font = face(size), figures = max(String(most / 100).count, 1) + 2, size = self.size
        self.still = still
        height = size * 0.95
        digit = LyricsText.outline("0", font: font).width
        mark = LyricsText.outline(".", font: font).width
        func one(_ s: String) -> CAShapeLayer { PhoneKit.shape(LyricsText.outline(s, font: font).path, fill: color, scale: scale) }
        sign = one("$"); point = one(".")
        commas = (0..<max((figures - 3) / 3, 0)).map { _ in one(",") }
        let strip = CGMutablePath()
        for k in 0...10 { strip.addPath(LyricsText.outline("\(k % 10)", font: font).path, transform: CGAffineTransform(translationX: 0, y: -CGFloat(k) * size)) }
        var cells: [CALayer] = [], strips: [CAShapeLayer] = []
        for _ in 0..<figures {
            let cell = CALayer(), s = PhoneKit.shape(strip, fill: color, scale: scale)
            cell.bounds = CGRect(x: 0, y: 0, width: digit, height: size * 0.95)
            cell.anchorPoint = .zero
            cell.masksToBounds = true
            cell.addSublayer(s)
            layer.addSublayer(cell)
            cells.append(cell); strips.append(s)
        }
        self.cells = cells; self.strips = strips
        for l in [sign, point] + commas { layer.addSublayer(l) }
    }

    func tint(_ c: RGBA) {
        guard c != ink else { return }
        ink = c
        let g = c.cg
        for l in strips + commas + [point, sign] { l.fillColor = g }
    }

    /// `spin`: every figure this much of a turn away from where it stops, the small ones farther.
    func set(_ cents: Double, spin: Double = 0) {
        guard cents != last || spin != turned else { return }
        last = cents; turned = spin
        var x = digit * 1.04, unit = 1.0
        sign.put(CGPoint(x: 0, y: base))
        var units = [1.0]
        for _ in 1..<cells.count { unit *= 10; units.append(unit) }
        for k in stride(from: cells.count - 1, through: 0, by: -1) {
            let here = units[k], raw = (cents / here).rounded(.down), under = cents - raw * here
            // A figure turns with the last step of the ones under it.
            let roll = still ? 0 : k == 0 ? under : max(0, under - (here - 1))
            let at = (raw.truncatingRemainder(dividingBy: 10) + roll + 10 * spin * Double(2 + (cells.count - k) % 2)).truncatingRemainder(dividingBy: 10)
            // Figures that aren't needed yet take no room.
            let need = k < 3 ? 1 : LyricsEase.smooth((cents - here * 0.97) / (here * 0.03))
            cells[k].put(CGPoint(x: x, y: 0))
            cells[k].fade(raw > 0 || k < 3 ? 1 : roll)
            strips[k].put(CGPoint(x: 0, y: base + CGFloat(at) * size))
            x += digit * CGFloat(need)
            if k == 2 { point.put(CGPoint(x: x, y: base)); x += mark }
            if k > 2, (k - 2) % 3 == 0, (k - 2) / 3 - 1 < commas.count {
                let l = commas[(k - 2) / 3 - 1]
                l.put(CGPoint(x: x, y: base)); l.fade(need)
                x += mark * CGFloat(need)
            }
        }
    }
}

// MARK: - Walk

final class WalkLyricScene: LyricScene {
    private enum Ink {
        static let card = RGBA(0.058, 0.070, 0.110), cardTop = RGBA(0.098, 0.116, 0.172), text = RGBA(0.97, 0.97, 0.98), hot = RGBA(1.0, 0.73, 0.30), small = RGBA(0.60, 0.64, 0.75)
        static let route = RGBA(1.0, 0.66, 0.22), casing = RGBA(0.05, 0.06, 0.10)
    }

    private struct Stop {
        var text: PhoneText
        var line: LyricsTrack.Line
        var card: CGSize
        var pin: CGPoint
        /// Where the camera stands to show the pin and its card, and how close.
        var view: CGPoint, zoom: CGFloat
        /// The way here from the stop before.
        var way: [CGPoint], length: CGFloat, walked: CGFloat
        /// When the camera comes here.
        var leave: Double, arrive: Double
    }
    private final class Node {
        let pin: CALayer, card: CALayer, text: PhoneText, ring: CAShapeLayer, spot: CALayer
        init(pin: CALayer, card: CALayer, text: PhoneText, ring: CAShapeLayer, spot: CALayer) { self.pin = pin; self.card = card; self.text = text; self.ring = ring; self.spot = spot }
    }
    /// The light of one held note, spreading from where the walker was through the streets, in rings.
    private final class Spread {
        let layer = CALayer(), line: Int, word: Int, rings: [(streets: CAShapeLayer, windows: CAShapeLayer)]
        init(line: Int, word: Int, rings: [(streets: CAShapeLayer, windows: CAShapeLayer)]) { self.line = line; self.word = word; self.rings = rings }
    }
    /// The whole walk so far, seen from far up while nobody sings.
    private final class Atlas {
        let rest: LyricsFeel.Rest, stop: Int, zoom: CGFloat, eye: CGPoint
        let layer = CALayer(), way = CALayer(), strokes: [CAShapeLayer], widths: [CGFloat], pins: CAShapeLayer, holes: CAShapeLayer, start: CAShapeLayer, ahead: CAShapeLayer, goal: CAShapeLayer, trail: [CAShapeLayer]
        let sign = CALayer(), figures: PhoneFigures?, walker: CALayer?, done: CALayer?
        var map: CALayer?, pinSize: CGFloat = 1, track: (from: CGFloat, to: CGFloat) = (0, 0), posed = (zoom: CGFloat(0), eye: CGPoint.zero)
        init(rest: LyricsFeel.Rest, stop: Int, zoom: CGFloat, eye: CGPoint, strokes: [CAShapeLayer], widths: [CGFloat], pins: CAShapeLayer, holes: CAShapeLayer, start: CAShapeLayer,
             ahead: CAShapeLayer, goal: CAShapeLayer, trail: [CAShapeLayer], figures: PhoneFigures?, walker: CALayer?, done: CALayer?) {
            self.rest = rest; self.stop = stop; self.zoom = zoom; self.eye = eye; self.strokes = strokes; self.widths = widths; self.pins = pins; self.holes = holes; self.start = start
            self.ahead = ahead; self.goal = goal; self.trail = trail; self.figures = figures; self.walker = walker; self.done = done
        }
    }

    private var stops: [Stop] = [], starts: [Double] = [], comes: [Double] = []
    private let city: PhoneCity
    /// Where the map is: the whole screen, or a card on the owner's desktop.
    private let map: CGRect, safe: CGRect, unit: CGFloat
    private let world = CALayer(), screen = CALayer(), head = CALayer(), halo = CALayer(), lamp: CALayer, odometer = CALayer()
    private var tiles: [CALayer] = [], dry: [CALayer] = [], evening: [CALayer] = [], blaze: [CAShapeLayer] = [], dusk = CALayer(), dawn = CALayer()
    /// Which tiles are on screen.
    private var seen: [Bool] = []
    private var spread: Spread?, atlas: Atlas?, shadow: CGImage?
    /// The held notes of every line, by word.
    private var held: [[Int]] = []
    private var deck: PhoneDeck<Node>!
    /// The route, as light: a glow in four steps, the line and its bright core.
    private var route: [CAShapeLayer] = []
    private var distance: PhoneFigures!
    private var pill = CGSize.zero
    private var stem: CGFloat = 0, pad: CGFloat = 0, minor: CGFloat = 0

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        if c.overDesktop {
            unit = 0.74 * c.unit
            let size = CGSize(width: min(c.safe.width, 1.04 * c.unit), height: min(c.safe.height, 0.62 * c.unit))
            map = CGRect(x: (c.safe.midX - size.width / 2).rounded(), y: (c.safe.midY - size.height / 2).rounded(), width: size.width.rounded(), height: size.height.rounded())
            safe = map.insetBy(dx: 0.04 * unit, dy: 0.04 * unit)
        } else { map = CGRect(origin: .zero, size: c.size); safe = c.safe; unit = c.unit }
        city = PhoneCity.make(size: map.size, unit: unit, scale: c.scale, seed: c.seed)
        lamp = PhoneKit.glow(0.62 * unit, color: RGBA(1, 0.70, 0.34, 0.34))
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = unit, s = safe, small = min(max(c.typeScale, 0.8), 1.25)
        minor = 0.025 * u * small; pad = 0.032 * u; stem = 0.092 * u
        let em = 0.066 * u * c.typeScale, most = min(s.width * 0.86, 0.92 * u * max(c.typeScale, 1)) - 2 * pad
        let tall = min(s.height * 0.62, s.height - stem - 0.24 * u) - 2 * pad - minor * 1.5

        // The walk: from crossing to crossing, far enough that the cards never meet.
        var at = (x: city.xs.count / 2, y: city.ys.count / 2), walked: CGFloat = 0, climb = 1.0, cameUp: CGFloat = 0
        let lines = track.lines
        while city.nearWater(city.point(at.x, at.y)), at.y < city.ys.count * 2 { at.y += 1 }
        for (i, line) in lines.enumerated() {
            var r = LyricsSeed(c.seed, 9000 + i)
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: most, height: tall)
            text.spread = 0.08
            let card = CGSize(width: max(text.size.width, 0.25 * u * small) + 2 * pad, height: text.size.height + 1.75 * pad + minor * 1.35)
            var way = [city.point(at.x, at.y)]
            if i > 0 {
                let old = stops[i - 1].card
                if r.next() < 0.3 { climb = -climb }
                var best = (score: Double.infinity, x: at.x + 2, y: at.y, flat: true)
                for dx in 0...8 {
                    for dy in -8...8 where dx + abs(dy) > 0 {
                        let a = city.point(at.x, at.y), b = city.point(at.x + dx, at.y + dy), w = b.x - a.x, h = b.y - a.y
                        let apart = w >= card.width / 2 + 0.36 * old.width + 0.04 * u || h >= 0.72 * old.height + 0.05 * u || -h >= card.height + stem + 0.03 * u
                        var score = abs(Double((w + abs(h)) / u) - 0.80) + r.next() * 0.30
                        score += max(0, Double(w / s.width) - 0.50) * 4
                        // The walker stays in the picture all the way there.
                        let low = s.height / 2 - (stem + old.height) / 2 - 0.05 * u, high = s.height / 2 + (stem + old.height) / 2 - 0.12 * u
                        score += Double(max(0, -h - low, h - high) / u) * 12
                        if !apart { score += 3 }
                        if dy != 0, (dy > 0) != (climb > 0) { score += 0.25 }
                        if dx == 0 { score += 0.5 }
                        let back = cameUp != 0 && CGFloat(dy) * cameUp < 0
                        if score > best.score { continue }
                        for flat in [true, false] {
                            // Not straight back down the street it came up.
                            if back, !flat || dx == 0 { continue }
                            let wet = city.crosses(at.x, at.y, at.x + dx, at.y + dy, flatFirst: flat) ? 6.0 : 0
                            // Nor behind the card that's being read.
                            let hidden = h > 0 && (!flat || w < old.width / 2 + 0.05 * u) ? 1.2 : 0
                            if score + wet + hidden < best.score { best = (score + wet + hidden, at.x + dx, at.y + dy, flat) }
                        }
                    }
                }
                let a = way[0], b = city.point(best.x, best.y)
                if a.x != b.x, a.y != b.y { way.append(best.flat ? CGPoint(x: b.x, y: a.y) : CGPoint(x: a.x, y: b.y)) }
                way.append(b)
                at = (best.x, best.y)
                let end = way[way.count - 1], turn = way[way.count - 2]
                cameUp = end.x == turn.x ? end.y - turn.y : 0
            }
            way = Self.rounded(way, 0.026 * u)
            let length = zip(way, way.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
            walked += length
            let pin = way[way.count - 1]
            var leave = line.start, arrive = line.start
            if i > 0 {
                leave = max(min(lines[i - 1].end, line.start - 0.50), stops[i - 1].arrive)
                arrive = max(line.start + 0.28, leave + 0.05)
            }
            stops.append(Stop(text: text, line: line, card: card, pin: pin, view: CGPoint(x: pin.x, y: pin.y + (stem + card.height) / 2),
                              zoom: CGFloat(0.96 + 0.13 * r.next()), way: way, length: length, walked: walked, leave: leave, arrive: arrive))
            starts.append(max(line.start - 0.22, i > 0 ? lines[i - 1].start + 0.05 : 0))
            comes.append(leave)
        }

        held = feel.voices.map { v in v.indices.filter { v[$0].held > 0.12 } }
        world.anchorPoint = .zero
        func tile(_ picture: CGImage?, opaque: Bool) -> CALayer {
            let l = CALayer()
            l.anchorPoint = .zero
            l.bounds = CGRect(origin: .zero, size: city.drawn)
            l.contents = picture
            l.isOpaque = opaque
            l.minificationFilter = .trilinear      // a break sees it from far up
            world.addSublayer(l)
            return l
        }
        tiles = (0..<20).map { _ in tile(city.picture, opaque: true) }
        if let d = city.dry {
            dry = tiles.map { t in
                let l = CALayer()
                l.frame = d.frame; l.contents = d.picture; l.isOpaque = true; l.minificationFilter = .trilinear; l.fade(0)
                t.addSublayer(l)
                return l
            }
        }
        seen = tiles.map { _ in true }
        // The chorus: everybody's home. Drawn only for a song that has one.
        if !feel.choruses.isEmpty { city.lightUp(); evening = (0..<4).map { _ in tile(city.lights, opaque: false) } }
        world.addSublayer(lamp)
        func stroke(_ wide: Double, _ color: RGBA) -> CAShapeLayer {
            let l = PhoneKit.shape(CGMutablePath(), fill: nil, scale: c.scale)
            l.strokeColor = color.cg
            l.lineWidth = CGFloat(wide) * u
            l.lineCap = .round
            l.lineJoin = .round
            world.addSublayer(l)
            return l
        }
        // In the chorus the way burns brighter.
        blaze = [(0.168, 0.026), (0.146, 0.034), (0.125, 0.042), (0.105, 0.052), (0.086, 0.066), (0.067, 0.090), (0.048, 0.14), (0.031, 0.30)].map { stroke($0.0, RGBA(1, 0.58, 0.20, $0.1)) }
        route = [(0.082, RGBA(1, 0.58, 0.18, 0.045)), (0.060, RGBA(1, 0.58, 0.18, 0.07)), (0.041, RGBA(1, 0.60, 0.20, 0.11)), (0.026, RGBA(1, 0.62, 0.22, 0.22)), (0.015, Ink.route), (0.0055, RGBA(1, 0.90, 0.70))].map(stroke)
        screen.frame = map
        screen.masksToBounds = true
        if c.overDesktop { screen.cornerRadius = 0.05 * u; screen.cornerCurve = .continuous }
        // Everything in it is placed in the scene's own coordinates.
        screen.bounds = map
        screen.addSublayer(world)
        // The far streets fall away into the dark.
        dusk.frame = map
        dusk.contents = PhoneKit.picture(CGSize(width: 160, height: 100), 2) { g in
            let stops = (0...8).map { k -> CGColor in let x = Double(k) / 8; return RGBA(0.015, 0.02, 0.045, 0.80 * x * x * (3 - 2 * x)).cg }
            guard let fall = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: nil) else { return }
            g.translateBy(x: 80, y: 50); g.scaleBy(x: 1.6, y: 1)
            g.drawRadialGradient(fall, startCenter: .zero, startRadius: 16, endCenter: .zero, endRadius: 68, options: .drawsAfterEndLocation)
        }
        screen.addSublayer(dusk)
        screen.addSublayer(dawn)      // the whole walk goes here
        let d = 0.034 * u
        for (l, k, color) in [(halo, 2.4, RGBA(1, 0.66, 0.22, 0.30)), (head, 1.0, RGBA.white)] {
            l.bounds = CGRect(x: 0, y: 0, width: d * k, height: d * k)
            l.cornerRadius = d * k / 2
            l.backgroundColor = color.cg
            screen.addSublayer(l)
        }
        let core = PhoneKit.box(CGSize(width: d * 0.64, height: d * 0.64), radius: d, color: Ink.route)
        core.cornerCurve = .circular
        core.position = CGPoint(x: d / 2, y: d / 2)
        head.addSublayer(core)
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        screen.addSublayer(deck.layer)

        // How far it has been.
        distance = PhoneFigures(size: minor * 1.25, weight: .semibold, color: Ink.text, scale: c.scale, fromRight: false, extra: " km")
        let widest = LyricsText.outline("88.88 km", font: NSFont.monospacedDigitSystemFont(ofSize: minor * 1.25, weight: .semibold)).width
        let h = minor * 2.5, pill = PhoneKit.box(CGSize(width: widest + minor * 3.4, height: h), radius: h / 2, color: Ink.card)
        let walker = PhoneKit.symbol("figure.walk", box: minor * 1.4, color: Ink.hot, scale: c.scale)
        walker.position = CGPoint(x: minor * 1.4, y: h / 2)
        distance.layer.position = CGPoint(x: minor * 2.4, y: h / 2 - minor * 0.45)
        pill.addSublayer(walker); pill.addSublayer(distance.layer)
        pill.position = CGPoint(x: s.minX + pill.bounds.width / 2, y: s.minY + h / 2)
        self.pill = pill.bounds.size
        odometer.addSublayer(pill)
        screen.addSublayer(odometer)
        root.addSublayer(screen)
    }

    /// A way's corners, turned the way people cut them.
    private static func rounded(_ p: [CGPoint], _ r: CGFloat) -> [CGPoint] {
        guard p.count == 3 else { return p }
        func toward(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            let d = max(hypot(b.x - a.x, b.y - a.y), 0.001), k = min(r, d / 2) / d
            return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
        }
        let a = toward(p[1], p[0]), b = toward(p[1], p[2])
        return [p[0]] + (0...8).map { k in
            let x = CGFloat(k) / 8, i = (1 - x) * (1 - x), j = 2 * x * (1 - x), l = x * x
            return CGPoint(x: i * a.x + j * p[1].x + l * b.x, y: i * a.y + j * p[1].y + l * b.y)
        } + [p[2]]
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let stop = stops[i], c = context, u = unit, holder = CALayer()
        let r = 0.026 * u, p = pinPath(r)
        let pin = CALayer()
        let body = PhoneKit.shape(p, fill: Ink.route, scale: c.scale)
        body.strokeColor = RGBA(1, 0.86, 0.62).cg
        body.lineWidth = 0.0028 * u
        body.lineJoin = .round
        body.shadowPath = p
        body.shadowOpacity = 0.55; body.shadowRadius = 0.010 * u; body.shadowOffset = CGSize(width: 0, height: -0.004 * u)
        pin.addSublayer(body)
        pin.addSublayer(PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.40 * r, y: 1.75 * r, width: 0.8 * r, height: 0.8 * r), transform: nil), fill: Ink.casing, scale: c.scale))
        let ring = PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.05 * u, y: -0.05 * u, width: 0.1 * u, height: 0.1 * u), transform: nil), fill: nil, scale: c.scale)
        ring.strokeColor = Ink.route.cg
        ring.lineWidth = 0.005 * u
        let card = slab(stop.card, loud: feel.chorus[i])
        card.anchorPoint = CGPoint(x: 0.5, y: 0)
        let words = stop.text.build(color: Ink.text, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(stop.line.text) ? stop.card.width - pad - stop.text.size.width : pad, y: pad * 0.75)
        let where_ = PhoneKit.label(i == 0 ? "Start" : "Stop \(i + 1)  ·  \(Self.km(stop.walked, u)) km", size: minor, weight: .medium, color: Ink.small, scale: c.scale, width: stop.card.width - 2 * pad)
        where_.position = CGPoint(x: pad + where_.bounds.width / 2, y: stop.card.height - pad * 0.8 - minor * 0.6)
        card.addSublayer(words); card.addSublayer(where_)
        let d = 0.022 * u, spot = PhoneKit.box(CGSize(width: d, height: d), radius: d, color: RGBA(1, 0.95, 0.86))
        spot.cornerCurve = .circular
        spot.borderColor = Ink.casing.cg
        spot.borderWidth = 0.18 * d
        for l in [spot, ring, pin, card] { holder.addSublayer(l) }
        return (Node(pin: pin, card: card, text: stop.text, ring: ring, spot: spot), holder)
    }

    /// A label on the map: softly lit from above, a thin light along its upper edge, its shadow baked.
    private func slab(_ size: CGSize, loud: Bool = false) -> CALayer {
        let u = unit, card = CALayer(), under = CALayer(), r = 0.036 * u, hair = max(0.0018 * u, 0.5), spill = 0.05 * u
        card.bounds = CGRect(origin: .zero, size: size)
        if shadow == nil { shadow = PhoneKit.shade(CGSize(width: 0.6 * u, height: 0.2 * u), radius: r, spill: spill, alpha: 0.72).contents.map { $0 as! CGImage } }
        under.contents = shadow
        under.frame = card.bounds.insetBy(dx: -spill, dy: -spill).offsetBy(dx: 0, dy: -0.010 * u)
        let edge = PhoneKit.panel(size, radius: r, top: .white, bottom: .white), high = loud ? RGBA(1, 0.80, 0.52, 0.95) : RGBA(0.42, 0.48, 0.62), low = loud ? RGBA(0.50, 0.32, 0.14) : RGBA(0.13, 0.15, 0.215)
        edge.colors = [low.cg, low.mixed(high, 0.25).cg, high.cg]; edge.locations = [0, 0.7, 1]
        let face = PhoneKit.panel(CGSize(width: size.width - 2 * hair, height: size.height - 2 * hair), radius: r - hair, top: loud ? RGBA(0.165, 0.118, 0.105) : Ink.cardTop, bottom: loud ? RGBA(0.080, 0.064, 0.086) : Ink.card)
        for l in [edge, face] { l.position = CGPoint(x: size.width / 2, y: size.height / 2) }
        for l in [under, edge, face] { card.addSublayer(l) }
        return card
    }

    /// The rings of light around `o`: what each lights of the streets and the windows, by the way it takes to get there.
    private func makeSpread(_ line: Int, _ word: Int) -> Spread {
        let u = unit, o = walker(feel.voice(line, word).start).at, step = 0.040 * u, n = 20
        let streets = (0..<n).map { _ in CGMutablePath() }, windows = (0..<n).map { _ in CGMutablePath() }, reach = step * CGFloat(n)
        func lit(_ s: PhoneCity.Street) -> CGFloat { city.width(s) * (s == .avenue ? 0.42 : 0.70) }
        for vertical in [true, false] {
            let mid = vertical ? o.x : o.y
            for (s, wide) in city.streets(from: mid - reach, to: mid + reach, vertical: vertical) {
                let off = s - mid, w = lit(wide)
                for k in 0..<n {
                    let a = max(CGFloat(k) * step - abs(off), 0), b = CGFloat(k + 1) * step - abs(off)
                    guard b > 0 else { continue }
                    for side in [CGFloat(1), -1] {
                        let far = side * (a + b) / 2, low = side > 0 ? a : -b
                        let at = vertical ? CGPoint(x: s, y: o.y + far) : CGPoint(x: o.x + far, y: s)
                        if city.inPark(at) || !(vertical && wide == .avenue) && city.nearWater(at) { continue }
                        streets[k].addRect(vertical ? CGRect(x: off - w / 2, y: low, width: w, height: b - a) : CGRect(x: low, y: off - w / 2, width: b - a, height: w))
                    }
                }
            }
        }
        // The boulevards run corner to corner.
        let size = city.size, ease = size.height / size.width, bit = step / 2, half = 0.0075 * u, d = hypot(size.width, size.height), nx = -size.height / d * half, ny = size.width / d * half
        for q in Int(((o.y - reach - (o.x + reach) * ease) / size.height).rounded(.down))...Int(((o.y + reach - (o.x - reach) * ease) / size.height).rounded(.up)) {
            for i in -Int(reach / bit)..<Int(reach / bit) {
                let x = CGFloat(i) * bit, a = CGPoint(x: x, y: (o.x + x) * ease + CGFloat(q) * size.height - o.y), b = CGPoint(x: x + bit, y: a.y + bit * ease), k = Int((abs(a.x + b.x) + abs(a.y + b.y)) / 2 / step)
                if k < n { streets[k].addLines(between: [CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: b.x + nx, y: b.y + ny)]); streets[k].closeSubpath() }
            }
        }
        let z = 0.0070 * u
        city.eachWindow(near: o, reach) { p in
            let k = Int((abs(p.x) + abs(p.y)) / step)
            if k < n { windows[k].addRect(CGRect(x: p.x - z / 2, y: p.y - z / 2, width: z, height: z)) }
        }
        let made = Spread(line: line, word: word, rings: (0..<n).map { k in
            (PhoneKit.shape(streets[k], fill: RGBA(1, 0.68, 0.32, 0.80), scale: context.scale), PhoneKit.shape(windows[k], fill: RGBA(1, 0.86, 0.60), scale: context.scale))
        })
        for r in made.rings { made.layer.addSublayer(r.streets); made.layer.addSublayer(r.windows) }
        made.layer.position = o
        return made
    }

    /// How far the camera goes up for a break, and where it stands.
    private func outlook(_ last: Int, _ next: Int?) -> (zoom: CGFloat, eye: CGPoint) {
        var box = CGRect(origin: stops[0].pin, size: .zero)
        for i in 0...(next ?? last) { for p in stops[i].way where i > 0 { box = box.union(CGRect(origin: p, size: .zero)) } }
        // Room at the foot for the sign.
        let u = unit, foot = 0.17 * u, side = 0.11 * u, room = CGSize(width: safe.width - 2 * side, height: safe.height - foot - 0.13 * u)
        let z = min(room.width / max(box.width, 1), room.height / max(box.height, 1), 0.46)
        return (z, CGPoint(x: box.midX + (map.midX - safe.midX) / z, y: box.midY - (safe.minY + foot + room.height / 2 - map.midY) / z))
    }

    private func pinPath(_ r: CGFloat) -> CGMutablePath {
        // A pin of our own: a disc on a stalk that comes to a point.
        let p = CGMutablePath()
        p.addArc(center: CGPoint(x: 0, y: 2.15 * r), radius: r, startAngle: -.pi * 0.14, endAngle: .pi * 1.14, clockwise: false)
        p.addQuadCurve(to: .zero, control: CGPoint(x: -0.436 * r, y: 0.73 * r))
        p.addQuadCurve(to: CGPoint(x: r * cos(-.pi * 0.14), y: r * (2.15 + sin(-.pi * 0.14))), control: CGPoint(x: 0.436 * r, y: 0.73 * r))
        p.closeSubpath()
        return p
    }

    private func makeAtlas(_ rest: LyricsFeel.Rest, _ last: Int) -> Atlas {
        let c = context, u = unit, view = outlook(last, rest.next), z = view.zoom
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (stops[0].pin.x - view.eye.x) * z, y: (stops[0].pin.y - view.eye.y) * z))
        if last > 0 { for i in 1...last { for p in stops[i].way { path.addLine(to: CGPoint(x: (p.x - view.eye.x) * z, y: (p.y - view.eye.y) * z)) } } }
        let widths = [0.052, 0.041, 0.031, 0.021, 0.0085, 0.0030].map { CGFloat($0) * u }
        func strokes(_ path: CGPath) -> [CAShapeLayer] { zip(widths, [RGBA(1, 0.58, 0.18, 0.06), RGBA(1, 0.58, 0.18, 0.08), RGBA(1, 0.60, 0.20, 0.11), RGBA(1, 0.62, 0.22, 0.18), Ink.route, RGBA(1, 0.90, 0.70)]).map { w, color in
            let l = PhoneKit.shape(path, fill: nil, scale: c.scale)
            l.strokeColor = color.cg; l.lineWidth = w; l.lineCap = .round; l.lineJoin = .round
            return l
        } }
        // The way so far, and the piece of it being walked now.
        let done0 = strokes(path), trail = strokes(CGMutablePath())
        let pins = PhoneKit.shape(CGMutablePath(), fill: Ink.route, scale: c.scale), holes = PhoneKit.shape(CGMutablePath(), fill: Ink.casing, scale: c.scale)
        pins.strokeColor = RGBA(1, 0.88, 0.66).cg; pins.lineWidth = 0.0020 * u; pins.lineJoin = .round
        let start = PhoneKit.shape(CGPath(ellipseIn: CGRect(x: -0.011 * u, y: -0.011 * u, width: 0.022 * u, height: 0.022 * u), transform: nil), fill: Ink.casing, scale: c.scale)
        start.strokeColor = RGBA.white.cg; start.lineWidth = 0.0055 * u
        let ahead = PhoneKit.shape(CGMutablePath(), fill: nil, scale: c.scale)
        ahead.strokeColor = RGBA(1, 0.88, 0.66, 0.9).cg; ahead.lineWidth = 0.0060 * u; ahead.lineCap = .round; ahead.lineDashPattern = [0.0001, 0.0135 * u].map { NSNumber(value: Double($0)) }
        let goal = PhoneKit.shape(pinPath(0.021 * u), fill: Ink.casing, scale: c.scale)
        goal.strokeColor = RGBA(1, 0.86, 0.62).cg; goal.lineWidth = 0.0040 * u; goal.lineJoin = .round

        // The sign at its foot: how far to the next stop, or how far it was.
        let small = minor * 1.2, size = CGSize(width: min(0.66 * u, safe.width * 0.6), height: small * 4.0), sign = slab(size), y1 = size.height - small * 1.15, y2 = small * 1.15, edge = small * 1.3
        var figures: PhoneFigures?, walks: CALayer?, done: CALayer?, along: (from: CGFloat, to: CGFloat) = (0, 0)
        let left = PhoneKit.label(rest.next.map { "Stop \($0 + 1)" } ?? c.title, size: small, weight: .semibold, color: Ink.text, scale: c.scale, width: size.width * 0.55)
        left.position = CGPoint(x: edge + left.bounds.width / 2, y: rest.next == nil ? y1 : y1)
        sign.addSublayer(left)
        if rest.next == nil {
            let far = PhoneKit.label("\(stops.count) stops  ·  \(Self.km(stops[last].walked, u)) km", size: small, weight: .medium, color: Ink.small, scale: c.scale, width: size.width - 2 * edge)
            far.position = CGPoint(x: edge + far.bounds.width / 2, y: y2)
            let mark = PhoneKit.symbol("figure.walk", box: small * 1.7, color: Ink.hot, scale: c.scale)
            mark.position = CGPoint(x: size.width - edge - small * 0.7, y: size.height / 2)
            sign.addSublayer(far); sign.addSublayer(mark)
        } else {
            let f = PhoneFigures(size: small, weight: .medium, color: Ink.small, scale: c.scale, fromRight: true, extra: " km")
            f.layer.position = CGPoint(x: size.width - edge, y: y1 - small * 0.36)
            sign.addSublayer(f.layer); figures = f
            along = (edge + small * 0.2, size.width - edge - small * 0.35)
            let bed = CGMutablePath(); bed.move(to: CGPoint(x: along.from, y: y2)); bed.addLine(to: CGPoint(x: along.to, y: y2))
            let dots = PhoneKit.shape(bed, fill: nil, scale: c.scale), line = PhoneKit.shape(bed, fill: nil, scale: c.scale)
            dots.strokeColor = RGBA(1, 1, 1, 0.34).cg; dots.lineWidth = small * 0.20; dots.lineCap = .round; dots.lineDashPattern = [0.0001, small * 0.52].map { NSNumber(value: Double($0)) }
            line.strokeColor = Ink.route.cg; line.lineWidth = small * 0.24; line.lineCap = .round
            let end = PhoneKit.shape(pinPath(small * 0.33), fill: Ink.route, scale: c.scale)
            end.position = CGPoint(x: along.to, y: y2 - small * 0.10)
            let me = PhoneKit.box(CGSize(width: small * 0.95, height: small * 0.95), radius: small, color: .white), heart = PhoneKit.box(CGSize(width: small * 0.60, height: small * 0.60), radius: small, color: Ink.route)
            me.cornerCurve = .circular; heart.cornerCurve = .circular
            heart.position = CGPoint(x: small * 0.475, y: small * 0.475)
            me.addSublayer(heart)
            me.position = CGPoint(x: along.from, y: y2)
            for l in [dots, line, end, me] { sign.addSublayer(l) }
            walks = me; done = line
        }
        let a = Atlas(rest: rest, stop: last, zoom: z, eye: view.eye, strokes: done0, widths: widths, pins: pins, holes: holes, start: start, ahead: ahead, goal: goal, trail: trail, figures: figures, walker: walks, done: done)
        a.track = along
        // Farther up than its tiles reach, the city is drawn again, from there.
        if z < nearest * 1.02 {
            let spare = 0.36 * u, seen = CGRect(x: view.eye.x - map.width / 2 / z, y: view.eye.y - map.height / 2 / z, width: map.width / z, height: map.height / z).insetBy(dx: -spare, dy: -spare)
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: seen.width * z, height: seen.height * z)
            l.contents = city.atlas(seen, zoom: z, scale: min(c.scale, (2_600_000 / (l.bounds.width * l.bounds.height)).squareRoot()), seed: c.seed)
            a.layer.addSublayer(l); a.map = l
        }
        let mean = last > 0 ? stops[last].walked / CGFloat(last) * z : u
        a.pinSize = min(max(mean / (0.115 * u), 0.34), 0.80)
        for l in done0 { a.way.addSublayer(l) }
        sign.position = CGPoint(x: safe.midX, y: safe.minY + size.height / 2)
        a.sign.addSublayer(sign)
        for l in [a.layer, a.way] + trail + [ahead, start, goal, pins, holes] { dawn.addSublayer(l) }
        odometer.superlayer.map { $0.insertSublayer(a.sign, above: odometer) }
        return a
    }
    /// As far out as the tiles still cover the screen.
    private var nearest: CGFloat { max(map.width / city.size.width / 4, map.height / city.size.height / 3) }

    private static func km(_ d: CGFloat, _ u: CGFloat) -> String { String(format: "%.2f", Double(d / u) * 0.21) }

    /// Where the walker is, and how much of the way to the stop ahead is behind them.
    private func walker(_ t: Double) -> (at: CGPoint, stop: Int, share: CGFloat) {
        var i = 0, hi = stops.count
        while i < hi { let m = (i + hi) / 2; if stops[m].line.start <= t { i = m + 1 } else { hi = m } }
        guard i > 0 else { return (stops[0].pin, 0, 1) }
        // Without motion nobody walks: the way appears with the stop.
        guard i < stops.count, !context.reduceMotion else { return (stops[i - 1].pin, i - 1, 1) }
        let a = stops[i - 1].line.start, x = LyricsEase.clamp((t - a) / max(stops[i].line.start - a, 0.01))
        let share = CGFloat(0.35 * x + 0.65 * LyricsEase.smooth(x)), way = stops[i].way
        var left = share * stops[i].length
        for (p, q) in zip(way, way.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if left <= d, d > 0 { return (CGPoint(x: p.x + (q.x - p.x) * left / d, y: p.y + (q.y - p.y) * left / d), i, share) }
            left -= d
        }
        return (stops[i].pin, i, share)
    }

    override func render(at t: Double) {
        guard !stops.isEmpty else { return }
        let c = context, u = unit, s = safe, still = c.reduceMotion
        // The host's title card is under the map until the first line.
        screen.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        guard !screen.isHidden else { return }
        let walk = walker(t)

        // The camera: standing by a stop, leaning after the walker, then on to the next.
        let k = max(started(comes, t) - 1, 0), here = stops[k]
        func stand(_ i: Int) -> CGPoint {
            var v = stops[i].view
            if !still, t > stops[i].line.start {
                let to = walk.stop > i + 1 ? stops[i + 1].pin : walk.stop == i + 1 ? walk.at : stops[i].pin
                v.x += (to.x - stops[i].pin.x) * 0.10; v.y += (to.y - stops[i].pin.y) * 0.10
            }
            return v
        }
        var eye = stand(k), zoom = here.zoom, dip = 1.0
        if k > 0, t < here.arrive {
            let x = LyricsEase.clamp((t - here.leave) / (here.arrive - here.leave))
            if still {
                // No travel: the picture goes out and comes back at the next stop.
                let cut = max(here.line.start - 0.16, here.leave)
                if t < cut { eye = stops[k - 1].view; zoom = stops[k - 1].zoom }
                dip = t < cut ? LyricsEase.clamp((cut - t) / 0.16) : LyricsEase.clamp((t - cut) / 0.26)
            } else {
                let e = CGFloat(x * x * x * (x * (6 * x - 15) + 10)), from = stand(k - 1)
                eye = CGPoint(x: from.x + (eye.x - from.x) * e, y: from.y + (eye.y - from.y) * e)
                zoom = stops[k - 1].zoom + (zoom - stops[k - 1].zoom) * e
            }
        }
        if still { zoom = 1 }
        // A held note opens the view a little, for the light to run into. A break takes it all the way up.
        let lift = feel.lift(at: t)
        if !still { for w in held[k] { zoom *= 1 - 0.06 * CGFloat(feel.voice(k, w).swell(t)) } }
        let rest = feel.rest(at: t), up = rest == nil ? 0 : feel.calm(at: t, after: 0.9, rise: 2.0, fall: 1.5, lead: 0.30)
        if up <= 0 { atlas.map { $0.sign.removeFromSuperlayer(); dawn.sublayers = nil }; atlas = nil }
        else if let rest, atlas?.rest != rest { atlas?.sign.removeFromSuperlayer(); dawn.sublayers = nil; atlas = makeAtlas(rest, rest.next.map { $0 - 1 } ?? stops.count - 1) }
        var far = 0.0
        if let a = atlas {
            if still {
                far = up > 0.5 ? 1 : 0
                if far > 0 { zoom = a.zoom; eye = a.eye }
                dip = min(dip, abs(2 * up - 1))
            } else {
                let from = zoom, to = min(a.zoom, from * 0.98)
                zoom = from * CGFloat(pow(Double(to / from), up))
                let part = (1 / zoom - 1 / from) / (1 / to - 1 / from)
                eye = CGPoint(x: eye.x + (a.eye.x - eye.x) * part, y: eye.y + (a.eye.y - eye.y) * part)
                far = LyricsEase.smooth(up * 2.2)
            }
        }
        let mid = CGPoint(x: map.midX, y: map.midY)
        func project(_ p: CGPoint) -> CGPoint { CGPoint(x: mid.x + (p.x - eye.x) * zoom, y: mid.y + (p.y - eye.y) * zoom) }

        world.put(project(.zero))
        let m = CGAffineTransform(scaleX: zoom, y: zoom)
        if world.affineTransform() != m { world.setAffineTransform(m) }
        let ox = ((eye.x - map.width / 2 / zoom) / city.size.width).rounded(.down), oy = ((eye.y - map.height / 2 / zoom) / city.size.height).rounded(.down)
        // From up there it has one river, the one nearest the walk: the tile's others go as the camera rises.
        let wet = atlas.map { Int((($0.eye.y - city.bank) / city.size.height).rounded()) } ?? 0
        // From far up another drawing of the city takes over from its tiles.
        let high = atlas?.map == nil ? 0 : LyricsEase.smooth(Double((nearest * 1.45 - zoom) / (nearest * 0.42)))
        for (i, l) in tiles.enumerated() {
            let i0 = i % 5, j0 = i / 5
            let need = high < 1 && (CGFloat(i0) + ox) * city.size.width < eye.x + map.width / 2 / zoom && (CGFloat(j0) + oy) * city.size.height < eye.y + map.height / 2 / zoom
            if seen[i] != need { seen[i] = need; l.isHidden = !need }
            guard need else { continue }
            l.put(CGPoint(x: (ox + CGFloat(i0)) * city.size.width, y: (oy + CGFloat(j0)) * city.size.height))
            if i < dry.count { dry[i].fade(Int(oy) + j0 == wet ? 0 : far) }
        }
        for (i, l) in evening.enumerated() {
            l.fade(lift * (1 - far))
            if lift > 0 { l.put(CGPoint(x: (ox + CGFloat(i % 2)) * city.size.width, y: (oy + CGFloat(i / 2)) * city.size.height)) }
        }
        dusk.fade(1 - 0.30 * lift - 0.45 * far)
        world.fade(dip)
        light(t, k, away: far)

        let n = started(starts, t), shown = max(n - 5, 0)..<n
        let corner = CGSize(width: s.minX + pill.width + 0.01 * u, height: s.minY + pill.height + 0.01 * u)
        // The route so far, from the stops still near, drawn about the first of them so its
        // numbers stay small however long the walk.
        let start = max(walk.stop - 7, 0), o = stops[start].pin, path = CGMutablePath(), near = far < 1
        path.move(to: .zero)
        if near, walk.stop > start {
            for i in (start + 1)...walk.stop {
                var left = i < walk.stop || still ? stops[i].length : stops[i].length * walk.share
                for (a, b) in zip(stops[i].way, stops[i].way.dropFirst()) {
                    let d = hypot(b.x - a.x, b.y - a.y), k = d > 0 ? min(left / d, 1) : 1
                    path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * k - o.x, y: a.y + (b.y - a.y) * k - o.y))
                    left -= d
                    if left <= 0 { break }
                }
            }
        }
        for l in route { l.fade(1 - far); if near { l.put(o); l.path = path } }
        for l in blaze { l.fade(lift * (1 - far)); if lift > 0 { l.put(o); l.path = path } }
        lamp.put(walk.at)
        // The light it carries: wider in the chorus and while a note is held.
        let glow = CGFloat(1 + 0.35 * lift + 1.05 * shining)
        lamp.size(glow, glow); lamp.fade(1 - far)
        let p = project(walk.at), beat = still ? 0.5 : 0.5 - 0.5 * cos(t * 2 * .pi / 1.6)
        head.put(p); halo.put(p)
        head.fade(dip)
        halo.fade(dip * (0.35 + 0.65 * (1 - beat)))
        let swell = CGAffineTransform(scaleX: CGFloat(0.75 + 0.35 * beat), y: CGFloat(0.75 + 0.35 * beat))
        halo.setAffineTransform(swell)
        distance.set(Self.km(stops[walk.stop].walked - stops[walk.stop].length * (still ? 0 : 1 - walk.share), u) + " km")

        if let atlas { pose(atlas, t, zoom: zoom, up: CGFloat(up), far: far, dip: dip, walk: walk, project) }
        deck.show(far < 1 ? shown : 0..<0)
        dip *= max(0, 1 - 1.7 * far)
        for (i, e) in deck.nodes {
            let stop = stops[i], at = project(stop.pin), x = t - starts[i], node = e.node
            let fall = still || x > 2 ? 0 : abs(1 - LyricsEase.spring(x, response: 0.36, damping: 0.50))
            node.pin.put(CGPoint(x: at.x, y: at.y + 0.20 * u * CGFloat(fall)))
            node.pin.fade(dip * LyricsEase.ramp(x, from: 0, 0.08))
            let wave = LyricsEase.ramp(x, from: 0.09, 0.7)
            node.ring.put(at)
            node.spot.put(at)
            node.spot.fade(dip * LyricsEase.ramp(x, from: 0.05, 0.1))
            node.ring.fade(still || wave <= 0 || wave >= 1 ? 0 : 0.8 * (1 - wave))
            if wave > 0, wave < 1 { let k = CGFloat(0.2 + LyricsEase.outCubic(wave)); node.ring.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
            // Its card: full size while it's sung, small and quiet once the walk has moved on.
            func gone(_ j: Int) -> Double { j < stops.count ? LyricsEase.smooth(LyricsEase.ramp(t, from: stops[j].leave, max(stops[j].arrive - stops[j].leave, 0.1))) : 0 }
            let past = gone(i + 1), after = gone(i + 2)
            var k = CGFloat(1 - 0.40 * past)
            if !still, x < 2 { k *= CGFloat(0.72 + 0.28 * LyricsEase.spring(x - 0.06, response: 0.38, damping: 0.66)) }
            // It comes down on the pin.
            let foot = CGPoint(x: at.x, y: at.y + stem * (1 - 0.10 * CGFloat(past)) + 0.20 * u * CGFloat(fall))
            node.card.put(foot)
            let m = CGAffineTransform(scaleX: k, y: k)
            if node.card.affineTransform() != m { node.card.setAffineTransform(m) }
            let half = stop.card.width * k / 2, room = min(foot.x - half - s.minX, s.maxX - foot.x - half, s.maxY - foot.y - stop.card.height * k, foot.y - s.minY,
                           max(foot.x - half - corner.width, foot.y - corner.height))
            let inside = past > 0 ? LyricsEase.smooth(1 + Double(room / (0.015 * u))) : 1
            node.card.fade(dip * LyricsEase.ramp(x, from: 0.06, 0.12) * (1 - 0.12 * past) * (1 - after) * inside)
            stop.text.pose(t, .tint(Ink.text, Ink.hot), still: still)
        }
    }

    /// How bright the held note's light is now.
    private var shining = 0.0

    /// A held note's light runs out from the walker along the streets, and windows come on as it passes.
    private func light(_ t: Double, _ k: Int, away: Double) {
        shining = 0
        var on: (Int, Int)?
        // A long note may still be fading as the next line begins.
        for i in [k - 1, k, k + 1] where stops.indices.contains(i) { for w in held[i] { let v = feel.voice(i, w); if t > v.start, t < v.end + 1.1 { on = (i, w) } } }
        guard let on, away < 1 else { spread?.layer.removeFromSuperlayer(); spread = nil; return }
        if spread?.line != on.0 || spread?.word != on.1 {
            spread?.layer.removeFromSuperlayer()
            let made = makeSpread(on.0, on.1)
            world.insertSublayer(made.layer, below: lamp)
            spread = made
        }
        guard let spread else { return }
        let v = feel.voice(on.0, on.1), long = v.end - v.start, n = Double(spread.rings.count), still = context.reduceMotion
        // It goes on spreading for as long as the note lasts; a short one doesn't get as far.
        let reach = n * (0.55 + 0.45 * LyricsEase.clamp(long / 2.4)), front = still ? reach : reach * (1 - pow(1 - LyricsEase.clamp((t - v.start) / long), 2.6)) + 1.5
        let gone = LyricsEase.smooth(LyricsEase.ramp(t, from: v.end, 1.1)), strong = (0.45 + 0.55 * v.held) * (still ? LyricsEase.ramp(t, from: v.start, 0.4) : 1) * (1 - gone) * (1 - away)
        shining = v.held * LyricsEase.smooth((t - v.start) / 0.8) * (1 - gone)
        for (i, r) in spread.rings.enumerated() {
            let d = Double(i), there = LyricsEase.smooth((front - d) / 3), crest = max(0, 1 - abs(front - d - 3) / 3.5), fall = 1 - 0.70 * d / n
            r.streets.fade(strong * there * (0.62 * fall + 0.38 * crest) * fall)
            r.windows.fade(strong * there * (0.55 + 0.45 * fall))
        }
    }

    /// The whole walk, all its pins, what's left of the way to the next stop and the sign that counts it.
    private func pose(_ a: Atlas, _ t: Double, zoom: CGFloat, up: CGFloat, far: Double, dip: Double, walk: (at: CGPoint, stop: Int, share: CGFloat), _ project: (CGPoint) -> CGPoint) {
        let u = unit, o = project(a.eye), k = zoom / a.zoom, still = context.reduceMotion
        dawn.fade(far * dip)
        if let l = a.map {
            l.put(o); l.size(k, k)
            l.fade(still ? 1 : LyricsEase.smooth(Double((nearest * 1.45 - zoom) / (nearest * 0.42))))
        }
        a.way.put(o); a.way.size(k, k)
        if a.posed.zoom != zoom || a.posed.eye != o {
            a.posed = (zoom, o)
            for (l, w) in zip(a.strokes, a.widths) { l.lineWidth = w / k }
            // The pins keep their size on the screen; the more of them, the smaller.
            let q = 1 + (a.pinSize - 1) * up, one = pinPath(0.026 * u * q), all = CGMutablePath(), holes = CGMutablePath(), d = 0.021 * u * q
            for i in 0...a.stop where i > 0 || a.stop == 0 {
                let p = project(stops[i].pin)
                all.addPath(one, transform: CGAffineTransform(translationX: p.x, y: p.y))
                holes.addEllipse(in: CGRect(x: p.x - d / 2, y: p.y + 0.0559 * u * q - d / 2, width: d, height: d))
            }
            a.pins.path = all; a.holes.path = holes
            a.start.put(project(stops[0].pin)); a.start.isHidden = a.stop == 0
            a.goal.size(q, q)
        }
        a.sign.fade(LyricsEase.smooth(Double(up) * 2 - 0.9) * dip)
        a.sign.put(CGPoint(x: 0, y: still ? 0 : -0.03 * u * (1 - up)))
        guard let next = a.rest.next, !still else { a.ahead.isHidden = true; a.goal.isHidden = a.rest.next == nil; if let n = a.rest.next { a.goal.put(project(stops[n].pin)) }; signal(a, still ? LyricsEase.clamp((t - a.rest.start) / (a.rest.end - a.rest.start)) : 1); return }
        // From the walker on: dots, to a pin that isn't there yet.
        let way = stops[next].way, path = CGMutablePath(), share = walk.stop == next ? walk.share : 0
        var left = share * stops[next].length
        let behind = CGMutablePath()
        behind.move(to: project(way[0]))
        path.move(to: project(walk.at))
        for (p, q) in zip(way, way.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if left < d { path.addLine(to: project(q)) } else { behind.addLine(to: project(q)) }
            left -= d
        }
        behind.addLine(to: project(walk.at))
        a.ahead.path = path
        for l in a.trail { l.path = behind }
        a.goal.put(project(stops[next].pin))
        signal(a, Double(share))
    }

    private func signal(_ a: Atlas, _ share: Double) {
        guard let next = a.rest.next, let me = a.walker, let done = a.done else { return }
        a.figures?.set(Self.km(stops[next].length * CGFloat(1 - share), unit) + " km")
        me.put(CGPoint(x: a.track.from + (a.track.to - a.track.from) * CGFloat(share), y: me.position.y))
        if done.isKind(of: CAShapeLayer.self) { (done as! CAShapeLayer).strokeEnd = CGFloat(share) }
    }
}

/// A city that isn't anywhere: a grid of uneven streets with an avenue cut across it, a river and
/// some parks. It's drawn once, as a tile whose edges meet, so a walk of any length crosses it.
private final class PhoneCity {
    let size: CGSize
    /// The tile and a hair more, to cover the seam between two.
    let drawn: CGSize
    let xs: [CGFloat], ys: [CGFloat]
    private(set) var picture: CGImage?
    /// Every window lit and the light it throws, to lay over the picture (`lightUp`).
    private(set) var lights: CGImage?
    /// The part of the tile the river runs through, as it is without it: laid over all but one row of tiles when
    /// the whole walk is seen, or the same river would run through it over and over.
    private(set) var dry: (picture: CGImage, frame: CGRect)?
    /// The river's middle.
    var bank: CGFloat { river.y }
    enum Street { case lane, street, avenue }
    /// Where the windows are, block by block; and the parks.
    private var windows: [[CGPoint]] = [], parks: [CGRect] = []
    private let unit: CGFloat, wide: (x: [Bool], y: [Bool]), river: (y: CGFloat, a: CGFloat, b: CGFloat, phase: Double, half: CGFloat)

    /// Displays of one size share it.
    private static var made: [(key: String, city: Weak)] = []
    private final class Weak { weak var city: PhoneCity?; init(_ c: PhoneCity) { city = c } }

    static func make(size: CGSize, unit: CGFloat, scale: CGFloat, seed: UInt64) -> PhoneCity {
        let key = "\(size)|\(scale)|\(seed)"
        made.removeAll { $0.city.city == nil }
        if let c = made.first(where: { $0.key == key })?.city.city { return c }
        let c = PhoneCity(view: size, unit: unit, scale: scale, seed: seed)
        made.append((key, Weak(c)))
        return c
    }

    private init(view: CGSize, unit u: CGFloat, scale: CGFloat, seed: UInt64) {
        let size = CGSize(width: max(view.width * 1.25, 2.6 * u), height: max(view.height * 1.25, 2.1 * u))
        self.size = size
        unit = u
        func streets(_ length: CGFloat, _ step: CGFloat, _ salt: Int) -> [CGFloat] {
            var r = LyricsSeed(seed, salt)
            let n = max(Int((length / step).rounded()), 3), w = (0..<n).map { _ in CGFloat(r.range(0.72, 1.28)) }, k = length / w.reduce(0, +)
            var x: CGFloat = 0
            return w.map { d in defer { x += d * k }; return x }
        }
        xs = streets(size.width, 0.235 * u, 11)
        ys = streets(size.height, 0.165 * u, 12)
        wide = (xs.indices.map { $0 % 3 == 0 }, ys.indices.map { $0 % 4 == 0 })
        var r = LyricsSeed(seed, 13)
        river = (size.height * CGFloat(r.range(0.16, 0.26)), 0.13 * u, 0.05 * u, r.range(0, 6), 0.070 * u)
        // As sharp as the screen, up to about 8 million pixels.
        let sharp = min(scale, (8_000_000 / (size.width * size.height)).squareRoot())
        drawn = CGSize(width: size.width + 2 / sharp, height: size.height + 2 / sharp)
        picture = PhoneKit.picture(drawn, sharp) { self.draw($0, seed) }
        let reach = river.a + river.b + river.half + 0.03 * u, low = ((river.y - reach) * sharp).rounded(.down) / sharp
        let band = CGRect(x: 0, y: low, width: drawn.width, height: (2 * reach * sharp).rounded(.up) / sharp)
        dry = PhoneKit.picture(band.size, sharp) { $0.translateBy(x: 0, y: -low); self.draw($0, seed, dry: true) }.map { ($0, band) }
    }

    func point(_ i: Int, _ j: Int) -> CGPoint {
        func at(_ v: [CGFloat], _ k: Int, _ length: CGFloat) -> CGFloat {
            let q = Int((Double(k) / Double(v.count)).rounded(.down))
            return v[k - q * v.count] + CGFloat(q) * length
        }
        return CGPoint(x: at(xs, i, size.width), y: at(ys, j, size.height))
    }

    func width(_ s: Street) -> CGFloat { (s == .avenue ? 0.0265 : s == .street ? 0.0155 : 0.0100) * unit }
    private func kind(_ k: Int, vertical: Bool) -> Street {
        let n = vertical ? xs.count : ys.count, q = ((k % n) + n) % n
        return (vertical ? wide.x[q] : wide.y[q]) ? .avenue : q % (vertical ? 3 : 4) == (vertical ? 1 : 2) ? .street : .lane
    }
    /// The streets between two places, however far from the tile.
    func streets(from a: CGFloat, to b: CGFloat, vertical: Bool) -> [(CGFloat, Street)] {
        let v = vertical ? xs : ys, length = vertical ? size.width : size.height, q = Int((a / length).rounded(.down)), e = Int((b / length).rounded(.down))
        return (q...max(q, e)).flatMap { t in v.indices.map { (v[$0] + CGFloat(t) * length, kind($0, vertical: vertical)) } }.filter { $0.0 > a && $0.0 < b }
    }
    /// The windows around `o`, from `o`.
    func eachWindow(near o: CGPoint, _ reach: CGFloat, _ body: (CGPoint) -> Void) {
        let x0 = Int(((o.x - reach) / size.width).rounded(.down)), x1 = Int(((o.x + reach) / size.width).rounded(.down)), y0 = Int(((o.y - reach) / size.height).rounded(.down)), y1 = Int(((o.y + reach) / size.height).rounded(.down))
        for q in x0...x1 { for r in y0...y1 { for block in windows {
            guard let f = block.first else { continue }
            let dx = CGFloat(q) * size.width - o.x, dy = CGFloat(r) * size.height - o.y
            if abs(f.x + dx) > reach + 0.4 * unit || abs(f.y + dy) > reach + 0.4 * unit { continue }
            for p in block { body(CGPoint(x: p.x + dx, y: p.y + dy)) }
        } } }
    }

    private func water(_ x: CGFloat) -> CGFloat {
        let a = Double(x / size.width) * 2 * .pi
        return river.y + river.a * CGFloat(sin(a + river.phase)) + river.b * CGFloat(sin(3 * a + river.phase * 2))
    }
    func inPark(_ p: CGPoint) -> Bool {
        let q = CGPoint(x: p.x - (p.x / size.width).rounded(.down) * size.width, y: p.y - (p.y / size.height).rounded(.down) * size.height)
        return parks.contains { $0.contains(q) }
    }
    func nearWater(_ p: CGPoint) -> Bool {
        var d = (p.y - water(p.x)).truncatingRemainder(dividingBy: size.height)
        if d < 0 { d += size.height }
        return min(d, size.height - d) < river.half + 0.035 * unit
    }
    /// Whether the way between two crossings leaves dry land anywhere but on a bridge.
    func crosses(_ i: Int, _ j: Int, _ k: Int, _ l: Int, flatFirst: Bool) -> Bool {
        let a = point(i, j), b = point(k, l), y = flatFirst ? a.y : b.y, up = flatFirst ? k : i
        if nearWater(b) { return true }
        for s in 0...10 where nearWater(CGPoint(x: a.x + (b.x - a.x) * CGFloat(s) / 10, y: y)) { return true }
        let q = ((up % xs.count) + xs.count) % xs.count
        if wide.x[q] { return false }
        let x = flatFirst ? b.x : a.x
        for s in 0...10 where nearWater(CGPoint(x: x, y: a.y + (b.y - a.y) * CGFloat(s) / 10)) { return true }
        return false
    }

    private func draw(_ c: CGContext, _ seed: UInt64, dry: Bool = false) {
        let u = unit, w = size.width, h = size.height, all = CGRect(x: 0, y: 0, width: w + u, height: h + u)
        let gutter = RGBA(0.043, 0.054, 0.090), land = RGBA(0.068, 0.083, 0.130), roof = RGBA(0.235, 0.275, 0.405)
        let lane = RGBA(0.105, 0.127, 0.190), street = RGBA(0.143, 0.171, 0.250), road = RGBA(0.215, 0.253, 0.355), boulevard = RGBA(0.262, 0.305, 0.418)
        let park = RGBA(0.058, 0.158, 0.128), sea = RGBA(0.044, 0.122, 0.215)
        c.setFillColor(gutter.cg); c.fill(all)
        let gx = xs + [w], gy = ys + [h]
        var r = LyricsSeed(seed, 21)
        func round(_ b: CGRect, _ k: CGFloat, _ color: RGBA) {
            let k = min(k, b.width / 2, b.height / 2)
            c.addPath(CGPath(roundedRect: b, cornerWidth: k, cornerHeight: k, transform: nil)); c.setFillColor(color.cg); c.fillPath()
        }
        var block: [CGPoint] = []
        // One building: its shadow, its roof, the light on its far edge, and its windows.
        func house(_ b: CGRect, _ bias: Double, count: Int) {
            guard b.width > 0.006 * u, b.height > 0.006 * u else { return }
            c.setFillColor(RGBA(0.02, 0.025, 0.05, 0.55).cg); c.fill(b.offsetBy(dx: 0.0026 * u, dy: -0.0026 * u))
            let tone = land.mixed(roof, min(max(r.range(0.08, 0.36) + bias, 0.04), 0.55))
            c.setFillColor(tone.cg); c.fill(b)
            c.setFillColor(tone.mixed(roof, 0.42).cg); c.fill(CGRect(x: b.minX, y: b.maxY - 0.0017 * u, width: b.width, height: 0.0017 * u))
            let z = 0.0052 * u
            for k in 0..<count {
                let side = r.next() < 0.5, x = side ? CGFloat(r.next()) : (r.next() < 0.5 ? 0.12 : 0.88), y = side ? (r.next() < 0.5 ? 0.14 : 0.86) : CGFloat(r.next())
                let p = CGPoint(x: b.minX + z / 2 + (b.width - z) * x, y: b.minY + z / 2 + (b.height - z) * y)
                block.append(p)
                if k == 0, r.next() < 0.36 {      // a light left on
                    c.setFillColor(RGBA(1, 0.80, 0.48, r.range(0.25, 0.80)).cg)
                    c.fill(CGRect(x: p.x - z / 2, y: p.y - z / 2, width: z, height: z))
                }
            }
        }
        // The blocks, each with a character of its own.
        for i in xs.indices { for j in ys.indices {
            func half(_ k: Int, _ v: Bool) -> CGFloat { width(kind(k, vertical: v)) / 2 + 0.0035 * u }
            let x0 = gx[i] + half(i, true), y0 = gy[j] + half(j, false), b = CGRect(x: x0, y: y0, width: gx[i + 1] - half(i + 1, true) - x0, height: gy[j + 1] - half(j + 1, false) - y0)
            block = []
            round(b, 0.008 * u, land)
            let inner = b.insetBy(dx: 0.0048 * u, dy: 0.0048 * u), bias = r.range(-0.07, 0.09), what = r.next(), gap = 0.0030 * u
            if what < 0.20 {
                // Houses round a yard.
                let deep = min(inner.width, inner.height) * CGFloat(r.range(0.24, 0.32)), yard = inner.insetBy(dx: deep + gap, dy: deep + gap)
                round(yard, 0.006 * u, land.mixed(park, r.next() < 0.6 ? 0.75 : 0.1))
                for top in [true, false] {
                    var x = inner.minX
                    while x < inner.maxX - 0.012 * u { let d = min(CGFloat(r.range(0.040, 0.085)) * u, inner.maxX - x); house(CGRect(x: x, y: top ? inner.maxY - deep : inner.minY, width: d - gap, height: deep), bias, count: 3); x += d }
                    var y = inner.minY + deep + gap
                    while y < inner.maxY - deep - 0.012 * u { let d = min(CGFloat(r.range(0.035, 0.070)) * u, inner.maxY - deep - y); house(CGRect(x: top ? inner.maxX - deep : inner.minX, y: y, width: deep, height: d - gap), bias, count: 2); y += d }
                }
            } else if what < 0.34 {
                // One or two large ones, with something on the roof.
                let split = inner.width > 0.17 * u ? CGFloat(r.range(0.38, 0.62)) : 1
                for part in [CGRect(x: inner.minX, y: inner.minY, width: inner.width * split - gap, height: inner.height), CGRect(x: inner.minX + inner.width * split, y: inner.minY, width: inner.width * (1 - split), height: inner.height)] where part.width > 0.03 * u {
                    house(part, bias + 0.10, count: 9)
                    let top = part.insetBy(dx: part.width * 0.18, dy: part.height * 0.20)
                    c.setStrokeColor(land.mixed(roof, 0.55).cg); c.setLineWidth(0.0014 * u); c.stroke(top)
                    c.setFillColor(land.mixed(roof, 0.48).cg); c.fill(CGRect(x: top.minX + top.width * CGFloat(r.range(0.1, 0.6)), y: top.minY + top.height * CGFloat(r.range(0.1, 0.5)), width: top.width * 0.22, height: top.height * 0.30))
                }
            } else if what < 0.40 {
                // A square, with trees and a fountain.
                round(inner, 0.012 * u, land.mixed(roof, 0.16))
                let trees = max(Int(inner.width / (0.024 * u)), 2)
                for k in 0..<trees { for y in [inner.minY + 0.012 * u, inner.maxY - 0.012 * u] {
                    let d = 0.0125 * u, x = inner.minX + (CGFloat(k) + 0.5) * inner.width / CGFloat(trees)
                    c.setFillColor(park.mixed(.white, 0.05).cg); c.fillEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
                } }
                let d = min(inner.width, inner.height) * 0.30
                c.setFillColor(sea.mixed(.white, 0.05).cg); c.fillEllipse(in: CGRect(x: inner.midX - d / 2, y: inner.midY - d / 2, width: d, height: d))
                c.setStrokeColor(land.mixed(roof, 0.5).cg); c.setLineWidth(0.0024 * u); c.strokeEllipse(in: CGRect(x: inner.midX - d / 2, y: inner.midY - d / 2, width: d, height: d))
            } else {
                // Rows of lots, back to back.
                let k = CGFloat(r.range(0.38, 0.62))
                for row in 0..<2 {
                    var x = inner.minX
                    let y = row == 0 ? inner.minY : inner.minY + inner.height * k + 0.0035 * u, tall = row == 0 ? inner.height * k - 0.0035 * u : inner.height * (1 - k) - 0.0035 * u, small = what > 0.72
                    while x < inner.maxX - 0.010 * u {
                        let d = min(CGFloat(small ? r.range(0.022, 0.046) : r.range(0.036, 0.090)) * u, inner.maxX - x), back = CGFloat(r.range(0, 0.22)) * tall
                        house(CGRect(x: x, y: row == 0 ? y : y + back, width: d - gap, height: tall - back), bias, count: small ? 1 : 3)
                        x += d
                    }
                }
            }
            // Not where the river and the boulevard will run.
            if !dry { windows.append(block.filter { p in
                abs(p.y - water(p.x)) > river.half + 0.022 * u && abs(p.x * h - p.y * w) / hypot(w, h) > 0.026 * u
            }) }
        } }
        func lines(_ v: [(CGPoint, CGPoint)], _ width: CGFloat, _ color: RGBA) {
            c.setStrokeColor(color.cg); c.setLineWidth(width); c.setLineCap(.butt)
            for (a, b) in v { c.move(to: a); c.addLine(to: b) }
            c.strokePath()
        }
        func down(_ k: Int) -> (CGPoint, CGPoint) { (CGPoint(x: gx[k], y: -u), CGPoint(x: gx[k], y: h + u)) }
        func over(_ k: Int) -> (CGPoint, CGPoint) { (CGPoint(x: -u, y: gy[k]), CGPoint(x: w + u, y: gy[k])) }
        func some(_ s: Street) -> [(CGPoint, CGPoint)] { gx.indices.filter { kind($0, vertical: true) == s }.map(down) + gy.indices.filter { kind($0, vertical: false) == s }.map(over) }
        lines(some(.lane), width(.lane), lane)
        lines(some(.street), width(.street), street)
        // Parks, a few blocks each, with paths, trees in clumps and a pond.
        for k in 0..<4 {
            let i = min(Int(r.next() * Double(xs.count)), xs.count - 2), j = min(Int((Double(k) + r.next()) / 4 * Double(ys.count)), ys.count - 2)
            let i2 = min(i + 1 + Int(r.next() * 2), xs.count), j2 = min(j + 1 + Int(r.next() * 3), ys.count)
            let b = CGRect(x: gx[i], y: gy[j], width: gx[i2] - gx[i], height: gy[j2] - gy[j]).insetBy(dx: 0.012 * u, dy: 0.012 * u)
            if !dry { parks.append(b) }
            for q in i..<i2 { for p in j..<j2 { windows[q * ys.count + p] = [] } }
            round(b.insetBy(dx: -0.003 * u, dy: -0.003 * u), 0.020 * u, park.mixed(.black, 0.35))
            round(b, 0.018 * u, park)
            c.saveGState()
            c.addPath(CGPath(roundedRect: b, cornerWidth: 0.018 * u, cornerHeight: 0.018 * u, transform: nil)); c.clip()
            for _ in 0..<5 { PhoneKit.pool(c, CGPoint(x: b.minX + b.width * CGFloat(r.next()), y: b.minY + b.height * CGFloat(r.next())), CGFloat(r.range(0.05, 0.11)) * u, RGBA(0.10, 0.26, 0.19, 0.5)) }
            if b.width * b.height > 0.05 * u * u {
                let e = CGRect(x: b.minX + b.width * CGFloat(r.range(0.45, 0.62)), y: b.minY + b.height * CGFloat(r.range(0.22, 0.45)), width: b.width * 0.26, height: min(b.height * 0.22, b.width * 0.2))
                c.setFillColor(sea.cg); c.fillEllipse(in: e); c.setStrokeColor(park.mixed(.white, 0.12).cg); c.setLineWidth(0.0025 * u); c.strokeEllipse(in: e)
            }
            c.setStrokeColor(park.mixed(.white, 0.13).cg); c.setLineWidth(0.0045 * u)
            c.move(to: CGPoint(x: b.minX, y: b.minY + b.height * 0.2))
            c.addCurve(to: CGPoint(x: b.maxX, y: b.maxY - b.height * 0.2), control1: CGPoint(x: b.midX, y: b.minY), control2: CGPoint(x: b.midX, y: b.maxY))
            c.move(to: CGPoint(x: b.minX + b.width * 0.7, y: b.minY))
            c.addQuadCurve(to: CGPoint(x: b.minX + b.width * 0.25, y: b.maxY), control: CGPoint(x: b.minX + b.width * 0.15, y: b.midY))
            c.strokePath()
            for _ in 0..<Int(b.width * b.height / (u * u) * 110) {
                let at = CGPoint(x: b.minX + b.width * CGFloat(r.next()), y: b.minY + b.height * CGFloat(r.next()))
                for _ in 0..<4 {
                    let d = CGFloat(r.range(0.008, 0.016)) * u, p = CGPoint(x: at.x + CGFloat(r.range(-0.018, 0.018)) * u, y: at.y + CGFloat(r.range(-0.018, 0.018)) * u)
                    c.setFillColor(park.mixed(.black, 0.30).cg); c.fillEllipse(in: CGRect(x: p.x - d / 2 + 0.002 * u, y: p.y - d / 2 - 0.002 * u, width: d, height: d))
                    c.setFillColor(park.mixed(RGBA(0.24, 0.50, 0.34), r.range(0.14, 0.34)).cg); c.fillEllipse(in: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
                }
            }
            c.restoreGState()
        }
        // The wide streets: a kerb, the road and a line down the middle.
        let kerb = RGBA(0.040, 0.050, 0.084)
        func wideStreet(_ v: [(CGPoint, CGPoint)], _ width: CGFloat, _ color: RGBA) {
            lines(v, width + 0.007 * u, kerb); lines(v, width, color)
            c.setLineDash(phase: 0, lengths: [0.014 * u, 0.018 * u]); lines(v, 0.0016 * u, color.mixed(.white, 0.22)); c.setLineDash(phase: 0, lengths: [])
        }
        let majorX = gx.indices.filter { kind($0, vertical: true) == .avenue }, majorY = gy.indices.filter { kind($0, vertical: false) == .avenue }
        wideStreet(majorY.map(over), width(.avenue), road)
        // The river: an embankment, deep at its sides, a little light down its middle; and the bridges over it.
        let flow = river(from: -0.1 * w, to: 1.1 * w)
        c.setLineJoin(.round)
        if !dry { for (extra, color) in [(0.020, land.mixed(roof, 0.42)), (0.012, RGBA(0.03, 0.05, 0.09)), (0.004, sea.mixed(.black, 0.22)), (-0.030, sea), (-0.075, sea.mixed(RGBA(0.12, 0.30, 0.46), 0.30))] {
            c.addPath(flow); c.setStrokeColor(color.cg); c.setLineWidth(2 * river.half + CGFloat(extra) * u); c.strokePath()
        } }
        for _ in 0..<(dry ? 0 : Int(w / (0.035 * u))) {      // ripples
            let x = w * CGFloat(r.next()), y = water(x) + river.half * CGFloat(r.range(-0.75, 0.75)), d = CGFloat(r.range(0.010, 0.032)) * u
            c.setStrokeColor(RGBA(0.45, 0.68, 0.88, r.range(0.06, 0.16)).cg); c.setLineWidth(0.0016 * u)
            c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + d, y: y + water(x + d) - water(x))); c.strokePath()
        }
        wideStreet(majorX.map(down), width(.avenue), road)
        wideStreet([(CGPoint(x: -w, y: -h), CGPoint(x: 2 * w, y: 2 * h))], 0.037 * u, boulevard)
        // Street lamps, and the light under them.
        eachLamp { p in
            PhoneKit.pool(c, p, 0.034 * u, RGBA(1, 0.74, 0.42, 0.20))
            c.setFillColor(RGBA(1, 0.86, 0.62, 0.85).cg)
            c.fillEllipse(in: CGRect(x: p.x - 0.0020 * u, y: p.y - 0.0020 * u, width: 0.0040 * u, height: 0.0040 * u))
        }
    }

    private func river(from a: CGFloat, to b: CGFloat) -> CGPath {
        let p = CGMutablePath(), n = max(Int((b - a) / size.width * 100), 8)
        for k in 0...n { let x = a + (b - a) * CGFloat(k) / CGFloat(n), q = CGPoint(x: x, y: water(x)); if k == 0 { p.move(to: q) } else { p.addLine(to: q) } }
        return p
    }
    private func eachLamp(_ body: (CGPoint) -> Void) {
        let u = unit, w = size.width, h = size.height, gx = xs + [w], gy = ys + [h], nx = Int(w / (0.115 * u)), ny = Int(h / (0.115 * u))
        for k in ys.indices where wide.y[k] { for i in 0..<nx {
            let p = CGPoint(x: (CGFloat(i) + 0.5) * w / CGFloat(nx), y: gy[k] + (i % 2 == 0 ? 0.016 : -0.016) * u)
            if !nearWater(p) { body(p) }
        } }
        for k in xs.indices where wide.x[k] { for i in 0..<ny { body(CGPoint(x: gx[k] + (i % 2 == 0 ? 0.016 : -0.016) * u, y: (CGFloat(i) + 0.5) * h / CGFloat(ny))) } }
    }

    /// The same streets with everybody in: nearly every window lit, the avenues glowing.
    func lightUp() {
        guard lights == nil else { return }
        let u = unit, w = size.width, h = size.height, sharp = CGFloat(picture?.width ?? 1) / drawn.width
        lights = PhoneKit.picture(drawn, min(sharp, (3_600_000 / (w * h)).squareRoot())) { c in
            var r = LyricsSeed(LyricsSeed.of("evening"), windows.count)
            let gx = xs + [w], gy = ys + [h]
            c.setFillColor(RGBA(1, 0.50, 0.20, 0.050).cg); c.fill(CGRect(x: 0, y: 0, width: w + u, height: h + u))
            func some(_ s: Street) -> [(CGPoint, CGPoint)] {
                gx.indices.filter { kind($0, vertical: true) == s }.map { (CGPoint(x: gx[$0], y: -u), CGPoint(x: gx[$0], y: h + u)) } + gy.indices.filter { kind($0, vertical: false) == s }.map { (CGPoint(x: -u, y: gy[$0]), CGPoint(x: w + u, y: gy[$0])) }
            }
            let kinds: [([(CGPoint, CGPoint)], CGFloat, Double)] = [(some(.lane), width(.lane), 0.16), (some(.street), width(.street), 0.25), (some(.avenue), width(.avenue), 0.36), ([(CGPoint(x: -w, y: -h), CGPoint(x: 2 * w, y: 2 * h))], 0.037 * u, 0.34)]
            func glow(_ g: CGContext, _ passes: [(Double, Double)]) {
                for (v, k, a) in kinds { for (wide, part) in passes {
                    g.setStrokeColor(RGBA(1, 0.66, 0.30, a * part).cg); g.setLineWidth(k * CGFloat(wide))
                    for (p, q) in v { g.move(to: p); g.addLine(to: q) }
                    g.strokePath()
                } }
            }
            // What the streets throw on the houses is soft: drawn small, laid over large.
            let haze = PhoneKit.picture(drawn, 420 / w) { glow($0, [(4.2, 0.05), (3.6, 0.06), (3.0, 0.08), (2.4, 0.10), (1.8, 0.13), (1.3, 0.16)]) }
            if let haze { c.interpolationQuality = .medium; c.draw(haze, in: CGRect(origin: .zero, size: drawn)) }
            glow(c, [(0.9, 0.42)])
            // The water and the parks stay dark, but for what falls on them.
            c.setBlendMode(.destinationOut)
            c.addPath(river(from: -0.1 * w, to: 1.1 * w)); c.setLineWidth(2 * river.half); c.setStrokeColor(RGBA(0, 0, 0, 0.72).cg); c.strokePath()
            for b in parks { c.addPath(CGPath(roundedRect: b, cornerWidth: 0.018 * u, cornerHeight: 0.018 * u, transform: nil)) }
            c.setFillColor(RGBA(0, 0, 0, 0.66).cg); c.fillPath()
            c.setBlendMode(.normal)
            eachLamp { PhoneKit.pool(c, $0, 0.052 * u, RGBA(1, 0.72, 0.38, 0.30)) }
            for (n, block) in windows.enumerated() {
                let crowd = LyricsSeed(LyricsSeed.of("home"), n), full = { var x = crowd; return x.range(0.55, 0.98) }()
                for p in block where r.next() < full {
                    let z = CGFloat(r.range(0.0056, 0.0086)) * u, tone = RGBA(1, r.range(0.74, 0.90), r.range(0.42, 0.66))
                    if r.next() < 0.30 { PhoneKit.pool(c, p, 0.017 * u, RGBA(1, 0.70, 0.36, 0.30)) }
                    c.setFillColor(RGBA(tone.r, tone.g, tone.b, r.range(0.70, 1)).cg)
                    c.fill(CGRect(x: p.x - z / 2, y: p.y - z / 2, width: z, height: z))
                }
            }
        }
    }

    /// The city from far up: the same avenues, as many as can be told apart, its parks and river, and its lights.
    func atlas(_ r: CGRect, zoom z: CGFloat, scale: CGFloat, seed: UInt64) -> CGImage? {
        let u = unit, view = CGSize(width: r.width * z, height: r.height * z)
        return PhoneKit.picture(view, scale) { c in
            let land = RGBA(0.060, 0.074, 0.118), road = RGBA(0.185, 0.220, 0.315), sea = RGBA(0.040, 0.112, 0.200), park = RGBA(0.050, 0.132, 0.112)
            c.setFillColor(land.cg); c.fill(CGRect(origin: .zero, size: view))
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - r.minX) * z, y: (p.y - r.minY) * z) }
            let x0 = Int((r.minX / size.width).rounded(.down)), x1 = Int((r.maxX / size.width).rounded(.down)), y0 = Int((r.minY / size.height).rounded(.down)), y1 = Int((r.maxY / size.height).rounded(.down))
            // Quarters: some lie brighter than others. Drawn small, they have nothing sharp in them.
            var s = LyricsSeed(seed, 77)
            let quarters = PhoneKit.picture(view, 96 / view.width) { g in
                g.setFillColor(land.cg); g.fill(CGRect(origin: .zero, size: view).insetBy(dx: -u, dy: -u))
                for _ in 0..<24 { PhoneKit.pool(g, CGPoint(x: view.width * CGFloat(s.next()), y: view.height * CGFloat(s.next())), CGFloat(s.range(0.14, 0.40)) * u, s.next() < 0.62 ? RGBA(0.140, 0.165, 0.255, 0.55) : RGBA(0.034, 0.042, 0.072, 0.55)) }
            }
            if let quarters { c.interpolationQuality = .medium; c.draw(quarters, in: CGRect(origin: .zero, size: view)) }
            // The parks, fewer of them the farther up.
            for q in x0...x1 { for t in y0...y1 { for (k, b) in parks.enumerated() {
                var pick = LyricsSeed(seed, 7 * (q * 131 + t * 17) + k)
                if Double(z) < 0.2, pick.next() > Double(z) / 0.2 * 0.8 + 0.1 { continue }
                let grow = max(1, 0.10 / z) - 1, o = at(CGPoint(x: b.minX + CGFloat(q) * size.width, y: b.minY + CGFloat(t) * size.height)), box = CGRect(origin: o, size: CGSize(width: b.width * z, height: b.height * z)).insetBy(dx: -b.width * z * min(grow, 1.4) / 2, dy: -b.height * z * min(grow, 1.4) / 2)
                let k = min(0.010 * u, box.width / 2, box.height / 2)
                c.addPath(CGPath(roundedRect: box, cornerWidth: k, cornerHeight: k, transform: nil)); c.setFillColor(park.cg); c.fillPath()
            } } }
            // Street lamps, from this far up: strings of tiny lights.
            func lamps(_ v: [(CGPoint, CGPoint)], _ a: Double) {
                let d = 0.0021 * u, pace = 0.0125 * u
                c.setFillColor(RGBA(1, 0.74, 0.38, a).cg)
                for (p, q) in v {
                    let long = hypot(q.x - p.x, q.y - p.y), n = Int(long / pace), dx = (q.x - p.x) / long * pace, dy = (q.y - p.y) / long * pace
                    c.fill((0..<max(n, 1)).map { CGRect(x: p.x + CGFloat($0) * dx - d / 2, y: p.y + CGFloat($0) * dy - d / 2, width: d, height: d) })
                }
            }
            // Streets, as far as they can be told apart; every few avenues a brighter one.
            for vertical in [true, false] {
                let lines = streets(from: vertical ? r.minX : r.minY, to: vertical ? r.maxX : r.maxY, vertical: vertical), low = vertical ? r.minX : r.minY
                let pace = (vertical ? size.width / CGFloat(xs.count) : size.height / CGFloat(ys.count)) * z, avenue = pace * (vertical ? 3 : 4)
                func draw(_ v: [CGFloat], _ width: CGFloat, _ color: RGBA) {
                    c.setFillColor(color.cg)
                    c.fill(v.map { let q = ($0 - low) * z - width / 2; return vertical ? CGRect(x: q, y: 0, width: width, height: view.height) : CGRect(x: 0, y: q, width: view.width, height: width) })
                }
                let fine = LyricsEase.smooth(Double((pace - 0.009 * u) / (0.030 * u))), mid = LyricsEase.smooth(Double((avenue - 0.010 * u) / (0.045 * u)))
                if fine > 0 { draw(lines.filter { $0.1 != .avenue }.map(\.0), max(0.012 * u * z, 0.0009 * u), RGBA(road.r, road.g, road.b, 0.30 * fine)) }
                let wide = lines.filter { $0.1 == .avenue }.map(\.0), step = max(Int((0.125 * u / avenue).rounded(.up)), 1)
                if mid > 0 { draw(wide, max(0.022 * u * z, 0.0012 * u), RGBA(road.r, road.g, road.b, 0.42 * mid)) }
                // Counted from the city's own corner, so the same ones shine at every height.
                let period = (vertical ? size.width : size.height) / CGFloat(max((vertical ? wideCount.x : wideCount.y), 1))
                let main = wide.filter { ((Int(($0 / period).rounded()) % step) + step) % step == 0 }
                for (k, a) in [(0.011, 0.035), (0.0065, 0.055)] { draw(main, CGFloat(k) * u, RGBA(1, 0.70, 0.36, a)) }
                draw(main, max(0.026 * u * z, 0.0021 * u), RGBA(road.r, road.g, road.b, 0.70))
                lamps(main.map { k in let q = (k - low) * z; return vertical ? (CGPoint(x: q, y: 0), CGPoint(x: q, y: view.height)) : (CGPoint(x: 0, y: q), CGPoint(x: view.width, y: q)) }, 0.52)
            }
            // The boulevards, corner to corner.
            let tall = size.height * z, stride = max(Int((0.55 * u / tall).rounded(.up)), 1), ease = size.height / size.width
            let across = ((y0 - x1 - 2)...(y1 - x0 + 2)).filter { (($0 % stride) + stride) % stride == 0 }.map { t in
                (at(CGPoint(x: r.minX, y: r.minX * ease + CGFloat(t) * size.height)), at(CGPoint(x: r.maxX, y: r.maxX * ease + CGFloat(t) * size.height)))
            }
            c.setStrokeColor(RGBA(0.235, 0.270, 0.375).cg); c.setLineWidth(max(0.037 * z, 0.0034) * u)
            for (a, b) in across { c.move(to: a); c.addLine(to: b) }
            c.strokePath()
            lamps(across, 0.55)
            // The river: all of it from low down, one from high up.
            let every = max(Int((0.62 * u / (size.height * z)).rounded(.up)), 1), middle = (y0 + y1) / 2
            for t in (y0 - 1)...(y1 + 1) where (((t - middle) % every) + every) % every == 0 {
                let p = CGMutablePath(), n = 90
                for k in 0...n {
                    // Slower bends from higher up.
                    let f = CGFloat(k) / CGFloat(n), x = r.minX + r.width * f, own = water(x), broad = river.y + 0.16 * u / z * CGFloat(sin(Double(f) * 5.2 + river.phase)) + 0.05 * u / z * CGFloat(sin(Double(f) * 12 + 2 * river.phase))
                    let mix = CGFloat(LyricsEase.smooth(Double((0.26 - z) / 0.12))), q = at(CGPoint(x: x, y: own + (broad - own) * mix + CGFloat(t) * size.height))
                    if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                let wide = max(2 * river.half * z, 0.030 * u)
                c.setLineJoin(.round)
                for (k, color) in [(1.0, sea.mixed(.black, 0.30)), (0.84, sea), (0.45, sea.mixed(RGBA(0.12, 0.30, 0.46), 0.25))] { c.addPath(p); c.setStrokeColor(color.cg); c.setLineWidth(wide * CGFloat(k)); c.strokePath() }
            }
            // The lights people left on.
            for _ in 0..<1500 {
                let p = CGPoint(x: view.width * CGFloat(s.next()), y: view.height * CGFloat(s.next())), d = CGFloat(s.range(0.0012, 0.0028)) * u, a = s.next()
                c.setFillColor(RGBA(1, 0.80, 0.50, 0.10 + 0.55 * a * a * a).cg); c.fill(CGRect(x: p.x, y: p.y, width: d, height: d))
            }
        }
    }
    private var wideCount: (x: Int, y: Int) { (wide.x.filter { $0 }.count, wide.y.filter { $0 }.count) }
}

// MARK: - Notifications

final class NoticesLyricScene: LyricScene {
    private enum Ink {
        static let card = (top: RGBA(0.205, 0.214, 0.252), bottom: RGBA(0.128, 0.135, 0.164)), text = RGBA(1, 1, 1), small = RGBA(0.66, 0.67, 0.73)
    }
    /// Who's writing: nobody's app, everybody's phone.
    private static let senders: [(symbol: String, name: String, color: RGBA)] = [
        ("bell.fill", "Reminder", RGBA(0.93, 0.36, 0.28)), ("cloud.moon.fill", "Weather", RGBA(0.22, 0.45, 0.80)),
        ("radio.fill", "Night Shift Radio", RGBA(0.80, 0.50, 0.12)), ("calendar", "Calendar", RGBA(0.72, 0.24, 0.40)),
        ("door.left.hand.closed", "Front Door", RGBA(0.36, 0.38, 0.46)), ("tram.fill", "Last Tram", RGBA(0.10, 0.52, 0.50)),
        ("waveform", "Voicemail", RGBA(0.16, 0.56, 0.32)), ("moon.zzz.fill", "Bedtime", RGBA(0.33, 0.30, 0.66)),
        ("water.waves", "Tide Times", RGBA(0.10, 0.48, 0.66)), ("leaf.fill", "Houseplants", RGBA(0.28, 0.50, 0.20)),
        ("book.fill", "Library", RGBA(0.55, 0.34, 0.20)), ("lightbulb.fill", "Hallway Light", RGBA(0.78, 0.58, 0.10)),
    ]

    private struct Notice {
        var text: PhoneText
        var line: LyricsTrack.Line
        var at: Double
        var height: CGFloat
        var sender: Int
        /// The wide one: how far through the song's lines this is, as a ring.
        var ring: Bool
        /// A line of the chorus: it's the song that writes, on its cover's colours.
        var loud: Bool
    }
    /// Where a card rests.
    private struct Slot {
        var y: CGFloat = 0, height: CGFloat = 0, scale = 1.0, content = 1.0
        /// How far back it is: the cards behind are darker, never see-through.
        var depth = 0.0
        mutating func add(_ p: Slot, _ q: Slot, _ k: Double) {
            y += (q.y - p.y) * CGFloat(k); height += (q.height - p.height) * CGFloat(k); scale += (q.scale - p.scale) * k
            content += (q.content - p.content) * LyricsEase.clamp(k * 3); depth += (q.depth - p.depth) * k
        }
    }
    private final class Node {
        let card: CALayer, shade: CALayer, edge: CAGradientLayer, face: CAGradientLayer, inside: CALayer, text: PhoneText, time: PhoneFigures
        var arc: CAShapeLayer?, back = -1
        init(card: CALayer, shade: CALayer, edge: CAGradientLayer, face: CAGradientLayer, inside: CALayer, text: PhoneText, time: PhoneFigures) {
            self.card = card; self.shade = shade; self.edge = edge; self.face = face; self.inside = inside; self.text = text; self.time = time
        }
    }

    private var notices: [Notice] = [], starts: [Double] = []
    /// With each line the newest, where it and the ones before it rest.
    private var rests: [[Slot]] = []
    private var pages: PhonePages?
    private var deck: PhoneDeck<Node>!, ready: [CALayer] = []
    private var wide: CGFloat = 0, pad: CGFloat = 0, tile: CGFloat = 0, minor: CGFloat = 0, ceiling: CGFloat = 0, dial: CGFloat = 0, hair: CGFloat = 0, spill: CGFloat = 0
    private let header = CALayer()
    /// A card's face at every depth: bottom and top, for the verse and for the chorus.
    private var faces: (plain: [[CGColor]], loud: [[CGColor]]) = ([], []), dusk: CGImage?
    private static let kept = 9

    /// While nobody sings: the pile gathered under one card that counts it, and the song playing below.
    private final class Player {
        let layer = CALayer(), sum = CALayer(), bar = CALayer(), left: PhoneFigures, beats: [CALayer], rest: LyricsFeel.Rest
        var length: CGFloat = 0
        init(left: PhoneFigures, beats: [CALayer], rest: LyricsFeel.Rest) { self.left = left; self.beats = beats; self.rest = rest }
    }
    private var player: Player?
    private var gathered: CGFloat = 0

    override init(track: LyricsTrack, context c: LyricSceneContext) {
        super.init(track: track, context: c)
        guard !track.lines.isEmpty else { return }
        let u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25)
        wide = min(s.width * 0.96, (c.isWide ? 1.85 : 1.36) * u); pad = 0.036 * u; tile = 0.098 * u * small; minor = 0.027 * u * small; dial = 0.170 * u * small
        ceiling = s.maxY - minor * 2.7; hair = max(0.0018 * u, 0.5); spill = 0.045 * u
        gathered = 0.118 * u * small
        let em = (c.isWide ? 0.104 : 0.084) * u * c.typeScale, gap = 0.016 * u
        var sender = Int(c.seed % UInt64(Self.senders.count)), lastRing = -2
        for (i, line) in track.lines.enumerated() {
            var r = LyricsSeed(c.seed, 3000 + i)
            let loud = feel.chorus[i], ring = i - lastRing > 4 && track.lines.count > 3 && r.next() < 0.45 && !loud
            if ring { lastRing = i }
            let lead = ring ? dial : loud ? tile * 1.3 : tile
            // A held word needs room to swell in.
            let text = PhoneText(line, voices: feel.voices[i], em: em, weight: .semibold, width: wide - 2.6 * pad - lead - 0.030 * u, height: s.height * 0.55)
            text.spread = 0.09
            let height = max(text.size.height + minor * 1.5, lead) + pad * 1.6
            notices.append(Notice(text: text, line: line, at: max(line.start - 0.20, i > 0 ? track.lines[i - 1].start + 0.05 : 0), height: height, sender: sender, ring: ring, loud: loud))
            starts.append(notices[i].at)
            let recent = notices.suffix(4).map(\.sender)
            sender = (sender + 1 + Int(r.next() * Double(Self.senders.count))) % Self.senders.count
            while recent.contains(sender) { sender = (sender + 1) % Self.senders.count }
        }
        let peek = 0.024 * u, room = ceiling - s.minY - 2 * peek
        for n in notices.indices {
            var out: [Slot] = [], bottom: CGFloat = 0, host: CGFloat = 0, size = 1.0, depth = 0
            for i in stride(from: n, through: max(n - Self.kept, 0), by: -1) {
                // The older it is, the smaller and the dimmer.
                let age = Double(n - i), k = 1 - 0.075 * min(age, 4), h = notices[i].height * CGFloat(k), y = i == n ? 0 : bottom + gap
                if depth == 0, i == n || y + h <= room { out.append(Slot(y: y, height: h, scale: k, depth: min(0.42 * age, 1.4))); bottom = y + h; host = h; size = k; continue }
                // No room left: it goes behind the last one that shows.
                depth += 1
                let tall = min(h, host * 0.8), b = Double(min(depth, 3))
                out.append(Slot(y: bottom + peek * CGFloat(min(depth, 2)) - tall, height: tall, scale: size * (1 - 0.055 * b), content: 0, depth: min(out[out.count - 1].depth + 0.8, 3)))
            }
            // A short pile hangs a little lower, so the screen is never all below it.
            let spare = max(room + 2 * peek - (out.map { $0.y + $0.height }.max() ?? 0), 0) * 0.42
            for i in out.indices { out[i].y += spare }
            rests.append(out)
        }
        if c.reduceMotion { pages = PhonePages(advance: notices.map { $0.height + gap }, full: notices.map(\.height), room: ceiling - s.minY) }

        // The cover's colours, deep enough for white type.
        func deep(_ x: RGBA, _ to: Double) -> RGBA {
            let light = 0.2126 * pow(x.r, 2.2) + 0.7152 * pow(x.g, 2.2) + 0.0722 * pow(x.b, 2.2)
            return x.mixed(.black, 1 - min(1, pow(to / max(light, 0.001), 1 / 2.2)))
        }
        let hot = c.colors.highlight, warm = c.colors.accent ?? c.colors.highlight
        func ramp(_ top: RGBA, _ bottom: RGBA) -> [[CGColor]] {
            (0...24).map { let k = Double($0) / 24 * 0.76; return [bottom.mixed(.black, k).cg, top.mixed(.black, k).cg] }
        }
        faces = (ramp(Ink.card.top, Ink.card.bottom), ramp(deep(hot, 0.150), deep(warm, 0.050)))
        dusk = PhoneKit.shade(CGSize(width: wide, height: 0.2 * u), radius: 0.044 * u, spill: spill, alpha: 0.62).contents.map { $0 as! CGImage }
        ready = notices.map { self.mark($0) }
        deck = PhoneDeck(make: { [unowned self] in self.make($0) }, drop: { $0.text.drop() })
        root.addSublayer(deck.layer)

        let title = PhoneKit.label(c.title, size: minor * 1.08, weight: .semibold, color: Ink.small.mixed(.white, 0.35), scale: c.scale, width: wide * 0.8)
        let art = c.artwork == nil ? nil : PhoneKit.cover(c, side: minor * 1.7, radius: minor * 0.4), lead = art == nil ? 0 : minor * 2.2, y = s.maxY - minor * 0.95
        let all = title.bounds.width + lead
        title.position = CGPoint(x: s.midX - all / 2 + lead + title.bounds.width / 2, y: y)
        art?.position = CGPoint(x: s.midX - all / 2 + minor * 0.85, y: y)
        header.addSublayer(PhoneKit.ground(CGRect(x: s.midX - all / 2 - minor * 0.6, y: y - minor * 1.0, width: all + minor * 1.3, height: minor * 2.0), radius: minor, c))
        header.addSublayer(title); if let art { header.addSublayer(art) }
        root.addSublayer(header)
    }

    private func mark(_ n: Notice) -> CALayer {
        PhoneKit.symbol(Self.senders[n.sender].symbol, box: tile * 0.58, color: .white, scale: context.scale)
    }
    /// The little square a notice comes with: its sender's, or the song's cover.
    private func icon(_ n: Notice, _ side: CGFloat) -> CALayer {
        if n.loud { return PhoneKit.cover(context, side: side, radius: side * 0.24) }
        let from = Self.senders[n.sender].color
        let t = PhoneKit.panel(CGSize(width: tile, height: tile), radius: tile * 0.27, top: from.mixed(.white, 0.14), bottom: from.mixed(.black, 0.16)), m = mark(n)
        m.position = CGPoint(x: tile / 2, y: tile / 2)
        t.addSublayer(m)
        if side != tile { t.setAffineTransform(CGAffineTransform(scaleX: side / tile, y: side / tile)) }
        return t
    }

    /// A card's body: a shadow under it, a light along its upper edge, its face.
    private func body(_ size: CGSize, loud: Bool) -> (card: CALayer, shade: CALayer, edge: CAGradientLayer, face: CAGradientLayer) {
        let r = 0.044 * context.unit, card = CALayer(), under = CALayer(), looks = loud ? faces.loud : faces.plain
        card.bounds = CGRect(origin: .zero, size: size)
        under.contents = dusk
        let edge = PhoneKit.panel(size, radius: r, top: loud ? RGBA(1, 1, 1, 0.60) : RGBA(1, 1, 1, 0.34), bottom: RGBA(1, 1, 1, 0.07))
        let face = PhoneKit.panel(size, radius: r - hair, top: .black, bottom: .black)
        // The light is on the upper edge alone.
        edge.locations = [0, 0.75, 1]; edge.colors = [RGBA(1, 1, 1, 0.07).cg, RGBA(1, 1, 1, 0.10).cg, (loud ? RGBA(1, 1, 1, 0.58) : RGBA(1, 1, 1, 0.34)).cg]
        face.colors = looks[0]
        for l in [under, edge, face] { l.anchorPoint = .zero; card.addSublayer(l) }
        resize(card, under, edge, face, size)
        return (card, under, edge, face)
    }
    private func resize(_ card: CALayer, _ under: CALayer, _ edge: CALayer, _ face: CALayer, _ size: CGSize) {
        card.bounds = CGRect(origin: .zero, size: size)
        under.frame = CGRect(origin: .zero, size: size).insetBy(dx: -spill, dy: -spill).offsetBy(dx: 0, dy: -spill * 0.35)
        edge.frame = CGRect(origin: .zero, size: size)
        face.frame = CGRect(origin: .zero, size: size).insetBy(dx: hair, dy: hair)
    }

    private func make(_ i: Int) -> (Node, CALayer) {
        let n = notices[i], c = context, u = c.unit, from = Self.senders[n.sender], holder = CALayer()
        let b = body(CGSize(width: wide, height: n.height), loud: n.loud), small = n.loud ? RGBA(1, 1, 1, 0.78) : Ink.small
        // Hung from the card's top, so the card can close up under it.
        let inside = CALayer(), lead = n.ring ? dial : n.loud ? tile * 1.3 : tile, x = pad + lead + 0.030 * u
        let mid = -n.height / 2
        var arc: CAShapeLayer?
        if n.ring {
            let r = dial * 0.43, circle = CGMutablePath()
            circle.addArc(center: .zero, radius: r, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
            for (k, color) in [from.color.mixed(.black, 0.62), from.color.mixed(.white, 0.22)].enumerated() {
                let l = PhoneKit.shape(circle, fill: nil, scale: c.scale)
                l.strokeColor = color.cg
                l.lineWidth = dial * 0.12
                l.lineCap = .round
                l.position = CGPoint(x: pad + dial / 2, y: mid)
                inside.addSublayer(l)
                if k == 1 { arc = l }
            }
            let a = PhoneKit.label("\(i + 1)", size: dial * 0.30, weight: .bold, color: Ink.text, scale: c.scale, width: dial * 0.6)
            let b = PhoneKit.label("of \(notices.count)", size: dial * 0.13, weight: .medium, color: Ink.small, scale: c.scale, width: dial * 0.6)
            a.position = CGPoint(x: pad + dial / 2, y: mid + dial * 0.06)
            b.position = CGPoint(x: pad + dial / 2, y: mid - dial * 0.15)
            inside.addSublayer(a); inside.addSublayer(b)
        } else {
            let t = icon(n, lead)
            t.position = CGPoint(x: pad + lead / 2, y: n.text.rows == 1 ? mid : -pad * 0.9 - lead / 2)
            inside.addSublayer(t)
        }
        let block = n.text.size.height + minor * 1.5, top = mid + block / 2, song = c.artist.isEmpty ? c.title : c.artist
        let name = PhoneKit.label(n.ring ? "Song Progress" : n.loud ? song : from.name, size: minor, weight: n.loud ? .semibold : .medium, color: small, scale: c.scale, width: (wide - x) * 0.6)
        name.position = CGPoint(x: x + name.bounds.width / 2, y: top - minor * 0.6)
        let words = n.text.build(color: Ink.text, scale: c.scale)
        words.position = CGPoint(x: PhoneText.isRTL(n.line.text) ? wide - pad - n.text.size.width : x, y: top - block)
        let time = PhoneFigures(size: minor, weight: .medium, color: small, scale: c.scale, fromRight: true, extra: "nowmsag ")
        time.layer.position = CGPoint(x: wide - pad, y: top - minor * 0.95)
        for l in [name, words, time.layer] { inside.addSublayer(l) }
        b.card.addSublayer(inside)
        holder.addSublayer(b.card)
        let node = Node(card: b.card, shade: b.shade, edge: b.edge, face: b.face, inside: inside, text: n.text, time: time)
        node.arc = arc
        return (node, holder)
    }

    /// The song's own card, and the one that counts the pile.
    private func makePlayer(_ rest: LyricsFeel.Rest, count: Int) -> Player {
        let c = context, u = c.unit, s = c.safe, small = min(max(c.typeScale, 0.8), 1.25), portrait = s.width < 1.1 * u
        let art = min((c.isWide ? 0.50 : 0.42) * u, s.height * 0.46, wide * 0.42), size = CGSize(width: wide, height: art + 2 * pad)
        let p = Player(left: PhoneFigures(size: minor * 1.35, weight: .semibold, color: RGBA(1, 1, 1, 0.80), scale: c.scale, fromRight: true, extra: ":"),
                       beats: (0..<4).map { _ in PhoneKit.box(CGSize(width: minor * 0.34, height: minor * 1.7), radius: minor * 0.17, color: RGBA(1, 1, 1, 0.92)) }, rest: rest)
        let b = body(size, loud: true)
        let cover = PhoneKit.cover(c, side: art, radius: 0.026 * u)
        cover.position = CGPoint(x: pad + art / 2, y: size.height / 2)
        let x = pad + art + pad * 1.3, room = wide - x - pad * 1.2
        let name = PhoneKit.label(c.title, size: min(0.080, 0.080 * small) * u * (portrait ? 0.7 : 1), weight: .bold, color: Ink.text, scale: c.scale, width: room)
        let who = PhoneKit.label(c.artist, size: 0.044 * u * small * (portrait ? 0.8 : 1), weight: .medium, color: RGBA(1, 1, 1, 0.74), scale: c.scale, width: room)
        name.position = CGPoint(x: x + name.bounds.width / 2, y: size.height * 0.63)
        who.position = CGPoint(x: x + who.bounds.width / 2, y: name.position.y - name.bounds.height * 0.5 - who.bounds.height * 0.45)
        let track = PhoneKit.box(CGSize(width: room, height: minor * 0.42), radius: minor, color: RGBA(1, 1, 1, 0.24))
        track.position = CGPoint(x: x + room / 2, y: pad + minor * 2.1)
        p.bar.backgroundColor = RGBA(1, 1, 1, 0.94).cg
        p.bar.cornerRadius = minor * 0.21
        p.bar.anchorPoint = CGPoint(x: 0, y: 0.5)
        p.bar.position = CGPoint(x: x, y: track.position.y)
        p.length = room
        p.left.layer.position = CGPoint(x: x + room, y: pad + minor * 0.2)
        for l in [cover, name, who, track, p.bar, p.left.layer] { b.card.addSublayer(l) }
        for (k, l) in p.beats.enumerated() {
            l.anchorPoint = CGPoint(x: 0.5, y: 0)
            l.position = CGPoint(x: x + minor * (0.17 + 0.62 * CGFloat(k)), y: pad + minor * 0.05)
            b.card.addSublayer(l)
        }
        b.card.anchorPoint = CGPoint(x: 0.5, y: 1)
        p.layer.addSublayer(b.card)

        // "7 notifications", and who the last of them were from.
        var last: [CALayer] = [], at = pad
        var from: [Notice] = []
        for n in notices[..<count].reversed() where from.count < 3 && !(n.loud ? from.contains(where: \.loud) : from.contains { !$0.loud && $0.sender == n.sender }) { from.append(n) }
        for n in from {
            let side = gathered * 0.60, t = icon(n, side), ring = PhoneKit.box(CGSize(width: side * 1.10, height: side * 1.10), radius: side * 0.30, color: Ink.card.top.mixed(Ink.card.bottom, 0.5))
            t.position = CGPoint(x: at + side / 2, y: 0); ring.position = t.position
            last.insert(ring, at: 0); last.insert(t, at: 1)
            at += side * 0.72
        }
        if c.reduceMotion {      // no pile has gathered under it
            let b = body(CGSize(width: wide, height: gathered), loud: notices[count - 1].loud)
            b.card.position = CGPoint(x: wide / 2, y: 0)
            p.sum.addSublayer(b.card)
        }
        for l in last { p.sum.addSublayer(l) }
        let label = PhoneKit.label(count == 1 ? "1 notification" : "\(count) notifications", size: minor * 1.55, weight: .semibold, color: Ink.text, scale: c.scale, width: wide * 0.6)
        label.position = CGPoint(x: at + gathered * 0.60 * 0.28 + pad * 0.6 + label.bounds.width / 2, y: 0)
        p.sum.addSublayer(label)
        return p
    }

    override func render(at t: Double) {
        guard !notices.isEmpty else { return }
        let c = context, u = c.unit, s = c.safe, still = c.reduceMotion, n = started(starts, t), now = n - 1
        header.fade(PhoneKit.arrival(t, first: track.lines[0].start))
        guard n > 0 else { deck.show(0..<0); player?.layer.removeFromSuperlayer(); player?.sum.removeFromSuperlayer(); player = nil; return }
        var low = max(n - Self.kept, 0)
        if let pages { low = now; while low > 0, pages.page[low - 1] >= pages.page[now] - 1 { low -= 1 } }
        deck.show(low..<n)
        // The arrivals still settling, each pulling the cards to where it leaves them, the near ones first.
        let calm = max(now - 6, 0)
        func pull(_ j: Int, _ i: Int) -> Double {
            let x = t - starts[j] - 0.024 * Double(min(j - i, 6))
            return x <= 0 ? 0 : x > 2.5 ? 1 : LyricsEase.spring(x, response: 0.46, damping: notices[j].loud ? 0.52 : 0.66)
        }
        // Nobody sings: the pile gathers under one card. A held note: the newest is held down too, and the rest step back.
        let hush = feel.calm(at: t, after: 0.8, rise: 1.3, fall: 0.6), hold = still ? 0 : notices[now].text.swell(t)
        var front: CGFloat = 0      // how far down the newest card hangs
        for (i, e) in deck.nodes {
            let a = notices[i], node = e.node, x = t - a.at
            var slot = Slot(), shade = 1.0, grow = 1.0
            if let pages {
                slot = Slot(y: pages.offset[i], height: a.height)
                if let next = pages.page.firstIndex(of: pages.page[i] + 1) { shade = 1 - LyricsEase.ramp(t, from: starts[next], 0.14) }
                shade *= LyricsEase.ramp(x, from: i > 0 && pages.offset[i] == 0 ? 0.12 : 0, 0.2) * (1 - LyricsEase.smooth(hush * 2))
            } else {
                func rest(_ newest: Int) -> Slot { newest - i < rests[newest].count ? rests[newest][newest - i] : { var l = rests[newest].last!; l.content = 0; return l }() }
                let first = max(calm, i)
                slot = rest(first)
                if first == i {      // dropping in, and in the chorus from closer by
                    let k = pull(i, i)
                    slot.y -= 0.16 * u * CGFloat(1 - k)
                    grow = a.loud ? 1.08 - 0.08 * min(k, 1.4) : 0.88 + 0.12 * k
                    shade = LyricsEase.ramp(x, from: 0, 0.12)
                }
                if first < now { for j in (first + 1)...now { slot.add(rest(j - 1), rest(j), pull(j, i)) } }
                if hush > 0 {
                    let age = min(now - i, 3), tall = age == 0 ? gathered : gathered * 0.8
                    slot.add(slot, Slot(y: age == 0 ? 0 : gathered + 0.020 * u * CGFloat(min(age, 2)) - tall, height: tall, scale: 1 - 0.055 * Double(age), content: 0, depth: Double(age)), hush)
                    slot.content = min(slot.content, 1 - LyricsEase.smooth(hush * 1.9))
                }
                if hold > 0 {
                    if i == now { grow *= 1 + 0.045 * hold } else { slot.y += 0.045 * CGFloat(hold) * notices[now].height; slot.scale *= 1 - 0.035 * hold; slot.depth += 1.5 * hold; slot.content *= 1 - 0.45 * hold }
                }
            }
            e.layer.fade(shade)
            guard !e.layer.isHidden else { continue }
            if i == now, pages == nil { front = slot.y }
            // The card keeps its own height inside a slot that has scaled it.
            let k = CGFloat(slot.scale * grow), h = max(slot.height / CGFloat(slot.scale), 1)
            if node.card.bounds.height != h { resize(node.card, node.shade, node.edge, node.face, CGSize(width: wide, height: h)) }
            node.inside.put(CGPoint(x: 0, y: h))
            node.card.put(CGPoint(x: s.midX, y: ceiling - slot.y - slot.height / 2 - (i == now ? 0.0225 * CGFloat(hold) * slot.height : 0)))
            node.card.size(k, k)
            node.inside.fade(slot.content)
            let back = min(Int((LyricsEase.clamp(slot.depth / 3) * 24).rounded()), 24)
            if node.back != back { node.back = back; node.face.colors = (a.loud ? faces.loud : faces.plain)[back] }
            a.text.pose(t, .rise, still: still)
            let ago = Int(max(t - a.line.start, 0))
            node.time.set(ago < 8 ? "now" : ago < 60 ? "\(ago / 5 * 5)s ago" : "\(ago / 60)m ago")
            if let arc = node.arc {
                let w = a.line.words[0].start, k = still ? 1 : LyricsEase.smooth((t - w) / max(a.line.end - w, 0.4)), v = CGFloat((Double(i) + k) / Double(notices.count))
                if arc.strokeEnd != v { arc.strokeEnd = v }
            }
        }

        guard hush > 0, let r = feel.rest(at: t) else {
            if let p = player { p.layer.removeFromSuperlayer(); p.sum.removeFromSuperlayer(); player = nil }
            return
        }
        if player?.rest != r {
            player?.layer.removeFromSuperlayer(); player?.sum.removeFromSuperlayer()
            let p = makePlayer(r, count: n)
            root.insertSublayer(p.layer, below: deck.layer); root.addSublayer(p.sum)
            player = p
        }
        guard let p = player, let card = p.layer.sublayers?.first else { return }
        let come = LyricsEase.smooth(still ? hush * 2 - 1 : hush * 2.2 - 1.2)
        p.sum.fade(LyricsEase.smooth(still ? hush * 2 - 1 : hush * 2.2 - 0.7))
        p.sum.put(CGPoint(x: s.midX - wide / 2, y: ceiling - front - gathered / 2))
        p.layer.fade(come)
        let below = ceiling - gathered - 0.075 * u, spare = max(below - s.minY - card.bounds.height, 0)
        card.put(CGPoint(x: s.midX, y: below - spare * 0.35 - (still ? 0 : 0.10 * u * CGFloat(1 - come))))
        let k = still ? 1 : CGFloat(0.94 + 0.06 * come)
        card.size(k, k)
        let done = r.end.isFinite ? LyricsEase.clamp((t - r.start) / (r.end - r.start)) : 1
        p.bar.bounds = CGRect(x: 0, y: 0, width: max(p.length * CGFloat(done), minor * 0.42), height: minor * 0.42)
        p.left.set(r.end.isFinite ? { let q = Int((r.end - t).rounded(.up)); return "-\(q / 60):" + (q % 60 < 10 ? "0" : "") + "\(q % 60)" }() : "")
        for (i, l) in p.beats.enumerated() {
            let v = r.isLast || still ? 0.35 + 0.15 * Double(i % 2) : 0.55 + 0.27 * sin(t * (4.1 + 0.9 * Double(i)) + Double(i) * 1.7) + 0.15 * sin(t * 7.3 + Double(i) * 2.6)
            l.size(1, CGFloat(max(v, 0.2)))
        }
    }
}
