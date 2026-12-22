//  whatsnew-lyrics — see run.sh. One screen and one knob: turn it to pick how the words look, then
//  where they show, then what's behind them.

import AppKit
import QuartzCore

let W: CGFloat = 1280, H: CGFloat = 800, fps = 30.0
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let args = Array(CommandLine.arguments.dropFirst())
for f in ["Light", "Regular"] {
    let dir = ProcessInfo.processInfo.environment["DOTSTUDIO_FONTS"] ?? "App/Fonts"
    CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "\(dir)/HankenGrotesk-\(f).ttf") as CFURL, .process, nil)
}

func canvas(_ w: CGFloat, _ h: CGFloat) -> CGContext {
    let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: Int(w) * 4, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    c.interpolationQuality = .high
    return c
}
func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: w, green: w, blue: w, alpha: a) }
let orange = CGColor(srgbRed: 1, green: 0.45, blue: 0, alpha: 1)
func ease(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }
func savePNG(_ i: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
func text(_ c: CGContext, _ s: String, _ font: String, _ size: CGFloat, _ color: CGColor, at p: CGPoint, centred: Bool = false) {
    let system = font == "system"
    let f = system ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont(name: font, size: size)!
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
        .font: f, .foregroundColor: NSColor(cgColor: color)!, .kern: system ? 0 : -0.015 * size]))
    let w = centred ? CTLineGetBoundsWithOptions(l, []).width / 2 : 0
    c.textPosition = CGPoint(x: p.x - w, y: p.y)
    CTLineDraw(l, c)
}

/// The cover: ours, or LYRICS_COVER's (the website's clips; that file is never kept in the repo).
let ownCover = ProcessInfo.processInfo.environment["LYRICS_COVER"]
let cover: CGImage = ownCover.map { NSImage(contentsOfFile: $0)!.cgImage(forProposedRect: nil, context: nil, hints: nil)! } ?? LyricsDemo.artwork!
let palette = ownCover == nil ? LyricsDemo.palette : MusicPalette.extract(from: cover)

// MARK: Lyrics

enum Place { case saver, lock, desktop }
struct Key: Hashable { let style: LyricsStyle, place: Place, w: CGFloat, scale: CGFloat }
var scenes: [Key: LyricScene] = [:]

/// The words at `t`, on their own (clear outside them, except where a style fills the screen).
func words(_ style: LyricsStyle, _ place: Place, size: CGSize, scale: CGFloat, at t: Double) -> CGImage {
    let k = Key(style: style, place: place, w: size.width, scale: scale)
    let scene: LyricScene
    if let s = scenes[k] { scene = s } else {
        let m = 0.05 * MusicGeometry.unit(size)
        var safe = CGRect(origin: .zero, size: size).insetBy(dx: m, dy: m)
        // the lock screen: between the clock and the password
        if place == .lock { safe = CGRect(x: size.width * 0.1, y: size.height * 0.28, width: size.width * 0.8, height: size.height * 0.42) }
        scene = LyricScene.make(style, track: LyricsDemo.track, context: LyricSceneContext(
            size: size, safe: safe, scale: scale, colors: LyricsSpec().colors(palette: palette), font: .system, typeScale: 1,
            icons: true, reduceMotion: false, seed: LyricsSeed.of(LyricsDemo.title), title: LyricsDemo.title, artist: LyricsDemo.artist,
            artwork: cover, palette: palette, overDesktop: place != .saver))
        scenes[k] = scene
    }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    scene.render(at: t)
    CATransaction.commit()
    let c = canvas(size.width * scale, size.height * scale)
    c.scaleBy(x: scale, y: scale)
    scene.root.render(in: c)
    return c.makeImage()!
}

// MARK: What's on the screen

enum Behind { case wallpaper, black, cover }

