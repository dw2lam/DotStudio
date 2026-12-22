//  NewTiles.swift — the gallery's "new" tiles: a new Look, a new Scene.

import SwiftUI

struct NewTile: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            NewTileFace(title: title, symbol: symbol, hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct NewTileFace: View {
    @Environment(\.console) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLength(relativeTo: .body) private var circle: CGFloat = 40
    let title: String
    let symbol: String
    var hovering: Bool

    var body: some View {
        if console { pad } else { classic }
    }

    /// Console: an empty pad, built like StyleTile's — the same panel, radii and inset — with
    /// a dashed well the picture's size, a "+" in it and the title where a pad prints its
    /// name. Under the pointer its edge, well and "+" turn signal, as a pad's edge does.
    private var pad: some View {
        let shape = RoundedRectangle(cornerRadius: HubMetrics.panelRadius, style: .continuous)
        let well = RoundedRectangle(cornerRadius: HubMetrics.wellRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            well
                .fill(ConsoleInk.well.opacity(hovering ? 0.9 : 0.6))
                .overlay(well.strokeBorder(hovering ? ConsoleInk.signalInk : ConsoleInk.legend.opacity(0.55),
                                           style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .overlay(Image(systemName: "plus")
                    .scaledFont { .scaled(points: 16, $0, weight: .semibold) }
                    .foregroundStyle(hovering ? ConsoleInk.signalInk : ConsoleInk.legend))
                .aspectRatio(16.0 / 10.0, contentMode: .fit)
            Text(title)
                .textRole(.padName)
                .foregroundStyle(hovering ? ConsoleInk.ink : ConsoleInk.legend)
                .truncating(title)
                .padding(.horizontal, Space.xxs / 2)
        }
        .padding(Space.xs)
        .frame(maxHeight: .infinity, alignment: .top)
        // In its section's box, like a pad: no panel or edge at rest.
        .background(shape.fill(hovering ? ConsoleInk.chassis : Color.clear))
        .overlay(shape.strokeBorder(hovering ? ConsoleInk.signal.opacity(0.4) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .motion(Motion.snappy, value: hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: TileLabel.gapAbove) {
            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.25, dash: [5, 5]))
                .foregroundStyle(hovering ? Color.accentColor : Color.secondary.opacity(0.45))
                .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.06 : 0.025)))
                .overlay(
                    Image(systemName: symbol)
                        .scaledFont { .scaled(points: 16, $0, weight: .semibold) }
                        .foregroundStyle(hovering ? Color.accentColor : .secondary)
                        .frame(width: circle, height: circle)
                        .glassSurface(.regular, in: Circle())
                        .scaleEffect(hovering ? 1.08 : 1))
                .aspectRatio(16.0 / 10.0, contentMode: .fit)
            TileLabel(title: title, summary: nil, dimmed: true)
        }
        .contentShape(Rectangle())
        .motion(Motion.snappy, value: hovering)
    }
}

struct NewSceneTile: View {
    @EnvironmentObject var model: AppModel
    @State private var hovering = false
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: {
            NewTileFace(title: "New Scene", symbol: "sparkles", hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            AddEffectPicker(source: model.library.source, thumbnailer: model.thumbnailer,
                            include: { $0.isScene }, prompt: "Search scenes") { kind in
                picking = false
                model.addScene(kind)
            }
        }
    }
}
