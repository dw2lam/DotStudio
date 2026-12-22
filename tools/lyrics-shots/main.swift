//  lyrics-shots — see run.sh.

import AppKit
import QuartzCore

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
guard let first = args.first, !first.hasPrefix("--") else { print("usage: run.sh <outDir> [options]"); exit(2) }
let out = URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
var styles = LyricsStyle.allCases, times: [Double] = [1.6, 4.6, 8.2, 11.2, 14.4, 17.6, 20.8, 23.6, 27.2]
var size = CGSize(width: 1600, height: 1000), scale: CGFloat = 1, type: CGFloat = 1, font = LyricsFont.system
var stress = false, whole = false, late = false, ending = false, bounds = false, broken = false, displays = false
var icons = true, still = false, sheet = false, bench = false, draw = false, check = false, lineTimed = false
var overDesktop = false, artwork = LyricsDemo.artwork
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--style":
        let v = args.removeFirst()
        if v != "all" { styles = v.split(separator: ",").compactMap { LyricsStyle(rawValue: String($0)) } }
    case "--times": times = args.removeFirst().split(separator: ",").compactMap { Double($0) }
    case "--size": let p = args.removeFirst().split(separator: "x").compactMap { Double($0) }; size = CGSize(width: p[0], height: p[1])
    case "--scale": scale = CGFloat(Double(args.removeFirst()) ?? 1)
    case "--type": type = CGFloat(Double(args.removeFirst()) ?? 1)
    case "--font": font = LyricsFont(rawValue: args.removeFirst()) ?? .system
    case "--no-icons": icons = false
    case "--reduce-motion": still = true
    case "--sheet": sheet = true
    case "--bench": bench = true
    case "--draw": draw = true
    case "--check": check = true
    case "--feel": break
    case "--title": args.removeFirst()
    case "--line-timed": lineTimed = true
    case "--track": let v = args.removeFirst(); stress = v == "stress"; whole = v == "song"; late = v == "late"; ending = v == "end"
    case "--bounds": bounds = true
    case "--broken": broken = true
    case "--displays": displays = true
    case "--over-desktop": overDesktop = true
    case "--artwork":
        let v = args.removeFirst()
        artwork = v == "none" ? nil : NSImage(contentsOfFile: v)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    default: print("unknown \(a)"); exit(2)
    }
}
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

var track = stress ? LyricsStress.track : whole ? LyricsWhole.track : late ? LyricsWhole.late : ending ? LyricsBroken.end : LyricsDemo.track
let duration = stress ? LyricsStress.duration : whole || late ? LyricsWhole.duration : ending ? 16 : LyricsDemo.duration
if lineTimed {
    let l = track.lines
    track = LyricsTrack(lines: l.indices.map { LyricsTrack.estimatingWords(l[$0].text, start: l[$0].start, next: $0 + 1 < l.count ? l[$0 + 1].start : l[$0].end + 2) },
                        timing: .line, source: nil).normalized()
}
let u = MusicGeometry.unit(size), m = 0.05 * u
let context = LyricSceneContext(size: size, safe: CGRect(origin: .zero, size: size).insetBy(dx: m, dy: m), scale: scale,
                                colors: LyricsSpec().colors(palette: LyricsDemo.palette), font: font, typeScale: type, icons: icons,
                                reduceMotion: still, seed: LyricsSeed.of(LyricsDemo.title), title: LyricsDemo.title, artist: LyricsDemo.artist,
                                artwork: artwork, palette: LyricsDemo.palette, overDesktop: overDesktop)

func pose(_ s: LyricScene, _ t: Double) {
    CATransaction.begin(); CATransaction.setDisableActions(true)
    s.render(at: t)
    CATransaction.commit()
}

func bitmap(_ s: LyricScene) -> CGContext {
    let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
    if overDesktop, !bounds {       // a desktop light on one side and dark on the other
        let g = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0.97, alpha: 1), CGColor(srgbRed: 0.55, green: 0.66, blue: 0.74, alpha: 1), CGColor(gray: 0.1, alpha: 1)] as CFArray, locations: [0.3, 0.55, 0.8])!
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: c.width, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    c.scaleBy(x: scale, y: scale)
    s.root.render(in: c)
    return c
}

func save(_ i: CGImage, _ name: String) {
    let url = out.appendingPathComponent(name)
    try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: url)
    print(url.path)
}

if CommandLine.arguments.contains("--feel") {
    let f = LyricsFeel(track)
    for (i, l) in track.lines.enumerated() {
        print(String(format: "%6.2f ", l.start) + (f.chorus[i] ? "CHORUS " : "       ") + zip(l.words, f.voices[i]).map { $0.text + ($1.held > 0 ? String(format: "[%.2f]", $1.held) : "") }.joined(separator: " "))
    }
    for r in f.rests { print(String(format: "rest %.2f to %.2f", r.start, r.end)) }
    for t in stride(from: 0.0, to: duration, by: 4) { print(String(format: "t %.0f lift %.2f calm %.2f", t, f.lift(at: t), f.calm(at: t))) }
    print("accent \(String(describing: context.colors.accent)) highlight \(context.colors.highlight)")
    exit(0)
}

