//  DestinationCards.swift — the row of the two glass cards at the top of the gallery that say
//  where styles play: the Screensaver (ScreensaverCard.swift) and the live Wallpaper
//  (WallpaperCard.swift), how they share the width, and the surface they merge into when
//  synced. See Destinations.swift for how they map onto library.json.

import SwiftUI

// MARK: - Row geometry

/// How the two destination cards share the row, worked out from the row's MEASURED width:
///
///   • side by side — two cards of EQUAL width (the common case), mirrored so their
///                    thumbnails meet in the middle at the SYNC key, like the two zones
///                    of a car's dual-zone climate panel;
///   • stacked      — one above the other, full width: two cards wouldn't fit side by side
///                    (a narrow window at large text sizes);
///   • single       — no live wallpaper on this Mac: the Screensaver card alone.
///
/// Each card is a big thumbnail that fills the card's height, and a column of options
/// beside it. Both cards share one structure (DestinationCardLayout) and one thumbnail
/// size, so neither reads heavier or emptier. The column keeps a comfortable width (never
/// squeezed below its minimum); the thumbnail takes the rest, up to a cap per width class.
struct DestinationGeometry: Equatable {
    var sideBySide: Bool
    var thumbWidth: CGFloat
    /// Between the two cards: room for the SYNC key on the seam, with a margin each side.
    var gap: CGFloat
    /// The subtitle folds away in a compact side-by-side card (the column is short).
    var showsSubtitle: Bool

    /// The thumbnail's height over its width: 16:10, or Console's wider 16:9 screen.
    var aspect: CGFloat = 10 / 16

    var thumbHeight: CGFloat { (thumbWidth * aspect).rounded() }

    /// `console`: the Stitch decks — a fixed column of legend rows (190 pt at the default text
    /// size) beside a screen that takes the rest, and the SYNC key standing in the gap between
    /// the two decks with a gutter each side (not overlapping their padding).
    init(width measured: CGFloat?, layout: LayoutMetrics, hasWallpaper: Bool, keySize: CGSize = .zero,
         console: Bool = false) {
        let p = layout.cardPadding
        // No tokens for the column's range; on the grid, grown with the text.
        let consoleCol = layout.scaled(layout.widthClass.pick(180, 204, 232))
        let colMin = console ? consoleCol : layout.scaled(layout.widthClass.pick(176, 232, 272))
        let colMax = console ? consoleCol : layout.scaled(layout.widthClass.pick(240, 300, 360))
        let thumbMin = layout.widthClass.pick(CGFloat(140), 176, 220)
        // Before the first measurement: a typical row for the class.
        let w = measured ?? layout.widthClass.pick(840, 1036, 1824)

        /// The thumbnail's width in a `card`: what the column leaves, on the 4-pt grid.
        func thumb(card: CGFloat, cap: CGFloat) -> CGFloat {
            let col = min(max((card * 0.42).rounded(), colMin), colMax)
            return min(cap, ((card - 3 * p - col) / 4).rounded(.down) * 4)
        }
        /// The gap: the grid's, or wider so the key keeps `Space.xs` from both cards' content
        /// (Console: a gutter from both cards' edges).
        func gap(key: CGFloat) -> CGFloat {
            if console { return key > 0 ? ((key + 2 * Space.s) / 2).rounded(.up) * 2 : layout.gridColumnGap }
            let room = key > 0 ? key + 2 * Space.xs - 2 * p : 0
            return max(layout.gridColumnGap, (room / 2).rounded(.up) * 2)
        }
        let aspect: CGFloat = console ? 9 / 16 : 10 / 16

        if hasWallpaper && !layout.prefersStacking {
            let g = gap(key: keySize.width)
            let card = ((w - g) / 2).rounded(.down)
            let t = thumb(card: card, cap: console ? layout.widthClass.pick(320, 520, 640)
                                                   : layout.widthClass.pick(280, 380, 420))
            if t >= thumbMin {
                self.init(sideBySide: true, thumbWidth: t, gap: g, showsSubtitle: !layout.isCompact, aspect: aspect)
                return
            }
        }
        self.init(sideBySide: false,
                  thumbWidth: max(layout.cardPreviewWidth.lowerBound,
                                  thumb(card: w, cap: layout.widthClass.pick(240, 320, 400))),
                  gap: gap(key: hasWallpaper ? keySize.height : 0), showsSubtitle: true, aspect: aspect)
    }

