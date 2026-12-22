//  LyricsSceneTerminal.swift — the Terminal style: the song as a source file (LyricScene has the rules,
//  LyricsScenePicture what the picture styles share).

import AppKit
import QuartzCore
import CoreText

private typealias E = LyricsEase

/// The song as a source file: a statement for every line, typed under a block cursor. The chorus is a function,
/// written out the first time and called after that; a break is waited out on a progress bar.
final class TerminalLyricScene: LyricScene {
    private let body: TerminalPicture
    override init(track: LyricsTrack, context: LyricSceneContext) {
        body = TerminalPicture(track: track, context: context, lead: 0.55)
        super.init(track: track, context: context)
        root.addSublayer(body.root)
    }
    override func render(at t: Double) { body.render(at: t) }
}

private final class TerminalPicture: PictureScene {
    private enum Tone { case mark, keyword, name, number, note }
    private enum Part { case word(Int, bare: Bool), quiet(String, Tone), icon(Int, String), newline(Int) }

    /// A run of characters in one place and one colour.
    private struct Token {
        var chars: [String]
        /// Cells from the token's left to each character, and past the last.
        var cells: [Int]
        /// When each is typed.
        var times: [Double] = []
        var row: Int, col: Int
        var word: Int?, icon: String?
        var tone: Tone
        /// Little words and the code itself are set lighter than the words that carry the line.
        var thin = true, bare = false
        /// The cursor doesn't follow it.
        var silent = false
        /// A held word: the letter whose key stays down, and how many more of it there's room for.
        var stuck = 0, more = 0
    }

    private struct Statement {
        var row: Int, rows: Int, tokens: [Token] = [], rtl = false
        var bar: Bar?
    }

    /// A break's progress bar: a row of cells that fill until the next line.
    private struct Bar { var row: Int, cells: Int, open: Double, from: Double, to: Double, end: Double, hot: RGBA }

    /// A held note: a letter repeats, or (where letters can't) the cursor stretches.
    private struct Held { var from: Double, to: Double, line: Int, word: Int, more: Int, rtl: Bool }

    private final class Typed {
        let token: Token, ink: Tinted?, layer: CALayer
        var pictures: [(index: Int, layer: CALayer)] = []
        var shown = -1
        init(_ t: Token, ink: Tinted?, layer: CALayer) { token = t; self.ink = ink; self.layer = layer }
    }

    private final class Block: PictureLine {
        var rows: [CALayer] = [], typed: [Typed] = [], numbers: [(layer: CALayer, at: Double)] = []
        var bar: (full: CAShapeLayer, empty: CAShapeLayer, left: CAShapeLayer)?, filled = -1, seconds = -1
    }

    private let size: CGFloat, cell: CGFloat, pitch: CGFloat, cols: Int, gutter: Int
    private let font: CTFont, thin: CTFont
    private var left: CGFloat = 0, home: CGFloat = 0
    private var statements: [Statement] = []
    private var rowTimes: [Double] = []
    /// Where the cursor goes, and when.
    private var stops: [(at: Double, row: Int, col: Int)] = []
    private var helds: [Held] = []
    /// Which time round each line's chorus is, from 1, and 0 for a verse; what's written about it goes on its first and last lines.
    private var round: [Int] = []
    /// reduceMotion: the first row of each statement's page, and when the page turns.
    private var pages: [(first: Int, at: Double)] = [], pageOf: [Int] = []
    private var pageRows = 8
    private var glyphs: [String: CGPath] = [:], thins: [String: CGPath] = [:]
    private let file = CALayer(), cursor = CALayer(), band = CALayer(), tildes = CALayer()
    private let status = CAShapeLayer()
    private var statusText = ""
    private var symbols: [String: (image: CGImage, size: CGSize)] = [:]
    private let bloom = CALayer()
    /// Over the desktop the file is a window of its own; elsewhere it's the whole screen.
    private var frame = CGRect.zero, ceiling: CGFloat = 0
    private let smallFont: CTFont
    private var window: LineWindow<Block>!

    private var tint = -1

    private static let scroll = 0.34

    override init(track: LyricsTrack, context: LyricSceneContext, lead: Double) {
        let u = context.unit, safe = context.safe
        // Room for a 26-character word and the gutter; asked to be larger still, a long word wraps.
        size = min(0.083 * u * context.typeScale * (context.overDesktop ? 0.76 : 1), safe.width / (0.62 * max(29 / max(context.typeScale, 1), 21)))
        font = LyricsText.mono(size: size, weight: .bold)
        thin = LyricsText.mono(size: size, weight: .regular)
        smallFont = LyricsText.mono(size: min(0.026 * u * max(min(context.typeScale, 1.25), 0.9), safe.width / 30), weight: .medium)
        let probe = LyricsText.outline("0", font: font)
        cell = max(probe.width, 0.5)
        pitch = size * 1.50
        gutter = 3
        cols = max(min(Int(safe.width / max(probe.width, 0.5)) - (context.overDesktop ? 6 : 4), context.overDesktop ? 38 : 46), 8)
        super.init(track: track, context: context, lead: lead)
        var n = 0
        for i in track.lines.indices { if feel.chorus[i], i == 0 || !feel.chorus[i - 1] { n += 1 }; round.append(feel.chorus[i] ? n : 0) }
        compose()
        build()
    }

