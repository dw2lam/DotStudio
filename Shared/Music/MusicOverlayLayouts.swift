//  MusicOverlayLayouts.swift — the arrangements themselves: Full Screen's Album, Stage and Cover, and the
//  corner block with its scrim.

import AppKit
import QuartzCore

extension MusicOverlayGroup {
    // MARK: Layouts

    /// The pause glyph's height for a line of `size`: about its cap height.
    private static func glyphHeight(_ size: CGFloat) -> CGFloat { size * 0.70 }

    private typealias TypeBlocks = (title: MusicTextBlock, artist: MusicTextBlock, album: MusicTextBlock?)

    /// Title, artist and album set by MusicText.fit (never cut off): up to two lines each,
    /// balanced, smaller down to 85 % if they must be, then a marquee (or a third line). The
    /// secondary lines never outgrow a title that had to shrink. `squeeze` scales all three
    /// (a layout short of height) without changing their weights.
    private func fitType(_ d: MusicDisplay, _ ts: TypeSet, column c: CGFloat, album: Bool,
                         squeeze: CGFloat = 1) -> TypeBlocks {
        var t = ts.title, a = ts.artist, l = ts.album
        t.size *= squeeze; a.size *= squeeze; l.size *= squeeze
        let tb = MusicText.fit(d.title, t, column: c, lines: 2, marquee: marquee)
        let k = t.size > 0 ? tb.style.size / t.size : 1
        let ab = MusicText.fit(d.artist, a, column: c, lines: 2, maxScale: k, marquee: marquee)
        let lb = album ? MusicText.fit(d.album, l, column: c, lines: 2, maxScale: k, marquee: marquee) : nil
        return (tb, ab, lb)
    }

    /// `fitType` for a column at most `room` tall, `tail` being what's under the type: smaller
    /// type (down to 70 %) only when it wouldn't fit. Returns the column's height too.
    private func fitColumn(_ d: MusicDisplay, _ ts: TypeSet, column c: CGFloat, album: Bool,
                           gaps: (artist: CGFloat, album: CGFloat), tail: CGFloat, room: CGFloat) -> (type: TypeBlocks, height: CGFloat) {
        var squeeze: CGFloat = 1
        var fitted = fitType(d, ts, column: c, album: album)
        while true {
            let (tb, ab, lb) = fitted
            var h = tb.height
            if !ab.isEmpty { h += gaps.artist + ab.height }
            if let lb, !lb.isEmpty { h += gaps.album + lb.height }
            h += tail
            if h <= room || squeeze <= 0.7 { return (fitted, h) }
            squeeze -= 0.05
            fitted = fitType(d, ts, column: c, album: album, squeeze: squeeze)
        }
    }

    /// Title, artist and album from `top` down; returns where they end.
    private func addType(_ t: TypeBlocks, gaps: (artist: CGFloat, album: CGFloat), x: CGFloat, top: CGFloat, width: CGFloat) -> CGFloat {
        var y = top
        y += addBlock(t.title, x: x, top: y, width: width)
        if !t.artist.isEmpty { y += gaps.artist; y += addBlock(t.artist, x: x, top: y, width: width) }
        if let lb = t.album, !lb.isEmpty { y += gaps.album; y += addBlock(lb, x: x, top: y, width: width) }
        return y
    }

    /// Full Screen's gaps between the title, artist and album blocks, in units. Each block's
    /// line box already carries the font's descent and ascent, so these stay small or the
    /// artist reads as a separate paragraph from its title.
    static let titleToArtist: CGFloat = 0.007
    static let artistToAlbum: CGFloat = 0.004

