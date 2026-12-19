//  SpanGeometry.swift — where each display's part of a spanned picture is (#5).
//
//  A span group (DisplaySetup.swift: SpanGroup) plays one style across several displays as one
//  continuous picture, sized by each panel's PHYSICAL size: two 27" monitors, one 4K and one
//  1080p, show the picture at the same size on both. This file is the pure solver: it takes plain
//  values (what NSScreen + CGDisplayScreenSize say about each display — `SpanDisplay`, with a
//  convenience reader for the live screens at the bottom) and the group's hand tuning, and returns
//  the desk canvas in millimetres plus, for each member, its slice of the picture as a normalized
//  rect — what MetalRenderer.span (SpanSlice) draws. No AppKit state in the solver itself; the
//  saver (one sandboxed instance per display) and the app run the same code on the same inputs
//  and so agree on every slice.
//
//  The geometry, in order:
//   1. Each display's physical size (`physicalSize`): EDID mm (CGDisplayScreenSize), turned to
//      match the panel's orientation (a rotated display may report its landscape size); missing
//      or implausible (0, a dummy plug's 160×90, an aspect that disagrees with the pixels, a
//      density no panel has) → estimated from its points at a typical ~110 points per inch, and
//      flagged `estimated` so the UI can ask the user to correct it. A member's sizeMM wins.
//   2. Default placement (`place`): the macOS arrangement (points) re-laid in millimetres.
//      Points aren't millimetres (each display has its own mm per point — "looks like" modes,
//      Retina next to 1x), so the arrangement is read as a graph of neighbours: each display is
//      put beside (or above / below) its closest already-placed neighbour, its edge against the
//      neighbour's edge plus the group's bezel gap (the picture continues behind the frames),
//      and its offset along that edge kept: top-, bottom- or centre-aligned in macOS stays
//      aligned in mm; anything else keeps the middle of the shared edge where it was. Gaps and
//      overlaps in the arrangement collapse to touching + bezel; non-row layouts (stacked, L,
//      2×2) follow from the graph. Members with originMM are fixed first (hand tuning wins) and
//      the others are placed around them.
//   3. The canvas: the bounding box of every panel, origin at its top-left (y down, mm).
//   4. The picture (`fill`): .fill = the canvas itself (a style draws to the canvas's own
//      aspect — a photo covers it, a scene frames itself); .fit = the design aspect's largest
//      rect centred in the canvas, black outside; .stretch = the canvas, but the style is told
//      the design aspect (it is drawn at that aspect and stretched).
//   5. Each member's slice: its panel's rect as a share of the picture (0…1; beyond it in .fit's
//      letterbox), and its pixel size — the renderer works the picture's resolution out from
//      the drawable it is given (`SpanSlice`), so a display drawn at a lower render scale still
//      shows exactly its part.
//  The notch: NSScreen.frame (not visibleFrame) is the panel's whole active area, notch rows
//  included, so a notched built-in display aligns by its real edges; nothing here reads the
//  safe-area insets.

import CoreGraphics
import Foundation

/// One connected display as the solver sees it: plain values, from NSScreen and CoreGraphics
/// (`SpanDisplay.current()`), or made up by a test.
struct SpanDisplay: Equatable {
    /// DisplayIdentity.key.
    var key: String
    /// NSScreen.frame: the display's place in the macOS arrangement, global points, Cocoa
    /// coordinates (origin at the main display's bottom-left, y UP). The whole panel — never the
    /// visibleFrame (menu bar, notch, Dock don't move the picture).
    var frame: CGRect
    /// The pixels the host renders this display at (frame × backingScaleFactor, before any
    /// render-quality scale).
    var pixels: CGSize
    /// NSScreen.backingScaleFactor.
    var scale: Double = 1
    /// CGDisplayScreenSize, millimetres. Zero or nonsense is fine: it's estimated then.
    var physicalMM: CGSize = .zero
    /// CGDisplayRotation: 0, 90, 180, 270.
    var rotation: Int = 0
    /// The main display (the menu bar's): the span's music display by default.
    var isMain: Bool = false
    /// When this display mirrors another (CGDisplayMirrorsDisplay), that display's key: a mirror
    /// set counts as one display and can't be part of a span on its own.
    var mirrorOf: String?
    /// NSScreen.localizedName (for matching a display that came back with a new key).
    var name: String?
}