    // The file

    /// Letters only, so it can stand as a name; nil when it can't.
    private func name(_ s: String) -> String? {
        let w = s.trimmingCharacters(in: .punctuationCharacters)
        guard !w.isEmpty, w.unicodeScalars.allSatisfy({ $0.value < 0x250 && $0.properties.isAlphabetic }) else { return nil }
        return w
    }

    /// The chorus, written out as a function and then called, its lines coming back as what it prints.
    private static let written = 100, printed = 101

    private func parts(_ line: LyricsTrack.Line, form: Int) -> [Part] {
        let n = line.words.count
        func w(_ k: Int, bare: Bool = false) -> [Part] {
            var p: [Part] = [.word(k, bare: bare)]
            if context.icons, let s = LyricsIcons.symbol(for: line.words[k].text) { p.append(.icon(k, s)) }
            return p
        }
        func q(_ s: String, _ t: Tone = .mark) -> [Part] { [.quiet(s, t)] }
        /// A run of words with spaces between, in quotes.
        func say(_ r: Range<Int>) -> [Part] { q("\"") + r.flatMap { k in (k > r.lowerBound ? q(" ") : []) + w(k) } + q("\"") }
        func names(_ r: Range<Int>) -> [Part] { r.flatMap { k in (k > r.lowerBound ? q(".") : []) + w(k, bare: true) } }
        let half = min(max((n + 1) / 2, 2), n - 1)
        switch form {
        case 0: return q("// ", .note) + (0..<n).flatMap { k in (k > 0 ? q(" ") : []) + w(k) }
        case 1: return q("let ", .keyword) + names(0..<1) + q(" = ") + say(1..<n)
        case 2: return n == 1 ? names(0..<1) + q("()") : names(0..<(n > 3 ? 2 : 1)) + q("(") + say((n > 3 ? 2 : 1)..<n) + q(")")
        case 3: return q("[") + (0..<n).flatMap { k in (k > 0 ? q(", ") : []) + say(k..<(k + 1)) } + q("]")
        case 4: return q("if ", .keyword) + q("(") + names(0..<1) + (half > 1 ? q("(") + say(1..<half) + q(")") : []) + q(") {")
            + [.newline(2)] + q("return ", .keyword) + say(half..<n) + [.newline(0)] + q("}")
        case 5: return q("while ", .keyword) + q("(") + names(0..<2) + q(") {") + [.newline(2)]
            + (n == 3 ? names(2..<3) + q("()") : names(2..<3) + q("(") + say(3..<n) + q(")")) + [.newline(0)] + q("}")
        case 6: return q("sing", .name) + q("(") + say(0..<n) + q(")")
        case Self.written: return say(0..<n)
        case Self.printed: return q("> ", .name) + (0..<n).flatMap { k in (k > 0 ? q(" ") : []) + w(k) }
        default: return q("return ", .keyword) + say(0..<n)
        }
    }

    private func form(_ line: LyricsTrack.Line, _ r: inout LyricsSeed, last: Int) -> Int {
        let n = line.words.count
        let bare = line.words.prefix(3).map { name($0.text) != nil }
        var can = [0, 6]
        if Self.isRTL(line.text) {}
        else if n == 1 { can = bare[0] ? [2, 2, 6] : [0, 6, 7] }
        else {
            if bare[0] { can += [1, 1] }
            if bare[0], n <= 3 || bare[1] { can += [2, 2] }
            if n <= 7 { can += [3] }
            if n >= 4, bare[0] { can += [4, 4] }
            if n >= 3, bare.allSatisfy({ $0 }) { can += [5] }
        }
        // Whole on one row if any form is.
        let fits = can.filter { f in
            var x = 0
            for p in parts(line, form: f) {
                switch p {
                case .newline(let to): x = to
                case .quiet(let s, _): x += s.count
                case .icon: x += 3
                case .word(let k, _): x += line.words[k].text.reduce(0) { $0 + Self.wide($1) }
                }
                if x > cols { return false }
            }
            return true
        }
        // Failing that, one with little about it.
        can = !fits.isEmpty ? fits : can.filter { $0 != 3 && $0 < 4 || $0 == 6 }
        let free = can.filter { $0 != last }
        return (free.isEmpty ? can : free)[Int(r.next() * Double(free.isEmpty ? can.count : free.count))]
    }

    private static func wide(_ c: Character) -> Int {
        guard let v = c.unicodeScalars.first?.value else { return 1 }
        return (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0xFE30...0xFE6F).contains(v) || (0xFF00...0xFF60).contains(v) || (0xFFE0...0xFFE6).contains(v) || v >= 0x1F000 ? 2 : 1
    }

    /// Scripts whose letters can be set one at a time.
    private static func loose(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { ($0.value < 0x530) || ($0.value >= 0x1E00 && $0.value < 0xFB00) || $0.value >= 0xFE30 && $0.value < 0xFE70 || $0.value >= 0xFF00 }
    }