    /// Apple Music full screen: artwork left, type right, the group centred on the art — the
    /// whole composition centred in the safe area (inside the menu bar and the Dock), and the
    /// column kept inside it and below a notch's band.
    func buildAlbum(_ d: MusicDisplay, _ o: MusicSceneOptions, _ insets: MusicOverlayLayer.Insets) {
        let art = MusicGeometry.artRect(.album, size: CGSize(width: W, height: H), insets: insets)
        addArt(d, art, radius: 0.028, shadow: 1)
        debugRects.append(("art", art))
        let x = art.maxX + MusicGeometry.albumGap * u
        let colW = max(min(MusicGeometry.albumText * u, W - insets.right - x - 0.06 * u), 40)
        // Readable across a room without shouting on a laptop: the title's cap height is
        // ≈ 3.7 % of a 16:10 screen's height (0.053 u); every other line in step with it.
        let ts = typeSet(title: 0.053 * u, artist: 0.033 * u, album: 0.025 * u, time: 0.0175 * u,
                         align: .left, titleLines: 2)
        let barH = max(0.0062 * u, 3)
        let showBar = o.showProgress && d.hasDuration
        let rowGap = 0.046 * u
        let margin = 0.05 * u
        // The column's limits: the margins inside the safe insets, and on a notched display
        // below the camera housing's band by half a margin (no change where there's neither).
        let minY = max(insets.top + margin, notch > 0 ? notch + 0.5 * margin : 0)
        let maxY = H - insets.bottom - margin
        // Measure, then centre the whole column on the artwork — within those margins, with
        // smaller type only if a Reduce Motion third line would otherwise leave them.
        let glyphH = Self.glyphHeight(ts.time.size)
        let gaps = (artist: Self.titleToArtist * u, album: Self.artistToAlbum * u)
        let tail = showBar ? rowGap + barH + 0.017 * u + ts.time.size * MusicGeometry.lineBox : rowGap + glyphH
        let (type, h) = fitColumn(d, ts, column: colW, album: o.showAlbum, gaps: gaps, tail: tail, room: maxY - minY)
        var y = max(art.midY - h / 2, art.minY)
        y = max(min(y, maxY - h), minY)
        y = addType(type, gaps: gaps, x: x, top: y, width: colW)
        y += rowGap
        if showBar {
            let barW = min(colW, MusicGeometry.albumArt * u)
            addProgress(d, bar: CGRect(x: x, y: y, width: barW, height: barH),
                        timesTop: y + barH + 0.017 * u, time: ts.time)
            addPauseGlyph(height: glyphH, color: ts.time.color, at: CGPoint(x: x, y: y + barH + 0.017 * u),
                          followsElapsed: true)
        } else {
            addPauseGlyph(height: glyphH, color: ts.time.color, at: CGPoint(x: x, y: y), followsElapsed: false)
        }
    }

    /// Spotify TV: artwork centred, type centred below. The block (sized for a two-line
    /// title — MusicGeometry.stageBlock) is centred between the menu bar and the Dock; the
    /// artwork never moves for the text, so text that needs more room than that block (a
    /// wrapped artist or album, a Reduce Motion third line) gets slightly smaller type
    /// rather than leave the screen.
    func buildStage(_ d: MusicDisplay, _ o: MusicSceneOptions, _ insets: MusicOverlayLayer.Insets) {
        typealias S = MusicGeometry.Stage
        let art = MusicGeometry.artRect(.stage, size: CGSize(width: W, height: H), options: o, insets: insets)
        addArt(d, art, radius: 0.024, shadow: 1)
        debugRects.append(("art", art))
        let colW = min(W - 0.16 * u - insets.left - insets.right, 1.3 * u)
        let x = insets.left + (W - insets.left - insets.right - colW) / 2
        let ts = typeSet(title: S.title * u, artist: S.artist * u, album: S.album * u, time: S.times * u,
                         align: .center, titleLines: S.titleLines)
        let barH = max(S.bar * u, 3)
        let glyphH = Self.glyphHeight(ts.time.size)
        let showBar = o.showProgress && d.hasDuration
        let room = H - insets.bottom - 0.03 * u - (art.maxY + S.artGap * u)
        let gaps = (artist: S.artistGap * u, album: S.albumGap * u)
        let tail = S.barGap * u + (showBar ? barH + S.timesGap * u + ts.time.size * MusicGeometry.lineBox : glyphH)
        let (type, _) = fitColumn(d, ts, column: colW, album: o.showAlbum, gaps: gaps, tail: tail, room: room)
        var y = addType(type, gaps: gaps, x: x, top: art.maxY + S.artGap * u, width: colW)
        if showBar {
            y += S.barGap * u
            let bar = CGRect(x: art.minX, y: y, width: art.width, height: barH)
            addProgress(d, bar: bar, timesTop: y + barH + S.timesGap * u, time: ts.time)
            addPauseGlyph(height: glyphH, color: ts.time.color, at: CGPoint(x: bar.minX, y: y + barH + S.timesGap * u),
                          followsElapsed: true)
        } else {
            addPauseGlyph(height: glyphH, color: ts.time.color,
                          at: CGPoint(x: (W - glyphH) / 2, y: y + S.barGap * u), followsElapsed: false)
        }
    }