func wallpaper(_ c: CGContext, _ s: CGSize) {
    let g = CGGradient(colorsSpace: srgb, colors: [CGColor(srgbRed: 0.91, green: 0.72, blue: 0.60, alpha: 1),
                                                   CGColor(srgbRed: 0.30, green: 0.48, blue: 0.66, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: s.height * 0.2), end: CGPoint(x: 0, y: s.height), options: [.drawsBeforeStartLocation])
    let hills: [(CGRect, CGColor)] = [
        (CGRect(x: -0.3, y: -0.75, width: 1.1, height: 1.12), CGColor(srgbRed: 0.33, green: 0.45, blue: 0.50, alpha: 1)),
        (CGRect(x: 0.35, y: -0.8, width: 1.1, height: 1.08), CGColor(srgbRed: 0.22, green: 0.35, blue: 0.40, alpha: 1)),
        (CGRect(x: -0.15, y: -0.85, width: 1.0, height: 1.0), CGColor(srgbRed: 0.13, green: 0.24, blue: 0.28, alpha: 1))]
    for (r, colour) in hills {
        c.setFillColor(colour)
        c.fillEllipse(in: CGRect(x: r.minX * s.width, y: r.minY * s.height, width: r.width * s.width, height: r.height * s.height))
    }
}

func coverGround(_ c: CGContext, _ s: CGSize) {
    c.draw(cover, in: CGRect(x: 0, y: (s.height - s.width) / 2, width: s.width, height: s.width))
    c.setFillColor(gray(0, LyricsGround.darkening(cover)))
    c.fill(CGRect(origin: .zero, size: s))
}

/// The words over something that isn't black, with a soft shadow under them, as the app does.
func over(_ c: CGContext, _ i: CGImage, _ s: CGSize) {
    c.saveGState()
    c.setShadow(offset: .zero, blur: 0.02 * s.height * CGFloat(c.ctm.a), color: gray(0, 0.55))
    c.draw(i, in: CGRect(origin: .zero, size: s))
    c.restoreGState()
}

func window(_ c: CGContext, _ r: CGRect) {
    let u = r.width / 250
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -8), blur: 30, color: gray(0, 0.45))
    c.setFillColor(gray(0.965)); c.addPath(CGPath(roundedRect: r, cornerWidth: 9 * u, cornerHeight: 9 * u, transform: nil)); c.fillPath()
    c.restoreGState()
    let lights = [CGColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1), CGColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1),
                  CGColor(srgbRed: 0.16, green: 0.79, blue: 0.25, alpha: 1)]
    for (i, k) in lights.enumerated() {
        c.setFillColor(k)
        c.fillEllipse(in: CGRect(x: r.minX + (12 + CGFloat(i) * 14) * u, y: r.maxY - 20 * u, width: 8 * u, height: 8 * u))
    }
    c.setFillColor(gray(0, 0.13))
    var y = r.maxY - 48 * u
    for w: CGFloat in [0.55, 0.82, 0.74, 0.88, 0.4, 0.8, 0.66, 0.7] where y > r.minY + 14 * u {
        c.fill(CGRect(x: r.minX + 18 * u, y: y, width: (r.width - 36 * u) * w, height: 6 * u)); y -= 19 * u
    }
}

func menuBar(_ c: CGContext, _ s: CGSize) {
    let h = s.height * 0.035
    c.setFillColor(gray(0, 0.16)); c.fill(CGRect(x: 0, y: s.height - h, width: s.width, height: h))
    text(c, "Finder   File   Edit   View", "system", h * 0.52, gray(1, 0.92), at: CGPoint(x: h, y: s.height - h * 0.68))
    text(c, "9:41", "system", h * 0.52, gray(1, 0.92), at: CGPoint(x: s.width - h * 2.2, y: s.height - h * 0.68))
}