    /// The letter of a held word whose key stays down: its last sung vowel. nil when it has none that can repeat.
    private static func vowel(_ chars: [String]) -> Int? {
        let l = chars.map { LyricsIcons.fold($0) }
        guard let end = l.lastIndex(where: { $0.count == 1 && $0 >= "a" && $0 <= "z" }) else { return nil }
        func sung(_ k: Int) -> Bool { "aeiou".contains(l[k].first ?? " ") || l[k] == "y" && k > 0 }
        var v = (0...end).filter(sung)
        // An e that only closes the word isn't sung.
        if l[end] == "e", let before = v.dropLast().last, before < end - 1 || v.count > 2 { v.removeLast() }
        guard let k = v.last else { return nil }
        // "raaain", "waaay", but "youuu".
        return k > 0 && v.contains(k - 1) && (l[k] == "i" || l[k] == "y") ? k - 1 : k
    }

    private func compose() {
        var row = 0, last = -1
        for (i, line) in track.lines.enumerated() {
            var seed = LyricsSeed(context.seed, 900 + i)
            let f = round[i] == 0 ? form(line, &seed, last: last) : round[i] == 1 ? Self.written : Self.printed
            last = f
            // How far in what wraps goes.
            let hang = f == Self.written ? 1 : 2, heavy = weights(i).map { $0 > 0.9 }
            var st = Statement(row: row, rows: 1), at = 0, indent = 0, r = 0
            var all = parts(line, form: f)
            if round[i] > 0, i == 0 || round[i - 1] == 0 {
                all = (round[i] == 1 ? [.quiet(cols < 19 ? "let " : "function ", .keyword), .quiet("chorus", .name), .quiet(cols < 19 ? " = {" : "() {", .mark), .newline(2)] : [.quiet("chorus", .name), .quiet("()", .mark), .newline(0)]) + all
            } else if round[i] == 1 { at = 2; indent = 2 }
            if round[i] == 1, i + 1 == round.count || round[i + 1] == 0 { all += [.newline(0), .quiet("}", .mark)] }
            func put(_ chars: [String], _ widths: [Int], _ tone: Tone, word: Int? = nil, icon: String? = nil) {
                var cells = [0]
                for w in widths { cells.append(cells.last! + w) }
                st.tokens.append(Token(chars: chars, cells: cells, row: r, col: at, word: word, icon: icon, tone: tone))
                at += cells.last!
            }
            func wrap() { r += 1; at = indent + hang }
            for (pi, p) in all.enumerated() {
                switch p {
                case .newline(let to): r += 1; indent = to; at = to
                case .quiet(let s, let tone):
                    let trailing = s.last == " "
                    if at + s.count - (trailing ? 1 : 0) > cols { wrap() }
                    put(s.map(String.init), s.map { _ in 1 }, tone)
                case .icon(let k, let name):
                    if at + 3 > cols { wrap() }
                    at += 1
                    put([""], [2], .name, word: k, icon: name)
                case .word(let k, let bare):
                    let text = bare ? (name(line.words[k].text) ?? line.words[k].text) : line.words[k].text
                    var chars: [String], widths: [Int]
                    if Self.loose(text) { chars = text.map(String.init); widths = text.map(Self.wide) }
                    else { chars = [text]; widths = [max(1, Int((LyricsText.outline(text, font: font).width / cell).rounded(.up)))] }
                    // What sits against the word's end goes with it, and so does its icon.
                    var tail = 0, after = pi + 1
                    if after < all.count, case .icon = all[after] { tail = 3; after += 1 }
                    for case .quiet(let s, _) in all[after...].prefix(while: { if case .quiet = $0 { return true }; return false }) {
                        let glued = s.prefix { $0 != " " }.count
                        tail += glued
                        if glued < s.count { break }
                    }
                    // A held word has room to be held in.
                    let v = feel.voice(i, k), held = v.held > 0.3, stuck = held && !still ? Self.vowel(chars) : nil
                    let w = widths.reduce(0, +), room = stuck == nil ? 0 : 4
                    let opened: Bool = { if case .quiet(let s, _)? = st.tokens.last.map({ Part.quiet($0.chars.joined(), $0.tone) }) { return s.hasSuffix("\"") }; return false }()
                    if at + w + max(tail, room) > cols, at > indent + hang + 1, w <= cols - indent - hang {
                        // An opening quote comes along.
                        if opened, let q = st.tokens.last, q.word == nil, q.chars == ["\""] {
                            st.tokens.removeLast(); wrap(); put(["\""], [1], .mark)
                        } else { wrap() }
                    }
                    // Longer than a row: it wraps where it must, like any editor.
                    while !chars.isEmpty {
                        var n = 0, x = 0
                        while n < chars.count, n == 0 || at + x + widths[n] <= cols { x += widths[n]; n += 1 }
                        let whole = n == chars.count && x == w
                        put(Array(chars.prefix(n)), Array(widths.prefix(n)), .name, word: k)
                        let q = st.tokens.count - 1
                        st.tokens[q].thin = !heavy[k]; st.tokens[q].bare = bare
                        if held, n == chars.count {
                            if whole, let stuck { st.tokens[q].stuck = stuck; st.tokens[q].more = max(min(cols - at - 1, 9, Int((v.end - v.start) * 5)), 0) }
                            helds.append(Held(from: 0, to: 0, line: i, word: k, more: st.tokens[q].more, rtl: Self.isRTL(line.text)))
                        }
                        chars.removeFirst(n); widths.removeFirst(n)
                        if !chars.isEmpty { wrap() }
                    }
                }
            }
            st.rows = r + 1
            if Self.isRTL(line.text) {
                // Words run right to left, row by row, inside the code that runs left to right.
                st.rtl = true
                for row in 0...r {
                    let mine = st.tokens.indices.filter { st.tokens[$0].row == row }
                    guard let a = mine.first(where: { st.tokens[$0].word != nil }), let b = mine.last(where: { st.tokens[$0].word != nil }) else { continue }
                    let edges = st.tokens[a].col + st.tokens[b].col + st.tokens[b].cells.last!
                    for k in a...b { st.tokens[k].col = edges - st.tokens[k].col - st.tokens[k].cells.last! }
                }
            }
            time(&st, i)
            wait(&st, i)
            statements.append(st)
            row += st.rows
        }
        // When each row opens, and where the cursor stands.
        rowTimes = [Double](repeating: .infinity, count: row)
        for st in statements {
            for tk in st.tokens where !tk.silent {
                let g = st.row + tk.row
                if let a = tk.times.first { rowTimes[g] = min(rowTimes[g], a) }
                for (j, a) in tk.times.enumerated() { stops.append((a, g, st.rtl && tk.word != nil ? max(tk.col - 1, 0) : tk.col + tk.cells[j + 1])) }
            }
            if let b = st.bar { for q in 0...b.cells { stops.append((b.from + (b.to - b.from) * Double(q) / Double(b.cells), st.row + b.row, 1 + q)) } }
        }
        for g in rowTimes.indices.reversed() where rowTimes[g] == .infinity { rowTimes[g] = g + 1 < rowTimes.count ? rowTimes[g + 1] : 0 }
        for g in rowTimes.indices.dropFirst() { rowTimes[g] = max(rowTimes[g], rowTimes[g - 1]) }
        for k in stops.indices.dropFirst() { stops[k].at = max(stops[k].at, stops[k - 1].at) }
    }