    /// Full-bleed artwork (the shader), type bottom-left over its scrim (Full Screen's Cover
    /// layout, and legacy Cover styles).
    func buildCover(_ d: MusicDisplay, _ o: MusicSceneOptions, _ insets: MusicOverlayLayer.Insets) {
        let m = 0.072 * u
        let left = m + insets.left
        let bottom = H - m - insets.bottom
        let colW = max(min(1.05 * u, W - left - m - insets.right), 40)
        var ts = typeSet(title: 0.064 * u, artist: 0.034 * u, album: 0.025 * u, time: 0.0165 * u,
                         align: .left, titleLines: 2)
        // Over full-bleed art the secondary lines need more weight than over the calm Album /
        // Stage backgrounds (the shader's scrim targets ≥ 7:1 for the title; these keep ≥ 4.5:1).
        ts.artist.color = Self.white(contrast ? 0.95 : 0.86)
        ts.album.color = Self.white(contrast ? 0.86 : 0.70)
        ts.time.color = Self.white(contrast ? 0.86 : 0.72)
        let (tb, ab, lb) = fitType(d, ts, column: colW, album: o.showAlbum)
        // Bottom-up: times, bar, album, artist, title.
        var y = bottom
        let showBar = o.showProgress && d.hasDuration
        let glyphH = Self.glyphHeight(ts.time.size)
        if showBar {
            let barH = max(0.0062 * u, 3)
            y -= ts.time.size * 1.2
            let timesTop = y
            y -= 0.016 * u + barH
            addProgress(d, bar: CGRect(x: left, y: y, width: min(0.56 * u, colW), height: barH),
                        timesTop: timesTop, time: ts.time, trackAlpha: 0.26)
            addPauseGlyph(height: glyphH, color: ts.time.color, at: CGPoint(x: left, y: timesTop), followsElapsed: true)
            y -= 0.050 * u
        } else {
            y -= glyphH
            addPauseGlyph(height: glyphH, color: ts.time.color, at: CGPoint(x: left, y: y), followsElapsed: false)
            y -= 0.040 * u
        }
        if let lb, !lb.isEmpty { y -= lb.height; addBlock(lb, x: left, top: y, width: colW); y -= Self.artistToAlbum * u }
        if !ab.isEmpty { y -= ab.height; addBlock(ab, x: left, top: y, width: colW); y -= Self.titleToArtist * u }
        y -= tb.height
        addBlock(tb, x: left, top: y, width: colW)
    }

    /// One arrangement of the corner block, measured (planCorner).
    private struct CornerPlan {
        var s: CGFloat, gap: CGFloat
        var column: CGFloat
        var title: MusicTextBlock, artist: MusicTextBlock
        var ts: TypeSet
        var barH: CGFloat, barGap: CGFloat, artistGap: CGFloat
        /// The text's height (title, artist, bar) and width (the bar spans it).
        var textH: CGFloat, textW: CGFloat
        var blockW: CGFloat { s + gap + textW }
    }

