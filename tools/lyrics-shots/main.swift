//  lyrics-shots — see run.sh.

import AppKit
import QuartzCore

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
guard let first = args.first, !first.hasPrefix("--") else { print("usage: run.sh <outDir> [options]"); exit(2) }
let out = URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
var styles = LyricsStyle.allCases, times: [Double] = [1.6, 4.6, 8.2, 11.2, 14.4, 17.6, 20.8, 23.6, 27.2]
var size = CGSize(width: 1600, height: 1000), scale: CGFloat = 1, type: CGFloat = 1, font = LyricsFont.system
var icons = true, still = false, sheet = false, bench = false, check = false, lineTimed = false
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
    case "--check": check = true
    case "--line-timed": lineTimed = true
    case "--over-desktop": overDesktop = true
    case "--artwork":
        let v = args.removeFirst()
        artwork = v == "none" ? nil : NSImage(contentsOfFile: v)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    default: print("unknown \(a)"); exit(2)
    }
}
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

var track = LyricsDemo.track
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
    c.scaleBy(x: scale, y: scale)
    s.root.render(in: c)
    return c
}

func save(_ i: CGImage, _ name: String) {
    let url = out.appendingPathComponent(name)
    try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: url)
    print(url.path)
}

var failed = false
for style in styles {
    let scene = LyricScene.make(style, track: track, context: context)
    if bench {
        var worst = 0.0, total = 0.0, n = 0
        for f in 0..<Int(LyricsDemo.duration * 60) {
            let a = CACurrentMediaTime()
            pose(scene, Double(f) / 60)
            let d = (CACurrentMediaTime() - a) * 1000
            worst = max(worst, d); total += d; n += 1
        }
        print(String(format: "%@  mean %.3f ms  worst %.2f ms", style.rawValue, total / Double(n), worst))
        continue
    }
    if check {
        // Forward, then back, then far ahead: the picture is only ever a function of the time.
        for t in times + times.reversed() + [0, 29, 0.5, 13.3, 100] {
            pose(scene, t)
            let fresh = LyricScene.make(style, track: track, context: context)
            pose(fresh, t)
            let a = bitmap(scene), b = bitmap(fresh), n = a.bytesPerRow * a.height
            let pa = a.data!.assumingMemoryBound(to: UInt8.self), pb = b.data!.assumingMemoryBound(to: UInt8.self)
            let off = (0..<n).reduce(0) { $0 + (abs(Int(pa[$1]) - Int(pb[$1])) > 2 ? 1 : 0) }
            if off > 0 { failed = true; print("FAIL \(style.rawValue) at \(t): \(off) bytes differ from a fresh scene") }
        }
        if !failed { print("PASS \(style.rawValue) seeking") }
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