    /// A break is a line of code too: it waits, and shows how much of the wait is left.
    private func wait(_ st: inout Statement, _ i: Int) {
        guard let rest = feel.rests.first(where: { $0.next == i + 1 }) else { return }
        let long = max(Int((rest.end - rest.start).rounded()), 1), cells = max(min(cols - 8, 18), 3)
        var at = 0, clock = rest.start + 0.5
        func put(_ s: String, _ tone: Tone, col: Int? = nil) {
            let c = s.map(String.init)
            st.tokens.append(Token(chars: c, cells: Array(0...c.count), times: c.indices.map { _ in clock += still ? 0 : 0.034; return clock }, row: st.rows, col: col ?? at, tone: tone))
            at += c.count
        }
        put("await ", .keyword); put("rest", .name); put("(", .mark); put("\(long)", .number); put(")", .mark)
        st.rows += 1; at = 0; clock += 0.25
        put("[", .mark)
        let open = clock
        put("]", .mark, col: cells + 1)
        st.tokens[st.tokens.count - 1].silent = true
        st.tokens[st.tokens.count - 1].times = [open]
        st.bar = Bar(row: st.rows, cells: cells, open: open, from: open + 0.1, to: max(enter[i + 1] - 0.1, open + 0.5), end: rest.end, hot: hot(i + 1))
        st.rows += 1
    }

    /// Each word's characters over the time it's sung; the code around them in the gaps.
    private func time(_ st: inout Statement, _ i: Int) {
        let words = track.lines[i].words, out = i + 1 < enter.count ? enter[i + 1] : .infinity
        let finish = words.map { w -> Double in
            let d = max(w.end - w.start, 0.05)
            return w.start + min(d * 0.8, 0.07 * Double(w.text.count) + 0.06)
        }
        var run: [Int] = [], from = enter[i], lastWord: Int?
        func flush(_ to: Double, lead: Bool) {
            let n = run.reduce(0) { $0 + st.tokens[$1].chars.count }
            guard n > 0 else { return }
            let step = max(min(0.034, (to - from) / Double(n + 1)), 0)
            var j = 0
            for k in run {
                st.tokens[k].times = st.tokens[k].chars.indices.map { _ in
                    j += 1
                    return lead ? to - step * Double(n - j + 1) : from + step * Double(j)
                }
            }
            run = []
        }
        var k = 0
        while k < st.tokens.count {
            guard let w = st.tokens[k].word, st.tokens[k].icon == nil else { run.append(k); k += 1; continue }
            if lastWord != w {
                flush(words[w].start, lead: lastWord == nil)
                // All of this word's pieces share its time.
                let mine = st.tokens.indices.filter { st.tokens[$0].word == w && st.tokens[$0].icon == nil }
                let n = mine.reduce(0) { $0 + st.tokens[$1].chars.count }
                var j = 0
                for m in mine {
                    st.tokens[m].times = st.tokens[m].chars.indices.map { _ in
                        defer { j += 1 }
                        return still ? words[w].start : words[w].start + (finish[w] - words[w].start) * Double(j) / Double(max(n, 1))
                    }
                }
                lastWord = w
                from = finish[w]
                // What follows a held word waits until it's let go.
                if let h = helds.lastIndex(where: { $0.line == i && $0.word == w }) {
                    let v = feel.voice(i, w), go = max(v.end - min(0.3, 0.2 * (v.end - v.start)), from)
                    helds[h].from = from; helds[h].to = go
                    from = go
                }
            }
            k += 1
        }
        flush(max(out, from), lead: false)
    }

