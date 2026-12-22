//  FilterBar.swift — the gallery's pinned filter bar: search and the filter chips.

import SwiftUI

/// Pinned under the toolbar: search + glass chips on ONE line. When the chips don't fit
/// beside the search field they scroll sideways, fading out at the edge that has more —
/// never wrapping onto a second, ragged row. At accessibility sizes the search field sits
/// over the chips. Tiles scroll beneath it.
struct FilterBar: View {
    /// Coordinate space of the gallery's scroll viewport.
    static let space = "galleryScroll"
    /// Above and below the bar's content (part of the gap to the cards and to the grid).
    static let verticalInset = Space.xs
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @Binding var filter: GalleryFilter
    @Binding var query: String
    var searchFocused: FocusState<Bool>.Binding
    let counts: [GalleryFilter: Int]
    @State private var chipsWidth: CGFloat = 0
    @State private var chipsViewport: CGFloat = 0
    @State private var chipFade = ChipEdgeFade()
    /// Coordinate space of the chips' own horizontal scroll view.
    private static let chipSpace = "filterChipsScroll"

    /// Narrower in compact windows, wider in wide ones; grows with the text.
    private var searchWidth: CGFloat {
        // Console: a step wider for its larger mono text (12 pt since 2026-11-26).
        layout.scaled(console ? layout.widthClass.pick(216, 264, 304) : layout.widthClass.pick(208, 240, 288))
    }

    private var chips: some View {
        HStack(spacing: layout.controlGap) {
            ForEach(GalleryFilter.chips) { f in
                let n = counts[f] ?? 0
                if f.alwaysShown || n > 0 || filter == f {
                    FilterChip(filter: f, count: f == .all ? nil : n,
                               selected: filter == f) {
                        Motion.run { filter = f }
                    }
                }
            }
        }
    }

    var body: some View {
        let _ = Perf.body("FilterBar")
        AdaptiveStack(rowAlignment: .top, columnAlignment: .leading, spacing: layout.itemGap) {
            // The full prompt where it fits; a compact field says less rather than clip it.
            SearchField(text: $query, prompt: layout.isCompact && !layout.prefersStacking
                            ? "Search styles" : "Search styles, effects, packs",
                        focus: searchFocused)
                // Over the chips (large text), it can be as wide as a comfortable line.
                .frame(width: layout.prefersStacking ? layout.readableWidth : searchWidth)
                .onExitCommand { query = ""; searchFocused.wrappedValue = false }
            // Always the same scroll view (never swapped in and out by measuring — see
            // ReflowStack); it only scrolls, and fades its edge, when the chips overflow.
            let overflows = chipsWidth > chipsViewport + 0.5
            ScrollView(.horizontal, showsIndicators: false) {
                chips
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipsWidth = $0 }
                    .padding(.vertical, Self.verticalInset)            // room for the hover lift
                    .padding(.trailing, overflows ? ChipEdgeFade.width : 0)   // the last chip clears the fade
                    // Where the row is scrolled to, as the two fades' strengths (quantized, so a
                    // scroll through the middle changes nothing and re-renders nothing).
                    .onGeometryChange(for: ChipEdgeFade.self) { g in
                        ChipEdgeFade(offset: -g.frame(in: .named(Self.chipSpace)).minX, content: g.size.width,
                                     viewport: g.bounds(of: .named(Self.chipSpace))?.width ?? g.size.width)
                    } action: { chipFade = $0 }
            }
            .coordinateSpace(.named(Self.chipSpace))
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipsViewport = $0 }
            .padding(.vertical, -Self.verticalInset)
            .noScrollEdgeEffects()
            .mask(chipFade.mask)
        }
        // Console: the filter row is a box of its own — a panel with the destination cards'
        // corners and inset, the search well `cardPadding` in (on the cards' content line).
        .modifier(ConsoleFilterBox(enabled: console, layout: layout))
        .pageColumn(layout)
        .padding(.vertical, Self.verticalInset)
        .background {
            // An opaque strip of the window's own colour behind the pinned row keeps the chips
            // legible over the tiles scrolling beneath — no blur, so nothing is re-sampled per
            // scroll frame; driven by the bar's own geometry, so no parent re-render.
            GeometryReader { g in
                if console {
                    // Console: just the row's own top half, always — its edges stay behind the
                    // filter box at every scroll position, so nothing paints over the cards above
                    // as the row comes up (owner, 2026-11-27), and pinned, the tiles slide under
                    // the box. The solid header covers what scrolls above it.
                    ConsoleInk.chassis
                        .padding(.bottom, g.size.height / 2)
                } else {
                    // Classic: once pinned, an opaque strip of the window's own colour (and a
                    // divider under it) up under the toolbar keeps the chips legible over the tiles.
                    let y = g.frame(in: .named(FilterBar.space)).minY
                    let pinned = min(max((150 - y) / 70, 0), 1)   // fully there once under the toolbar
                    if pinned > 0 {
                        Color(nsColor: .windowBackgroundColor)
                            .overlay(alignment: .bottom) { Divider() }
                            .padding(.top, -(Space.xxl + Space.s))   // up under the toolbar
                            .opacity(pinned)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

}

/// Console: the filter row's box. Classic passes the row through untouched.
private struct ConsoleFilterBox: ViewModifier {
    let enabled: Bool
    let layout: LayoutMetrics

    func body(content: Content) -> some View {
        if enabled {
            content
                .padding(.horizontal, layout.cardPadding)
                .padding(.vertical, Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .consolePanel(cornerRadius: HubMetrics.panelRadius)
        } else {
            content
        }
    }
}

/// The filter chips' edge fades when the row overflows: a fixed width — the row's end
/// clearance, so the last chip sits just clear of it — each as strong as there is content
/// scrolled past its edge: none at the start on the leading side, none at the end on the
/// trailing one (the last chip is never left faded), ramping over the fade's own width in
/// between. Quantized to 1/16 steps, so scrolling through the middle changes nothing.
private struct ChipEdgeFade: Equatable {
    static let width: CGFloat = Space.l
    static let steps: CGFloat = 16
    /// 0 (a hard edge) … 1 (fully faded out at the edge).
    var leading: CGFloat = 0
    var trailing: CGFloat = 0

    init() {}

    /// `offset` how far the row is scrolled; `content` its width (end clearance included);
    /// `viewport` the scroll view's.
    init(offset: CGFloat, content: CGFloat, viewport: CGFloat) {
        let travel = max(content - viewport, 0)
        let scrolled = min(max(offset, 0), travel)          // a rubber-band overscroll counts as the end
        leading = Self.strength(scrolled)
        trailing = Self.strength(travel - scrolled)
    }

    /// The fade's strength for `beyond` points of content past an edge (0 within ¾ pt).
    static func strength(_ beyond: CGFloat) -> CGFloat {
        (min(max(beyond / width, 0), 1) * steps).rounded() / steps
    }

    var mask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(1 - leading), .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.width)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .black.opacity(1 - trailing)], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.width)
        }
    }
}

