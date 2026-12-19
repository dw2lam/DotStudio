//  tools/span-selftest/main.swift — spanning one picture across several displays (#5), headless.
//  Build + run with tools/span-selftest/run.sh (temp store and home; never a real screen).
//
//   (a) geometry: SpanGeometry.solve on every edge case of the issue, against hand-worked numbers;
//   (b) render: for scenes and photo Looks, one render of the WHOLE picture (MetalRenderer.span =
//       .whole: the span path over the whole picture) against each display's slice rendered on its
//       own and stitched — side by side, across a bezel gap (the gap is simply not drawn), mixed
//       densities (each slice against the whole picture at ITS density), an L of three, .fit's
//       letterbox and .stretch; Full Screen music (Album Art, the veil) with the falloff from the
//       music display; plus the single-display render vs the span path's whole picture (rounding);
//   (c) time: separate renderers on the wall-clock time base, given the same wall clock, agree at
//       the seam (and given clocks a frame apart, don't — the check can fail);
//   (d) GPU cost: a slice vs a plain render of the same pixels.
//  Contact sheets (full | stitched | diff ×16) go to <outDir>/sheets.
//  "Within rounding": scenes must match exactly (max 1 level allowed); Looks ≤ 3 levels on a few
//  pixels (their slot-0 reads go through a remapped texture coordinate, which can tip a bilinear
//  weight). Error diffusion and the veil's blur are approximate by design and only reported.

import AppKit
import Metal
import MetalKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "span-selftest"
let sheets = URL(fileURLWithPath: outDir).appendingPathComponent("sheets")
try? FileManager.default.createDirectory(at: sheets, withIntermediateDirectories: true)
let onlyGeometry = ProcessInfo.processInfo.environment["SPAN_SELFTEST_ONLY"] == "geometry"

var passed = 0
var failed = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failed += 1 }
    print((ok ? "PASS  " : "FAIL  ") + what)
}
func near(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat = 0.02) -> Bool { abs(a - b) <= tol }
func near(_ a: CGRect, _ b: CGRect, _ tol: CGFloat = 0.02) -> Bool {
    near(a.minX, b.minX, tol) && near(a.minY, b.minY, tol) && near(a.width, b.width, tol) && near(a.height, b.height, tol)
}
func fmt(_ r: CGRect) -> String { String(format: "(%.3f, %.3f, %.3f × %.3f)", r.minX, r.minY, r.width, r.height) }

func disp(_ key: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, scale: CGFloat = 1,
          mm: CGSize, rotation: Int = 0, main: Bool = false, mirrorOf: String? = nil, name: String? = nil) -> SpanDisplay {
    SpanDisplay(key: key, frame: CGRect(x: x, y: y, width: w, height: h),
                pixels: CGSize(width: w * scale, height: h * scale), scale: Double(scale), physicalMM: mm,
                rotation: rotation, isMain: main, mirrorOf: mirrorOf, name: name)
}
func group(_ keys: [String], bezel: Double = 0, fill: SpanGroup.Fill = .fill) -> SpanGroup {
    var g = SpanGroup(members: keys.map { SpanMember(key: $0) })
    g.bezelMM = bezel
    g.fill = fill
    return g
}
func rectOf(_ l: SpanLayout?, _ k: String) -> CGRect { l?.member(k)?.rectMM ?? .null }
func sliceOf(_ l: SpanLayout?, _ k: String) -> CGRect { l?.member(k)?.slice ?? .null }

// MARK: - (a) Geometry