/// One screen, filled: `s` in points.
func screen(_ c: CGContext, _ s: CGSize, _ style: LyricsStyle, _ place: Place, _ behind: Behind, at t: Double, scale: CGFloat) {
    let all = CGRect(origin: .zero, size: s)
    c.setFillColor(gray(0)); c.fill(all)
    switch place {
    case .saver: c.draw(words(style, .saver, size: s, scale: scale, at: t), in: all)
    case .lock:
        wallpaper(c, s)
        text(c, "Friday 18 December", "system", s.height * 0.03, gray(1, 0.95), at: CGPoint(x: s.width / 2, y: s.height * 0.885), centred: true)
        text(c, "9:41", "system", s.height * 0.13, gray(1, 0.95), at: CGPoint(x: s.width / 2, y: s.height * 0.755), centred: true)
        c.setFillColor(gray(1, 0.9))
        c.fillEllipse(in: CGRect(x: s.width / 2 - s.height * 0.03, y: s.height * 0.135, width: s.height * 0.06, height: s.height * 0.06))
        let f = CGRect(x: s.width / 2 - s.height * 0.12, y: s.height * 0.068, width: s.height * 0.24, height: s.height * 0.042)
        c.setFillColor(gray(1, 0.28)); c.addPath(CGPath(roundedRect: f, cornerWidth: f.height / 2, cornerHeight: f.height / 2, transform: nil)); c.fillPath()
        text(c, "Enter Password", "system", s.height * 0.019, gray(1, 0.9), at: CGPoint(x: s.width / 2, y: f.minY + f.height * 0.33), centred: true)
        over(c, words(style, .lock, size: s, scale: scale, at: t), s)
    case .desktop:
        switch behind {
        case .wallpaper: wallpaper(c, s)
        case .black: break
        case .cover: coverGround(c, s)
        }
        over(c, words(style, .desktop, size: s, scale: scale, at: t), s)
        window(c, CGRect(x: s.width * 0.71, y: s.height * 0.08, width: s.width * 0.25, height: s.height * 0.31))
        menuBar(c, s)
    }
}

/// Before the words: the same song as a small card, the way it has always shown.
func card(_ c: CGContext, _ s: CGSize, at t: Double) {
    wallpaper(c, s)
    c.setFillColor(gray(0, 0.35)); c.fill(CGRect(origin: .zero, size: s))
    let h = s.height * 0.3, r = CGRect(x: (s.width - h * 3.3) / 2, y: (s.height - h) / 2, width: h * 3.3, height: h), p = h * 0.13
    c.setFillColor(gray(0.08, 0.82)); c.addPath(CGPath(roundedRect: r, cornerWidth: h * 0.16, cornerHeight: h * 0.16, transform: nil)); c.fillPath()
    let a = CGRect(x: r.minX + p, y: r.minY + p, width: h - 2 * p, height: h - 2 * p)
    c.saveGState()
    c.addPath(CGPath(roundedRect: a, cornerWidth: h * 0.07, cornerHeight: h * 0.07, transform: nil)); c.clip()
    c.draw(cover, in: a)
    c.restoreGState()
    let x = a.maxX + p * 1.3, w = r.maxX - p * 1.6 - x
    text(c, LyricsDemo.title, "system", h * 0.19, gray(1), at: CGPoint(x: x, y: r.minY + h * 0.62))
    text(c, LyricsDemo.artist, "system", h * 0.13, gray(1, 0.6), at: CGPoint(x: x, y: r.minY + h * 0.42))
    c.setFillColor(gray(1, 0.25)); c.fill(CGRect(x: x, y: r.minY + h * 0.2, width: w, height: 3))
    c.setFillColor(gray(1)); c.fill(CGRect(x: x, y: r.minY + h * 0.2, width: w * (0.06 + CGFloat(t) * 0.03), height: 3))
}

// MARK: The film

struct Beat {
    enum Show { case card, style(LyricsStyle), place(Place), behind(Behind) }
    let show: Show, seconds: Double, big: String, small: String
    /// The knob: which of how many notches.
    let notch: Int, of: Int
}
/// The styles that get time to play; the knob clicks quickly past the rest.
let heroes: [LyricsStyle: Double] = [.drift: 1.6, .stack: 1.6, .zoom: 1.0, .tiles: 1.0, .orbit: 1.3, .web: 0.9, .constellation: 1.0, .sky: 1.8, .thread: 1.6, .payments: 1.3,
                                     .walk: 1.8, .notices: 1.5]