/// Where a span group's displays are, on the desk and in the picture. The output of
/// `SpanGeometry.solve`.
struct SpanLayout: Equatable {
    struct Member: Equatable {
        var key: String
        /// The panel's active area on the desk canvas, mm, origin at the canvas's top-left, y down.
        var rectMM: CGRect
        /// Its part of the picture: x, y from the picture's top-left, w, h — shares of the picture
        /// (0…1; outside it only in .fit, where that part is black).
        var slice: CGRect
        /// The pixels it renders at (SpanDisplay.pixels).
        var pixels: CGSize
        /// Pixels per mm, each axis.
        var density: CGSize
        /// The physical size was estimated (EDID size missing or implausible, no hand size).
        var estimatedSize: Bool
        /// Placed by hand (SpanMember.originMM) rather than from the macOS arrangement.
        var tunedOrigin: Bool
        /// Rotation, degrees.
        var rotation: Int

        /// The picture's resolution at this display's density (pixels).
        var pictureResolution: CGSize {
            CGSize(width: pixels.width / max(slice.width, 1e-9), height: pixels.height / max(slice.height, 1e-9))
        }
    }

    /// The members drawn, in the group's order (connected, not mirrors).
    var members: [Member]
    /// The desk canvas (bounding box of the panels), mm.
    var canvasMM: CGSize
    /// The picture in canvas mm (= the canvas for .fill and .stretch).
    var pictureMM: CGRect
    /// The aspect the style is drawn at: the canvas's (.fill), the design aspect (.fit, .stretch).
    var pictureAspect: Double
    var fill: SpanGroup.Fill
    /// Group members that aren't connected (the span plays across the rest).
    var missing: [String]
    /// Group members left out because they mirror another display.
    var mirrored: [String]
    /// The display that carries Full Screen / Compact music's foreground (SpanGeometry.musicKey).
    var musicKey: String?

    /// canvas width / height.
    var canvasAspect: Double { Double(canvasMM.width / max(canvasMM.height, 1e-9)) }

    func member(_ key: String) -> Member? { members.first { $0.key == key } }

    /// What MetalRenderer.span needs to draw `key`'s part (nil: not a member).
    func slice(for key: String) -> SpanSlice? {
        guard let m = member(key) else { return nil }
        var music: CGRect?
        if let mk = musicKey, let mm = member(mk) { music = mm.slice }
        var out = SpanSlice(rect: m.slice, stretchAspect: fill == .stretch ? pictureAspect : nil,
                            letterbox: fill == .fit, music: music)
        if fill != .fill {
            // Music's backdrop always covers the whole desk (#9): the same display as a share of
            // the canvas, whatever the group's fill does to the style.
            func share(_ r: CGRect) -> CGRect {
                CGRect(x: r.minX / max(canvasMM.width, 1e-9), y: r.minY / max(canvasMM.height, 1e-9),
                       width: r.width / max(canvasMM.width, 1e-9), height: r.height / max(canvasMM.height, 1e-9))
            }
            var c = SpanSlice(rect: share(m.rectMM))
            if let mk = musicKey, let mm = member(mk) { c.music = share(mm.rectMM) }
            out.canvasSlice = c.rect
            out.canvasMusic = c.music
        }
        return out
    }

    /// Whether `key` draws the music foreground (artwork, title, bar): the music display only.
    func showsMusicForeground(_ key: String) -> Bool { key == musicKey }
}