func geometryChecks() {
    print("— geometry")
    let mm27 = CGSize(width: 597, height: 336), mm24 = CGSize(width: 531, height: 299)

    // Mixed pixel density, same physical size: 4K ("looks like 2560") + 1080p, both 27".
    var l = SpanGeometry.solve(group(["A", "B"]), displays: [
        disp("A", 0, 0, 2560, 1440, scale: 2, mm: mm27, main: true), disp("B", 2560, 0, 1920, 1080, mm: mm27)])
    check(l != nil && near(l!.canvasMM.width, 1194) && near(l!.canvasMM.height, 336), "4K + 1080p 27\": canvas 1194 × 336 mm")
    check(near(sliceOf(l, "A"), CGRect(x: 0, y: 0, width: 0.5, height: 1)) && near(sliceOf(l, "B"), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
          "4K + 1080p 27\": equal halves of the picture \(fmt(sliceOf(l, "A"))) \(fmt(sliceOf(l, "B")))")
    if let a = l?.member("A"), let b = l?.member("B") {
        // Same picture scale: picture pixels / pixels-per-mm = the picture's width in mm on both.
        let pa = a.pictureResolution.width / a.density.width, pb = b.pictureResolution.width / b.density.width
        check(near(pa, 1194, 0.5) && near(pb, 1194, 0.5) && near(a.pictureResolution.width, 10240, 0.5) && near(b.pictureResolution.width, 3840, 0.5),
              String(format: "mixed density → same picture scale: picture %.0f px on the 4K, %.0f px on the 1080p, both %.1f / %.1f mm", a.pictureResolution.width, b.pictureResolution.width, pa, pb))
    }

    // Retina built-in (2x) next to a 1x external, bottoms aligned in macOS; the built-in's frame
    // includes the notch rows — its slice is the whole panel.
    l = SpanGeometry.solve(group(["L", "E"]), displays: [
        disp("L", 0, 0, 1512, 982, scale: 2, mm: CGSize(width: 302, height: 196), main: true),
        disp("E", 1512, 0, 1920, 1080, mm: mm24)])
    check(near(rectOf(l, "L"), CGRect(x: 0, y: 103, width: 302, height: 196)) && near(rectOf(l, "E"), CGRect(x: 302, y: 0, width: 531, height: 299)),
          "Retina laptop + 1x 24\", bottom-aligned: laptop at y 103 mm, whole panel (notch rows included) \(fmt(rectOf(l, "L")))")
    check(near(sliceOf(l, "L"), CGRect(x: 0, y: 103.0 / 299, width: 302.0 / 833, height: 196.0 / 299), 0.0005),
          "Retina laptop slice \(fmt(sliceOf(l, "L")))")

    // Different physical sizes, tops aligned: 27" + 24".
    l = SpanGeometry.solve(group(["P", "Q"]), displays: [
        disp("P", 0, 0, 2560, 1440, mm: mm27, main: true), disp("Q", 2560, 360, 1920, 1080, mm: mm24)])
    check(near(rectOf(l, "Q"), CGRect(x: 597, y: 0, width: 531, height: 299)) && near(l?.canvasMM.width ?? 0, 1128),
          "27\" + 24\", top-aligned: the 24\" at (597, 0) mm, canvas 1128 × 336")

    // "Looks like" modes: two 27" 4K panels at different scaled resolutions (points ≠ pixels ≠ mm).
    l = SpanGeometry.solve(group(["A", "B"]), displays: [
        disp("A", 0, 0, 1920, 1080, scale: 2, mm: mm27, main: true), disp("B", 1920, 0, 3008, 1692, scale: 2, mm: mm27)])
    check(near(sliceOf(l, "A"), CGRect(x: 0, y: 0, width: 0.5, height: 1)) && near(sliceOf(l, "B"), CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
          && near(l?.member("B")?.pictureResolution.width ?? 0, 12032, 0.5),
          "scaled \"looks like\" 1920 vs 3008 on two 27\" 4K: halves by mm, not points (B's picture 12032 px)")

    // Missing / implausible EDID sizes → estimated (~110 points per inch) and flagged.
    let e0 = SpanGeometry.physicalSize(disp("X", 0, 0, 1920, 1080, mm: .zero))
    check(e0.estimated && near(e0.size.width, 443.345, 0.01) && near(e0.size.height, 249.382, 0.01),
          String(format: "no EDID size → estimated %.1f × %.1f mm, flagged", e0.size.width, e0.size.height))
    let e1 = SpanGeometry.physicalSize(disp("X", 0, 0, 1920, 1080, mm: CGSize(width: 160, height: 90)))
    check(e1.estimated, "a dummy plug's 160 × 90 mm (305 points per inch) → estimated")
    let e2 = SpanGeometry.physicalSize(disp("X", 0, 0, 1920, 1080, mm: CGSize(width: 600, height: 600)))
    check(e2.estimated, "an aspect that disagrees with the pixels (600 × 600 for 16:9) → estimated")
    let e3 = SpanGeometry.physicalSize(disp("X", 0, 0, 1920, 1080, mm: CGSize(width: 1600, height: 900)))
    check(!e3.estimated && near(e3.size.width, 1600), "a 72\" TV's 1600 × 900 mm at 1080p (30 points per inch) is believed")
    let e4 = SpanGeometry.physicalSize(disp("X", 0, 0, 1920, 1080, mm: .zero), hand: CGSize(width: 520, height: 292))
    check(!e4.estimated && near(e4.size.width, 520), "a hand-entered size wins over the estimate")
    l = SpanGeometry.solve(group(["A", "X"]), displays: [disp("A", 0, 0, 1920, 1080, mm: mm24, main: true), disp("X", 1920, 0, 1920, 1080, mm: .zero)])
    check(l?.member("X")?.estimatedSize == true && l?.member("A")?.estimatedSize == false, "the layout flags the estimated member")
    check(SpanGeometry.validate(group(["A", "X"]), displays: [disp("A", 0, 0, 1920, 1080, mm: mm24, main: true), disp("X", 1920, 0, 1920, 1080, mm: .zero)])
          .contains(.estimatedSize("X")), "validate asks to check the estimated size")

    // Vertical offset that's no alignment: the middle of the shared edge stays put.
    l = SpanGeometry.solve(group(["A", "B"]), displays: [
        disp("A", 0, 0, 1920, 1080, mm: CGSize(width: 600, height: 337.5), main: true), disp("B", 1920, -300, 2560, 1440, mm: mm27)])
    check(near(rectOf(l, "B").minY, 28.75) && near(l?.canvasMM.height ?? 0, 364.75),
          String(format: "vertical offset (no edge aligned): B at y %.2f mm (expected 28.75: the shared edge's middle kept)", rectOf(l, "B").minY))

    // Rotation 90: a portrait display whose EDID size is landscape.
    l = SpanGeometry.solve(group(["P", "R"]), displays: [
        disp("P", 0, 0, 2560, 1440, mm: mm27, main: true), disp("R", 2560, 0, 1080, 1920, mm: mm24, rotation: 90)])
    check(near(rectOf(l, "R"), CGRect(x: 597, y: 0, width: 299, height: 531)) && near(rectOf(l, "P").minY, 195) && near(l?.canvasMM.height ?? 0, 531),
          "rotated 90° (EDID 531 × 299 → 299 × 531), bottoms aligned: portrait \(fmt(rectOf(l, "R"))), landscape at y 195")

    // Stacked vertically, centred.
    l = SpanGeometry.solve(group(["E", "L"]), displays: [
        disp("E", 0, 0, 2560, 1440, mm: mm27, main: true), disp("L", 524, -982, 1512, 982, scale: 2, mm: CGSize(width: 302, height: 196))])
    check(near(rectOf(l, "L"), CGRect(x: 147.5, y: 336, width: 302, height: 196)), "stacked, centred: laptop under the 27\" at \(fmt(rectOf(l, "L")))")

    // L-shape and 2×2.
    let a = disp("A", 0, 0, 1920, 1080, mm: mm24, main: true), b = disp("B", 1920, 0, 1920, 1080, mm: mm24)
    let c = disp("C", 0, -1080, 1920, 1080, mm: mm24), d = disp("D", 1920, -1080, 1920, 1080, mm: mm24)
    l = SpanGeometry.solve(group(["A", "B", "C"]), displays: [a, b, c])
    check(near(rectOf(l, "B").origin.x, 531) && near(rectOf(l, "C").origin.y, 299) && near(rectOf(l, "C").origin.x, 0)
          && near(l?.canvasMM.width ?? 0, 1062) && near(l?.canvasMM.height ?? 0, 598), "L-shape: B right of A, C under A, canvas 1062 × 598")
    l = SpanGeometry.solve(group(["A", "B", "C", "D"]), displays: [a, b, c, d])
    check(near(sliceOf(l, "D"), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)) && near(sliceOf(l, "A"), CGRect(x: 0, y: 0, width: 0.5, height: 0.5)),
          "2×2: quarters \(fmt(sliceOf(l, "D")))")

    // Gaps and overlaps in the arrangement collapse to touching (+ bezel).
    l = SpanGeometry.solve(group(["A", "B"], bezel: 10), displays: [a, disp("B", 2020, 0, 1920, 1080, mm: mm24)])
    check(near(rectOf(l, "B").minX, 541), "a 100 pt gap in the arrangement → touching + 10 mm bezel (B at 541)")
    l = SpanGeometry.solve(group(["A", "B"]), displays: [a, disp("B", 1870, 0, 1920, 1080, mm: mm24)])
    check(near(rectOf(l, "B").minX, 531) && near(rectOf(l, "B").minY, 0), "a 50 pt overlap in the arrangement → touching (B at 531)")

    // Bezel gap between neighbours: the picture continues behind the frames.
    l = SpanGeometry.solve(group(["A", "B"], bezel: 20), displays: [a, b])
    check(near(l?.canvasMM.width ?? 0, 1082) && near(sliceOf(l, "B").minX, 551.0 / 1082, 0.0005) && near(sliceOf(l, "A").width, 531.0 / 1082, 0.0005),
          "bezel 20 mm: canvas 1082, B's slice starts at 551 / 1082 (the 20 mm behind the frames isn't drawn)")
    l = SpanGeometry.solve(group(["A", "C"], bezel: 15), displays: [a, c])
    check(near(rectOf(l, "C").minY, 314), "bezel between stacked displays: C at y 299 + 15")

    // Very wide canvas and the three fills.
    let uw = CGSize(width: 800, height: 335)
    let three = [disp("U1", 0, 0, 3440, 1440, mm: uw, main: true), disp("U2", 3440, 0, 3440, 1440, mm: uw), disp("U3", 6880, 0, 3440, 1440, mm: uw)]
    l = SpanGeometry.solve(group(["U1", "U2", "U3"], fill: .fill), displays: three)
    check(near(CGFloat(l?.pictureAspect ?? 0), 2400.0 / 335, 0.001) && near(sliceOf(l, "U2"), CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1), 0.0005),
          String(format: "three ultrawides, fill: the picture is the canvas (aspect %.2f), thirds", l?.pictureAspect ?? 0))
    l = SpanGeometry.solve(group(["U1", "U2", "U3"], fill: .fit), displays: three)
    let pw: CGFloat = 335 * 16 / 9
    check(near(l?.pictureMM ?? .null, CGRect(x: (2400 - pw) / 2, y: 0, width: pw, height: 335), 0.01)
          && near(sliceOf(l, "U1"), CGRect(x: -((2400 - pw) / 2) / pw, y: 0, width: 800 / pw, height: 1), 0.0005),
          "fit: a 16:9 picture centred \(fmt(l?.pictureMM ?? .null)), the outer displays mostly letterbox \(fmt(sliceOf(l, "U1")))")
    l = SpanGeometry.solve(group(["U1", "U2", "U3"], fill: .stretch), displays: three)
    check(near(CGFloat(l?.pictureAspect ?? 0), 16.0 / 9, 0.001) && l?.slice(for: "U1")?.stretchAspect != nil && near(sliceOf(l, "U3").minX, 2.0 / 3, 0.0005),
          "stretch: thirds of the canvas, the style told 16:9")

    // Mirrors count as one display.
    let mirrorB = disp("B", 0, 0, 1920, 1080, mm: mm24, mirrorOf: "A")
    check(SpanGeometry.solve(group(["A", "B"]), displays: [a, mirrorB]) == nil, "a mirror pair is one display: no span")
    let v = SpanGeometry.validate(group(["A", "B"]), displays: [a, mirrorB])
    check(v.contains(.mirrored("B")) && v.contains(.tooFewDisplays), "validate rejects the mirrored member")
    l = SpanGeometry.solve(group(["A", "B", "C"]), displays: [a, disp("B", 0, 0, 1920, 1080, mm: mm24, mirrorOf: "A"), c])
    check(l?.members.map(\.key) == ["A", "C"] && l?.mirrored == ["B"], "a mirror in a group of three: spans the other two")
    check(SpanGeometry.validate(group(["A", "A"]), displays: [a]).contains(.duplicate("A")), "validate catches a display listed twice")

    // Hand tuning overrides the arrangement.
    var g = group(["A", "B"])
    g.members[0].originMM = CGPoint(x: 0, y: 0)
    g.members[1].originMM = CGPoint(x: 650, y: 40)
    g.members[1].sizeMM = CGSize(width: 500, height: 280)
    l = SpanGeometry.solve(g, displays: [disp("A", 0, 0, 2560, 1440, mm: mm27, main: true), disp("B", 2560, 0, 1920, 1080, mm: mm24)])
    check(near(rectOf(l, "B"), CGRect(x: 650, y: 40, width: 500, height: 280)) && near(l?.canvasMM.width ?? 0, 1150) && l?.member("B")?.tunedOrigin == true,
          "hand-tuned origin and size win: B at \(fmt(rectOf(l, "B"))), canvas 1150 wide")
    g = group(["A", "B"])
    g.members[0].originMM = CGPoint(x: 100, y: 50)
    l = SpanGeometry.solve(g, displays: [disp("A", 0, 0, 2560, 1440, mm: mm27, main: true), disp("B", 2560, 0, 2560, 1440, mm: mm27)])
    check(near(rectOf(l, "B"), CGRect(x: 597, y: 0, width: 597, height: 336)), "an untuned member is placed against the tuned one")
    if let l {
        let t = SpanGeometry.tuned(group(["A", "B"]), layout: l)
        let again = SpanGeometry.solve(t, displays: [disp("A", 0, 0, 2560, 1440, mm: mm27, main: true), disp("B", 0, 900, 2560, 1440, mm: mm27)])
        check(near(rectOf(again, "B"), rectOf(l, "B")), "a tuned layout survives rearranging the displays in System Settings")
    }

    // Hot-plug: a missing member — span across what's left; one left = no span.
    l = SpanGeometry.solve(group(["A", "B", "C"]), displays: [a, c])
    check(l?.members.count == 2 && l?.missing == ["B"], "one of three unplugged: spans the other two, B listed missing")
    check(SpanGeometry.solve(group(["A", "B"]), displays: [a]) == nil, "one of two left: no span (the host plays per display)")

    // Music display: the group's pick, else the main display, else the largest member.
    l = SpanGeometry.solve(group(["A", "B"]), displays: [disp("A", 0, 0, 1920, 1080, mm: mm24), disp("B", 1920, 0, 1920, 1080, mm: mm24, main: true)])
    check(l?.musicKey == "B" && l?.showsMusicForeground("B") == true && l?.showsMusicForeground("A") == false,
          "music display = macOS's main display; the foreground shows only there")
    g = group(["A", "B"]); g.musicDisplay = "A"
    l = SpanGeometry.solve(g, displays: [disp("A", 0, 0, 1920, 1080, mm: mm24), disp("B", 1920, 0, 1920, 1080, mm: mm24, main: true)])
    check(l?.musicKey == "A", "the group's own music display wins")
    l = SpanGeometry.solve(group(["A", "B"]), displays: [disp("A", 0, 0, 1920, 1080, mm: mm24), disp("B", 1920, 0, 2560, 1440, mm: mm27)])
    check(l?.musicKey == "B", "main display not in the group: the largest member")

    // Compact music on a span.
    l = SpanGeometry.solve(group(["A", "B"]), displays: [a, b])
    if let l {
        check(SpanGeometry.cardPlacement(.topLeft, layout: l) == .init(key: "A", anchor: CGPoint(x: 0, y: 0))
              && SpanGeometry.cardPlacement(.bottomRight, layout: l) == .init(key: "B", anchor: CGPoint(x: 1, y: 1)),
              "Compact corners → that corner of the span (top left on A, bottom right on B)")
        check(SpanGeometry.cardPlacement(.topCenter, layout: l) == .init(key: "A", anchor: CGPoint(x: 0.5, y: 0)),
              "Compact top centre on a seam → the music display's own top centre")
        check(SpanGeometry.cardPlacement(.center, layout: l) == .init(key: "A", anchor: CGPoint(x: 0.5, y: 0.5)), "Compact centre → the music display's centre")
    }
    l = SpanGeometry.solve(group(["U1", "U2", "U3"]), displays: three)
    if let l {
        check(SpanGeometry.cardPlacement(.bottomCenter, layout: l) == .init(key: "U2", anchor: CGPoint(x: 0.5, y: 1)),
              "Compact bottom centre of three → the middle display's bottom centre (the canvas edge's midpoint)")
    }

    // Music's presentation per member: the backdrop spans, the foreground on one display.
    l = SpanGeometry.solve(group(["A", "B"]), displays: [a, b])
    if let l {
        let full = MusicPresentation(overlay: .full(MusicSceneOptions()), backdrop: .albumArt(.album))
        let onA = SpanGeometry.presentation(full, member: "A", layout: l), onB = SpanGeometry.presentation(full, member: "B", layout: l)
        check(onA.overlay != .hidden && onB.overlay == .hidden && onB.backdrop == .albumArt(.album),
              "Full Screen on a span: the foreground on the music display only, the backdrop on both")
        let card = MusicPresentation(overlay: .card(.bottomRight), backdrop: .none)
        check(SpanGeometry.presentation(card, member: "A", layout: l).overlay == .hidden
              && SpanGeometry.presentation(card, member: "B", layout: l).overlay == .card(.bottomRight),
              "Compact bottom right on a span: only on B, in B's bottom right")
    }
    l = SpanGeometry.solve(group(["U1", "U2", "U3"]), displays: three)
    if let l {
        let card = MusicPresentation(overlay: .card(.topCenter), backdrop: .none)
        check(SpanGeometry.presentation(card, member: "U2", layout: l).overlay == .card(.topCenter)
              && SpanGeometry.presentation(card, member: "U1", layout: l).overlay == .hidden,
              "Compact top centre of three: the middle display's top centre, nowhere else")
    }

    // What each saver instance does (DotSaverView.resolveSpan): the setup for the connected set,
    // the group containing its display, the same solve — the parts tile the picture.
    var lib = Library()
    var setup = DisplaySetup(displays: ["A", "B", "C"].sorted())
    var sg = group(["A", "B", "C"], bezel: 8)
    sg.screensaver = true
    setup.spans = [sg]
    lib.displaySetups = [setup]
    let screens = [a, b, c]
    var area: CGFloat = 0
    var keys: [String] = []
    for d in screens {
        guard let st = lib.displaySetup(for: screens.map(\.key)), let g2 = st.span(containing: d.key),
              let l2 = SpanGeometry.solve(g2, displays: screens), let sl = l2.slice(for: d.key) else { continue }
        keys.append(d.key)
        area += sl.rect.width * sl.rect.height
    }
    let lt = SpanGeometry.solve(sg, displays: screens)!
    let expect = lt.members.reduce(CGFloat(0)) { $0 + $1.rectMM.width * $1.rectMM.height } / (lt.canvasMM.width * lt.canvasMM.height)
    check(keys == ["A", "B", "C"] && near(area, expect, 1e-6), "each saver instance finds its part from library.json + the screens (parts cover the panels' share of the canvas)")
    check(lib.displaySetup(for: ["A", "B"]) == nil, "a different set of displays (another desk) has no span: per display")

    // A display that came back with a new key: matched by name.
    g = group(["OLD", "B"]); g.members[0].name = "LG HDR 4K"; g.musicDisplay = "OLD"
    let r = SpanGeometry.reconcile(g, connected: [(key: "NEW", name: "LG HDR 4K"), (key: "B", name: "DELL")])
    check(r.members.map(\.key) == ["NEW", "B"] && r.musicDisplay == "NEW", "a member back under a new UUID is matched by name")

    // The renderer's frame: exact whole-pixel origins.
    let f = MetalRenderer.spanFrame(SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)), size: CGSize(width: 640, height: 360))
    check(f.extent == SIMD2(1280, 360) && f.origin == SIMD2(640, 0), "renderer frame: a right half of 640 × 360 → picture 1280 × 360 from x 640")
    let f2 = MetalRenderer.spanFrame(SpanSlice(rect: CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)), size: CGSize(width: 1000, height: 400))
    check(f2.origin.x == 1000 && f2.extent.x.rounded() == 3000, "a middle third → whole-pixel origin 1000 of 3000")
    let ap = f.apron(margin: 48)
    check(ap == MetalRenderer.SpanFrame.Rect(x: 592, y: 0, w: 688, h: 360), "the apron grows inward only (stays inside the picture): \(ap)")
}