let placeStyle = LyricsStyle.drift
let beats: [Beat] = {
    let all = LyricsStyle.allCases, n = all.count
    var b = [Beat(show: .card, seconds: 1.7, big: "play a song", small: "spotify or apple music", notch: 0, of: n)]
    for (i, s) in all.enumerated() {
        b.append(Beat(show: .style(s), seconds: heroes[s] ?? 0.5, big: s.label.lowercased(), small: "pick a style: \(i + 1) of \(n)", notch: i, of: n))
    }
    let places: [(Place, String)] = [(.saver, "screensaver"), (.lock, "lock screen"), (.desktop, "desktop")]
    for (i, p) in places.enumerated() {
        b.append(Beat(show: .place(p.0), seconds: 1.4, big: p.1, small: "pick where", notch: i, of: places.count))
    }
    let grounds: [(Behind, String)] = [(.wallpaper, "your wallpaper"), (.black, "black"), (.cover, "the album cover")]
    for (i, p) in grounds.enumerated() {
        b.append(Beat(show: .behind(p.0), seconds: 1.2, big: p.1, small: "pick what’s behind", notch: i, of: grounds.count))
    }
    return b
}()
let length = beats.reduce(0) { $0 + $1.seconds }

/// Degrees from straight up, anticlockwise.
func notchAngle(_ i: Int, of n: Int) -> Double { 135 - 270 * Double(i) / Double(n - 1) }

func knob(_ c: CGContext, _ at: CGPoint, _ r: CGFloat, _ deg: Double, _ b: Beat, dark: Bool) {
    func p(_ d: Double, _ q: CGFloat) -> CGPoint {
        let a = CGFloat((90 + d) * .pi / 180)
        return CGPoint(x: at.x + cos(a) * q, y: at.y + sin(a) * q)
    }
    for i in 0..<b.of {
        let d = notchAngle(i, of: b.of), on = i == b.notch
        c.setStrokeColor(on ? orange : gray(dark ? 1 : 0, dark ? 0.32 : 0.3))
        c.setLineWidth(on ? 3 : 1.5); c.move(to: p(d, r * 1.17)); c.addLine(to: p(d, r * 1.34)); c.strokePath()
    }
    let box = CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -7), blur: 16, color: gray(0, dark ? 0.9 : 0.35))
    c.setFillColor(gray(0.8)); c.fillEllipse(in: box)
    c.restoreGState()
    // aluminium, lit from above
    c.saveGState(); c.addEllipse(in: box); c.clip()
    let g = CGGradient(colorsSpace: srgb, colors: [gray(dark ? 0.50 : 0.66), gray(dark ? 0.80 : 0.95)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY), options: [])
    c.restoreGState()
    c.setFillColor(orange); c.fillEllipse(in: box.insetBy(dx: r * 0.2, dy: r * 0.2))
    c.setStrokeColor(gray(1)); c.setLineWidth(r * 0.09); c.setLineCap(.round)
    c.move(to: p(deg, r * 0.34)); c.addLine(to: p(deg, r * 0.66)); c.strokePath()
    c.setLineCap(.butt)
}

let display = CGRect(x: 192, y: 216, width: 896, height: 560)

/// Where in the verse the film is: straight through it, then for each place, and what's behind the
/// words there, into a line that's being sung for as long as it shows.
func lyricTime(_ time: Double, _ b: Beat) -> Double {
    let lines: [Double]
    switch b.show {
    case .place: lines = [4.0, 6.6, 9.6]
    case .behind: lines = [19.1, 22.2, 25.2]
    default: return time + 1.3
    }
    var from = 0.0
    for other in beats {
        if other.big == b.big { break }
        from += other.seconds
    }
    return lines[b.notch] + max(0, time - from)
}

func draw(_ b: Beat, into c: CGContext, at time: Double) {
    let lyric = lyricTime(time, b)
    switch b.show {
    case .card: card(c, display.size, at: time)
    case .style(let s): screen(c, display.size, s, .saver, .black, at: lyric, scale: 2)
    case .place(let p): screen(c, display.size, placeStyle, p, .wallpaper, at: lyric, scale: 2)
    case .behind(let h): screen(c, display.size, placeStyle, .desktop, h, at: lyric, scale: 2)
    }
}

