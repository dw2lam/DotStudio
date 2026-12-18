//  LyricsIcons.swift — the SF Symbol that goes with a word, for the lyrics styles that show icons,
//  and the symbol as an outline a scene can place, tint and warp like type. Main thread only.

import AppKit

enum LyricsIcons {
    /// The symbol for a sung word ("sun," → "sun.max.fill"), nil for most words.
    static func symbol(for word: String) -> String? {
        let w = fold(word)
        guard w.count > 1 else { return nil }
        if let hit = found[w] { return hit.isEmpty ? nil : hit }
        let s = stems(w).lazy.compactMap { table[$0] }.first
        found[w] = s ?? ""
        return s
    }

    /// A symbol as an outline: its ink's bottom-left at the origin, its ink 1 high (less for wide
    /// ones, so that all weigh alike beside a word), y up. Fill it non-zero.
    struct Glyph { let path: CGPath; let size: CGSize }

    static func glyph(_ symbol: String) -> Glyph? {
        if let hit = glyphs[symbol] { return hit }
        let g = trace(symbol)
        glyphs[symbol] = .some(g)
        return g
    }

    /// Already drawn: `glyph` will cost nothing.
    static func isReady(_ symbol: String) -> Bool { glyphs[symbol] != nil }

    /// A symbol as a layer `height` points tall, its bounds the symbol's box.
    static func layer(_ symbol: String, height: CGFloat, color: RGBA, scale: CGFloat) -> CAShapeLayer? {
        guard let g = glyph(symbol) else { return nil }
        var m = CGAffineTransform(scaleX: height, y: height)
        let l = CAShapeLayer()
        l.bounds = CGRect(x: 0, y: 0, width: g.size.width * height, height: g.size.height * height)
        l.path = g.path.copy(using: &m)
        l.fillColor = color.cg
        l.contentsScale = scale
        return l
    }

    // MARK: Words

    private static var found: [String: String] = [:]
    private static var glyphs: [String: Glyph?] = [:]

    static func fold(_ word: String) -> String {
        let w = word.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
        return w.trimmingCharacters(in: .alphanumerics.inverted)
    }

    /// The word, then what it may be a form of: rains, raining, rainin', rained, rain's.
    private static func stems(_ word: String) -> [String] {
        var out = [word], w = word
        if w.hasSuffix("'s") { w = String(w.dropLast(2)); out.append(w) }
        func cut(_ n: Int) -> String { String(w.dropLast(n)) }
        if w.count > 4, w.hasSuffix("ies") || w.hasSuffix("ied") { out.append(cut(3) + "y") }
        if w.count > 3, w.hasSuffix("s"), !["ss", "us", "is"].contains(String(w.suffix(2))) {
            out.append(cut(1))
            if w.hasSuffix("es"), w.count > 4 { out.append(cut(2)) }
        }
        for (end, least) in [("ing", 6), ("in", 6), ("ed", 5)] where w.hasSuffix(end) && w.count >= least {
            let s = cut(end.count), c = Array(s)
            let vowels = Set("aeiouy")
            guard c.count >= 2, c.contains(where: vowels.contains) else { break }
            let last = c[c.count - 1], before = c[c.count - 2]
            if last == before, !"lsz".contains(last) { out.append(String(c.dropLast())); break }
            out.append(s + "e")
            // "staring" isn't star: a short vowel would have doubled its consonant.
            let groups = zip(c, [" "] + c).filter { vowels.contains($0) && !vowels.contains($1) }.count
            let short = !vowels.contains(last) && !"wxy".contains(last) && vowels.contains(before)
                && !(c.count > 2 && vowels.contains(c[c.count - 3]))
            if !short || groups > 1 { out.append(s) }
            break
        }
        return out
    }

    static let table: [String: String] = {
        var t: [String: String] = [:]
        for (symbol, words) in pictures { for w in words.split(separator: " ") { t[String(w)] = symbol } }
        return t
    }()