// MARK: - (a2) Hosting: what the live wallpaper and the editor do with a span (SpanHosting.swift)

func hostingChecks() {
    print("— hosting (the live wallpaper's per-display plan, hot-plug, music, the editor)")
    let mm27 = CGSize(width: 597, height: 336)
    let A = disp("A", 0, 0, 2560, 1440, scale: 2, mm: mm27, main: true, name: "LG HDR 4K")
    let B = disp("B", 2560, 0, 2560, 1440, scale: 1.5, mm: mm27, name: "DELL U2720Q")
    let C = disp("C", 5120, 0, 1920, 1080, scale: 1, mm: .zero, name: "Projector")
    var lib = DefaultPresets.makeLibrary()
    let style = lib.presets[1].id
    var setup3 = DisplaySetup(displays: ["A", "B", "C"].sorted(), names: ["A": "LG HDR 4K", "B": "DELL U2720Q", "C": "Projector"])
    let gid = setup3.span(["A", "B", "C"], style: style)!
    lib.displaySetups = [setup3]

    // Every member draws its part; the three parts tile the picture.
    let plan = SpanHosting.plan(lib, displays: [A, B, C])
    check(Set(plan.keys) == ["A", "B", "C"] && plan.values.allSatisfy { $0.groupID == gid },
          "all three displays of a span get a part")
    let rects = plan.values.map(\.slice.rect)
    let inside = rects.allSatisfy { CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: -1e-6, dy: -1e-6).contains($0) }
    let apart = rects.indices.allSatisfy { i in rects.indices.allSatisfy { j in
        i == j || rects[i].intersection(rects[j]).width * rects[i].intersection(rects[j]).height < 1e-9 } }
    check(inside && apart, "the parts lie in the picture and don't overlap")
    check(SpanHosting.style(plan["B"]!, in: lib, fallback: lib.presets[0]).id == style, "a member plays the group's style")
    var noStyle = lib
    noStyle.displaySetups![0].spans[0].style = nil
    check(SpanHosting.style(SpanHosting.plan(noStyle, displays: [A, B, C])["A"]!, in: noStyle, fallback: lib.presets[0]).id
          == lib.presets[0].id, "…and the default pick when the group has none (never a pin)")

    // What a group covers: the wallpaper's plan (the default surface) and the saver's.
    for covers in SpanGroup.Covers.allCases {
        var c = lib
        c.displaySetups![0].spans[0].covers = covers
        let wallPlan = SpanHosting.plan(c, displays: [A, B, C])
        let saverPlan = SpanHosting.plan(c, displays: [A, B, C], surface: .screensaver)
        let saverB = SpanHosting.saverSpan(c, key: "B", displays: [A, B, C])
        check(wallPlan.isEmpty == (covers == .screensaver) && saverPlan.isEmpty == (covers == .wallpaper)
              && (saverB == nil) == (covers == .wallpaper) && c.displaySetups![0].spans[0].screensaver == (covers != .wallpaper),
              "covers \(covers.rawValue): wallpaper plan \(wallPlan.count), saver plan \(saverPlan.count) (the saver's group.screensaver agrees)")
        if covers != .wallpaper, covers != .screensaver {
            check(saverB?.slice == plan["B"]!.slice && saverPlan["C"]?.slice == plan["C"]!.slice,
                  "…the saver's parts are the wallpaper's (one solver)")
        }
    }
    var mixed = lib
    mixed.displaySetups![0].spans[0].covers = .wallpaper
    mixed.displaySetups![0].spans[0].members.removeAll { $0.key == "C" }
    check(Set(SpanHosting.plan(mixed, displays: [A, B, C]).keys) == ["A", "B"] && SpanHosting.plan(mixed, displays: [A, B, C], surface: .screensaver).isEmpty,
          "A + B span the wallpaper only: C has no part; nobody spans the screensaver")
    var editingSS = lib.displaySetups![0].spans[0]
    editingSS.covers = .screensaver
    check(SpanHosting.plan(lib, displays: [A, B, C], editing: editingSS).count == 3,
          "the editor's unsaved group is drawn whatever it covers (the arrangement preview)")

    // A display not in the set's setup: no plan (it plays normally).
    check(SpanHosting.plan(lib, displays: [A, B]).isEmpty, "no setup for exactly these displays: nobody spans (sync makes it first)")

    // Hot-plug through the setups (DisplaySetups.sync): C unplugged → A + B keep spanning.
    var wall: [String: DisplayPin] = [:]
    var hot = lib
    let conn3 = [DisplaySetups.Connected("A", "LG HDR 4K"), DisplaySetups.Connected("B", "DELL U2720Q"),
                 DisplaySetups.Connected("C", "Projector")]
    DisplaySetups.sync(&hot, wallpaperPins: &wall, connected: conn3)
    DisplaySetups.sync(&hot, wallpaperPins: &wall, connected: Array(conn3.prefix(2)))
    let two = SpanHosting.plan(hot, displays: [A, B])
    check(Set(two.keys) == ["A", "B"] && two["A"]!.layout.members.count == 2, "one display unplugged: the span goes on across the other two")
    DisplaySetups.sync(&hot, wallpaperPins: &wall, connected: [conn3[0]])
    check(SpanHosting.plan(hot, displays: [A]).isEmpty, "one display left: it plays normally")
    DisplaySetups.sync(&hot, wallpaperPins: &wall, connected: conn3)
    check(SpanHosting.plan(hot, displays: [A, B, C]).count == 3, "all three back: the whole span comes back")

    // A member back under a new UUID: re-keyed by name before solving.
    var renamed = lib
    renamed.displaySetups![0].displays = ["A", "B", "NEW"].sorted()
    let C2 = disp("NEW", 5120, 0, 1920, 1080, mm: .zero, name: "Projector")
    let rk = SpanHosting.plan(renamed, displays: [A, B, C2])
    check(rk["NEW"] != nil && rk.count == 3, "a member back under a new UUID still draws its part")

    // Rearranged in System Settings (B moved below A): re-solved; a hand-tuned group keeps its layout.
    let Bbelow = disp("B", 0, -1440, 2560, 1440, scale: 1.5, mm: mm27, name: "DELL U2720Q")
    let moved = SpanHosting.plan(lib, displays: [A, Bbelow, C])
    check(moved["B"]!.slice != plan["B"]!.slice, "an arrangement change re-solves the parts")
    var tunedLib = lib
    let l0 = plan["A"]!.layout
    tunedLib.displaySetups![0].spans[0] = SpanArrange.moved(tunedLib.displaySetups![0].spans[0], layout: l0, key: "A",
                                                            to: l0.member("A")!.rectMM.origin)
    let kept = SpanHosting.plan(tunedLib, displays: [A, Bbelow, C])
    check(near(kept["B"]!.slice.rect, plan["B"]!.slice.rect, 0.0001), "…but a hand-tuned arrangement stays where it was put")
    // A resolution / "looks like" change: same mm, so the same parts (the renderer gets new pixels).
    let Bscaled = disp("B", 2560, 0, 1920, 1080, scale: 2, mm: mm27, name: "DELL U2720Q")
    check(near(SpanHosting.plan(lib, displays: [A, Bscaled, C])["A"]!.slice.rect, plan["A"]!.slice.rect, 0.01),
          "a \"looks like\" change on one member leaves the picture where it is (physical sizes)")

    // The editor's unsaved group replaces the saved one.
    var edited = lib.displaySetups![0].spans[0]
    edited.fill = .fit
    check(SpanHosting.plan(lib, displays: [A, B, C], editing: edited)["A"]!.layout.fill == .fit,
          "the arrangement editor's unsaved group is what the displays draw")

    // Music: Full Screen's foreground only on the music display; Compact by position.
    let full = MusicPresentation(overlay: .full(MusicSceneOptions()), backdrop: .albumArt(.album))
    let shown = ["A", "B", "C"].filter { if case .full = SpanHosting.presentation(full, key: $0, plans: plan).overlay { return true }; return false }
    check(shown == ["A"], "Full Screen: the foreground on the music display only (main = A): \(shown)")
    check(["B", "C"].allSatisfy { SpanHosting.presentation(full, key: $0, plans: plan).backdrop == .albumArt(.album) },
          "…the Album Art backdrop on every member")
    var musicOnC = lib
    musicOnC.displaySetups![0].spans[0].musicDisplay = "C"
    let pc = SpanHosting.plan(musicOnC, displays: [A, B, C])
    check({ if case .full = SpanHosting.presentation(full, key: "C", plans: pc).overlay { return true }; return false }(),
          "Music On picks the display that carries it")
    func cardOn(_ corner: MusicSpec.Corner) -> [String] {
        let p = MusicPresentation(overlay: .card(corner), backdrop: .none)
        return ["A", "B", "C"].filter { SpanHosting.presentation(p, key: $0, plans: plan).overlay != .hidden }
    }
    check(cardOn(.bottomLeft) == ["A"] && cardOn(.topRight) == ["C"], "Compact corners belong to the span's corner displays")
    check(cardOn(.center) == ["A"], "Compact Center sits on the music display")
    check(SpanHosting.presentation(full, key: "Z", plans: plan) == full, "a display outside the span keeps its own music")

    // #9: the span AND music placed on one display (Settings › Displays › Music) — the hosts'
    // one rule (MusicRole.hostPlan, the saver and the wallpaper alike).
    do {
        var spec = MusicSpec(); spec.setDisplay(.fullScreen)
        var pl = musicOnC
        pl.music = spec
        func plans(_ placement: MusicPlacement?) -> [String: MusicHostPlan] {
            pl.displaySetups![0].music = placement
            let placed = pl.musicDisplayKey(displays: [A, B, C]) != nil
            let others = pl.musicPlacement(connected: ["A", "B", "C"]).others
            var out: [String: MusicHostPlan] = [:]
            for k in ["A", "B", "C"] {
                out[k] = pl.musicRole(display: k, displays: [A, B, C]).hostPlan(
                    own: full, shown: full, placed: placed, others: others, legacyScene: false) { SpanHosting.presentation($0, key: k, plans: pc) }
            }
            return out
        }
        func fg(_ p: [String: MusicHostPlan]) -> [String] {
            ["A", "B", "C"].filter { if case .full = p[$0]!.presentation.overlay { return true }; return false }
        }
        // The span's own music display is C; the desk places music on A.
        let one = plans(MusicPlacement(target: .one("A"), others: .keepPlaying))
        check(fg(one) == ["A"] && one["A"]!.unspanned && one["A"]!.musicSpan == nil && one["A"]!.presentation.backdrop == .albumArt(.album),
              "span + music on A, others keep playing: A's foreground over its OWN backdrop (not a slice of the span; the span's Music On C doesn't move it): \(fg(one))")
        check(one["B"]!.presentation == .none && one["C"]!.presentation == .none && one["B"]!.musicSpan == nil && one["C"]!.musicSpan == nil
              && !one["B"]!.unspanned && !one["C"]!.unspanned,
              "…B and C (in the same span) show no music at all: no backdrop, no slice")
        let all = plans(nil)
        check(fg(all) == ["C"] && all.values.allSatisfy { !$0.unspanned && $0.musicSpan == nil && $0.presentation.backdrop == .albumArt(.album) },
              "music on every display + the span: today's span music (foreground on the span's music display C, the backdrop spans): \(fg(all))")
        let bd = plans(MusicPlacement(target: .one("A"), others: .backdrop))
        check(fg(bd) == ["A"] && bd["A"]!.musicSpan != nil && !bd["A"]!.unspanned && bd["B"]!.musicSpan != nil && bd["C"]!.musicSpan != nil
              && bd["B"]!.presentation.backdrop == .albumArt(.album),
              "…others = backdrop: A's backdrop continues onto B and C as one picture")
        let aw = plans(MusicPlacement(target: .one("A"), others: .artwork))
        check(fg(aw) == ["A"] && aw["A"]!.unspanned && aw["B"]!.presentation.backdrop == .artwork && aw["B"]!.musicSpan?.music == nil,
              "…others = artwork: A keeps its own backdrop, the album art spans B and C")
        let off = plans(MusicPlacement(target: .one("A"), others: .off))
        check(fg(off) == ["A"] && off["A"]!.unspanned && off["B"]!.presentation.backdrop == .black && off["C"]!.presentation.backdrop == .black,
              "…others = off: B and C black while music plays")
    }

    // Alignment lines: cut per display, continuous across the seams (in desk mm).
    let lay = plan["A"]!.layout
    var continuous = true
    var count = 0
    for (a, b, major) in SpanAlignment.canvasLines(lay) where major {
        for m in lay.members {
            for l in SpanAlignment.lines(lay, key: m.key) where l.major {
                let r = m.rectMM
                func mm(_ p: CGPoint) -> CGPoint { CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height) }
                // On this canvas line? (distance of both ends from the line through a, b)
                let d = { (p: CGPoint) -> CGFloat in
                    abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / max(hypot(b.x - a.x, b.y - a.y), 1e-9) }
                if d(mm(l.a)) < 0.01 && d(mm(l.b)) < 0.01 { count += 1 }
            }
        }
    }
    continuous = count >= 4
    check(continuous, "alignment: every display's major lines lie exactly on the canvas's lines (\(count) segments)")
    let diag = lay.members.map { m in SpanAlignment.lines(lay, key: m.key).filter(\.major).count }
    check(diag.allSatisfy { $0 >= 1 }, "every member shows at least one diagonal / centre line: \(diag)")
    check(SpanAlignment.clip(CGPoint(x: -10, y: 5), CGPoint(x: 10, y: 5), to: CGRect(x: 0, y: 0, width: 4, height: 10))
          .map { near($0.0.x, 0) && near($0.1.x, 4) } == true, "clip: a line through a rect is cut at its edges")

    // Snapping: touching edges with the bezel, tops aligned.
    let other = CGRect(x: 0, y: 0, width: 600, height: 340)
    let s = SpanArrange.snap(CGPoint(x: 611, y: 4), size: CGSize(width: 500, height: 280), others: [other], bezelMM: 8, toleranceMM: 6)
    check(s.origin == CGPoint(x: 608, y: 0) && s.x == 608 && s.y == 0, "snap: beside, touching across the bezel, tops aligned: \(s.origin)")
    let s2 = SpanArrange.snap(CGPoint(x: 611, y: 58), size: CGSize(width: 500, height: 280), others: [other], bezelMM: 8, toleranceMM: 6)
    check(s2.origin.y == 60 && s2.y == 340, "snap: bottoms aligned")
    let s3 = SpanArrange.snap(CGPoint(x: 700, y: 140), size: CGSize(width: 500, height: 280), others: [other], bezelMM: 8, toleranceMM: 6)
    check(s3.x == nil && s3.y == nil && s3.origin == CGPoint(x: 700, y: 140), "snap: nothing near, nothing moves")
    let reset = SpanArrange.reset(SpanArrange.moved(lib.displaySetups![0].spans[0], layout: lay, key: "B", to: CGPoint(x: 700, y: 50)))
    check(reset.members.allSatisfy { $0.originMM == nil && $0.sizeMM == nil }, "reset to the macOS arrangement drops hand origins (sizes untouched)")
    let mv = SpanArrange.moved(lib.displaySetups![0].spans[0], layout: lay, key: "B", to: CGPoint(x: 700, y: 50))
    check(mv.members.allSatisfy { $0.sizeMM == nil } && SpanGeometry.solve(mv, displays: [A, B, C])!.member("C")!.estimatedSize,
          "dragging writes origins only: an estimated size stays flagged")

    // The saver's per-display music (#7): its own Off / Compact / Full Screen; a spanned display none.
    var m7 = DefaultPresets.makeLibrary()
    var s7 = DisplaySetup(displays: ["A", "B"], mode: .custom)
    m7.updateOwnSettings("A") { $0.music = .fullScreen }
    m7.displaySetups = [s7]
    check(m7.musicSpec(display: "A", connected: ["A", "B"]).displayMode == .fullScreen
          && m7.musicSpec(display: "B", connected: ["A", "B"]).displayMode == m7.musicSettings.displayMode,
          "the saver: a display's own music, else the shared setting")
    s7.span(["A", "B"])
    m7.displaySetups = [s7]
    check(m7.musicSpec(display: "A", connected: ["A", "B"]).displayMode == m7.musicSettings.displayMode,
          "…a spanned display follows the span's rule (shared settings; one music display)")
}