    /// The corner block at `squeeze` × its size: the artwork, then a column as narrow as sets
    /// the title and artist in two lines each — widening for long ones up to `Card.grow` × the
    /// size's nominal width (`Card.maxShare` of the screen, inside `maxWidth`) — and in it
    /// MusicText.fit's rules.
    private func planCorner(_ d: MusicDisplay, size: MusicSpec.CardSize, trueScale: Bool, maxWidth: CGFloat,
                            squeeze: CGFloat) -> CornerPlan {
        let g = MusicGeometry.Card.self
        let f = g.size(size)
        let floor = trueScale ? 0 : min(60, 0.2 * u) * f.height / g.size(.medium).height
        let hc0 = max(f.height * u, floor)                    // the block's nominal height
        let hc = hc0 * squeeze
        let s = hc * g.art                                    // artwork side
        let gap = s * g.gap
        let wc = min(hc * f.width / f.height, W * 0.46)       // nominal width
        let wMax = min(wc * g.grow, W * g.maxShare, maxWidth)
        let twMax = max(wMax - s - gap, 20)                   // the widest the column may grow
        let tw = min(max(wc - s - gap, 20), twMax)            // its nominal width
        // Weights from the unsqueezed sizes: squeezing never turns a Medium title Semibold.
        let s0 = hc0 * g.art
        var ts = typeSet(title: s0 * g.title, artist: s0 * g.artist, album: s0 * g.artist, time: s0 * g.artist,
                         align: .left, titleLines: 2)
        ts.title.size *= squeeze; ts.artist.size *= squeeze; ts.album.size *= squeeze; ts.time.size *= squeeze
        let need = [MusicText.neededWidth(d.title, ts.title, lines: 2, min: tw, max: twMax) ?? twMax,
                    MusicText.neededWidth(d.artist, ts.artist, lines: 2, min: tw, max: twMax) ?? twMax]
        let col = min(max(need.max() ?? tw, tw), twMax)
        let (tb, ab, _) = fitType(d, ts, column: col, album: false)
        let barH = max(s * g.bar, 2 / scale)
        let barGap = s * 0.15, artistGap = s * 0.045
        var th = tb.height
        if !ab.isEmpty { th += artistGap + ab.height }
        th += barGap + max(barH, d.hasDuration ? 0 : Self.glyphHeight(ts.artist.size))
        // The block is as wide as what it shows (the bar spans the type), so a short title in a
        // right-hand corner still sits against the margin.
        let textW = min(col, max(ceil(max(tb.width, ab.width)), s * 1.5))
        return CornerPlan(s: s, gap: gap, column: col, title: tb, artist: ab, ts: ts, barH: barH, barGap: barGap,
                          artistGap: artistGap, textH: th, textW: textW)
    }