// The title card alone (LyricsLayer draws it under the styles that don't have their own): --title "A long name"
if let i = CommandLine.arguments.firstIndex(of: "--title") {
    var c = context
    c.title = CommandLine.arguments[i + 1]
    let card = LyricsTitle(c, first: 9)
    for t in times {
        CATransaction.begin(); CATransaction.setDisableActions(true); card.pose(at: t); CATransaction.commit()
        let g = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: g.width, height: g.height))
        g.scaleBy(x: scale, y: scale)
        card.layer.render(in: g)
        save(g.makeImage()!, "title-\(t).png")
    }
    exit(0)
}

// Files no song has, and sizes no screen has: a crash names what it was on, and so does a hang.
var trying = ""
func attempt(_ style: LyricsStyle, _ what: String, _ track: LyricsTrack, _ c: LyricSceneContext, _ times: [Double]) -> Bool {
    trying = "\(style.rawValue), \(what)\(c.overDesktop ? ", over the desktop" : "")\(c.reduceMotion ? ", still" : "")"
    print("  \(trying)")
    alarm(60)
    let begun = CACurrentMediaTime(), scene = LyricScene.make(style, track: track, context: c), made = CACurrentMediaTime() - begun
    var worst = 0.0, when = 0.0
    for t in times { for f in 0..<3 {
        let a = CACurrentMediaTime(), at = t + Double(f) / 60
        pose(scene, at)
        let d = CACurrentMediaTime() - a
        if d > worst { worst = d; when = at }
    } }
    alarm(0)
    let slow = max(made, worst) > 1.5
    if slow { print(String(format: "FAIL %@: made in %.0f ms, worst frame %.0f ms at %.2f", trying, made * 1000, worst * 1000, when)) }
    return !slow
}
if broken {
    signal(SIGALRM) { _ in print("FAIL \(trying): still busy after a minute"); exit(1) }
    var fine = true
    for style in styles {
        for (plain, desk, quiet) in [(true, false, false), (false, true, false), (false, false, true)] {
            var c = context
            c.overDesktop = desk; c.reduceMotion = quiet
            for b in LyricsBroken.all { let ok = autoreleasepool { attempt(style, b.name, b.track, c, b.times) }; fine = ok && fine }
            for s in LyricsBroken.sizes where plain || desk {
                let size = CGSize(width: s.w, height: s.h), m = 0.05 * MusicGeometry.unit(size)
                var small = c
                small.size = size; small.safe = CGRect(origin: .zero, size: size).insetBy(dx: min(m, size.width / 2), dy: min(m, size.height / 2))
                let ok = autoreleasepool { attempt(style, "\(Int(s.w))x\(Int(s.h))", track, small, [0] + times) }
                fine = ok && fine
            }
        }
    }
    print(fine ? "PASS broken" : "FAIL broken")
    exit(fine ? 0 : 1)
}
// Two displays, each with its own copy of the cover: a new line may not cost what the cover did.
if displays {
    func copy() -> CGImage {
        let g = CGContext(data: nil, width: 1400, height: 1400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.draw(artwork!, in: CGRect(x: 0, y: 0, width: 1400, height: 1400))
        return g.makeImage()!
    }
    var fine = true
    for style in styles {
        func line(_ covers: [CGImage]) -> Double {
            let scenes = covers.map { i -> LyricScene in var c = context; c.artwork = i; return LyricScene.make(style, track: track, context: c) }
            for s in scenes { pose(s, 0) }
            // (the middle one of the lines, so one slow moment of the Mac's doesn't count)
            let took = track.lines.map { l -> Double in let a = CACurrentMediaTime(); for s in scenes { pose(s, l.words[0].start + 0.05) }; return CACurrentMediaTime() - a }.sorted()
            return took[took.count / 2] * 1000
        }
        let one = copy(), same = line([one, one]), own = line([one, copy()]), ok = own < same * 2 + 10
        if !ok { fine = false }
        print(String(format: "%@ %@: a new line on two displays takes %.1f ms, %.1f ms with one copy of the cover", ok ? "PASS" : "FAIL", style.rawValue, own, same))
    }
    exit(fine ? 0 : 1)
}

var failed = false
for style in styles {
    let begun = CACurrentMediaTime()
    let scene = LyricScene.make(style, track: track, context: context)
    let made = (CACurrentMediaTime() - begun) * 1000
    if bench {
        var worst = 0.0, total = 0.0, n = 0
        for f in 0..<Int(duration * 60) {
            let a = CACurrentMediaTime()
            pose(scene, Double(f) / 60)
            let d = (CACurrentMediaTime() - a) * 1000
            worst = max(worst, d); total += d; n += 1
        }
        print(String(format: "%@  mean %.3f ms  worst %.2f ms  init %.1f ms", style.rawValue, total / Double(n), worst, made))
        continue
    }
    if draw {
        let c = drawCost(scene, size: size, scale: scale, starts: whole ? [5, 17, 22, 33, 40, 70] : [2, 10, 20], seconds: 2)
        print(String(format: "%@  draw cpu %.2f ms  cpu+gpu %.2f ms  worst %.2f ms", style.rawValue, c.cpu, c.wall, c.worst))
        continue
    }
    if bounds {
        // Nothing may be drawn outside `context.safe`, at any moment.
        var bad = 0, farthest = 0.0, when = 0.0
        for f in 0..<Int(duration * 12) {
            let t = Double(f) / 12
            pose(scene, t)
            let b = bitmap(scene), p = b.data!.assumingMemoryBound(to: UInt8.self)
            let l = Int(context.safe.minX * scale), r = Int(context.safe.maxX * scale), lo = Int(context.safe.minY * scale), hi = Int(context.safe.maxY * scale)
            var off = 0
            for y in 0..<b.height { for x in 0..<b.width where x < l - 1 || x > r || y < b.height - hi - 1 || y > b.height - lo {
                let i = y * b.bytesPerRow + x * 4
                if Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2]) > 24 { off = max(off, l - x, x - r, b.height - hi - y, y - b.height + lo) }
            } }
            if off > 0 { bad += 1; if Double(off) > farthest { farthest = Double(off); when = t } }
        }
        if bad > 0 { failed = true }
        print("\(bad == 0 ? "PASS" : "FAIL") \(style.rawValue) bounds \(bad) frames outside, worst \(farthest) px at \(when)")
        continue
    }
    if check {
        // Forward, then back, then far ahead: the picture is only ever a function of the time.
        var same = true
        func compare(_ t: Double, _ how: String) {
            pose(scene, t)
            let fresh = LyricScene.make(style, track: track, context: context)
            pose(fresh, t)
            let a = bitmap(scene), b = bitmap(fresh), n = a.bytesPerRow * a.height
            let pa = a.data!.assumingMemoryBound(to: UInt8.self), pb = b.data!.assumingMemoryBound(to: UInt8.self)
            // (A picture drawn at a hair's difference may round a few of its edges another way: nothing anybody sees.)
            let off = (0..<n).reduce(0) { $0 + (abs(Int(pa[$1]) - Int(pb[$1])) > 12 ? 1 : 0) }
            if off > 0 { same = false; failed = true; print("FAIL \(style.rawValue) at \(t)\(how): \(off) bytes differ from a fresh scene"); save(a.makeImage()!, "\(style.rawValue)-\(t)-after.png"); save(b.makeImage()!, "\(style.rawValue)-\(t)-fresh.png") }
        }
        for t in times + times.reversed() + [0, 29, 0.5, 13.3, 100] { compare(t, "") }
        // Played into every break and past the end, then on, or back to another moment: nothing may stay behind.
        func play(_ a: Double, _ b: Double) { for t in stride(from: a, to: b, by: 1 / 30.0) { pose(scene, t) } }
        let lines = track.lines, first = lines[0].start, rests = LyricsFeel(track).rests
        for r in rests {
            let deep = min(r.end - 0.3, r.start + 9), said = String(format: ", played from %.1f to %.1f", r.start - 1, deep)
            play(r.start - 1, deep)
            compare(deep, said)
            var others: [Double] = [0.5, first / 2, first - 0.5, first + 0.4, lines[lines.count / 2].start + 0.5]
            for o in rests where o != r { others.append(min(o.end - 1, o.start + 4)) }
            for t in others {
                play(deep - 0.2, deep)
                compare(t, said)
            }
            guard r.end.isFinite else { continue }
            play(r.start - 1, r.end + 0.8)
            compare(r.end + 0.8, String(format: ", played from %.1f", r.start - 1))
            play(r.end + 0.8, r.end + 3)
            compare(r.end + 3, String(format: ", played from %.1f", r.start - 1))
        }
        if same { print("PASS \(style.rawValue) seeking") }
        continue
    }
    var shots: [CGImage] = []
    for t in times {
        pose(scene, t)
        let i = bitmap(scene).makeImage()!
        if sheet { shots.append(i) } else { save(i, "\(style.rawValue)-\(t).png") }
    }
    if sheet {
        let cols = 3, w = 800, h = Int(800 * size.height / size.width), rows = (shots.count + cols - 1) / cols
        let c = CGContext(data: nil, width: cols * (w + 6), height: rows * (h + 6), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 0.35, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.interpolationQuality = .high
        for (k, i) in shots.enumerated() { c.draw(i, in: CGRect(x: k % cols * (w + 6), y: (rows - 1 - k / cols) * (h + 6), width: w, height: h)) }
        save(c.makeImage()!, "\(style.rawValue).png")
    }
}
exit(failed ? 1 : 0)