    private init(sideBySide: Bool, thumbWidth: CGFloat, gap: CGFloat, showsSubtitle: Bool, aspect: CGFloat) {
        self.sideBySide = sideBySide
        self.thumbWidth = thumbWidth
        self.gap = gap
        self.showsSubtitle = showsSubtitle
        self.aspect = aspect
    }
}

// MARK: - Row

/// Shots-only: renders the sync morph frozen at a progress (0 split … 1 merged).
enum SyncMorphHook {
    static var progress: CGFloat?
}

/// The two cards as one dual-zone climate panel: Screensaver = the driver's zone, Wallpaper
/// = the passenger's. The SYNC key sits on the seam between them. Pressing it, the two glass
/// surfaces close the gap and fuse into one panel (inner corners square off, the seam fades
/// to a hairline), and the passenger's readout catches up with the driver's — its thumbnail
/// crossfades to the screensaver's style and its title rolls to that style's name. Pressing
/// it again (or picking a wallpaper style) splits them back apart.
///
/// The whole morph is ONE value, `progress` (0 split … 1 synced), animated with one spring
/// (Motion.sync): the surface (DualZoneSurface), the seam, the key's LED and the passenger's
/// readout (RollingReadout) all read it. Content never moves — only the surfaces grow
/// together — so nothing reflows mid-morph. Under Reduce Motion the surface switches at the
/// midpoint and everything else crossfades.
struct DestinationRow: View {
    @Environment(\.layout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.console) private var console
    @ObservedObject private var slot = WallpaperSlot.shared
    /// "Same as Screensaver" lives on the controller (wallpaper.json); the slot only knows styles.
    @ObservedObject private var controller = WallpaperController.shared
    let state: GalleryState
    @State private var width: CGFloat?
    /// The first card's extent along the row (its width side by side, its height stacked).
    @State private var firstExtent: CGFloat?
    @State private var keySize: CGSize = .zero

    private var synced: Bool { controller.followsScreensaver && slot.styleID != nil }