/// One display's part of a spanned picture, for the renderer (MetalRenderer.span).
struct SpanSlice: Equatable {
    /// Its part of the picture (SpanLayout.Member.slice): x, y from the top-left, w, h, shares.
    var rect: CGRect
    /// .stretch: the aspect the style is told (nil: the picture's own, from the drawable).
    var stretchAspect: Double?
    /// .fit: black outside the picture.
    var letterbox: Bool = false
    /// The span's music display, as a share of the picture: Full Screen music's backdrop is
    /// strongest there and fades across the others; its Cover sits there. nil: no falloff.
    var music: CGRect?
    /// .fit / .stretch: this display (and the music display) as a share of the whole CANVAS —
    /// what music's backdrop (living art, the album art) draws in: it always covers the desk
    /// edge to edge at the desk's own aspect, never letterboxed or stretched with the style (#9).
    /// nil = `rect` / `music` already are (.fill).
    var canvasSlice: CGRect?
    var canvasMusic: CGRect?
    /// The whole picture as one display (a test's reference render; a span of one).
    static let whole = SpanSlice(rect: CGRect(x: 0, y: 0, width: 1, height: 1))

    /// The slice music's backdrop draws: the canvas share, no stretch, no letterbox.
    var musicBackdrop: SpanSlice {
        SpanSlice(rect: canvasSlice ?? rect, music: canvasSlice != nil ? canvasMusic : music)
    }
}

enum SpanGeometry {
    /// The aspect a style is designed for, when the group's fill is .fit or .stretch.
    static let designAspect: Double = 16.0 / 9.0
    /// Points per inch assumed when a display's physical size is unknown: macOS's UI density on
    /// typical external displays (a 27" 4K "looks like 2560 × 1440" is ~109).
    static let typicalPointsPerInch: Double = 110
    /// Two edges within this many points are aligned (the arrangement snaps, but not exactly).
    static let alignTolerancePt: CGFloat = 2

    // MARK: Physical size

    /// A display's active area in mm, turned to its orientation, and whether it was estimated.
    /// `hand`: the member's sizeMM (wins when it is sane).
    static func physicalSize(_ d: SpanDisplay, hand: CGSize? = nil) -> (size: CGSize, estimated: Bool) {
        if let h = hand, h.width >= 20, h.height >= 20, h.width <= 20_000, h.height <= 20_000 {
            return (oriented(h, like: d.frame.size), false)
        }
        let mm = oriented(d.physicalMM, like: d.frame.size)
        if plausible(mm, points: d.frame.size) { return (mm, false) }
        let k = 25.4 / typicalPointsPerInch
        return (CGSize(width: d.frame.width * k, height: d.frame.height * k), true)
    }

    /// `mm` turned (w ↔ h) when its orientation disagrees with the panel's (a rotated display's
    /// EDID size is its landscape size). Squares are left alone.
    static func oriented(_ mm: CGSize, like pts: CGSize) -> CGSize {
        let portraitPts = pts.height > pts.width * 1.02
        let landscapePts = pts.width > pts.height * 1.02
        if portraitPts && mm.width > mm.height * 1.02 { return CGSize(width: mm.height, height: mm.width) }
        if landscapePts && mm.height > mm.width * 1.02 { return CGSize(width: mm.height, height: mm.width) }
        return mm
    }

    /// An EDID size worth believing: big enough to be a panel (a dummy plug's or a TV's "16 × 9"
    /// aspect-only answer isn't), its aspect within 12 % of the pixels', at a density some real
    /// panel has (20…260 points per inch: a 65" TV at 1080p … a Retina laptop at its densest
    /// "looks like").
    static func plausible(_ mm: CGSize, points: CGSize) -> Bool {
        guard mm.width.isFinite, mm.height.isFinite, mm.width >= 60, mm.height >= 60,
              mm.width <= 5000, mm.height <= 5000, points.width > 0, points.height > 0 else { return false }
        let a = Double(mm.width / mm.height) / Double(points.width / points.height)
        guard a > 1 / 1.12, a < 1.12 else { return false }
        let ppi = Double(points.width) / (Double(mm.width) / 25.4)
        return ppi >= 20 && ppi <= 260
    }

