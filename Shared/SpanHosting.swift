//  SpanHosting.swift — which connected displays draw a part of a span, and what (#5).
//
//  The live wallpaper keeps one host per display (App/WallpaperController.swift); spanning only
//  changes what each host's renderer draws. This is the pure decision behind that, so the
//  controller, the lock-screen still and the self-tests agree:
//    • the setup of exactly the connected displays (Library.displaySetup) — its span groups;
//    • each group re-keyed for members that came back under a new UUID (SpanGeometry.reconcile),
//      then solved on the displays connected now (SpanGeometry.solve): a missing member spans
//      what's left, one display left plays normally (no plan for it);
//    • while the arrangement editor is open, its unsaved group replaces the saved one (`editing`),
//      so the real displays follow every drag.
//  A display with a plan draws `slice` of the group's style (nil = the default pick), on the wall
//  clock; music's foreground goes to one member (SpanGeometry.presentation).
//  A group spans the screensaver, the wallpaper or both (SpanGroup.covers): `plan` is per surface
//  (the wallpaper's by default); the saver asks `saverSpan`.

import CoreGraphics
import Foundation

/// One display's part in a span the live wallpaper draws now.
struct SpanHostPlan: Equatable {
    var groupID: UUID
    /// The group as solved (re-keyed; the editor's unsaved copy while it's open).
    var group: SpanGroup
    var layout: SpanLayout
    var slice: SpanSlice
}

enum SpanHosting {
    /// Display key → its part, for every connected display in a span that can be drawn now.
    /// - displays: the connected displays (SpanDisplay.current(), or a test's).
    /// - editing: the arrangement editor's group (same id as a saved one), drawn in its place.
    /// - surface: which surface is asked about (the live wallpaper's by default): groups that
    ///   don't cover it are skipped — their members play that surface on their own. The editor's
    ///   group is drawn whatever it covers (the real displays preview the arrangement).
    static func plan(_ lib: Library, displays: [SpanDisplay], editing: SpanGroup? = nil,
                     surface: DisplaySurface = .wallpaper) -> [String: SpanHostPlan] {
        guard !displays.isEmpty, let setup = lib.displaySetup(for: displays.map(\.key)) else { return [:] }
        let connected = displays.map { (key: $0.key, name: $0.name ?? "") }
        var out: [String: SpanHostPlan] = [:]
        for saved in setup.spans {
            let g0 = editing?.id == saved.id ? editing! : saved
            guard g0.covers(surface) || editing?.id == saved.id else { continue }
            let g = SpanGeometry.reconcile(g0, connected: connected)
            guard let layout = SpanGeometry.solve(g, displays: displays) else { continue }
            for m in layout.members where out[m.key] == nil {
                guard let slice = layout.slice(for: m.key) else { continue }
                out[m.key] = SpanHostPlan(groupID: g.id, group: g, layout: layout, slice: slice)
            }
        }
        return out
    }

    /// The screensaver's span on one display (`key`): its plan when a group covering the
    /// screensaver has it and can be drawn now, else nil (the saver plays per display). The
    /// saver's resolveSpan in one call; honours `covers` (wallpaper-only groups never span it).
    static func saverSpan(_ lib: Library, key: String, displays: [SpanDisplay]) -> SpanHostPlan? {
        guard lib.displaySetups?.isEmpty == false else { return nil }
        return plan(lib, displays: displays, surface: .screensaver)[key]
    }

    /// The style a spanned display plays: the group's while it still exists, else `fallback`
    /// (what every display plays by default) — never the display's own pin.
    static func style(_ plan: SpanHostPlan, in lib: Library, fallback: Preset) -> Preset {
        plan.group.style.flatMap { id in lib.presets.first { $0.id == id } } ?? fallback
    }

    /// Music on one member: the backdrop spans, the foreground sits on one display.
    static func presentation(_ p: MusicPresentation, key: String?, plans: [String: SpanHostPlan]) -> MusicPresentation {
        guard let key, let plan = plans[key] else { return p }
        return SpanGeometry.presentation(p, member: key, layout: plan.layout)
    }
}

/// The arrangement editor's alignment lines on the real displays (#5): a grid and the canvas's
/// two diagonals and centre lines, laid out in DESK millimetres and cut per display by the same
/// solver as the picture — so a line leaving one display continues on the next one exactly where
/// the picture would (behind the bezel gap), and a misaligned arrangement shows as a kink.
enum SpanAlignment {
    struct Line: Equatable {
        /// Ends in shares of the display (0…1 from its top-left, y down).
        var a: CGPoint
        var b: CGPoint
        /// A diagonal or centre line (drawn stronger than the grid).
        var major: Bool
    }

    /// Grid spacing on the desk, mm.
    static let gridMM: CGFloat = 100