geometryChecks()
hostingChecks()
// MARK: - Lyrics across a span (Shared/LyricsSpan.swift)

/// The owner's desk: two 32" 4Ks side by side and the laptop under them.
let deskDisplays = [
    disp("L", -2184, 1169, 3008, 1692, scale: 2, mm: CGSize(width: 697, height: 392)),
    disp("R", 824, 1169, 3008, 1692, scale: 2, mm: CGSize(width: 697, height: 392)),
    disp("M", 0, 0, 1800, 1169, scale: 2, mm: CGSize(width: 302, height: 196), main: true)]

func lyricsChecks() {
    let one = CGRect(x: 0, y: 0, width: 600, height: 340)
    check(near(SpanLayout.covered([one, one.offsetBy(dx: 600, dy: 0)]), CGRect(x: 0, y: 0, width: 1200, height: 340), 0.1), "lyrics: two side by side cover both")
    check(near(SpanLayout.covered([one, one.offsetBy(dx: 620, dy: 0)]), CGRect(x: 0, y: 0, width: 1220, height: 340), 0.1), "lyrics: …across a bezel gap")
    check(near(SpanLayout.covered([one, one.offsetBy(dx: 900, dy: 0)]), one, 0.1), "lyrics: …not across half a desk")
    check(near(SpanLayout.covered([one, one.offsetBy(dx: 0, dy: 340)]), CGRect(x: 0, y: 0, width: 600, height: 680), 0.1), "lyrics: stacked")
    check(near(SpanLayout.covered([one, CGRect(x: 600, y: 60, width: 400, height: 225)]), CGRect(x: 0, y: 60, width: 1000, height: 225), 0.1),
          "lyrics: a smaller neighbour: the band they share")

    guard let l = SpanGeometry.solve(group(["L", "R", "M"]), displays: deskDisplays) else { check(false, "lyrics: the desk solves"); return }
    check(l.showsLyrics("L") && l.showsLyrics("R") && !l.showsLyrics("M"), "lyrics: the two monitors carry the words, the laptop under them doesn't")
    let a = l.lyricsCanvas(for: "L"), b = l.lyricsCanvas(for: "R")
    check(l.lyricsCanvas(for: "M") == nil, "lyrics: no part for the laptop")
    if let a, let b {
        check(a.size == b.size && a.safe == b.safe, "lyrics: the same scene worked out on both")
        check(near(a.part.maxX, b.part.minX, 0.5) && near(a.part.union(b.part), CGRect(origin: .zero, size: a.size), 0.5), "lyrics: the parts tile it")
        check(a.safe.width > 2.6 * a.safe.height, "lyrics: wide enough for the styles to spread out")
    } else { check(false, "lyrics: parts for both monitors") }
    let words = MusicPresentation(overlay: .lyrics, backdrop: .black)
    let shown = ["L", "R", "M"].map { SpanGeometry.presentation(words, member: $0, layout: l) }
    check(shown[0] == words && shown[1] == words, "lyrics: drawn on both monitors")
    check({ if case .full = shown[2].overlay { return true }; return false }() && shown[2].backdrop == .black, "lyrics: the laptop shows the song")
    let lock = Dictionary(uniqueKeysWithValues: ["L", "R", "M"].map { ($0, MusicOverlayLayer.Insets(top: 0.28, bottom: 0.25)) })
    if let k = l.lyricsCanvas(for: "L", insets: lock), let a {
        check(k.size == a.size && k.safe.minY > 0.25 * k.size.height && k.safe.maxY < 0.72 * k.size.height, "lyrics: between the lock screen's clock and password")
    }

    // Each display's overlay, side by side, is the one scene.
    guard let a, let b else { return }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var st = MusicState()
    st.title = LyricsDemo.title; st.artist = LyricsDemo.artist; st.trackID = "demo"
    st.isPlaying = false; st.pausedAt = now.timeIntervalSince1970      // held: the song doesn't move on between two displays' drawings
    st.duration = 600; st.updatedAt = now.timeIntervalSince1970; st.lyricsStatus = .word
    func draw(_ c: LyricsCanvas?, _ size: CGSize, _ spec: MusicSpec, mode: MusicOverlayLayer.Mode = .lyrics, at t: Double, pixels k: CGFloat = 1) -> CGContext {
        var s = st; s.position = t; s.positionAt = now.timeIntervalSince1970
        let o = MusicOverlayLayer()
        o.ambientMotion = false; o.contentsScale = k
        o.frame = CGRect(origin: .zero, size: size)
        o.lyricsCanvas = c
        o.update(mode: mode, music: MusicSnapshot(state: s, artwork: LyricsDemo.artwork, lyrics: LyricsDemo.track, revision: 1), settings: spec, now: now, animated: false)
        o.lyricsFrame(now: now)
        let g = CGContext(data: nil, width: Int(size.width * k), height: Int(size.height * k), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: g.width, height: g.height))
        g.scaleBy(x: k, y: k)
        o.render(in: g)
        return g
    }
    let dir = URL(fileURLWithPath: outDir).appendingPathComponent("lyrics", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for style in LyricsStyle.allCases {
        var spec = MusicSpec(), ls = LyricsSpec()
        ls.style = style; spec.setShow(.lyrics); spec.lyrics = ls
        var worst = 0.0, busy = (0, 0)
        for t in [8.2, 17.6] {
            // The same screen size for both: whole points, so the pixels can be compared.
            let w = Int(a.size.width / 2), h = Int(a.size.height)
            let halves = [0, 1].map { i in LyricsCanvas(size: CGSize(width: 2 * w, height: h), safe: a.safe, part: CGRect(x: i * w, y: 0, width: w, height: h)) }
            let whole = draw(LyricsCanvas(size: halves[0].size, safe: a.safe, part: CGRect(origin: .zero, size: halves[0].size)), halves[0].size, spec, at: t)
            for (i, half) in halves.enumerated() {
                let part = draw(half, CGSize(width: w, height: h), spec, at: t)
                if ProcessInfo.processInfo.environment["SPAN_LYRICS_HALVES"] != nil {
                    try? NSBitmapImageRep(cgImage: part.makeImage()!).representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("half-\(style.rawValue)-\(t)-\(i).png"))
                    if i == 0 { try? NSBitmapImageRep(cgImage: whole.makeImage()!).representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("half-\(style.rawValue)-\(t)-whole.png")) }
                }
                let p = part.data!.assumingMemoryBound(to: UInt8.self), q = whole.data!.assumingMemoryBound(to: UInt8.self)
                var sum = 0, lit = 0
                for y in 0..<h { for x in 0..<w * 4 {
                    let u = Int(p[y * part.bytesPerRow + x]), v = Int(q[y * whole.bytesPerRow + i * w * 4 + x])
                    sum += abs(u - v); if u > 100, x % 4 != 3 { lit += 1 }
                } }
                worst = max(worst, Double(sum) / Double(w * h * 3))
                if i == 0 { busy.0 += lit } else { busy.1 += lit }
            }
        }
        check(worst < 0.6, "lyrics \(style.rawValue): two displays' parts make the one picture (mean \(String(format: "%.3f", worst))/255)")
        check(busy.0 > 0 && busy.1 > 0, "lyrics \(style.rawValue): something on both displays")
        // The whole desk, for a person to look at: a fifth of real size, every display as it draws.
        let k: CGFloat = 0.2, box = CGSize(width: 6016 * k, height: (1692 + 1169 * 302 / 1800 / (697 / 3008)) * k)
        let desk = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        desk.setFillColor(CGColor(gray: 0.22, alpha: 1)); desk.fill(CGRect(origin: .zero, size: box))
        for (key, c, shows) in [("L", a, shown[0]), ("R", b, shown[1]), ("M", nil as LyricsCanvas?, shown[2])] {
            let d = deskDisplays.first { $0.key == key }!, r = l.member(key)!.rectMM, f = box.width / l.canvasMM.width
            let g = draw(c, d.frame.size, spec, mode: shows.overlay, at: 17.6, pixels: 0.5)
            desk.draw(g.makeImage()!, in: CGRect(x: r.minX * f, y: box.height - r.maxY * f, width: r.width * f, height: r.height * f).insetBy(dx: 1.5, dy: 1.5))
        }
        try? NSBitmapImageRep(cgImage: desk.makeImage()!).representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(style.rawValue).png"))
    }
}