    var body: some View {
        let _ = Perf.body("DestinationRow")
        let hasWallpaper = slot.isAvailable
        let geometry = DestinationGeometry(width: width, layout: layout, hasWallpaper: hasWallpaper, keySize: keySize,
                                           console: console)
        let progress = SyncMorphHook.progress ?? (synced ? 1 : 0)
        let side = geometry.sideBySide
        // Children keep their identity (and state) when the arrangement changes.
        let arrangement = side
            ? AnyLayout(HStackLayout(alignment: .top, spacing: geometry.gap))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: geometry.gap))
        arrangement {
            // Side by side, both cards are as tall as the taller one and equally wide: both
            // are fully flexible, so the stack splits the row evenly. (Never fixed widths from
            // the measurement: a too-wide first guess would widen the page and then measure
            // itself.)
            ScreensaverCard(state: state, geometry: geometry, mirrored: hasWallpaper && side,
                            drawsSurface: !hasWallpaper)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .onGeometryChange(for: CGFloat.self) { side ? $0.size.width : $0.size.height } action: { firstExtent = $0 }
            if hasWallpaper {
                WallpaperCard(state: state, geometry: geometry, progress: progress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(DualZoneSurface(enabled: hasWallpaper, vertical: !side, first: firstExtent,
                                  gap: geometry.gap, progress: progress, snaps: reduceMotion, console: console))
        .overlay {
            if hasWallpaper {
                GeometryReader { proxy in seam(in: proxy.size, geometry: geometry, progress: progress) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(Motion.pick(Motion.sync, reduceMotion: reduceMotion), value: synced)
    }

    /// The SYNC key on the seam, and the hairline the seam fades to when the zones merge.
    /// Side by side the key is centred on the seam; stacked, it sits over the thumbnails'
    /// column so the two thumbnails meet at it.
    @ViewBuilder
    private func seam(in size: CGSize, geometry: DestinationGeometry, progress: CGFloat) -> some View {
        let side = geometry.sideBySide
        let along = (firstExtent ?? ((side ? size.width : size.height) - geometry.gap) / 2) + geometry.gap / 2
        let center = side ? CGPoint(x: along, y: size.height / 2)
                          : CGPoint(x: layout.cardPadding + geometry.thumbWidth / 2, y: along)
        let inset = console ? Space.xxs : layout.cardPadding
        let clearance = (side ? keySize.height : keySize.width) / 2 + (console ? Space.xxs : Space.xs)
        ZStack(alignment: .topLeading) {
            // Console: no hairline — the SYNC key stands alone between the decks (owner's call).
            if !console {
                SeamHairline(vertical: side, center: center, length: side ? size.height : size.width,
                             inset: inset, clearance: clearance, console: console)
                    .opacity(progress)
            }
            SyncKey(level: progress, isOn: synced) { toggleSync() }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { keySize = $0 }
                .position(center)
        }
    }

    private func toggleSync() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        let on = !synced
        Motion.run(Motion.sync) { controller.setFollowsScreensaver(on) }
    }
}

/// A 1-pt line along the seam with a break around the key, inset from the panel's edges.
private struct SeamHairline: View {
    let vertical: Bool
    let center: CGPoint
    let length: CGFloat
    let inset: CGFloat
    let clearance: CGFloat
    var console = false

    var body: some View {
        let mid = vertical ? center.y : center.x
        let a = max(0, mid - clearance - inset)
        let b = max(0, length - inset - (mid + clearance))
        let line = console ? ConsoleInk.hairline : Color.primary.opacity(0.12)
        ZStack(alignment: .topLeading) {
            if vertical {
                line.frame(width: 1, height: a).offset(x: center.x - 0.5, y: inset)
                line.frame(width: 1, height: b).offset(x: center.x - 0.5, y: mid + clearance)
            } else {
                line.frame(width: a, height: 1).offset(x: inset, y: center.y - 0.5)
                line.frame(width: b, height: 1).offset(x: mid + clearance, y: center.y - 0.5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The two zones' glass, drawn as one animatable shape (Animatable: its body runs every
/// frame with the spring's current progress, so the glass itself morphs). Off when there's
/// no wallpaper zone (the Screensaver card draws its own surface).
private struct DualZoneSurface: ViewModifier, Animatable {
    let enabled: Bool
    let vertical: Bool
    let first: CGFloat?
    let gap: CGFloat
    var progress: CGFloat
    let snaps: Bool
    /// Console: two Stitch decks (the panel colour, a hairline, 6 pt corners) that merge.
    var console = false

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        if enabled && console {
            let shape = DualZoneShape(vertical: vertical, first: first, gap: gap,
                                      radius: HubMetrics.panelRadius, progress: progress, snaps: snaps)
            content
                .background(shape.fill(ConsoleInk.panel))
                .overlay(shape.stroke(ConsoleInk.hairline, lineWidth: 1))
        } else if enabled {
            content.panelSurface(in: DualZoneShape(vertical: vertical, first: first, gap: gap,
                                                   radius: Radius.card, progress: progress, snaps: snaps))
        } else {
            content
        }
    }
}

/// Two cards → one panel. At 0: two rounded rectangles `gap` apart. The gap closes over the
/// first 80% of the move while the inner corners square off over all of it; at 1 it's one
/// rounded rectangle.
struct DualZoneShape: Shape {
    var vertical: Bool
    /// The first zone's extent along the row (nil: half of it).
    var first: CGFloat?
    var gap: CGFloat
    var radius: CGFloat
    var progress: CGFloat
    var snaps = false

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// The outline depends only on the rect and these values; the glass asks for it far more
    /// often than they change (every frame the panel moves on screen — every frame of a
    /// scroll), so it's built once per change (PathCache) and handed back after that.
    func path(in rect: CGRect) -> Path {
        Perf.count("DualZoneShape.path")
        let key = PathCache.Key(rect: rect, vertical: vertical, first: first ?? -1, gap: gap, radius: radius,
                                progress: progress, snaps: snaps)
        return Self.cache.path(for: key) { build(in: rect) }
    }

    private static let cache = PathCache()

    private func build(in rect: CGRect) -> Path {
        Perf.count("DualZoneShape.build")
        var q = min(max(progress, 0), 1)
        if snaps { q = q >= 0.5 ? 1 : 0 }
        let whole = RoundedRectangle(cornerRadius: radius, style: .continuous)
        guard q < 0.999 else { return whole.path(in: rect) }
        let extent = vertical ? rect.height : rect.width
        let firstLen = min(first ?? (extent - gap) / 2, extent)
        let close = min(1, q / 0.8)
        let inner = radius * (1 - q)
        // Each zone reaches half the gap toward the other (and overlaps by a hair once
        // closed, so the union is one outline).
        let reach = gap / 2 * close + (close >= 1 ? 0.5 : 0)
        let a, b: CGRect
        let ra, rb: RectangleCornerRadii
        if vertical {
            a = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstLen + reach)
            let start = rect.minY + firstLen + gap - reach
            b = CGRect(x: rect.minX, y: start, width: rect.width, height: rect.maxY - start)
            ra = RectangleCornerRadii(topLeading: radius, bottomLeading: inner, bottomTrailing: inner, topTrailing: radius)
            rb = RectangleCornerRadii(topLeading: inner, bottomLeading: radius, bottomTrailing: radius, topTrailing: inner)
        } else {
            a = CGRect(x: rect.minX, y: rect.minY, width: firstLen + reach, height: rect.height)
            let start = rect.minX + firstLen + gap - reach
            b = CGRect(x: start, y: rect.minY, width: rect.maxX - start, height: rect.height)
            ra = RectangleCornerRadii(topLeading: radius, bottomLeading: radius, bottomTrailing: inner, topTrailing: inner)
            rb = RectangleCornerRadii(topLeading: inner, bottomLeading: inner, bottomTrailing: radius, topTrailing: radius)
        }
        let pa = UnevenRoundedRectangle(cornerRadii: ra, style: .continuous).path(in: a)
        let pb = UnevenRoundedRectangle(cornerRadii: rb, style: .continuous).path(in: b)
        if close >= 1 { return pa.union(pb) }
        var both = pa
        both.addPath(pb)
        return both
    }
}

/// The last few outlines a DualZoneShape built (a resting panel needs one; a morph or a
/// resize walks through new ones and the oldest drop off). Any thread.
private final class PathCache: @unchecked Sendable {
    struct Key: Equatable {
        var rect: CGRect
        var vertical: Bool
        var first: CGFloat
        var gap: CGFloat
        var radius: CGFloat
        var progress: CGFloat
        var snaps: Bool
    }

    private var entries: [(key: Key, path: Path)] = []
    private let lock = NSLock()
    private static let capacity = 4

    func path(for key: Key, build: () -> Path) -> Path {
        lock.lock()
        if let hit = entries.first(where: { $0.key == key }) { lock.unlock(); return hit.path }
        lock.unlock()
        let p = build()
        lock.lock()
        entries.append((key, p))
        if entries.count > Self.capacity { entries.removeFirst() }
        lock.unlock()
        return p
    }
}