    /// Every line of the canvas, in canvas mm (y down).
    static func canvasLines(_ layout: SpanLayout, gridMM: CGFloat = gridMM) -> [(a: CGPoint, b: CGPoint, major: Bool)] {
        let W = layout.canvasMM.width, H = layout.canvasMM.height
        guard W > 0, H > 0 else { return [] }
        var out: [(CGPoint, CGPoint, Bool)] = [
            (CGPoint(x: 0, y: 0), CGPoint(x: W, y: H), true),
            (CGPoint(x: W, y: 0), CGPoint(x: 0, y: H), true),
            (CGPoint(x: W / 2, y: 0), CGPoint(x: W / 2, y: H), true),
            (CGPoint(x: 0, y: H / 2), CGPoint(x: W, y: H / 2), true),
        ]
        let g = max(gridMM, 10)
        var k: CGFloat = 1
        while k * g < max(W, H) / 2 + g {
            for x in [W / 2 - k * g, W / 2 + k * g] where x > 0 && x < W { out.append((CGPoint(x: x, y: 0), CGPoint(x: x, y: H), false)) }
            for y in [H / 2 - k * g, H / 2 + k * g] where y > 0 && y < H { out.append((CGPoint(x: 0, y: y), CGPoint(x: W, y: y), false)) }
            k += 1
        }
        return out
    }

    /// The lines on one member, in shares of that display.
    static func lines(_ layout: SpanLayout, key: String, gridMM: CGFloat = gridMM) -> [Line] {
        guard let m = layout.member(key), m.rectMM.width > 0, m.rectMM.height > 0 else { return [] }
        let r = m.rectMM
        return canvasLines(layout, gridMM: gridMM).compactMap { l in
            guard let (a, b) = clip(l.a, l.b, to: r) else { return nil }
            func share(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height) }
            return Line(a: share(a), b: share(b), major: l.major)
        }
    }

    /// A segment cut to a rect (Liang–Barsky); nil when it misses (or only touches a corner).
    static func clip(_ p: CGPoint, _ q: CGPoint, to r: CGRect) -> (CGPoint, CGPoint)? {
        let dx = q.x - p.x, dy = q.y - p.y
        var t0: CGFloat = 0, t1: CGFloat = 1
        for (pp, qq) in [(-dx, p.x - r.minX), (dx, r.maxX - p.x), (-dy, p.y - r.minY), (dy, r.maxY - p.y)] {
            if pp == 0 { if qq < 0 { return nil }; continue }
            let t = qq / pp
            if pp < 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
            if t0 > t1 { return nil }
        }
        guard t1 - t0 > 1e-6 else { return nil }
        return (CGPoint(x: p.x + t0 * dx, y: p.y + t0 * dy), CGPoint(x: p.x + t1 * dx, y: p.y + t1 * dy))
    }
}

/// Dragging a display in the arrangement editor (#5): where it lands, snapped to its neighbours.
enum SpanArrange {
    /// What a drop snapped to, per axis (for the editor's guide lines).
    struct Snap: Equatable {
        var origin: CGPoint
        /// The x the snapped vertical edge sits at (canvas mm), if x snapped.
        var x: CGFloat?
        /// The y the snapped horizontal edge sits at, if y snapped.
        var y: CGFloat?
    }

    /// The panel's origin snapped (each axis on its own, the nearest within `toleranceMM`): side by
    /// side touching (plus the bezel gap), tops / bottoms / centres aligned; stacked touching,
    /// lefts / rights / centres aligned.
    static func snap(_ origin: CGPoint, size: CGSize, others: [CGRect], bezelMM: CGFloat, toleranceMM: CGFloat) -> Snap {
        var xs: [(origin: CGFloat, guide: CGFloat)] = []
        var ys: [(origin: CGFloat, guide: CGFloat)] = []
        for r in others {
            xs.append((r.maxX + bezelMM, r.maxX + bezelMM))
            xs.append((r.minX - bezelMM - size.width, r.minX - bezelMM))
            xs.append((r.minX, r.minX))
            xs.append((r.maxX - size.width, r.maxX))
            xs.append((r.midX - size.width / 2, r.midX))
            ys.append((r.maxY + bezelMM, r.maxY + bezelMM))
            ys.append((r.minY - bezelMM - size.height, r.minY - bezelMM))
            ys.append((r.minY, r.minY))
            ys.append((r.maxY - size.height, r.maxY))
            ys.append((r.midY - size.height / 2, r.midY))
        }
        var out = Snap(origin: origin)
        if let bx = xs.min(by: { abs($0.origin - origin.x) < abs($1.origin - origin.x) }), abs(bx.origin - origin.x) <= toleranceMM {
            out.origin.x = bx.origin
            out.x = bx.guide
        }
        if let by = ys.min(by: { abs($0.origin - origin.y) < abs($1.origin - origin.y) }), abs(by.origin - origin.y) <= toleranceMM {
            out.origin.y = by.origin
            out.y = by.guide
        }
        return out
    }

    /// The group with every drawn member's origin written out as `layout` places it (canvas mm),
    /// `key` at its new origin. Sizes stay as they were (an EDID size stays EDID, and an estimate
    /// stays flagged); only the size fields write sizeMM.
    static func moved(_ group: SpanGroup, layout: SpanLayout, key: String, to origin: CGPoint) -> SpanGroup {
        var g = group
        for i in g.members.indices {
            guard let m = layout.member(g.members[i].key) else { continue }
            g.members[i].originMM = g.members[i].key == key ? origin : m.rectMM.origin
        }
        return g
    }

    /// Back to the macOS arrangement: hand-placed origins dropped (hand sizes kept).
    static func reset(_ group: SpanGroup) -> SpanGroup {
        var g = group
        for i in g.members.indices { g.members[i].originMM = nil }
        return g
    }
}