if onlyGeometry {
    print("\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}

// MARK: - Images

struct Img {
    var w: Int, h: Int
    var px: [UInt8]                       // RGBA
    init(w: Int, h: Int, fill: UInt8 = 0) { self.w = w; self.h = h; px = [UInt8](repeating: fill, count: w * h * 4)
        for i in stride(from: 3, to: px.count, by: 4) { px[i] = 255 } }
    init?(_ cg: CGImage?) {
        guard let cg else { return nil }
        w = cg.width; h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { b in
            guard let ctx = CGContext(data: b.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        guard ok else { return nil }
        px = buf
    }
    func crop(_ x: Int, _ y: Int, _ cw: Int, _ ch: Int) -> Img {
        var o = Img(w: cw, h: ch)
        for j in 0..<ch {
            let sy = y + j
            guard sy >= 0, sy < h else { continue }
            for i in 0..<cw {
                let sx = x + i
                guard sx >= 0, sx < w else { continue }
                for k in 0..<4 { o.px[(j * cw + i) * 4 + k] = px[(sy * w + sx) * 4 + k] }
            }
        }
        return o
    }
    mutating func paste(_ s: Img, _ x: Int, _ y: Int) {
        for j in 0..<s.h {
            let dy = y + j
            guard dy >= 0, dy < h else { continue }
            for i in 0..<s.w {
                let dx = x + i
                guard dx >= 0, dx < w else { continue }
                for k in 0..<4 { px[(dy * w + dx) * 4 + k] = s.px[(j * s.w + i) * 4 + k] }
            }
        }
    }
    func cg() -> CGImage? {
        let data = Data(px) as CFData
        guard let prov = CGDataProvider(data: data) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: prov,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    func write(_ url: URL) {
        guard let c = cg(), let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, c, nil)
        CGImageDestinationFinalize(d)
    }
}

/// Max channel difference, pixels that differ, mean difference — over `a` vs `b` (same size).
struct Diff { var max = 0; var count = 0; var mean = 0.0; var pixels = 0 }
func diff(_ a: Img, _ b: Img) -> Diff {
    var d = Diff()
    var sum = 0
    let n = min(a.w * a.h, b.w * b.h)
    for p in 0..<n {
        var m = 0
        for k in 0..<3 { m = max(m, abs(Int(a.px[p * 4 + k]) - Int(b.px[p * 4 + k]))) }
        if m > 0 { d.count += 1 }
        d.max = max(d.max, m)
        sum += m
    }
    d.pixels = n
    d.mean = n > 0 ? Double(sum) / Double(n) : 0
    return d
}
func amplified(_ a: Img, _ b: Img) -> Img {
    var o = Img(w: a.w, h: a.h)
    for p in 0..<(a.w * a.h) {
        for k in 0..<3 { o.px[p * 4 + k] = UInt8(min(255, abs(Int(a.px[p * 4 + k]) - Int(b.px[p * 4 + k])) * 16)) }
    }
    return o
}
/// full | stitched | diff ×16, stacked vertically, with a 6 px grey rule between.
func sheet(_ name: String, full: Img, stitched: Img, diffImg: Img) -> URL {
    let rule = 6
    var o = Img(w: full.w, h: full.h * 3 + rule * 2, fill: 60)
    o.paste(full, 0, 0)
    o.paste(stitched, 0, full.h + rule)
    o.paste(diffImg, 0, (full.h + rule) * 2)
    let url = sheets.appendingPathComponent(name + ".png")
    o.write(url)
    return url
}

// MARK: - Rendering

let store = SharedStore(role: .app)
guard let device = MTLCreateSystemDefaultDevice() else { print("no GPU"); exit(1) }
let lib = DefaultPresets.makeLibrary()
let allPresets = lib.presets + DefaultPresets.coolPack() + SceneCatalog.musicPresets
func preset(_ name: String) -> Preset? { allPresets.first { $0.name == name } }
let wall = ISO8601DateFormatter().date(from: "2026-06-21T10:30:00-04:00")!
let musicFeed = MusicFeed(baseDir: store.baseDir)
_ = musicFeed.poll()

func makeRenderer() -> MetalRenderer {
    let r = MetalRenderer(pixelFormat: .bgra8Unorm, store: store)!
    r.waitsForScenePipelines = true
    r.clockOverride = wall
    r.location = (37.77, -122.42)
    r.setMusic(musicFeed.snapshot)
    return r
}
let renderer = makeRenderer()
var photoTex: MTLTexture?
if let p = ProcessInfo.processInfo.environment["SPAN_SELFTEST_PHOTO"] {
    photoTex = try? MTKTextureLoader(device: renderer.device).newTexture(URL: URL(fileURLWithPath: p), options: [
        .SRGB: false, .origin: MTKTextureLoader.Origin.topLeft.rawValue,
        .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)])
}
var photoSource = SourceSpec()
photoSource.kind = .image

/// Music placement (Settings › Displays): `slice` goes to the renderer's musicSpan — only the
/// music backdrop spans, the style draws its own picture.
var viaMusicSpan = false

func render(_ p: Preset, _ w: Int, _ h: Int, slice: SpanSlice?, t: Float = 4.2, backdrop: MusicBackdrop = .none) -> Img? {
    if viaMusicSpan { renderer.musicSpan = slice } else { renderer.span = slice }
    defer { renderer.span = nil; renderer.musicSpan = nil }
    let look = !p.isScene
    return Img(renderer.renderThumbnail(preset: p, source: look ? photoSource : SourceSpec(), width: w, height: h, time: t,
                                        sourceTexOverride: look ? photoTex : nil, musicBackdrop: backdrop))
}

/// A display of a render case: its slice of the picture and its pixels.
struct Part { var key: String; var slice: SpanSlice; var w: Int; var h: Int }

var worstSeam = 0
var worstSeamCase = ""
/// Renders the whole picture at `fullW × fullH` (the span path, `whole`), then every part on its
/// own, stitches them at their whole-pixel origins and compares inside each part. Parts whose
/// density differs from the reference's are compared against a reference of their own.
@discardableResult
func compare(_ name: String, _ p: Preset, parts: [Part], fullW: Int, fullH: Int, whole: SpanSlice = .whole,
             backdrop: MusicBackdrop = .none, tolerance: Int = 1, maxShare: Double = 0.0, label: String? = nil) -> Diff? {
    guard let full = render(p, fullW, fullH, slice: whole, backdrop: backdrop) else { check(false, "\(name): no full render"); return nil }
    var stitched = Img(w: fullW, h: fullH, fill: 40)
    var total = Diff()
    var sum = 0.0
    for part in parts {
        guard let img = render(p, part.w, part.h, slice: part.slice, backdrop: backdrop) else { check(false, "\(name): no render of \(part.key)"); return nil }
        let f = MetalRenderer.spanFrame(part.slice, size: CGSize(width: part.w, height: part.h))
        let ox = Int(f.origin.x), oy = Int(f.origin.y)
        if Int(f.extent.x.rounded()) == fullW, Int(f.extent.y.rounded()) == fullH {
            stitched.paste(img, ox, oy)
            let d = diff(img, full.crop(ox, oy, part.w, part.h))
            total.max = max(total.max, d.max); total.count += d.count; total.pixels += d.pixels; sum += d.mean * Double(d.pixels)
        } else {
            // Another density: against the whole picture at its own density.
            let ew = Int(f.extent.x.rounded()), eh = Int(f.extent.y.rounded())
            guard let ref = render(p, ew, eh, slice: whole, backdrop: backdrop) else { continue }
            let d = diff(img, ref.crop(ox, oy, part.w, part.h))
            total.max = max(total.max, d.max); total.count += d.count; total.pixels += d.pixels; sum += d.mean * Double(d.pixels)
            // (shown in the sheet scaled into the reference's pixels)
            let sx = Double(fullW) / Double(ew), sy = Double(fullH) / Double(eh)
            let dw = Int((Double(part.w) * sx).rounded()), dh = Int((Double(part.h) * sy).rounded())
            var scaled = Img(w: dw, h: dh)
            for j in 0..<dh { for i in 0..<dw {
                let si = min(Int(Double(i) / sx), part.w - 1), sj = min(Int(Double(j) / sy), part.h - 1)
                for k in 0..<4 { scaled.px[(j * dw + i) * 4 + k] = img.px[(sj * part.w + si) * 4 + k] }
            } }
            stitched.paste(scaled, Int((Double(ox) * sx).rounded()), Int((Double(oy) * sy).rounded()))
        }
    }
    total.mean = total.pixels > 0 ? sum / Double(total.pixels) : 0
    let share = total.pixels > 0 ? Double(total.count) / Double(total.pixels) : 0
    let url = sheet(name, full: full, stitched: stitched, diffImg: amplified(full, stitched))
    let ok = total.max <= tolerance || share <= maxShare
    check(ok, String(format: "%@: stitched vs whole — max %d, %d of %d px differ (%.4f %%), mean %.4f  %@", label ?? name, total.max, total.count,
                     total.pixels, share * 100, total.mean, url.lastPathComponent))
    if tolerance <= 3, total.max > worstSeam { worstSeam = total.max; worstSeamCase = name }
    return total
}

func sideBySide(_ w: Int, _ h: Int) -> [Part] {
    [Part(key: "A", slice: SpanSlice(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)), w: w, h: h),
     Part(key: "B", slice: SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)), w: w, h: h)]
}
/// Parts from a solved layout (each at its own pixels).
func parts(_ l: SpanLayout) -> [Part] {
    l.members.compactMap { m in
        l.slice(for: m.key).map { Part(key: m.key, slice: $0, w: Int(m.pixels.width), h: Int(m.pixels.height)) }
    }
}

