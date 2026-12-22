//  PlaylistEditor.swift — the popover that picks which styles the screensaver plays.

import SwiftUI

/// Multi-select of every style, grouped Scenes / Looks.
struct PlaylistEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var checkSize: CGFloat = 15
    @State private var query = ""

    var body: some View {
        let lineup = model.screensaverLineup
        let q = query.lowercased()
        let presets = model.library.presets.filter { q.isEmpty || StyleMatcher.searchText(for: $0).contains(q) }
        let width = layout.popoverWidth
        VStack(spacing: 0) {
            // Title and caption close together; the field an item step below them.
            VStack(alignment: .leading, spacing: layout.itemGap) {
                VStack(alignment: .leading, spacing: layout.labelGap) {
                    Text("Screensaver Playlist").textRole(console ? .consoleHeadline : .headline).wrapping()
                    Text(lineup.rotates ? "\(lineup.playlist.count) styles take turns." : "One style plays. Tick more to rotate.")
                        .textRole(console ? .consoleBodySmall : .caption)
                        .foregroundStyle(console ? AnyShapeStyle(ConsoleInk.legend) : AnyShapeStyle(.secondary))
                        .wrapping()
                }
                SearchField(text: $query, prompt: "Filter styles")
            }
            .padding(layout.cardPadding)
            if console { Rectangle().fill(ConsoleInk.hairline).frame(height: 1) } else { Divider() }
            ScrollView {
                LazyVGrid(columns: layout.columns(minimum: 112, spacing: Space.s), alignment: .leading,
                          spacing: layout.itemGap) {
                    ForEach(presets) { p in
                        let on = lineup.playlist.contains(p.id)
                        Button {
                            Motion.run { on ? model.removeFromPlaylist(p.id) : model.addToPlaylist(p.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                if console {
                                    consoleThumb(p, on: on)
                                } else {
                                    StyleThumb(preset: p)
                                        .aspectRatio(16.0 / 10.0, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                                            .strokeBorder(on ? Color.accentColor : .primary.opacity(0.1), lineWidth: on ? 2.5 : 1))
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, on ? Color.accentColor : .black.opacity(0.35))
                                                .font(.system(size: checkSize))
                                                .shadow(radius: 2)
                                                .padding(Space.xxs)
                                        }
                                }
                                // Two lines, always reserved, so the grid's rows line up.
                                Text(p.name)
                                    .textRole(console ? .consoleBodySmall : .caption)
                                    .foregroundStyle(console ? AnyShapeStyle(on ? ConsoleInk.ink : ConsoleInk.legend)
                                                             : AnyShapeStyle(on ? .primary : .secondary))
                                    .truncating(p.name, lines: 2, reservesSpace: true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(on && lineup.playlist.count == 1)
                    }
                }
                .padding(layout.cardPadding)
            }
        }
        .stillContext(model)   // its own root (a popover)
        // A popover takes its ideal size; in a fixed frame (UI shots) it fits within it.
        .frame(minWidth: width.lowerBound, idealWidth: min(max(layout.scaled(420), width.lowerBound), width.upperBound),
               maxWidth: width.upperBound,
               minHeight: layout.scaled(320), idealHeight: layout.scaled(460), maxHeight: .infinity)
        .background(console ? ConsoleInk.panel : .clear)
    }

    /// Console: the still in a well-edged screen (4 pt corners), an orange edge and a lit LED
    /// in the corner when it's in the playlist, a dark one when it isn't.
    private func consoleThumb(_ p: Preset, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: HubMetrics.wellRadius, style: .continuous)
        return StyleThumb(preset: p)
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.strokeBorder(on ? ConsoleInk.signal : ConsoleInk.hairline, lineWidth: on ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(on ? ConsoleInk.onSignal : .white, on ? ConsoleInk.signal : .black.opacity(0.35))
                    .font(.system(size: checkSize, weight: .semibold))
                    .shadow(color: .black.opacity(0.3), radius: 1.5)
                    .padding(Space.xxs)
            }
    }
}
