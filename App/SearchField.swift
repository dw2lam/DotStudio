//  SearchField.swift — the gallery's search field, and the height it shares with the filter chips.

import SwiftUI

/// The gallery's small-control height, shared by the search field and the filter chips so
/// their edges line up. No token for it: 28 at the default text size, grown with
/// `@ScaledLength(relativeTo: .callout)` where it's used.
enum GalleryControl {
    static let height: CGFloat = 28
    /// Console: a filter key with its skirt, and the search well level with its face (28 before
    /// 2026-11-26).
    static let consoleHeight: CGFloat = 34
}

/// Inline glass search field.
struct SearchField: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .callout) private var height: CGFloat = GalleryControl.height
    @ScaledLength(relativeTo: .callout) private var consoleHeight: CGFloat = GalleryControl.consoleHeight
    @Binding var text: String
    var prompt = "Search"
    var focus: FocusState<Bool>.Binding? = nil

    var body: some View {
        if console { consoleField } else { classicField }
    }

    /// Console (the Stitch search well): recessed, mono text, a signal edge while typing in it.
    /// As tall as a filter key's face, so the two line up.
    private var consoleField: some View {
        HStack(spacing: Space.xs - 2) {
            Image(systemName: "magnifyingglass")
                .scaledFont { .scaled(points: 11.5, $0, weight: .medium) }
                .foregroundStyle(ConsoleInk.legend)
            field
                .textRole(.consoleValue)
                .foregroundStyle(ConsoleInk.ink)
                .help(text)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont { .scaled(.body, $0) }
                        .foregroundStyle(ConsoleInk.legend)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, Space.xs + 2)
        .frame(height: consoleHeight - HubMetrics.keySkirt)
        .consoleWell(cornerRadius: HubMetrics.wellRadius, focused: focus?.wrappedValue ?? false)
    }

    private var classicField: some View {
        HStack(spacing: layout.iconGap) {
            Image(systemName: "magnifyingglass")
                .scaledFont { .scaled(points: 12, $0, weight: .medium) }
                .foregroundStyle(.secondary)
            field
                .textRole(.body)
                .help(text)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont { .scaled(.body, $0) }
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, layout.controlGap + Space.xxs)
        .frame(height: height)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    @ViewBuilder private var field: some View {
        if let focus {
            TextField(prompt, text: $text).textFieldStyle(.plain).focused(focus)
        } else {
            TextField(prompt, text: $text).textFieldStyle(.plain)
        }
    }
}