func renderChecks() {
    print("— render: stitched slices vs one render of the whole picture")
    let scenes = ["Aurora", "Liquid Chrome", "Hyperspace", "Flip Clock", "Word Clock", "Golden Hour", "Shallows", "Meadow", "Zen Garden", "Bounce",
                  "Penguin", "Night Sky", "StandBy", "Universe"]
    let looks = ["Soft Focus", "Halftone", "ASCII", "Amber CRT", "Riso Duotone", "Cyanotype", "Film", "Fluted Glass", "VHS", "Data Glitch"]
    let mm = CGSize(width: 320, height: 180)          // 2 px per mm at 640 × 360
    // Two displays side by side, solved (so the solver and the renderer meet).
    let twoL = SpanGeometry.solve(group(["A", "B"]), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 640, 0, 640, 360, mm: mm)])!
    for n in scenes + looks {
        guard let p = preset(n) else { print("SKIP  \(n): not in this build's library"); continue }
        compare("side-\(n.replacingOccurrences(of: " ", with: "-"))", p, parts: parts(twoL), fullW: 1280, fullH: 360,
                tolerance: p.isScene ? 1 : 3, label: "\(p.isScene ? "scene" : "look") \(n), two displays")
    }
    // Across a 20 mm bezel (40 px at 2 px/mm): the gap isn't drawn.
    let bez = SpanGeometry.solve(group(["A", "B"], bezel: 20), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 640, 0, 640, 360, mm: mm)])!
    for n in ["Aurora", "Hyperspace", "Soft Focus", "Halftone"] {
        guard let p = preset(n) else { continue }
        compare("bezel-\(n.replacingOccurrences(of: " ", with: "-"))", p, parts: parts(bez), fullW: 1320, fullH: 360,
                tolerance: p.isScene ? 1 : 3, label: "\(n) across a 20 mm bezel")
    }
    // Mixed densities: a 2x-density display next to a 1x one of the same physical size.
    let mixed = SpanGeometry.solve(group(["A", "B"]), displays: [disp("A", 0, 0, 320, 180, scale: 2, mm: mm, main: true), disp("B", 320, 0, 320, 180, mm: mm)])!
    for n in ["Aurora", "Flip Clock", "Soft Focus", "ASCII"] {
        guard let p = preset(n) else { continue }
        compare("mixed-\(n.replacingOccurrences(of: " ", with: "-"))", p, parts: parts(mixed), fullW: 1280, fullH: 360,
                tolerance: p.isScene ? 1 : 3, label: "\(n), 2x next to 1x (each against the whole picture at its own density)")
    }
    // An L of three (the corner under B isn't drawn).
    let ell = SpanGeometry.solve(group(["A", "B", "C"]), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 640, 0, 640, 360, mm: mm),
                                                                    disp("C", 0, -360, 640, 360, mm: mm)])!
    for n in ["Aurora", "Halftone"] {
        guard let p = preset(n) else { continue }
        compare("L-\(n.replacingOccurrences(of: " ", with: "-"))", p, parts: parts(ell), fullW: 1280, fullH: 720,
                tolerance: p.isScene ? 1 : 3, label: "\(n), an L of three")
    }
    // Fit: a 16:9 picture centred on two 16:9 displays (letterbox outside it).
    let fit = SpanGeometry.solve(group(["A", "B"], fill: .fit), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 640, 0, 640, 360, mm: mm)])!
    if let p = preset("Aurora"), let a = fit.slice(for: "A"), let b = fit.slice(for: "B") {
        // The picture is 320 × 180 mm = 640 × 360 px, centred: A shows its left half on its right.
        compare("fit-Aurora", p, parts: [Part(key: "A", slice: a, w: 640, h: 360), Part(key: "B", slice: b, w: 640, h: 360)],
                fullW: 640, fullH: 360, label: "Aurora, fit (16:9 picture centred)")
        if let ia = render(p, 640, 360, slice: a) {
            let left = ia.crop(0, 0, 320, 360)
            check(left.px.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 }, "fit: the letterbox outside the picture is black")
        }
    }
    // Stretch: the style is told 16:9 on a 32:9 canvas.
    if let p = preset("Aurora") {
        let st = SpanGeometry.solve(group(["A", "B"], fill: .stretch), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 640, 0, 640, 360, mm: mm)])!
        var whole = SpanSlice.whole
        whole.stretchAspect = 16.0 / 9
        compare("stretch-Aurora", p, parts: parts(st), fullW: 1280, fullH: 360, whole: whole, label: "Aurora, stretch (told 16:9)")
    }
    // Error diffusion spans approximately (each display diffuses its own part).
    if let p = preset("Floyd–Steinberg") {
        let d = compare("approx-Floyd-Steinberg", p, parts: parts(twoL), fullW: 1280, fullH: 360, tolerance: 255, label: "Floyd–Steinberg (approximate by design)")
        print(String(format: "      error diffusion: %.2f %% of pixels differ (MetalRenderer.spanSupport says .approximate)", 100 * Double(d?.count ?? 0) / Double(max(d?.pixels ?? 1, 1))))
    }

    print("— render: Full Screen music on a span (music display = A, the left)")
    let musicSpan = SpanGeometry.solve(group(["A", "B"]), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 640, 0, 640, 360, mm: mm)])!
    var musicWhole = SpanSlice.whole
    musicWhole.music = musicSpan.member("A")!.slice
    check(musicSpan.showsMusicForeground("A") && !musicSpan.showsMusicForeground("B"), "the foreground (artwork, title, bar) is on the music display only")
    for n in ["Now Playing", "Now Playing — Cover", "Now Playing — Stage"] {
        guard let p = preset(n) else { continue }
        compare("music-\(n.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "—", with: ""))", p, parts: parts(musicSpan),
                fullW: 1280, fullH: 360, whole: musicWhole, label: "\(n) across the span")
        if let full = render(p, 1280, 360, slice: musicWhole) {
            // The falloff: strongest on the music display, continuous across the seam.
            func colMean(_ x: Int) -> Double {
                var s = 0.0
                for y in 0..<full.h { for k in 0..<3 { s += Double(full.px[(y * full.w + x) * 4 + k]) } }
                return s / Double(full.h * 3)
            }
            let a = (100..<540).map(colMean).reduce(0, +) / 440, b = (900..<1180).map(colMean).reduce(0, +) / 280
            // Cover: the cover fills the music display as it does on its own and ends at its edge
            // (#9) — the living art beyond starts at the bezel, so only B's side is a gradient.
            let cover = n.contains("Cover")
            let seamStep = abs(colMean(639) - colMean(640))
            var typical = 0.0
            for x in (cover ? 640 : 600)..<680 where x != 639 { typical = max(typical, abs(colMean(x) - colMean(x + 1))) }
            check(a > b * 1.2 && (cover ? typical <= 2 : seamStep <= max(typical, 0.5) * 1.5),
                  String(format: "%@: falloff — mean %.1f on the music display vs %.1f far across B; %@ %.2f, the gradient's own %.2f",
                         n, a, b, cover ? "the cover ends at its display's edge — step" : "the seam step", seamStep, typical))
        }
    }
    if let p = preset("Aurora") {
        compare("music-albumart-cover-Aurora", p, parts: parts(musicSpan), fullW: 1280, fullH: 360, whole: musicWhole, backdrop: .albumArt(.cover),
                label: "Album Art backdrop (Cover) over Aurora")
        // The veil blurs each display's own frame: near the seam its blur can't see the other side.
        let d = compare("music-veil-Aurora", p, parts: parts(musicSpan), fullW: 1280, fullH: 360, whole: musicWhole, backdrop: .veil,
                        tolerance: 8, label: "veil backdrop over Aurora (blur per display: approximate at the seam)")
        if let d { print(String(format: "      veil: max %d, mean %.3f", d.max, d.mean)) }
    }

    print("— render: music placement — the backdrop / the album art as each display's part (musicSpan)")
    do {
        // Three displays in a row, music on A (Library.musicLayout's implicit group); the style
        // (Aurora) is NOT spanned: behind the music only the backdrop's picture continues.
        let three = SpanGeometry.solve(group(["A", "B", "C"]), displays: [disp("A", 0, 0, 640, 360, mm: mm, main: true),
                                                                          disp("B", 640, 0, 640, 360, mm: mm), disp("C", 1280, 0, 640, 360, mm: mm)])!
        var whole3 = SpanSlice.whole
        whole3.music = three.member("A")!.slice
        viaMusicSpan = true
        if let p = preset("Aurora") {
            for layout in [MusicLayoutKind.album, .cover] {
                compare("placement-backdrop-\(layout)", p, parts: parts(three), fullW: 1920, fullH: 360, whole: whole3,
                        backdrop: .albumArt(layout), label: "placement backdrop (\(layout)) on three displays")
            }
            // The artwork: the picture at full strength everywhere (no music display in the slice).
            let artParts = parts(three).map { pt -> Part in var q = pt; q.slice.music = nil; return q }
            compare("placement-artwork", p, parts: artParts, fullW: 1920, fullH: 360, whole: .whole, backdrop: .artwork,
                    label: "placement artwork (the album art, blurred) on three displays")
            // The backdrop fills the desk: the far display is lit like the near one (no falloff).
            if let full = render(p, 1920, 360, slice: whole3, backdrop: .albumArt(.album)) {
                func mean(_ x0: Int, _ x1: Int) -> Double {
                    var t = 0.0
                    for y in 0..<full.h { for x in x0..<x1 { for k in 0..<3 { t += Double(full.px[(y * full.w + x) * 4 + k]) } } }
                    return t / Double(full.h * (x1 - x0) * 3)
                }
                let a = mean(0, 640), c = mean(1280, 1920)
                check(c > a * 0.35, String(format: "placement backdrop fills the desk: mean %.1f on the music display, %.1f on the far one", a, c))
            }
            // Black: the frame is black.
            if let b = render(p, 320, 180, slice: nil, backdrop: .black) {
                check(b.px.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 }, "MusicBackdrop.black renders black")
            }
            // The style keeps its own picture under a music span: no backdrop = exactly the plain render.
            if let a = render(p, 640, 360, slice: three.slice(for: "B")), let b = render(p, 640, 360, slice: nil) {
                let d = diff(a, b)
                check(d.max == 0, "musicSpan leaves the style alone (max diff \(d.max))")
            }
        }
        viaMusicSpan = false
    }

    mixedDeskMusic()
    fitVeilMusic()

    print("— render: the single-display path vs the span path's whole picture (rounding only)")
    for n in ["Aurora", "Halftone", "Flip Clock"] {
        guard let p = preset(n), let a = render(p, 1280, 360, slice: nil), let b = render(p, 1280, 360, slice: .whole) else { continue }
        let d = diff(a, b)
        check(d.mean < 0.5, String(format: "%@: plain vs span-whole — max %d, mean %.4f (interpolated uv vs uv from the pixel position)", n, d.max, d.mean))
    }
}