    /// Corner: rounded artwork with a soft shadow, then title, artist and a thin bar, drawn
    /// straight on the scene over a feathered scrim — no card. Its size follows the screen's
    /// height (MusicGeometry.Card, per size) with no upper cap — a bigger display is read from
    /// further away — and in a small preview of the saver never drops below a legible
    /// minimum, in step with the size so Small / Medium / Large still differ there.
    /// `trueScale` (the app's miniatures) skips the minimum.
    ///
    /// Text is never cut off (owner, 2026-11-09; MusicText.fit): long titles and artists wrap
    /// to two balanced lines in a column that widens for them, then shrink a little, then
    /// scroll. The artwork stays put in its corner whatever the text does — text taller than
    /// the artwork grows away from the screen's edge — and the whole block stays inside the
    /// screen's margins; on a notched display a top corner also clears the camera housing.
    func buildCorner(_ d: MusicDisplay, _ corner: MusicSpec.Corner, _ insets: MusicOverlayLayer.Insets,
                             size: MusicSpec.CardSize, trueScale: Bool) {
        let g = MusicGeometry.Card.self
        let m = max(g.margin * u, min(20, 0.07 * u))
        // The area the block keeps inside: the margins past the safe insets (menu bar, Dock),
        // and on a notched display, for a top corner, below the camera housing's band (at least
        // the top 3 % of the screen) by half a margin.
        let left = m + insets.left, right = W - m - insets.right
        var top = m + insets.top
        if notch > 0 { top = max(top, max(notch, 0.03 * H) + m * 0.5) }
        let bottom = H - m - insets.bottom
        // Full size unless the screen is too short for what must show (tiny previews only).
        var squeeze: CGFloat = 1
        var p = planCorner(d, size: size, trueScale: trueScale, maxWidth: right - left, squeeze: squeeze)
        while max(p.textH, p.s) > bottom - top && squeeze > 0.5 {
            squeeze -= 0.1
            p = planCorner(d, size: size, trueScale: trueScale, maxWidth: right - left, squeeze: squeeze)
        }
        let s = p.s
        // Left, right, or centred between the margins (the block as wide as what it shows).
        let x: CGFloat
        switch corner.column {
        case -1: x = left
        case 1: x = right - p.blockW
        default: x = max(left, ((left + right) - p.blockW) / 2)
        }
        let artY: CGFloat
        switch corner.row {
        case -1: artY = top
        case 1: artY = bottom - s
        default: artY = min(max(top, ((top + bottom) - s) / 2), bottom - s)
        }
        // Text centred on the artwork; taller than it, it grows away from the screen's edge
        // (in the middle row, both ways — clamped inside the margins).
        var ty: CGFloat
        if p.textH <= s { ty = artY + (s - p.textH) / 2 }
        else {
            switch corner.row {
            case -1: ty = artY
            case 1: ty = artY + s - p.textH
            default: ty = min(max(top, artY + (s - p.textH) / 2), bottom - p.textH)
            }
        }
        let blockTop = min(artY, ty), blockBottom = max(artY + s, ty + p.textH)
        let block = CGRect(x: x, y: blockTop, width: p.blockW, height: blockBottom - blockTop)
        debugRects.append(("block", block))
        // The scrim first (under everything), around what's actually drawn.
        addScrim(around: block, corner: corner, unit: s)

        let art = CGRect(x: x, y: artY, width: s, height: s)
        addArt(d, art, radius: 0.085, shadow: 0.8)
        debugRects.append(("art", art))
        let tx = x + s + p.gap
        var y = ty
        y += addBlock(p.title, x: tx, top: y, width: p.column)
        if !p.artist.isEmpty { y += p.artistGap; y += addBlock(p.artist, x: tx, top: y, width: p.column) }
        y += p.barGap
        if d.hasDuration {
            addProgress(d, bar: CGRect(x: tx, y: y, width: p.textW, height: p.barH),
                        timesTop: nil, time: nil, trackAlpha: 0.22)
        } else {
            addPauseGlyph(height: Self.glyphHeight(p.ts.artist.size), color: p.ts.album.color,
                          at: CGPoint(x: tx, y: y), followsElapsed: false)
        }
    }

    /// The corner's feathered scrim: an elliptical darkening around `block`, leaning toward
    /// the screen corner, with a Gaussian falloff that reaches zero long before its bitmap's
    /// edge (no edge to see) and a little dither (no banding in a dark gradient).
    private func addScrim(around block: CGRect, corner: MusicSpec.Corner, unit s: CGFloat) {
        let lean: CGFloat = 0.18
        // leaning toward the nearest edges (not at all along a centred axis)
        let cx = block.midX + CGFloat(corner.column) * block.width * lean
        let cy = block.midY + CGFloat(corner.row) * block.height * lean
        let rx = block.width * 0.62 + s * 0.55, ry = block.height * 0.62 + s * 0.55
        let reach: CGFloat = 2.2                                   // radii covered by the bitmap
        let r = CGRect(x: cx - rx * reach, y: cy - ry * reach, width: rx * reach * 2, height: ry * reach * 2)
        // The falloff is smooth: a bitmap pixel per two points, upscaled linearly, is plenty.
        let k: CGFloat = 0.5
        let w = max(Int((r.width * k).rounded()), 2), h = max(Int((r.height * k).rounded()), 2)
        guard let img = MusicScrim.image(width: w, height: h, reach: reach, peak: MusicScrim.peak) else { return }
        let l = CALayer()
        l.contents = img
        l.contentsGravity = .resize
        l.minificationFilter = .linear
        l.magnificationFilter = .linear
        place(l, r)
    }
}