    // The screen

    private func ink(_ t: Tone) -> RGBA {
        let c = colors
        switch t {
        case .mark: return c.secondary.mixed(RGBA(0, 0, 0), 0.12)
        // The cover's other colour, or one across the wheel; quieter than the word being sung, so nothing is mistaken for it.
        case .keyword: return c.secondary.mixed(c.accent ?? Self.turned(c.highlight, 0.52), 0.58)
        case .name: return c.secondary.mixed(c.accent == nil ? Self.turned(c.highlight, 0.36) : c.highlight, 0.50)
        case .number: return c.secondary.mixed(c.text, 0.55)
        case .note: return c.secondary
        }
    }

    /// The colour's hue moved round the wheel, at an even, softened strength.
    private static func turned(_ c: RGBA, _ by: Double) -> RGBA {
        let top = max(c.r, c.g, c.b), d = top - min(c.r, c.g, c.b)
        guard d > 0.02 else { return c }
        var h = top == c.r ? (c.g - c.b) / d : top == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d
        h = (h / 6 + by + 1).truncatingRemainder(dividingBy: 1) * 6
        func part(_ n: Double) -> Double { let k = (n + h).truncatingRemainder(dividingBy: 6); return 0.88 * (1 - 0.48 * max(0, min(k, 4 - k, 1))) }
        return RGBA(part(5), part(3), part(1))
    }

    private func glyph(_ s: String, thin light: Bool) -> CGPath {
        if let p = light ? thins[s] : glyphs[s] { return p }
        let p = LyricsText.outline(s, font: light ? thin : font).path
        if light { thins[s] = p } else { glyphs[s] = p }
        return p
    }

    /// The token's first `n` characters, and its held letter `more` times over.
    private func path(_ t: Token, _ n: Int, more: Int = 0) -> CGPath {
        let p = CGMutablePath()
        for q in 0..<n + more where t.chars[q <= t.stuck ? q : max(q - more, t.stuck)] != " " {
            let j = more == 0 ? q : q <= t.stuck ? q : max(q - more, t.stuck), slide = CGFloat(q - j) * cell
            let room = CGFloat(t.cells[j + 1] - t.cells[j]) * cell
            // Wide characters centre in their two cells.
            let g = glyph(t.chars[j], thin: t.thin), b = t.cells[j + 1] - t.cells[j] > 1 && !g.isEmpty ? (room - g.boundingBoxOfPath.width) / 2 - g.boundingBoxOfPath.minX : 0
            p.addPath(g, transform: CGAffineTransform(translationX: CGFloat(t.cells[j]) * cell + b + slide, y: 0))
        }
        return p
    }

    private func make(_ i: Int) -> Block {
        let b = Block(), st = statements[i]
        let hot = hot(i)
        for k in 0..<st.rows {
            let l = CALayer()
            b.layer.addSublayer(l); b.rows.append(l)
            // The chorus is a block of the file, marked right across the screen.
            guard round[i] > 0, st.bar.map({ k < $0.row - 1 }) ?? true else { continue }
            let mark = CALayer(), edge = CALayer()
            mark.backgroundColor = RGBA(hot.r, hot.g, hot.b, 0.13).cg
            mark.frame = CGRect(x: frame.minX - left, y: -CGFloat(k) * pitch + size * 0.28 - pitch / 2, width: frame.width, height: pitch)
            edge.backgroundColor = hot.cg
            edge.frame = CGRect(x: 0, y: 0, width: 0.007 * u, height: pitch)
            mark.addSublayer(edge)
            l.addSublayer(mark)
            b.numbers.append((mark, rowTimes[st.row + k]))
        }
        for tk in st.tokens {
            let at = CGPoint(x: CGFloat(tk.col) * cell, y: -CGFloat(tk.row) * pitch)
            if let name = tk.icon {
                let l = CALayer()
                let h = CTFontGetCapHeight(font), w = 2 * cell
                if let im = symbols[symbol(name, i)] {
                    let r = min(w / max(im.size.width, 1), 1.12 * h / max(im.size.height, 1))
                    l.bounds = CGRect(x: 0, y: 0, width: im.size.width * r, height: im.size.height * r)
                    l.contents = im.image
                }
                l.position = CGPoint(x: at.x + w / 2, y: at.y + h / 2)
                b.rows[tk.row].addSublayer(l)
                b.typed.append(Typed(tk, ink: nil, layer: l))
                continue
            }
            let l = CAShapeLayer()
            l.bounds = CGRect(x: 0, y: -size * 0.3, width: CGFloat(tk.cells.last!) * cell, height: size * 1.3)
            l.anchorPoint = .zero
            l.position = CGPoint(x: at.x, y: at.y - size * 0.3)
            l.contentsScale = context.scale
            let ink = tk.word != nil ? Tinted(l, cold: tk.bare ? colors.text.mixed(self.ink(.keyword), 0.38) : colors.text, hot: hot) : Tinted(l, cold: self.ink(tk.tone), hot: self.ink(tk.tone))
            b.rows[tk.row].addSublayer(l)
            let typed = Typed(tk, ink: ink, layer: l)
            if tk.word != nil {
                for (j, c) in tk.chars.enumerated() {
                    guard let e = Self.emoji(c, font: font, scale: context.scale) else { continue }
                    let room = CGFloat(tk.cells[j + 1] - tk.cells[j]) * cell
                    e.setAffineTransform(CGAffineTransform(scaleX: min(1, room / e.bounds.width), y: min(1, room / e.bounds.width)))
                    e.position.x = CGFloat(tk.cells[j]) * cell + room / 2
                    l.addSublayer(e)
                    typed.pictures.append((j, e))
                }
            }
            b.typed.append(typed)
        }
        for r in 0..<st.rows {
            let o = LyricsText.outline("\(st.row + r + 1)", font: LyricsText.mono(size: size * 0.62, weight: .medium))
            let l = LyricsText.layer(o, color: colors.secondary.mixed(RGBA(0, 0, 0), 0.35), scale: context.scale)
            l.anchorPoint = CGPoint(x: 1, y: 0)
            l.position = CGPoint(x: -0.9 * cell, y: -CGFloat(r) * pitch - o.descent)
            b.rows[r].addSublayer(l)
            b.numbers.append((l, rowTimes[st.row + r]))
        }
        if let bar = st.bar {
            let layers = [bar.hot, ink(.mark).mixed(RGBA(0, 0, 0), 0.35), colors.text].enumerated().map { k, c in
                let l = CAShapeLayer()
                l.position = CGPoint(x: CGFloat(k < 2 ? 1 : bar.cells + 3) * cell, y: -CGFloat(bar.row) * pitch)
                l.fillColor = c.cg
                l.contentsScale = context.scale
                b.rows[bar.row].addSublayer(l)
                return l
            }
            b.bar = (layers[0], layers[1], layers[2])
        }
        return b
    }