// MARK: - (b2) Full Screen music on a desk of mixed displays (#9)

/// The owner's desk (#9): a 16" built-in (1800 × 1169 pt @2x), a 32" 6K (3008 × 1692 @2x, main)
/// and a 27" at 1920 × 1080 @2x — three sizes, three densities, offset heights. Music's backdrop
/// must be one continuous picture across them, the music display's Cover must be the cover filling
/// that display (never a box sized by its pixel count), and a span group's fit / stretch (the
/// style's choice) must not letterbox or smear music's backdrop.
func mixedDeskMusic() {
    print("— render: Full Screen music on a desk of mixed sizes and scales (#9)")
    let desk = [
        disp("BUILTIN", -1800, 0, 1800, 1169, scale: 2, mm: CGSize(width: 346, height: 224)),
        disp("DELL", 0, 0, 3008, 1692, scale: 2, mm: CGSize(width: 697, height: 392), main: true),
        disp("FHD", 3008, 300, 1920, 1080, scale: 2, mm: CGSize(width: 597, height: 336)),
    ]
    let keys = desk.map(\.key)
    guard let fillL = SpanGeometry.solve(group(keys), displays: desk), let p = preset("Aurora") else {
        check(false, "mixed desk: no layout"); return
    }
    check(fillL.musicKey == "DELL", "mixed desk: music on the main display (the 6K)")
    /// Each display at a quarter of its pixels: 900 × 584, 1504 × 846, 960 × 540 (2.6 / 2.2 / 1.6 px per mm).
    func size(_ k: String) -> (Int, Int) {
        let d = desk.first { $0.key == k }!
        return (Int(d.pixels.width / 4), Int(d.pixels.height / 4))
    }
    var imgs: [String: Img] = [:]
    for k in keys {
        let (w, h) = size(k)
        imgs[k] = render(p, w, h, slice: fillL.slice(for: k), backdrop: .albumArt(.album))
    }
    // One picture: neighbouring displays agree along their shared edge (rows matched by desk mm).
    func seamCheck(_ a: String, _ b: String) {
        guard let ia = imgs[a], let ib = imgs[b], let ma = fillL.member(a), let mb = fillL.member(b) else { check(false, "seam \(a)|\(b): no render"); return }
        let y0 = max(ma.rectMM.minY, mb.rectMM.minY) + 4, y1 = min(ma.rectMM.maxY, mb.rectMM.maxY) - 4
        var across = 0.0, inner = 0.0, n = 0.0
        func px(_ im: Img, _ x: Int, _ yMM: CGFloat, _ r: CGRect) -> [Double] {
            let y = min(max(Int(((yMM - r.minY) / r.height * CGFloat(im.h)).rounded(.down)), 0), im.h - 1)
            return (0..<3).map { Double(im.px[(y * im.w + x) * 4 + $0]) }
        }
        var y = y0
        while y < y1 {
            let la = px(ia, ia.w - 1, y, ma.rectMM), la2 = px(ia, ia.w - 2, y, ma.rectMM)
            let fb = px(ib, 0, y, mb.rectMM), fb2 = px(ib, 1, y, mb.rectMM)
            for c in 0..<3 { across += abs(la[c] - fb[c]); inner += max(abs(la[c] - la2[c]), abs(fb[c] - fb2[c])) }
            n += 3; y += 1
        }
        across /= max(n, 1); inner /= max(n, 1)
        check(across <= max(inner * 3, 2.0), String(format: "mixed desk seam %@|%@ (%.1f / %.1f px per mm): %.2f levels across vs %.2f within",
                                                    a, b, Double(ia.w) / Double(ma.rectMM.width), Double(ib.w) / Double(mb.rectMM.width), across, inner))
    }
    seamCheck("BUILTIN", "DELL")
    seamCheck("DELL", "FHD")
    // A contact sheet of the desk, each display at 1 px per mm.
    var deskImg = Img(w: Int(fillL.canvasMM.width), h: Int(fillL.canvasMM.height), fill: 50)
    for k in keys {
        guard let im = imgs[k], let m = fillL.member(k) else { continue }
        let dw = Int(m.rectMM.width), dh = Int(m.rectMM.height)
        var s = Img(w: dw, h: dh)
        for j in 0..<dh { for i in 0..<dw {
            let si = min(i * im.w / dw, im.w - 1), sj = min(j * im.h / dh, im.h - 1)
            for c in 0..<4 { s.px[(j * dw + i) * 4 + c] = im.px[(sj * im.w + si) * 4 + c] }
        } }
        deskImg.paste(s, Int(m.rectMM.minX), Int(m.rectMM.minY))
    }
    deskImg.write(sheets.appendingPathComponent("mixed-desk-album.png"))

    // The music display's Cover: the cover filling the display, exactly as on its own — at any
    // pixel count (half the 6K's pixels used to box it to 80 % of the display; all of them, 40 %).
    for (w, h) in [(1504, 846), (3008, 1692)] {
        guard let spanned = render(p, w, h, slice: fillL.slice(for: "DELL"), backdrop: .albumArt(.cover)),
              let own = render(p, w, h, slice: nil, backdrop: .albumArt(.cover)) else { check(false, "cover: no render"); continue }
        let inner = diff(spanned.crop(w / 4, h / 4, w / 2, h / 2), own.crop(w / 4, h / 4, w / 2, h / 2))
        if w == 3008 { _ = sheet("mixed-desk-cover-6k", full: own, stitched: spanned, diffImg: amplified(own, spanned)) }
        check(inner.mean < 3, String(format: "Cover on the span's music display at %d × %d = the Cover on its own (middle: mean %.2f, max %d)",
                                     w, h, inner.mean, inner.max))
    }

    // The group's fill is the style's: music's backdrop covers the desk the same way whatever it is.
    for fill in [SpanGroup.Fill.fit, .stretch] {
        guard let l = SpanGeometry.solve(group(keys, fill: fill), displays: desk) else { continue }
        var worst = 0
        for k in keys {
            let (w, h) = size(k)
            guard let a = render(p, w / 2, h / 2, slice: l.slice(for: k), backdrop: .albumArt(.album)),
                  let b = render(p, w / 2, h / 2, slice: fillL.slice(for: k), backdrop: .albumArt(.album)) else { continue }
            worst = max(worst, diff(a, b).max)
        }
        check(worst <= 1, "a .\(fill.rawValue) span: music's backdrop is the whole desk's, as with .fill (max diff \(worst)) — not letterboxed or stretched")
    }
}