    // MARK: Placement

    /// A display's frame in y-down points (top-left origin), the solver's working space.
    static func yDown(_ f: CGRect) -> CGRect { CGRect(x: f.minX, y: -f.maxY, width: f.width, height: f.height) }

    /// How far apart two frames are (negative: they overlap), and along which axis they meet.
    struct Contact {
        /// The gap between them on the axis they sit side by side on (pt; < 0 = overlap).
        var gap: CGFloat
        /// true: B is beside A (left / right); false: above / below.
        var horizontal: Bool
        /// How much of their edges face each other (pt; < 0 = diagonal).
        var overlap: CGFloat
    }

    static func contact(_ a: CGRect, _ b: CGRect) -> Contact {
        let gx = max(b.minX - a.maxX, a.minX - b.maxX)
        let gy = max(b.minY - a.maxY, a.minY - b.maxY)
        let ox = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let oy = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        if gx >= gy { return Contact(gap: gx, horizontal: true, overlap: oy) }
        return Contact(gap: gy, horizontal: false, overlap: ox)
    }

    /// B's offset along the shared edge, in mm, relative to A's: aligned edges or centres stay
    /// aligned; otherwise the middle of the shared stretch stays where it was on both panels.
    /// a0/a1, b0/b1: the panels' extents along the edge (pt); sa/sb: mm per pt; aMM0: A's start (mm),
    /// aLen/bLen: the panels' lengths along the edge (mm).
    static func alongEdge(a0: CGFloat, a1: CGFloat, b0: CGFloat, b1: CGFloat, sa: CGFloat, sb: CGFloat,
                          aMM0: CGFloat, aLen: CGFloat, bLen: CGFloat) -> CGFloat {
        let tol = alignTolerancePt
        if abs(b0 - a0) <= tol { return aMM0 }                               // start-aligned
        if abs(b1 - a1) <= tol { return aMM0 + aLen - bLen }                 // end-aligned
        if abs((b0 + b1) - (a0 + a1)) <= 2 * tol { return aMM0 + (aLen - bLen) / 2 }   // centred
        let lo = max(a0, b0), hi = min(a1, b1)
        if hi > lo {
            let m = (lo + hi) / 2                                            // the shared stretch's middle
            return aMM0 + (m - a0) * sa - (m - b0) * sb
        }
        return aMM0 + (b0 - a0) * sa                                         // diagonal: keep the offset
    }

