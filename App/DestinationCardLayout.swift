//  DestinationCardLayout.swift — the one structure both destination cards share: the thumbnail,
//  the header (eyebrow, title, subtitle) with its rolling readout, the rows, the banner.

import SwiftUI

/// The one structure both destination cards share: a thumbnail that fills the card's
/// height beside a column — label, title, subtitle at the top, the keys (rows) at the
/// bottom, level with the thumbnail's edges — and an optional full-width banner under both
/// (the setup strip). `mirrored` puts the thumbnail on the trailing side (the Screensaver
/// card side by side, so both thumbnails meet at the SYNC key). The card hands VoiceOver
/// its state in words as its value (`stateValue`).
struct DestinationCardLayout<Preview: View, Keys: View, Banner: View>: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let geometry: DestinationGeometry
    let header: DestinationHeader
    var mirrored = false
    var drawsSurface = true
    /// "On", "Paused", "Off"…
    let stateValue: String
    @ViewBuilder var preview: Preview
    @ViewBuilder var keys: Keys
    @ViewBuilder var banner: Banner

    var body: some View {
        let _ = Perf.body("DestinationCardLayout")
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: layout.cardPadding) {
                if mirrored {
                    column
                    thumbnail
                } else {
                    thumbnail
                    column
                }
            }
            banner
        }
        .padding(layout.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(OwnSurface(enabled: drawsSurface))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(header.eyebrow)
        .accessibilityValue(stateValue)
    }

    private var thumbnail: some View {
        // Console: the screen in a recessed well (the Stitch viewport), 4 pt corners.
        let radius = console ? HubMetrics.wellRadius : Radius.tile
        return preview
            .frame(width: geometry.thumbWidth)
            .frame(minHeight: geometry.thumbHeight, idealHeight: geometry.thumbHeight, maxHeight: .infinity)
            .background(console ? ConsoleInk.well : .clear)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(console ? AnyShapeStyle(ConsoleInk.hairline) : AnyShapeStyle(.primary.opacity(0.12))))
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: layout.itemGap)
            // Console: the rows sit flush, unruled; each row's hover wash reaches a little past
            // the column (PanelKey.Frame's inset) so the legends line up with the title.
            VStack(alignment: .leading, spacing: console ? 0 : PanelKey.gap(layout)) {
                keys
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, console ? -PanelKey.consoleInset : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private struct OwnSurface: ViewModifier {
        @Environment(\.console) private var console
        let enabled: Bool
        func body(content: Content) -> some View {
            if enabled && console {
                content.consolePanel(cornerRadius: HubMetrics.panelRadius)
            } else if enabled {
                content.panelSurface(in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            } else {
                content
            }
        }
    }
}

/// The top of both destination cards — eyebrow, title, subtitle — with one
/// structure and one set of gaps, so the two cards' titles and subtitles line up when they
/// sit side by side. `roll` (0 … 1) rolls the title and subtitle from `titleFrom` /
/// `subtitleFrom` to `title` / `subtitle`, like a readout catching up (the passenger's zone
/// syncing to the driver's).
struct DestinationHeader: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let eyebrow: String
    let title: String
    var subtitle: String?
    var titleFrom: String? = nil
    var subtitleFrom: String? = nil
    var roll: CGFloat = 1
    /// Console: the deck's own mark — its glyph and colour (DeckBadge).
    var badge: DeckBadge? = nil

    var body: some View {
        if console { consoleBody } else { classicBody }
    }

    /// Console (a deck as a tile): the deck's badge and its name as the tile's title
    /// ("Screensaver", "Wallpaper"), then what it plays now and the one line of how.
    private var consoleBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.xs + 2) {
                if let badge { badge }
                Text(eyebrow)
                    .textRole(.consoleTileTitle)
                    .foregroundStyle(ConsoleInk.ink)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, Space.s)
            RollingReadout(from: titleFrom ?? title, to: title, progress: roll) { t in
                Text(t)
                    .textRole(.consoleNowPlaying)
                    .foregroundStyle(ConsoleInk.ink)
                    .truncating(t, lines: 2)
            }
            if let subtitle {
                RollingReadout(from: subtitleFrom ?? subtitle, to: subtitle, progress: roll) { t in
                    Text(t)
                        .textRole(.consoleBodySmall)
                        .foregroundStyle(ConsoleInk.legend)
                        .truncating(t, lines: 2)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var classicBody: some View {
        // A wide window's cards are big: their titles step up with them.
        let titleRole = TextRole.cardTitle
        VStack(alignment: .leading, spacing: layout.labelGap) {
            CardEyebrow(text: eyebrow)
            RollingReadout(from: titleFrom ?? title, to: title, progress: roll) { t in
                Text(t)
                    .textRole(titleRole)
                    .foregroundStyle(.primary)
                    .truncating(t, lines: 2)
            }
            if let subtitle {
                RollingReadout(from: subtitleFrom ?? subtitle, to: subtitle, progress: roll) { t in
                    Text(t)
                        .textRole(.callout)
                        .foregroundStyle(PanelInk.secondary)
                        .truncating(t, lines: 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Text that rolls from one value to another as `progress` goes 0 → 1: the old value lifts
/// up and blurs away while the new one rises into place and sharpens — a readout catching
/// up. Sized by whichever value is in front, so it never reserves the other's lines. Under
/// Reduce Motion it's a plain crossfade.
private struct RollingReadout<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLength(relativeTo: .title2) private var travel: CGFloat = 12
    let from: String
    let to: String
    let progress: CGFloat
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        let rolls = from != to
        let p = rolls ? min(max(progress, 0), 1) : 0
        ReadoutLayout(front: p >= 0.5 ? 1 : 0) {
            content(from)
                .modifier(RollEffect(progress: p, incoming: false, travel: travel, reduceMotion: reduceMotion))
                .accessibilityHidden(p >= 0.5)
            content(to)
                .modifier(RollEffect(progress: p, incoming: true, travel: travel, reduceMotion: reduceMotion))
                .accessibilityHidden(p < 0.5)
        }
    }
}

/// One layer of a RollingReadout, recomputed every frame of the spring (Animatable).
private struct RollEffect: ViewModifier, Animatable {
    var progress: CGFloat
    let incoming: Bool
    let travel: CGFloat
    let reduceMotion: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = min(max(progress, 0), 1)
        // How far this layer is from rest (0 = in place, 1 = gone).
        let away = incoming ? 1 - t : t
        let opacity: CGFloat = reduceMotion
            ? 1 - away
            : incoming ? smoothstep(0.3, 1, t) : 1 - smoothstep(0, 0.7, t)
        return content
            .opacity(opacity)
            .offset(y: reduceMotion ? 0 : (incoming ? travel : -travel) * away)
            .blur(radius: reduceMotion ? 0 : 5 * away)
    }

    private func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let u = min(max((x - a) / (b - a), 0), 1)
        return u * u * (3 - 2 * u)
    }
}

/// Lays its layers on top of each other, sized by the `front` one.
private struct ReadoutLayout: Layout {
    var front: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.indices.contains(front) else { return .zero }
        return subviews[front].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews {
            s.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Console: a deck's mark beside its title — a small square in the deck's own colour (the
/// Screensaver's signal orange, the Wallpaper's blue: the same colours as the pads' tags and
/// the hover bar's keys) with the deck's glyph. Lit (filled) while the deck is on screen; out,
/// a grey key face with the glyph still in the deck's colour, so each tile keeps its identity
/// when it's off. Decoration — the deck's VoiceOver value says its state in words.
struct DeckBadge: View {
    enum Tone { case signal, blue }
    let symbol: String
    let tone: Tone
    let lit: Bool
    @ScaledLength(relativeTo: .title2) private var side: CGFloat = 26
    @ScaledLength(relativeTo: .title2) private var glyph: CGFloat = 12.5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HubMetrics.wellRadius, style: .continuous)
        let fill = tone == .signal ? ConsoleInk.signal : ConsoleInk.blue
        let ink: Color = lit ? (tone == .signal ? ConsoleInk.onSignal : .white)
                             : (tone == .signal ? ConsoleInk.signalInk : ConsoleInk.blueInk)
        Image(systemName: symbol)
            .font(.system(size: glyph, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: side, height: side)
            .background(shape.fill(lit ? fill : ConsoleInk.keyFace))
            .overlay(shape.strokeBorder(lit ? Color.black.opacity(0.12) : ConsoleInk.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// "Screensaver", "Wallpaper": the quiet label that opens each card. Never breaks.
private struct CardEyebrow: View {
    let text: String

    var body: some View {
        Text(text)
            .textRole(.calloutEmphasis)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}
