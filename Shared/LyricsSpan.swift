//  LyricsSpan.swift — lyrics across a span: one scene laid out on the desk, every display showing its
//  part of it. Each host works the same canvas out from the same SpanLayout, so the parts agree.
//
//  Words need a whole rectangle to stand in: the biggest one the displays cover together (`focus`)
//  decides who takes part. A display mostly outside it (a laptop under two monitors) has no share of
//  the words; it shows the song — cover, title, progress — instead (SpanGeometry.presentation).

import CoreGraphics
import Foundation

/// The whole scene and one display's part of it.
struct LyricsCanvas: Equatable {
    /// The scene's size, points: the same on every display (typicalPointsPerInch on the desk).
    var size: CGSize
    /// Where words may go: covered by displays, less margins and what the edges hold. y up.
    var safe: CGRect
    /// This display's part, in the scene's points, y up.
    var part: CGRect
}

extension SpanLayout {
    private static let pointsPerMM = CGFloat(SpanGeometry.typicalPointsPerInch / 25.4)
    /// Displays this far apart on the desk still make one surface.
    private static let seamMM: CGFloat = 30

    /// The biggest rectangle `rects` cover together, seams between neighbours included. y down.
    static func covered(_ rects: [CGRect], seam: CGFloat = seamMM) -> CGRect {
        let xs = Set(rects.flatMap { [$0.minX, $0.maxX] }).sorted(), ys = Set(rects.flatMap { [$0.minY, $0.maxY] }).sorted()
        guard xs.count > 1, ys.count > 1 else { return rects.first ?? .zero }
        let w = xs.count - 1, h = ys.count - 1
        func midX(_ i: Int) -> CGFloat { (xs[i] + xs[i + 1]) / 2 }
        func midY(_ j: Int) -> CGFloat { (ys[j] + ys[j + 1]) / 2 }
        var on = (0..<w).map { i in (0..<h).map { j in rects.contains { $0.contains(CGPoint(x: midX(i), y: midY(j))) } } }
        // A gap with a display on both sides is a seam.
        let panels = on
        for i in 0..<w { for j in 0..<h where !panels[i][j] {
            let y = midY(j), x = midX(i)
            let left = rects.filter { $0.minY <= y && y <= $0.maxY && $0.maxX <= x }.map(\.maxX).max()
            let right = rects.filter { $0.minY <= y && y <= $0.maxY && $0.minX >= x }.map(\.minX).min()
            let above = rects.filter { $0.minX <= x && x <= $0.maxX && $0.maxY <= y }.map(\.maxY).max()
            let below = rects.filter { $0.minX <= x && x <= $0.maxX && $0.minY >= y }.map(\.minY).min()
            if let left, let right, right - left <= seam { on[i][j] = true }
            if let above, let below, below - above <= seam { on[i][j] = true }
        } }
        var best = CGRect.zero
        for x0 in 0..<w { for y0 in 0..<h where on[x0][y0] {
            var bottom = h
            for x1 in x0..<w {
                var y1 = y0
                while y1 < bottom, on[x1][y1] { y1 += 1 }
                bottom = y1
                guard bottom > y0 else { break }
                let r = CGRect(x: xs[x0], y: ys[y0], width: xs[x1 + 1] - xs[x0], height: ys[bottom] - ys[y0])
                if r.width * r.height > best.width * best.height + 1 { best = r }
            }
        } }
        return best
    }

    /// The displays that carry the words, and the rectangle they cover together.
    private var stage: (members: [Member], focus: CGRect) {
        let focus = Self.covered(members.map(\.rectMM))
        let on = members.filter { m in
            let i = m.rectMM.intersection(focus)
            return !i.isNull && i.width * i.height > 0.4 * m.rectMM.width * m.rectMM.height
        }
        return on.count == members.count || on.isEmpty ? (members, focus) : (on, Self.covered(on.map(\.rectMM)))
    }

    /// Whether `key` carries part of the words (else it shows the song).
    func showsLyrics(_ key: String) -> Bool { stage.members.contains { $0.key == key } }

    /// `key`'s part of the lyrics; nil when it has none.
    /// - insets: what each display's own edges hold (the menu bar, the Dock, a notch, the lock
    ///   screen's clock), as shares of that display: top, left, bottom, right. The same from every host.
    func lyricsCanvas(for key: String, insets: [String: MusicOverlayLayer.Insets] = [:]) -> LyricsCanvas? {
        let (on, focus) = stage
        guard let me = on.first(where: { $0.key == key }), focus.width > 1, focus.height > 1 else { return nil }
        let box = on.map(\.rectMM).reduce(CGRect.null) { $0.union($1) }
        var safe = focus
        func cut(_ r: CGRect, top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) -> CGRect {
            CGRect(x: r.minX + left, y: r.minY + top, width: max(r.width - left - right, 1), height: max(r.height - top - bottom, 1))
        }
        for m in on {
            guard let i = insets[m.key] else { continue }
            let r = m.rectMM, t = r.minY + i.top * r.height, b = r.maxY - i.bottom * r.height
            let l = r.minX + i.left * r.width, e = r.maxX - i.right * r.width
            // Only what is at the focus's own edge; a menu bar in the middle of a stack is crossed.
            if r.minY <= focus.minY + 1, t > safe.minY { safe = cut(safe, top: t - safe.minY) }
            if r.maxY >= focus.maxY - 1, b < safe.maxY { safe = cut(safe, bottom: safe.maxY - b) }
            if r.minX <= focus.minX + 1, l > safe.minX { safe = cut(safe, left: l - safe.minX) }
            if r.maxX >= focus.maxX - 1, e < safe.maxX { safe = cut(safe, right: safe.maxX - e) }
        }
        let k = Self.pointsPerMM, size = CGSize(width: (box.width * k).rounded(), height: (box.height * k).rounded())
        func place(_ r: CGRect) -> CGRect {
            CGRect(x: (r.minX - box.minX) / box.width * size.width, y: (box.maxY - r.maxY) / box.height * size.height,
                   width: r.width / box.width * size.width, height: r.height / box.height * size.height)
        }
        let margin = 0.05 * MusicGeometry.unit(size), s = place(safe)
        return LyricsCanvas(size: size, safe: s.insetBy(dx: min(margin, s.width / 4), dy: min(margin, s.height / 4)), part: place(me.rectMM))
    }
}

#if canImport(AppKit)
import AppKit

extension SpanLayout {
    /// What the screens' edges hold, as shares of each: the notch, and over the desktop the menu bar and the Dock.
    static func edges(_ screens: [NSScreen] = NSScreen.screens, desktop: Bool) -> [String: MusicOverlayLayer.Insets] {
        let keys = DisplayIdentity.keys(screens)
        var out: [String: MusicOverlayLayer.Insets] = [:]
        for s in screens {
            guard let id = DisplayIdentity.displayID(s), let k = keys[id], s.frame.width > 1, s.frame.height > 1 else { continue }
            let f = s.frame, v = desktop ? s.visibleFrame : f
            out[k] = .init(top: max(f.maxY - v.maxY, s.safeAreaInsets.top, 0) / f.height, left: max(v.minX - f.minX, 0) / f.width,
                           bottom: max(v.minY - f.minY, 0) / f.height, right: max(f.maxX - v.maxX, 0) / f.width)
        }
        return out
    }
}
#endif