// MARK: - (b3) The veil spans with music's picture, not the style's (#9)

/// A .fit group's style is letterboxed into a 16:9 picture; Full Screen music's backdrop covers
/// the desk edge to edge (SpanSlice.musicBackdrop). The veil's vignette and falloff must be drawn
/// in that same picture — the art chain's — not the style's letterboxed one. Two displays stacked
/// (a width-limited fit: the picture is half the desk's height, so its vignette would be twice as
/// tight) over a flat grey photo: inside the picture the .fit veil must match the .fill one, and
/// the falloff from the music display must be continuous across the seam.
func fitVeilMusic() {
    print("— render: Full Screen music's veil on a .fit span — music's picture, not the letterboxed style's")
    let mm = CGSize(width: 320, height: 180)          // 2 px per mm at 640 × 360
    let desk = [disp("A", 0, 0, 640, 360, mm: mm, main: true), disp("B", 0, 360, 640, 360, mm: mm)]
    guard let fitL = SpanGeometry.solve(group(["A", "B"], fill: .fit), displays: desk),
          let fillL = SpanGeometry.solve(group(["A", "B"]), displays: desk) else { check(false, "fit veil: no layout"); return }
    // A flat mid-grey photo: what the veil does is all that varies.
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 64, height: 64, mipmapped: false)
    d.usage = .shaderRead
    guard let grey = renderer.device.makeTexture(descriptor: d) else { check(false, "fit veil: no texture"); return }
    let bytes = [UInt8](repeating: 150, count: 64 * 64 * 4)
    grey.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: bytes, bytesPerRow: 64 * 4)
    let plain = Preset(name: "Plain photo")
    func veil(_ l: SpanLayout, _ k: String) -> Img? {
        renderer.span = l.slice(for: k)
        defer { renderer.span = nil }
        return Img(renderer.renderThumbnail(preset: plain, source: photoSource, width: 640, height: 360, time: 4.2,
                                            sourceTexOverride: grey, musicBackdrop: .veil))
    }
    // Each display's top on the desk, in pixels (music's picture: the canvas share).
    func top(_ l: SpanLayout, _ k: String) -> Int {
        Int(MetalRenderer.spanFrame(l.slice(for: k)!.musicBackdrop, size: CGSize(width: 640, height: 360)).origin.y)
    }
    var desk2 = Img(w: 640, h: 720), worst = 0
    var sum = 0.0, n = 0.0
    let musicOnTop = top(fitL, "A") == 0
    for k in ["A", "B"] {
        guard let f = veil(fitL, k), let g = veil(fillL, k) else { check(false, "fit veil: no render of \(k)"); return }
        let y0 = top(fitL, k)
        desk2.paste(f, 0, y0)
        // The picture is desk rows 180…540 (16:9 across the full width); its blur reaches in from
        // the letterbox, so compare well inside it: desk rows 300…420, every column.
        for y in max(300 - y0, 0)..<min(420 - y0, 360) where y >= 0 {
            for x in 0..<640 { for c in 0..<3 {
                let i = (y * 640 + x) * 4 + c
                let dv = abs(Int(f.px[i]) - Int(g.px[i]))
                worst = max(worst, dv); sum += Double(dv); n += 1
            } }
        }
    }
    check(worst <= 3, String(format: "a .fit span's veil inside the picture = the .fill one's (music's picture): max %d, mean %.3f", worst, sum / max(n, 1)))
    // The falloff from the music display (A) runs on across the seam (desk row 360).
    func rowMean(_ y: Int) -> Double {
        var t = 0.0
        for x in 0..<640 { for c in 0..<3 { t += Double(desk2.px[(y * 640 + x) * 4 + c]) } }
        return t / (640 * 3)
    }
    let step = abs(rowMean(359) - rowMean(360))
    var typical = 0.0
    for y in 330..<390 where y != 359 { typical = max(typical, abs(rowMean(y) - rowMean(y + 1))) }
    let upper = (300..<340).map(rowMean).reduce(0, +) / 40, lower = (380..<420).map(rowMean).reduce(0, +) / 40
    let (near, far) = musicOnTop ? (upper, lower) : (lower, upper)
    check(near > far && step <= max(typical * 3, 2.0),
          String(format: "…its falloff from the music display is continuous across the seam: step %.2f vs %.2f within; mean %.1f near vs %.1f far",
                 step, typical, near, far))
}

// MARK: - (c) Same time across renderers

func timeChecks() {
    print("— time: separate renderers on the wall clock agree at the seam")
    let epoch = 1_782_000_123.25                       // any wall-clock moment
    for n in ["Aurora", "Hyperspace", "Liquid Chrome", "Golden Hour", "Meadow"] {
        guard let p = preset(n) else { continue }
        func frame(_ slice: SpanSlice, _ w: Int, _ h: Int, at e: Double) -> Img? {
            let r = makeRenderer()
            r.timeBase = .wallClock
            r.timeBaseEpochOverride = e
            r.apply(p, source: SourceSpec())
            r.span = slice
            return Img(r.renderFrame(width: w, height: h, settled: true))
        }
        guard let whole = frame(.whole, 1280, 360, at: epoch),
              let a = frame(SpanSlice(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)), 640, 360, at: epoch),
              let b = frame(SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)), 640, 360, at: epoch),
              let late = frame(SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)), 640, 360, at: epoch + 1.0 / 30) else {
            check(false, "\(n): live frames failed"); continue
        }
        var st = Img(w: 1280, h: 360)
        st.paste(a, 0, 0); st.paste(b, 640, 0)
        let d = diff(st, whole)
        let url = sheet("time-\(n.replacingOccurrences(of: " ", with: "-"))", full: whole, stitched: st, diffImg: amplified(whole, st))
        check(d.max <= 1, String(format: "%@: three renderers, one wall clock — stitched vs whole max %d (%d px)  %@", n, d.max, d.count, url.lastPathComponent))
        if d.max > worstSeam { worstSeam = d.max; worstSeamCase = "time-" + n }
        // A frame apart (a display drawing on its own clock) is visibly not the same picture.
        let dl = diff(late, whole.crop(640, 0, 640, 360))
        check(dl.count > 0, String(format: "%@: a renderer 1/30 s off disagrees (%d px differ) — the check can fail", n, dl.count))
    }
}

// MARK: - (d) GPU cost

func costChecks() {
    print("— GPU cost: a slice vs a plain render of the same pixels (2560 × 1440; GPU ms, median of 60 live frames interleaved)")
    for n in ["Aurora", "Golden Hour", "Meadow", "Soft Focus", "Halftone", "ASCII", "Data Glitch"] {
        guard let p = preset(n) else { continue }
        let configs: [(String, SpanSlice?)] = [("plain", nil), ("whole", .whole),
                                               ("half", SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))),
                                               ("third", SpanSlice(rect: CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)))]
        let rs: [MetalRenderer] = configs.map { c in
            let r = makeRenderer()
            r.apply(p, source: p.isScene ? SourceSpec() : lib.source)
            r.span = c.1
            for _ in 0..<4 { _ = r.renderFrame(width: 2560, height: 1440) }
            r.measuresGPUTime = true
            return r
        }
        Thread.sleep(forTimeInterval: 0.3)
        var ms = [[Double]](repeating: [], count: configs.count)
        for _ in 0..<15 {
            for (k, r) in rs.enumerated() {
                for _ in 0..<4 {
                    _ = r.takeGPUSeconds()
                    _ = r.renderFrame(width: 2560, height: 1440)
                    Thread.sleep(forTimeInterval: 0.004)
                    ms[k].append(r.takeGPUSeconds() * 1000)
                }
            }
        }
        let med = ms.map { a -> Double in let s = a.sorted(); return s[s.count / 2] }
        let ratio = max(med[2], med[3]) / max(med[0], 1e-6)
        check(ratio < 1.25, String(format: "%@: plain %.2f · span path over the whole picture %.2f · right half of a 5120 span %.2f · middle third of a 7680 span %.2f (worst ×%.2f)",
                                   n, med[0], med[1], med[2], med[3], ratio))
    }
}

let only = ProcessInfo.processInfo.environment["SPAN_SELFTEST_ONLY"]
if only == nil || only == "lyrics" { lyricsChecks() }
if only == nil || only == "render" { renderChecks() }
if only == "veil" { fitVeilMusic() }
if only == nil || only == "time" { timeChecks() }
if only == nil || only == "cost" { costChecks() }
print("contact sheets: \(sheets.path)")
print("worst seam error (exact cases): \(worstSeam) (\(worstSeamCase))")
print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