func frame(_ time: Double, dark: Bool) -> CGImage {
    var start = 0.0, i = 0
    while i < beats.count - 1, time >= start + beats[i].seconds - 1e-6 { start += beats[i].seconds; i += 1 }
    let b = beats[i], last = beats[(i + beats.count - 1) % beats.count], into = time - start
    let c = canvas(W, H)
    c.setFillColor(dark ? gray(0) : CGColor(srgbRed: 0.918, green: 0.918, blue: 0.898, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: W, height: H))

    // the screen
    let bezel = CGPath(roundedRect: display.insetBy(dx: -9, dy: -9), cornerWidth: 17, cornerHeight: 17, transform: nil)
    c.setFillColor(gray(0.02)); c.addPath(bezel); c.fillPath()
    if dark { c.setStrokeColor(gray(0.27)); c.setLineWidth(1.5); c.addPath(bezel); c.strokePath() }
    func picture(_ b: Beat) -> CGImage {
        let k = canvas(display.width * 2, display.height * 2)
        k.scaleBy(x: 2, y: 2)
        draw(b, into: k, at: time)
        return k.makeImage()!
    }
    c.saveGState()
    c.addPath(CGPath(roundedRect: display, cornerWidth: 9, cornerHeight: 9, transform: nil)); c.clip()
    c.draw(picture(b), in: display)
    // a very short dissolve from the one before
    let mix = into / 0.13
    if mix < 1 { c.setAlpha(CGFloat(1 - ease(mix))); c.draw(picture(last), in: display) }
    c.restoreGState()

    // the knob, and what it's on
    let from = notchAngle(last.notch, of: last.of), to = notchAngle(b.notch, of: b.of)
    let x = min(1, into / 0.22), turned = 1 - pow(1 - x, 3) * cos(x * 4.2)
    knob(c, CGPoint(x: 404, y: 104), 56, from + (to - from) * turned, b, dark: dark)
    text(c, b.small, "HankenGrotesk-Regular", 29, dark ? gray(0.70) : gray(0.33), at: CGPoint(x: 526, y: 136))
    text(c, b.big, "HankenGrotesk-Light", 72, dark ? gray(1) : gray(0.08), at: CGPoint(x: 522, y: 62))
    return c.makeImage()!
}

// MARK: Modes

func emit(_ i: CGImage) {
    let c = canvas(CGFloat(i.width), CGFloat(i.height))
    c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    FileHandle.standardOutput.write(Data(bytes: c.data!, count: c.bytesPerRow * c.height))
}
func clipFrame(_ s: LyricsStyle, _ t: Double) -> CGImage {
    let c = canvas(W, H)
    screen(c, CGSize(width: W, height: H), s, .saver, .black, at: t, scale: 1)
    return c.makeImage()!
}
/// The website's clips: the same stretch of the song for every style, so switching keeps its place.
let clipFrom = 0.5, clipLength = 20.0

switch args.first {
case "film":
    for f in 0..<Int((length * fps).rounded()) { autoreleasepool { emit(frame(Double(f) / fps, dark: args[1] == "dark")) } }
case "poster":
    var t = 0.0
    for b in beats { if case .style(.orbit) = b.show { break }; t += b.seconds }
    savePNG(frame(t + 1.2, dark: args[1] == "dark"), args[2])
case "still":
    for t in args[3].split(separator: ",").compactMap({ Double($0) }) { savePNG(frame(t, dark: args[1] == "dark"), "\(args[2])/\(args[1])-\(t).png") }
case "styles": print(LyricsStyle.allCases.map(\.rawValue).joined(separator: ","))
case "clip":
    let s = LyricsStyle(rawValue: args[1])!
    for f in 0..<Int(clipLength * fps) { autoreleasepool { emit(clipFrame(s, clipFrom + Double(f) / fps)) } }
case "clipposter": savePNG(clipFrame(LyricsStyle(rawValue: args[1])!, clipFrom + 7.0), args[2])
case "places":
    let shots: [(String, Place, Behind)] = [("screensaver", .saver, .black), ("lock-screen", .lock, .wallpaper), ("desktop", .desktop, .wallpaper)]
    for (n, p, b) in shots {
        let c = canvas(W, H)
        screen(c, CGSize(width: W, height: H), placeStyle, p, b, at: 8.2, scale: 1)
        savePNG(c.makeImage()!, "\(args[1])/\(n).png")
    }
default: print("length \(length)"); exit(2)
}