    /// Only words whose picture is obvious at a glance, and only symbols in macOS 14.
    static let pictures: [(String, String)] = [
        // Sky and weather
        ("sun.max.fill", "sun sunny sunlight sunshine summer summertime"),
        ("sunrise.fill", "sunrise dawn daybreak morning"), ("sunset.fill", "sunset dusk sundown"),
        ("sun.horizon.fill", "horizon"), ("moon.fill", "moon moonlight"), ("moon.stars.fill", "night midnight tonight evening"),
        ("star.fill", "star"), ("sparkles", "shine shiny sparkle magic glow shimmer twinkle"),
        ("cloud.fill", "cloud cloudy"), ("cloud.rain.fill", "rain rainy"), ("cloud.bolt.rain.fill", "storm stormy thunderstorm"),
        ("cloud.bolt.fill", "thunder"), ("bolt.fill", "lightning electric electricity"), ("cloud.fog.fill", "fog foggy mist misty"),
        ("cloud.drizzle.fill", "drizzle"), ("cloud.hail.fill", "hail"), ("cloud.snow.fill", "blizzard"), ("snowflake", "snow snowflake winter ice icy frost frozen freeze snowy"),
        ("wind", "wind windy breeze blow blew"), ("tornado", "tornado"), ("hurricane", "hurricane"), ("rainbow", "rainbow"),
        ("umbrella.fill", "umbrella"), ("thermometer.sun.fill", "heat"), ("smoke.fill", "smoke smoky"),
        // Earth and water
        ("flame.fill", "fire flame burn burnt blaze"), ("water.waves", "water wave sea ocean river lake tide stream flood"), ("drop.fill", "drop blood bleed tear teardrop drip"),
        ("leaf.fill", "leaf leaves autumn"), ("tree.fill", "tree forest woods pine jungle"), ("camera.macro", "flower rose bloom blossom daisy petal garden"),
        ("mountain.2.fill", "mountain hill valley"), ("globe.americas.fill", "world earth globe planet worldwide"), ("fossil.shell.fill", "shell seashell"),
        // Creatures
        ("bird.fill", "bird dove"), ("fish.fill", "fish"), ("cat.fill", "cat kitten"), ("dog.fill", "dog puppy"),
        ("hare.fill", "rabbit bunny hare"), ("tortoise.fill", "turtle tortoise"), ("ant.fill", "ant"), ("lizard.fill", "lizard"), ("ladybug.fill", "ladybug bug beetle"),
        ("pawprint.fill", "paw wolf wolves"),
        // Time
        ("clock.fill", "clock hour minute o'clock"), ("stopwatch.fill", "stopwatch"), ("hourglass", "wait hourglass"),
        ("calendar", "calendar day today tomorrow yesterday week month year monday tuesday wednesday thursday friday saturday sunday weekend january february march april june july august september october november december"),
        ("alarm.fill", "alarm awake"), ("infinity", "forever infinity always"),
        // Body and people
        ("heart.fill", "heart love lover loving beloved sweetheart romance valentine darling"), ("eye.fill", "eye watch vision sight stare"), ("eyes", "peek"),
        ("ear.fill", "ear hear listen heard"), ("mouth.fill", "mouth lip lips kiss tongue"), ("nose.fill", "nose"), ("lungs.fill", "lungs breath breathe"),
        ("brain.head.profile", "brain think"), ("hand.raised.fill", "hand stop palm"), ("hands.clap.fill", "clap applause"), ("hand.wave.fill", "hello goodbye bye farewell"),
        ("hands.sparkles.fill", "hands pray prayer"), ("hand.point.up.left.fill", "finger point"), ("hand.tap.fill", "touch tap"), ("person.fill", "man boy woman girl person"),
        ("person.2.fill", "friend couple together brother sister"), ("person.3.fill", "crowd everybody everyone family"), ("figure.and.child.holdinghands", "mother father mom dad"),
        ("figure.child", "child children kid kids"), ("shoeprints.fill", "footstep footprint step foot feet"),
        // Motion
        ("figure.walk", "walk stroll walked"), ("figure.run", "run ran runaway chase"), ("figure.dance", "dance dancer"), ("figure.fall", "fall fell fallen"), ("figure.climbing", "climb"),
        ("figure.pool.swim", "swim swam"), ("figure.surfing", "surf"), ("figure.jumprope", "jump"), ("figure.hiking", "hike"),
        ("figure.boxing", "fight fought punch"), ("figure.fishing", "fishing"), ("figure.arms.open", "hug embrace"), ("figure.socialdance", "waltz tango"),
        ("figure.skating", "skate"), ("stairs", "stairs stairway staircase"),
        // Feelings
        ("face.smiling", "smile happy laugh joy"), ("heart.slash.fill", "heartbreak heartbroken"), ("zzz", "sleep asleep slept sleepy snore"), ("moon.zzz.fill", "dream dreamer lullaby dreamt"),
        ("party.popper.fill", "party celebrate celebration"), ("theatermasks.fill", "drama theater"), ("peacesign", "peace"),
        // Travel
        ("car.fill", "car drive drove driver ride traffic"), ("road.lanes", "road highway street freeway"), ("airplane", "plane airplane fly flight flew flying"), ("airplane.departure", "takeoff"),
        ("tram.fill", "train subway railway railroad tram"), ("bus.fill", "bus"), ("bicycle", "bike bicycle"), ("scooter", "scooter"), ("sailboat.fill", "boat sail ship sailboat sailor"), ("ferry.fill", "ferry"),
        ("suitcase.fill", "suitcase luggage"), ("map.fill", "map"), ("signpost.right.fill", "way signpost"),
        ("safari.fill", "compass"), ("flag.fill", "flag"), ("flag.checkered", "race"), ("tent.fill", "tent camp"), ("truck.box.fill", "truck"),
        ("beach.umbrella.fill", "beach sand shore island seaside"), ("backpack.fill", "backpack"),
        // Home and things
        ("house.fill", "home house"), ("building.2.fill", "city downtown skyline tower skyscraper cities"), ("building.columns.fill", "museum"), ("bed.double.fill", "bed bedroom"), ("door.left.hand.open", "door doorway"), ("window.vertical.closed", "window"),
        ("lightbulb.fill", "light idea bright"), ("lamp.table.fill", "lamp"), ("flashlight.on.fill", "flashlight torch"), ("sofa.fill", "sofa"), ("chair.fill", "chair"), ("table.furniture.fill", "table"),
        ("shower.fill", "shower"), ("bathtub.fill", "bath bathtub"), ("fireplace.fill", "fireplace chimney"), ("key.fill", "key"), ("lock.fill", "lock secret locked"), ("lock.open.fill", "unlock unlocked"), ("scissors", "scissors"),
        ("hammer.fill", "hammer"), ("paintbrush.fill", "paint paintbrush"), ("paintpalette.fill", "color colour colors colours"), ("pencil", "pencil draw"), ("bandage.fill", "bandage heal wound"),
        ("trash.fill", "trash"), ("gift.fill", "gift christmas"), ("teddybear.fill", "teddy teddybear toy"), ("sunglasses.fill", "sunglasses"), ("eyeglasses", "glasses"), ("tshirt.fill", "shirt clothes"), ("shoe.fill", "shoe sneaker"),
        ("crown.fill", "crown king queen prince"), ("wand.and.stars", "wand spell wizard"), ("puzzlepiece.fill", "puzzle"), ("shield.fill", "shield armor armour"), ("target", "target"),
        ("pill.fill", "pill medicine"), ("cross.case.fill", "hospital"), ("link", "chain"), ("balloon.fill", "balloon"),
        // Music and shows
        ("music.note", "music song melody tune"), ("music.mic", "sing sang singer microphone sung karaoke"), ("music.note.list", "playlist"), ("guitars.fill", "guitar"), ("pianokeys", "piano"), ("headphones", "headphones"), ("metronome.fill", "beat tempo"),
        ("speaker.wave.3.fill", "loud sound speaker"), ("speaker.slash.fill", "silence silent"), ("radio.fill", "radio"), ("horn.fill", "horn trumpet"), ("bell.fill", "bell"), ("film.fill", "movie film"), ("tv.fill", "television tv"),
        ("camera.fill", "camera"), ("photo.fill", "photo photograph picture"), ("ticket.fill", "ticket"), ("dice.fill", "dice"), ("fireworks", "fireworks firework"),
        // Messages
        ("phone.fill", "phone call"), ("envelope.fill", "letter mail envelope"), ("bubble.left.fill", "talk speak said chat"), ("ellipsis.bubble.fill", "whisper"), ("megaphone.fill", "shout scream yell"), ("book.fill", "book story read"),
        ("newspaper.fill", "news newspaper"), ("graduationcap.fill", "school"), ("questionmark", "why"), ("checkmark", "yes"),
        // Money
        ("dollarsign.circle.fill", "money dollar rich cash coin"), ("cart.fill", "shop shopping"), ("bag.fill", "bag"), ("trophy.fill", "win winner champion trophy won"),
        // Food
        ("cup.and.saucer.fill", "coffee tea cup cafe"), ("wineglass.fill", "wine drink champagne"), ("mug.fill", "beer mug"), ("fork.knife", "food dinner eat lunch breakfast hungry"), ("birthday.cake.fill", "cake birthday"),
        ("carrot.fill", "carrot"), ("popcorn.fill", "popcorn"), ("waterbottle.fill", "bottle"), ("frying.pan.fill", "cook kitchen"),
        // Directions and play
        ("arrow.up", "up"), ("arrow.down", "down"), ("arrow.clockwise", "again repeat"),
        ("shuffle", "shuffle"), ("soccerball", "soccer"), ("basketball.fill", "basketball"), ("baseball.fill", "baseball"), ("football.fill", "football"), ("tennis.racket", "tennis"),
    ]