    /// An icon in the colour of the line it's in.
    private func symbol(_ name: String, _ i: Int) -> String { round[i] > 0 ? name + "+" : name }

    private static func symbol(_ name: String, height: CGFloat, color: RGBA, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        guard let im = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: max(height, 4), weight: .semibold)) else { return nil }
        let w = Int((im.size.width * scale).rounded(.up)), h = Int((im.size.height * scale).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        im.draw(in: all)
        NSGraphicsContext.restoreGraphicsState()
        c.setBlendMode(.sourceIn)
        c.setFillColor(color.cg)
        c.fill(all)
        return c.makeImage().map { ($0, im.size) }
    }

    private func build() {
        let safe = context.safe, over = context.overDesktop
        for (i, st) in statements.enumerated() {
            for case let name? in st.tokens.map(\.icon) where symbols[symbol(name, i)] == nil {
                symbols[symbol(name, i)] = Self.symbol(name, height: CTFontGetCapHeight(font), color: hot(i), scale: max(context.scale, 1) * 2)
            }
        }
        // The widest row decides where the column sits, so the file is centred as a whole.
        let widest = statements.flatMap { $0.tokens }.map { $0.col + $0.cells.last! }.max() ?? 20
        let w = CGFloat(min(max(widest + 1, min(cols, 34)), cols) + gutter) * cell
        let small = CTFontGetSize(smallFont)
        left = safe.midX - w / 2 + CGFloat(gutter) * cell
        root.addSublayer(file)
        if over {
            let tall = min(pitch * 7.2 + small * 5, safe.height), wide = min(w + 2 * cell, safe.width)
            frame = CGRect(x: safe.midX - wide / 2, y: safe.midY - tall / 2, width: wide, height: tall)
            ceiling = frame.maxY - small * 2.4
            let card = CAShapeLayer(), round = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: 0.022 * u, cornerHeight: 0.022 * u, transform: nil)
            card.frame = frame
            card.path = round
            card.fillColor = RGBA(0.055, 0.055, 0.07, 0.84).cg
            card.strokeColor = RGBA(1, 1, 1, 0.13).cg
            card.lineWidth = max(0.001 * u, 0.5)
            card.contentsScale = context.scale
            file.addSublayer(card)
        } else {
            frame = CGRect(x: 0, y: safe.minY, width: context.size.width, height: safe.height)
            ceiling = safe.maxY
        }
        let foot = frame.minY + small * (over ? 0.9 : 0.4)
        home = over ? foot + small * 1.6 + pitch * 1.1 : safe.minY + safe.height * 0.30
        band.bounds = CGRect(x: 0, y: 0, width: frame.width, height: pitch)
        band.opacity = over ? 0.10 : 0.07
        file.addSublayer(band)
        func slug(_ s: String) -> String {
            let w = s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
            return w.isEmpty ? "untitled" : String(w.prefix(28))
        }
        let nameLayer = LyricsText.layer(LyricsText.outline(slug(context.title) + ".js", font: smallFont), color: colors.secondary, scale: context.scale)
        nameLayer.anchorPoint = .zero
        nameLayer.position = CGPoint(x: left - CGFloat(gutter) * cell + 0.6 * cell, y: over ? frame.maxY - small * 2.0 : foot)
        file.addSublayer(nameLayer)
        status.anchorPoint = CGPoint(x: 1, y: 0)
        status.position = CGPoint(x: left - CGFloat(gutter) * cell + w, y: foot)
        status.fillColor = colors.secondary.cg
        status.contentsScale = context.scale
        file.addSublayer(status)

        // The empty screen under the file, the way vi draws it.
        let tilde = LyricsText.outline("~", font: LyricsText.mono(size: size * 0.62, weight: .medium))
        let p = CGMutablePath()
        for k in 1..<40 where home - CGFloat(k) * pitch - size * 0.2 > foot + small * 1.4 {
            p.addPath(tilde.path, transform: CGAffineTransform(translationX: -0.9 * cell - tilde.width, y: -CGFloat(k) * pitch))
        }
        if !p.isEmpty {
            let l = box(p, pad: 1)
            l.fillColor = colors.secondary.mixed(RGBA(0, 0, 0), 0.55).cg
            tildes.addSublayer(l)
        }
        file.addSublayer(tildes)

        pageRows = max(Int((ceiling - foot - small * 2.4) / pitch), 1)
        for (i, st) in statements.enumerated() {
            if let p = pages.last, st.row + st.rows - p.first <= pageRows {} else { pages.append((st.row, enter[i])) }
            pageOf.append(pages.count - 1)
        }
        window = LineWindow(host: file, count: statements.count) { [unowned self] in self.make($0) }
        cursor.bounds = CGRect(x: 0, y: 0, width: cell * 0.92, height: size * 1.16)
        cursor.anchorPoint = .zero
        bloom.bounds = CGRect(x: 0, y: 0, width: size * 5.2, height: size * 5.2)
        file.addSublayer(bloom)
        file.addSublayer(cursor)
    }

    override func render(at t: Double) {
        guard let first = enter.first, let c = onStage(t) ?? (enter.isEmpty ? nil : 0) else { return }
        let opening = first < 1.5 ? 1 : E.smooth(E.ramp(t, from: first - 0.35, 0.35))
        file.fade(opening)
        guard opening > 0 else { return }

        // Where the file has scrolled to: every row that has opened, the latest easing in.
        var r = rowTimes.partition(after: t), at = Double(max(r - 1, 0))
        let opened = max(r - 1, 0)
        while r > 1, t < rowTimes[r - 1] + Self.scroll { at -= 1 - E.smooth((t - rowTimes[r - 1]) / Self.scroll); r -= 1 }
        let page = pageOf[c], top = ceiling - pitch * 0.9
        // With no motion the file is read a page at a time; a statement longer than one pushes its own top off.
        let head = max(pages[page].first, opened - pageRows + 1)
        func y(_ row: Int) -> CGFloat { still ? top - CGFloat(row - head) * pitch : home + CGFloat(at - Double(row)) * pitch }

        let reach = Int(context.size.height / pitch) + 2
        var lo = c
        while lo > 0, c - lo < 24, statements[lo].row > opened - reach { lo -= 1 }
        window.keep(lo, c + 1)
        let calm = stepBack(t)?.z ?? 0
        for (i, b) in window.live {
            let st = statements[i]
            b.layer.move(CGPoint(x: left, y: y(st.row)))
            let a = age(i, t, over: 0.4)
            var o = between([1, 0.50, 0.36, 0.28, 0.22, 0.18], a)
            // A chorus stays up as a whole while it's sung; with nobody singing, there's time to read back.
            if round[i] > 0, round[i] == round[c] { o = max(o, 0.72) }
            o = max(o, 0.70 * calm)
            if still { o *= pageOf[i] == page ? E.ramp(t, from: pages[page].at, 0.3) : 0 }
            b.layer.fade(i > c ? 0 : o)
            // Row by row, the top of the file fades out of the screen.
            for (r, l) in b.rows.enumerated() { l.fade(still ? (st.row + r >= head ? 1 : 0) : E.clamp(Double((ceiling - y(st.row + r) - size * 0.8) / (pitch * 0.9)))) }
            guard i <= c, o > 0 else { continue }
            for n in b.numbers { n.layer.fade(t >= n.at ? 1 : 0) }
            for k in b.typed {
                let n = k.token.times.partition(after: t) { $0 }, more = k.token.more > 0 && i == c && n == k.token.chars.count ? repeats(helds.first { $0.line == i && $0.word == k.token.word }!, t) : 0
                if n + 1000 * more != k.shown {
                    k.shown = n + 1000 * more
                    if let l = k.layer as? CAShapeLayer { l.path = n > 0 ? path(k.token, n, more: more) : nil }
                    for p in k.pictures { p.layer.fade(n > p.index ? 1 : 0) }
                }
                guard let w = k.token.word else { continue }
                let h = heat(t, i, w)
                k.ink?.heat(h)
                if k.token.icon != nil { k.layer.fade(n > 0 ? (0.62 + 0.38 * h) * E.ramp(t, from: k.token.times[0], 0.12) : 0) }
                else if k.token.chars.count == 1 || still { k.layer.fade(n > 0 ? E.ramp(t, from: k.token.times[0], 0.1) + (still ? 0 : 0.15) : 0) }
            }
            if let bar = st.bar { pose(bar, b, t) }
        }

        // The cursor: it glides to the next cell, and blinks once nothing has been typed for a while.
        let s = stops.partition(after: t)
        var row = statements[0].row, col = 0.0, idle = t - (first - 1)
        if s > 0 {
            let a = stops[s - 1]
            row = a.row; col = Double(a.col); idle = t - a.at
            if !still, s > 1, stops[s - 2].row == a.row {
                let k = E.outCubic((t - a.at) / 0.06)
                col = Double(stops[s - 2].col) + (Double(a.col) - Double(stops[s - 2].col)) * k
            }
        }
        // The page has turned before anything's typed on it.
        if still, row < head { row = head; col = 0 }
        // A key held down: the letters it repeats push the cursor along, or it stretches; it glows for as long as the note.
        var held = 0.0, wide = 1.0
        let hs = helds.partition(after: t) { $0.from }
        if hs > 0, case let h = helds[hs - 1], t < feel.voice(h.line, h.word).end + 0.5 {
            held = hold(h.line, h.word, t)
            if t < h.to {
                idle = 0
                if h.more > 0 { col += Double(repeats(h, t)) }
                else if !still { wide += 2.4 * E.smooth(E.ramp(t, from: h.from, h.to - 0.2 - h.from)) * (1 - E.smooth((t - h.to + 0.2) / 0.2)); if h.rtl { col -= wide - 1 } }
            }
        }
        if let b = statements[c].bar, t > b.open, t < b.to { idle = 0 }
        dye(feel.lift(at: t))
        let w = cell * 0.92 * CGFloat(wide)
        if cursor.bounds.width != w { cursor.bounds.size.width = w }
        cursor.move(CGPoint(x: left + CGFloat(col) * cell + cell * 0.06, y: y(row) - size * 0.30))
        let beat = (idle - 0.5).truncatingRemainder(dividingBy: 1.06)
        cursor.fade(still || idle < 0.5 ? 1 : beat < 0.53 ? 1 - E.smooth((beat) / 0.08) : E.smooth((beat - 0.53) / 0.08))
        // Every key lights the screen around it a little.
        bloom.move(CGPoint(x: cursor.position.x + w / 2, y: cursor.position.y + size * 0.58))
        bloom.fade(still ? 0.18 + 0.3 * held : 0.16 + 0.26 * exp(-max(idle, 0) * 5) + 0.40 * held)
        bloom.size(still || context.overDesktop ? 1 : CGFloat(1 + 0.7 * held))
        band.move(CGPoint(x: frame.midX, y: (still ? y(row) : home) + size * 0.28))
        tildes.move(CGPoint(x: left, y: home))
        tildes.fade(still ? 0 : 1 - (Double(opened) - at) * 3)      // out of a new row's way
        say("Ln \(row + 1), Col \(Int(col.rounded()) + 1)")
    }

    /// How many more times a held letter has come: one after another while the note lasts, taken back as it's let go.
    private func repeats(_ h: Held, _ t: Double) -> Int {
        guard h.more > 0, t > h.from, t < h.to else { return 0 }
        let back = h.to - min(0.22, 0.3 * (h.to - h.from))
        return t < back ? Int(E.ramp(t, from: h.from + 0.1, back - h.from - 0.25) * Double(h.more) + 0.02) : Int((Double(h.more) * (h.to - t) / (h.to - back)).rounded(.up))
    }

    private func pose(_ bar: Bar, _ b: Block, _ t: Double) {
        guard let l = b.bar else { return }
        let on = t >= bar.open, n = on ? min(max(Int((t - bar.from) / (bar.to - bar.from) * Double(bar.cells)), 0), bar.cells) : -1
        let s = on ? max(Int((bar.end - t).rounded(.up)), 0) : -1
        if n != b.filled {
            b.filled = n
            func run(_ c: String, _ r: Range<Int>, thin: Bool) -> CGPath {
                let p = CGMutablePath(), g = glyph(c, thin: thin)
                for q in r { p.addPath(g, transform: CGAffineTransform(translationX: CGFloat(q) * cell, y: 0)) }
                return p
            }
            l.full.path = n > 0 ? run("#", 0..<n, thin: false) : nil
            l.empty.path = n >= 0 && n < bar.cells - 1 ? run("-", n + 1..<bar.cells, thin: true) : nil
        }
        guard s != b.seconds else { return }
        b.seconds = s
        l.left.path = s < 0 ? nil : LyricsText.outline("\(s / 60):\(s % 60 < 10 ? "0" : "")\(s % 60)", font: thin).path
    }

    /// The cursor and the row it's on are in the colour of the song's part.
    private func dye(_ lift: Double) {
        let s = Int((lift * 24).rounded())
        guard s != tint else { return }
        if tint < 0 || (s > 12) != (tint > 12) { bloom.contents = lights[s > 12 ? 1 : 0] }
        tint = s
        let c = colors.highlight(lift: Double(s) / 24).cg
        cursor.backgroundColor = c; band.backgroundColor = c
    }

    private func say(_ s: String) {
        guard s != statusText else { return }
        statusText = s
        let o = LyricsText.outline(s, font: smallFont)
        status.bounds = CGRect(x: 0, y: -o.descent, width: o.width, height: o.height)
        status.path = o.path
    }
}

private extension Array {
    /// How many, in order, have come by `t`.
    func partition(after t: Double, _ at: (Element) -> Double) -> Int {
        var lo = 0, hi = count
        while lo < hi { let m = (lo + hi) / 2; if at(self[m]) <= t { lo = m + 1 } else { hi = m } }
        return lo
    }
}
private extension Array where Element == Double {
    func partition(after t: Double) -> Int { partition(after: t) { $0 } }
}
private extension Array where Element == (at: Double, row: Int, col: Int) {
    func partition(after t: Double) -> Int { partition(after: t) { $0.at } }
}