    /// Each display's panel rect on the desk (mm, y down, arbitrary origin), from the macOS
    /// arrangement — `fixed` (hand-tuned origins) placed first. `sizes`: each display's mm size.
    static func place(_ displays: [SpanDisplay], sizes: [String: CGSize], fixed: [String: CGPoint],
                      bezelMM: CGFloat, root: String?) -> [String: CGRect] {
        var placed: [String: CGRect] = [:]
        let byKey = Dictionary(displays.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for (k, o) in fixed { if let s = sizes[k] { placed[k] = CGRect(origin: o, size: s) } }
        if placed.isEmpty, let r = root ?? displays.first?.key, let s = sizes[r] {
            placed[r] = CGRect(origin: .zero, size: s)
        }
        while placed.count < displays.count {
            // The closest (unplaced, placed) pair: smallest gap, then the longest shared edge.
            var best: (b: String, a: String, c: Contact)?
            for d in displays where placed[d.key] == nil {
                for (ak, _) in placed {
                    guard let ad = byKey[ak] else { continue }
                    let c = contact(yDown(ad.frame), yDown(d.frame))
                    if let cur = best {
                        if (c.gap, -c.overlap, d.key, ak) < (cur.c.gap, -cur.c.overlap, cur.b, cur.a) { best = (d.key, ak, c) }
                    } else {
                        best = (d.key, ak, c)
                    }
                }
            }
            guard let (bk, ak, c) = best, let ad = byKey[ak], let bd = byKey[bk],
                  let aMM = placed[ak], let bSize = sizes[bk] else { break }
            let af = yDown(ad.frame), bf = yDown(bd.frame)
            let sax = aMM.width / max(af.width, 1), say = aMM.height / max(af.height, 1)
            let sbx = bSize.width / max(bf.width, 1), sby = bSize.height / max(bf.height, 1)
            var o = CGPoint.zero
            if c.horizontal {
                o.x = bf.midX >= af.midX ? aMM.maxX + bezelMM : aMM.minX - bezelMM - bSize.width
                o.y = alongEdge(a0: af.minY, a1: af.maxY, b0: bf.minY, b1: bf.maxY, sa: say, sb: sby,
                                aMM0: aMM.minY, aLen: aMM.height, bLen: bSize.height)
            } else {
                o.y = bf.midY >= af.midY ? aMM.maxY + bezelMM : aMM.minY - bezelMM - bSize.height
                o.x = alongEdge(a0: af.minX, a1: af.maxX, b0: bf.minX, b1: bf.maxX, sa: sax, sb: sbx,
                                aMM0: aMM.minX, aLen: aMM.width, bLen: bSize.width)
            }
            placed[bk] = CGRect(origin: o, size: bSize)
        }
        return placed
    }

    // MARK: Solving

    /// The span group's displays that can be drawn now: connected, mirrors left out (a mirror
    /// set is one display — its master stays when it is a member).
    static func usable(_ group: SpanGroup, _ displays: [SpanDisplay]) -> (drawn: [SpanDisplay], missing: [String], mirrored: [String]) {
        let byKey = Dictionary(displays.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var drawn: [SpanDisplay] = [], missing: [String] = [], mirrored: [String] = []
        for m in group.members {
            guard let d = byKey[m.key] else { missing.append(m.key); continue }
            if d.mirrorOf != nil { mirrored.append(m.key); continue }
            if drawn.contains(where: { $0.key == d.key }) { continue }
            drawn.append(d)
        }
        return (drawn, missing, mirrored)
    }

    /// The span's music display: the group's choice when it's drawn, else macOS's main display if
    /// it's in the group, else the largest member (by physical area; first in the group on a tie).
    static func musicKey(_ group: SpanGroup, drawn: [SpanDisplay], sizes: [String: CGSize]) -> String? {
        if let k = group.musicDisplay, drawn.contains(where: { $0.key == k }) { return k }
        if let m = drawn.first(where: \.isMain) { return m.key }
        var best: (key: String, area: CGFloat)?
        for d in drawn {
            let s = sizes[d.key] ?? .zero
            let a = s.width * s.height
            if best == nil || a > best!.area + 1 { best = (d.key, a) }
        }
        return best?.key
    }

    /// Lays out `group` on the displays connected now. nil when fewer than `minimumMembers` of its
    /// displays can be drawn: the host then plays the style per display (SpanGeometry doesn't
    /// decide that policy; 2 = a span of one is no span).
    /// - designAspect: the aspect .fit / .stretch draw at (a photo's own, or `designAspect`).
    static func solve(_ group: SpanGroup, displays: [SpanDisplay], designAspect: Double = designAspect,
                      minimumMembers: Int = 2) -> SpanLayout? {
        let (drawn, missing, mirrored) = usable(group, displays)
        guard drawn.count >= max(minimumMembers, 1) else { return nil }
        let tuning = Dictionary(group.members.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var sizes: [String: CGSize] = [:]
        var estimated: [String: Bool] = [:]
        for d in drawn {
            let p = physicalSize(d, hand: tuning[d.key]?.sizeMM)
            sizes[d.key] = p.size
            estimated[d.key] = p.estimated
        }
        var fixed: [String: CGPoint] = [:]
        for d in drawn {
            if let o = tuning[d.key]?.originMM, o.x.isFinite, o.y.isFinite { fixed[d.key] = o }
        }
        let root = drawn.first(where: \.isMain)?.key ?? drawn.first?.key
        let bezel = CGFloat(max(min(group.bezelMM.isFinite ? group.bezelMM : 0, 500), 0))
        let rects = place(drawn, sizes: sizes, fixed: fixed, bezelMM: bezel, root: root)
        guard rects.count == drawn.count else { return nil }

        // The canvas: the panels' bounding box, its top-left the origin.
        var box = CGRect.null
        for r in rects.values { box = box.union(r) }
        let canvas = CGSize(width: box.width, height: box.height)
        guard canvas.width > 0, canvas.height > 0 else { return nil }

        let ca = Double(canvas.width / canvas.height)
        let da = designAspect.isFinite && designAspect > 0.05 && designAspect < 20 ? designAspect : Self.designAspect
        var picture = CGRect(origin: .zero, size: canvas)
        var aspect = ca
        switch group.fill {
        case .fill: break
        case .stretch: aspect = da
        case .fit:
            aspect = da
            if da > ca {
                let h = canvas.width / CGFloat(da)
                picture = CGRect(x: 0, y: (canvas.height - h) / 2, width: canvas.width, height: h)
            } else {
                let w = canvas.height * CGFloat(da)
                picture = CGRect(x: (canvas.width - w) / 2, y: 0, width: w, height: canvas.height)
            }
        }

        var members: [SpanLayout.Member] = []
        for d in drawn {
            guard let r0 = rects[d.key] else { continue }
            let r = r0.offsetBy(dx: -box.minX, dy: -box.minY)
            let slice = CGRect(x: (r.minX - picture.minX) / picture.width, y: (r.minY - picture.minY) / picture.height,
                               width: r.width / picture.width, height: r.height / picture.height)
            members.append(SpanLayout.Member(
                key: d.key, rectMM: r, slice: slice, pixels: d.pixels,
                density: CGSize(width: d.pixels.width / max(r.width, 1e-9), height: d.pixels.height / max(r.height, 1e-9)),
                estimatedSize: estimated[d.key] ?? false, tunedOrigin: fixed[d.key] != nil, rotation: d.rotation))
        }
        return SpanLayout(members: members, canvasMM: canvas, pictureMM: picture, pictureAspect: aspect,
                          fill: group.fill, missing: missing, mirrored: mirrored,
                          musicKey: musicKey(group, drawn: drawn, sizes: sizes))
    }

    /// Problems with a group on these displays, for the arrangement editor (empty = fine).
    enum Issue: Equatable {
        /// Fewer than two of its displays can be drawn.
        case tooFewDisplays
        /// A member mirrors another display (a mirror set is one display).
        case mirrored(String)
        /// A member's physical size was estimated: ask the user to check it.
        case estimatedSize(String)
        /// Two panels overlap on the desk (hand tuning), by this many mm² — allowed, but likely a slip.
        case overlap(String, String, Double)
        /// The same display twice.
        case duplicate(String)
    }

    static func validate(_ group: SpanGroup, displays: [SpanDisplay]) -> [Issue] {
        var out: [Issue] = []
        var seen = Set<String>()
        for m in group.members {
            if !seen.insert(m.key).inserted { out.append(.duplicate(m.key)) }
        }
        let (drawn, _, mirrored) = usable(group, displays)
        out += mirrored.map { .mirrored($0) }
        guard drawn.count >= 2, let l = solve(group, displays: displays) else { return out + [.tooFewDisplays] }
        out += l.members.filter(\.estimatedSize).map { .estimatedSize($0.key) }
        for i in l.members.indices {
            for j in l.members.indices where j > i {
                let r = l.members[i].rectMM.intersection(l.members[j].rectMM)
                if !r.isNull, r.width > 0.5, r.height > 0.5 {
                    out.append(.overlap(l.members[i].key, l.members[j].key, Double(r.width * r.height)))
                }
            }
        }
        return out
    }

    /// The members as the arrangement editor would save them: every origin and size written
    /// out (mm, canvas space), so later arrangement changes in macOS don't move a tuned layout.
    static func tuned(_ group: SpanGroup, layout: SpanLayout) -> SpanGroup {
        var g = group
        for i in g.members.indices {
            guard let m = layout.member(g.members[i].key) else { continue }
            g.members[i].originMM = m.rectMM.origin
            g.members[i].sizeMM = m.rectMM.size
            g.members[i].rotation = m.rotation
        }
        return g
    }

    /// Members whose display came back under a new key (no serial number: a new UUID each
    /// session), matched by name like DisplayPins.reconcile — only when exactly one connected,
    /// unclaimed display carries that name. Returns the group with those keys replaced.
    static func reconcile(_ group: SpanGroup, connected: [(key: String, name: String)]) -> SpanGroup {
        var g = group
        let keys = Set(connected.map(\.key))
        var claimed = Set(g.members.map(\.key)).intersection(keys)
        for i in g.members.indices where !keys.contains(g.members[i].key) {
            guard let name = g.members[i].name else { continue }
            let c = connected.filter { $0.name == name && !claimed.contains($0.key) }
            guard c.count == 1 else { continue }
            if g.musicDisplay == g.members[i].key { g.musicDisplay = c[0].key }
            g.members[i].key = c[0].key
            claimed.insert(c[0].key)
        }
        return g
    }

    // MARK: Compact music on a span

    /// Where a Compact music card goes on a span: the member that shows it, and the anchor point
    /// in that member's own space (shares of its width / height from its top-left) — the card
    /// sits at that corner / edge / centre of the member as it would on a display of its own.
    ///   • corners → the span's corner: the member owning that corner of the canvas;
    ///   • top / bottom centre → the canvas edge's midpoint, unless it falls on a seam or behind a
    ///     bezel (no member under it, or within `seamMarginMM` of a member's side): then the music
    ///     display's own edge midpoint;
    ///   • centre → the music display's centre.
    struct CardPlacement: Equatable {
        var key: String
        /// Anchor in the member: (0, 0) top-left … (1, 1) bottom-right.
        var anchor: CGPoint
    }

    static func cardPlacement(_ corner: MusicSpec.Corner, layout: SpanLayout, seamMarginMM: CGFloat = 60) -> CardPlacement? {
        guard let music = layout.musicKey ?? layout.members.first?.key else { return nil }
        let W = layout.canvasMM.width, H = layout.canvasMM.height
        func own(_ a: CGPoint) -> CardPlacement { CardPlacement(key: music, anchor: a) }
        switch corner {
        case .center:
            return own(CGPoint(x: 0.5, y: 0.5))
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            let target = CGPoint(x: corner.column < 0 ? 0 : W, y: corner.row < 0 ? 0 : H)
            // The member whose matching corner is nearest the canvas's corner.
            var best: (m: SpanLayout.Member, d: CGFloat)?
            for m in layout.members {
                let c = CGPoint(x: corner.column < 0 ? m.rectMM.minX : m.rectMM.maxX,
                                y: corner.row < 0 ? m.rectMM.minY : m.rectMM.maxY)
                let d = hypot(c.x - target.x, c.y - target.y)
                if best == nil || d < best!.d - 1e-6 { best = (m, d) }
            }
            guard let m = best?.m else { return nil }
            return CardPlacement(key: m.key, anchor: CGPoint(x: corner.column < 0 ? 0 : 1, y: corner.row < 0 ? 0 : 1))
        case .topCenter, .bottomCenter:
            let top = corner.row < 0
            let x = W / 2
            // The members that reach the canvas's top (bottom) edge … well, the one whose edge is
            // closest to it, among those under the midpoint with room either side.
            var best: (m: SpanLayout.Member, d: CGFloat)?
            for m in layout.members where m.rectMM.minX + seamMarginMM <= x && x <= m.rectMM.maxX - seamMarginMM {
                let d = top ? m.rectMM.minY : H - m.rectMM.maxY
                if best == nil || d < best!.d { best = (m, d) }
            }
            if let m = best?.m {
                let ax = (x - m.rectMM.minX) / max(m.rectMM.width, 1e-9)
                return CardPlacement(key: m.key, anchor: CGPoint(x: ax, y: top ? 0 : 1))
            }
            return own(CGPoint(x: 0.5, y: top ? 0 : 1))
        }
    }

    /// The corner of its own display a card anchored at `anchor` sits in (nearest of the seven).
    static func corner(for anchor: CGPoint) -> MusicSpec.Corner {
        let col = anchor.x < 0.25 ? -1 : anchor.x > 0.75 ? 1 : 0
        let row = anchor.y < 0.25 ? -1 : anchor.y > 0.75 ? 1 : 0
        switch (row, col) {
        case (-1, -1): return .topLeft
        case (-1, 0): return .topCenter
        case (-1, 1): return .topRight
        case (1, -1): return .bottomLeft
        case (1, 0): return .bottomCenter
        case (1, 1): return .bottomRight
        default: return .center
        }
    }

    /// Music's presentation on one member of a span: the backdrop spans (every member draws its
    /// part of it — the renderer's falloff centres it on the music display); the foreground shows
    /// on one display only — Full Screen's on the music display, Compact's on the member
    /// `cardPlacement` picks, in the matching corner of that display. Lyrics span.
    static func presentation(_ p: MusicPresentation, member key: String, layout: SpanLayout) -> MusicPresentation {
        var out = p
        switch p.overlay {
        case .hidden:
            break
        case .full:
            if !layout.showsMusicForeground(key) { out.overlay = .hidden }
        case .lyrics:
            // The words are one picture across the displays (LyricsSpan.swift); one with no part
            // in it shows the song.
            if !layout.showsLyrics(key) { out.overlay = .full(MusicSceneOptions()) }
        case .card(let c):
            if let place = cardPlacement(c, layout: layout), place.key == key {
                out.overlay = .card(corner(for: place.anchor))
            } else {
                out.overlay = .hidden
            }
        }
        return out
    }

    /// The music display's artwork-rect, as a share of the picture: MusicGeometry's rect for
    /// that display alone (`local`, shares of the display), placed on its slice.
    static func pictureRect(local: CGRect, in slice: CGRect) -> CGRect {
        CGRect(x: slice.minX + local.minX * slice.width, y: slice.minY + local.minY * slice.height,
               width: local.width * slice.width, height: local.height * slice.height)
    }
}

#if canImport(AppKit)
import AppKit

extension SpanDisplay {
    /// The connected displays, as the solver wants them. Works in the sandboxed saver too
    /// (NSScreen + CoreGraphics queries need no entitlement).
    static func current(_ screens: [NSScreen] = NSScreen.screens) -> [SpanDisplay] {
        let keys = DisplayIdentity.keys(screens)
        let main = CGMainDisplayID()
        var byID: [CGDirectDisplayID: String] = [:]
        for s in screens { if let id = DisplayIdentity.displayID(s), let k = keys[id] { byID[id] = k } }
        return screens.compactMap { s in
            guard let id = DisplayIdentity.displayID(s), let k = keys[id] else { return nil }
            let mm = CGDisplayScreenSize(id)
            let master = CGDisplayMirrorsDisplay(id)
            return SpanDisplay(key: k, frame: s.frame,
                               pixels: CGSize(width: s.frame.width * s.backingScaleFactor,
                                              height: s.frame.height * s.backingScaleFactor),
                               scale: Double(s.backingScaleFactor), physicalMM: mm,
                               rotation: Int(CGDisplayRotation(id).rounded()), isMain: id == main,
                               mirrorOf: master == kCGNullDirectDisplay ? nil : (byID[master] ?? "mirror"),
                               name: s.localizedName)
        }
    }
}
#endif