private struct FilterChip: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .callout) private var height: CGFloat = GalleryControl.height
    @ScaledLength(relativeTo: .callout) private var consoleHeight: CGFloat = GalleryControl.consoleHeight
    let filter: GalleryFilter
    let count: Int?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        if console { key } else { chip }
    }

    /// Console (the Stitch filter keys): a keycap printing the filter and its count in mono
    /// caps — the selected one lit in its own colour (`consoleTint`). VoiceOver hears the
    /// filter and its count; the selected trait says which is on.
    private var key: some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Text(filter.title)
                if let count {
                    Text("\(count)")
                        .opacity(0.75)
                        .contentTransition(.numericText())
                }
            }
            .textRole(.consoleKey)
            .lineLimit(1)
            .frame(minHeight: consoleHeight - HubMetrics.keySkirt)
            .fixedSize()
        }
        .buttonStyle(.keycap(selected ? consoleTint : .plain,
                             padding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)))
        .accessibilityLabel(count.map { "\(filter.title), \($0)" } ?? filter.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Console: the colour a filter key lights in while it's chosen — each says what it is,
    /// as the rest of the hub does: All the orange of the primary key, Playing the green of
    /// ON, Scenes the blue of the live sky, Looks yellow, and the packs (Clocks, Nature…) pink.
    private var consoleTint: ConsoleKeycapStyle.Tint {
        switch filter {
        case .all: .signal
        case .playing: .green
        case .scenes: .blue
        case .looks: .yellow
        case .tag: .pink
        }
    }

    private var chip: some View {
        Button(action: action) {
            HStack(spacing: layout.labelGap) {
                Text(filter.title)
                if let count {
                    Text("\(count)")
                        .foregroundStyle(selected ? Color.white.opacity(0.75) : Color.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            .textRole(selected ? TextRole.control.weight(.semibold) : .control)
            .lineLimit(1)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, layout.controlGap + Space.xxs)
            .frame(minHeight: height)
            .fixedSize()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // Flat capsules: the selected one in the accent colour, the rest a quiet wash that
        // deepens under the pointer. No glass (it re-samples the page on every scroll frame).
        .background(Capsule().fill(selected ? AnyShapeStyle(Color.accentColor)
                                            : AnyShapeStyle(Color.primary.opacity(hovering ? 0.10 : 0.05))))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