    // MARK: Outlines

    /// The symbol drawn once at a large size and followed round its edge, to a fraction of a pixel.
    private static func trace(_ symbol: String) -> Glyph? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 100, weight: .bold)) else { return nil }
        let side: CGFloat = 216, k = side / max(image.size.width, image.size.height, 1)
        let iw = image.size.width * k, ih = image.size.height * k
        let w = Int(iw.rounded(.up)) + 6, h = Int(ih.rounded(.up)) + 6
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: CGRect(x: 3, y: 3, width: iw, height: ih))
        NSGraphicsContext.restoreGraphicsState()
        let px = data.assumingMemoryBound(to: UInt8.self)

        // Marching squares between pixel centres. Every crossed edge leads to exactly one other, with
        // the ink on the left, so outer edges and holes wind opposite ways.
        // Edge ids: from (x, y) rightwards = i, upwards = n + i.
        let n = w * h
        var next = [Int32](repeating: -1, count: 2 * n)
        func alpha(_ x: Int, _ y: Int) -> Int { Int(px[((h - 1 - y) * w + x) * 4 + 3]) }
        for y in 0..<(h - 1) {
            var a = alpha(0, y) > 127, d = alpha(0, y + 1) > 127
            for x in 0..<(w - 1) {
                let b = alpha(x + 1, y) > 127, e = alpha(x + 1, y + 1) > 127
                defer { a = b; d = e }
                if a == b, b == e, e == d { continue }
                let i = y * w + x, bottom = i, top = i + w, left = n + i, right = n + i + 1
                func go(_ p: Int, _ q: Int) { next[p] = Int32(q) }
                switch (a, b, e, d) {
                case (true, false, false, false): go(bottom, left)
                case (false, true, false, false): go(right, bottom)
                case (false, false, true, false): go(top, right)
                case (false, false, false, true): go(left, top)
                case (true, true, false, false): go(right, left)
                case (false, true, true, false): go(top, bottom)
                case (false, false, true, true): go(left, right)
                case (true, false, false, true): go(bottom, top)
                case (false, true, true, true): go(left, bottom)
                case (true, false, true, true): go(bottom, right)
                case (true, true, false, true): go(right, top)
                case (true, true, true, false): go(top, left)
                case (true, false, true, false): go(bottom, left); go(top, right)
                case (false, true, false, true): go(right, bottom); go(left, top)
                default: break
                }
            }
        }
        func point(_ id: Int) -> CGPoint {
            let i = id % n, x = i % w, y = i / w, up = id >= n
            let p = Double(alpha(x, y)), q = Double(up ? alpha(x, y + 1) : alpha(x + 1, y)), f = (127.5 - p) / (q - p)
            return CGPoint(x: Double(x) + (up ? 0 : f), y: Double(y) + (up ? f : 0))
        }
        var loops: [[CGPoint]] = [], ink = CGRect.null
        for s in 0..<(2 * n) where next[s] >= 0 {
            var loop: [CGPoint] = [], i = s
            while next[i] >= 0 { loop.append(point(i)); let j = Int(next[i]); next[i] = -1; i = j }
            guard loop.count > 8 else { continue }
            for p in loop { ink = ink.union(CGRect(origin: p, size: .zero)) }
            loops.append(thin(loop, 0.14))
        }
        guard !loops.isEmpty, ink.width > 0, ink.height > 0 else { return nil }
        let f = 1 / max(ink.height, ink.width * 0.80)
        let path = CGMutablePath()
        for l in loops {
            path.addLines(between: l.map { CGPoint(x: ($0.x - ink.minX) * f, y: ($0.y - ink.minY) * f) })
            path.closeSubpath()
        }
        return Glyph(path: path, size: CGSize(width: ink.width * f, height: ink.height * f))
    }

    /// Douglas–Peucker: the loop without the points that are within `tolerance` of a straight line.
    private static func thin(_ p: [CGPoint], _ tolerance: CGFloat) -> [CGPoint] {
        var keep = [Bool](repeating: false, count: p.count), stack = [(0, p.count / 2), (p.count / 2, p.count - 1)]
        keep[0] = true; keep[p.count / 2] = true; keep[p.count - 1] = true
        while let (a, b) = stack.popLast() {
            guard b - a > 1 else { continue }
            let dx = p[b].x - p[a].x, dy = p[b].y - p[a].y, len = max(hypot(dx, dy), 1e-6)
            var far: CGFloat = 0, at = a
            for i in (a + 1)..<b {
                let d = abs((p[i].x - p[a].x) * dy - (p[i].y - p[a].y) * dx) / len
                if d > far { far = d; at = i }
            }
            if far > tolerance { keep[at] = true; stack.append((a, at)); stack.append((at, b)) }
        }
        return zip(p, keep).compactMap { $1 ? $0 : nil }
    }
}
