//  AddEffectPicker.swift — the sheet that adds an effect or a scene to a style.

import SwiftUI

struct AddEffectPicker: View {
    let source: SourceSpec
    let thumbnailer: Thumbnailer
    var include: (EffectKind) -> Bool = { _ in true }
    var prompt = "Search effects"
    /// Highlights one cell (onboarding's creator); nil in the editor's add-popover.
    var selected: EffectKind? = nil
    /// Popover size at the default text size (it grows with the text); nil lets the
    /// picker fill its container.
    var size: CGSize? = CGSize(width: 430, height: 500)
    /// List Looks before Scenes (onboarding starts people on a Look).
    var scenesLast = false
    let onPick: (EffectKind) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Its own layout root: a popover (or the onboarding canvas) is narrow whatever
        // the main window's width class is.
        let content = AddEffectGrid(source: source, thumbnailer: thumbnailer, include: include,
                                    prompt: prompt, selected: selected, scenesLast: scenesLast,
                                    onPick: onPick)
            .adaptiveLayout()
        if let size {
            // Ideal size grows with the text (what a popover opens at); a host that fixes
            // the size still gets a picker that fills it.
            let grow = LayoutMetrics(widthClass: .compact, typeSize: typeSize)
            content.frame(minWidth: min(size.width, grow.scaled(size.width)), idealWidth: grow.scaled(size.width),
                          maxWidth: max(size.width, grow.scaled(size.width)),
                          minHeight: min(size.height, grow.scaled(size.height)), idealHeight: grow.scaled(size.height),
                          maxHeight: max(size.height, grow.scaled(size.height)))
        } else {
            content
        }
    }
}

private struct AddEffectGrid: View {
    let source: SourceSpec
    let thumbnailer: Thumbnailer
    let include: (EffectKind) -> Bool
    let prompt: String
    let selected: EffectKind?
    let scenesLast: Bool
    let onPick: (EffectKind) -> Void
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .caption) private var iconColumn: CGFloat = 16
    @Environment(\.console) private var console
    @State private var query = ""

    /// The selection's colour: the accent (Classic) or the signal orange (Console).
    private var accent: Color { console ? ConsoleInk.signal : Color.accentColor }
    /// A cell's name: the caption (Classic) or the design's small body (Console).
    private var nameRole: TextRole { console ? .consoleBodySmall : .caption }
    private var selectedNameRole: TextRole {
        console ? TextRole(style: .callout, points: 12, face: ConsoleFace.textSemibold) : .captionEmphasis
    }

    /// Narrowest a picker cell gets (at the default text size) before the grid drops a
    /// column: three columns in the 430-pt popover, and still two in the onboarding canvas
    /// at accessibility sizes.
    private static let cellMinWidth: CGFloat = 104

    private var groups: [(EffectCategory, [EffectKind])] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let cats = scenesLast
            ? EffectCategory.allCases.filter { !$0.isScenes } + EffectCategory.allCases.filter(\.isScenes)
            : EffectCategory.allCases
        return cats.compactMap { cat in
            let kinds = EffectKind.allCases.filter {
                $0.category == cat && !$0.isRetired && !$0.isEditorControl && include($0) &&
                (q.isEmpty || $0.displayName.lowercased().contains(q) || cat.rawValue.lowercased().contains(q)
                 || $0.blurb.lowercased().contains(q))
            }
            return kinds.isEmpty ? nil : (cat, kinds)
        }
    }

    /// The editor's picker, searched for one of Adjust's names (brightness, contrast…).
    private var adjustHint: Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard selected == nil, q.count >= 3, include(.adjust) else { return false }
        return EffectKind.adjust.displayName.lowercased().contains(q)
            || EffectKind.adjust.params.contains { $0.label.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField(prompt, text: $query)
                .modifier(InspectorTextFieldStyle())
                .padding(layout.cardPadding)
            if console {
                Rectangle().fill(ConsoleInk.hairline).frame(height: 1)
            } else {
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: layout.sectionGap) {
                        if adjustHint {
                            // Brightness, Saturation… aren't effects to add: they're the Adjust key's.
                            let hint = "Brightness, contrast, saturation and the other basic adjustments are under Adjust, beside Add Effect."
                            Label { Text(hint) } icon: { Image(systemName: "slider.horizontal.3") }
                                .modifier(InspectorNote())
                                .truncating(hint, lines: 3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(groups, id: \.0) { cat, kinds in
                            VStack(alignment: .leading, spacing: layout.controlGap) {
                                HStack(spacing: layout.iconGap) {
                                    Image(systemName: cat.symbol)
                                        .frame(width: iconColumn)
                                    Text(cat.rawValue)
                                        .truncating(cat.rawValue)
                                }
                                .modifier(PickerHeading())
                                .accessibilityElement(children: .combine)
                                // A small grid: cells an item gap apart both ways, so a
                                // category's rows sit clearly closer than the categories
                                // (sectionGap) — the gallery's grid gaps are for big tiles.
                                LazyVGrid(columns: layout.columns(minimum: Self.cellMinWidth, spacing: layout.itemGap),
                                          alignment: .leading, spacing: layout.itemGap) {
                                    ForEach(kinds, id: \.self) { kind in
                                        Button { onPick(kind) } label: { cell(kind) }
                                            .buttonStyle(.plain)
                                            .help("\(kind.displayName) — \(kind.blurb)")
                                            .id(kind)
                                    }
                                }
                            }
                        }
                        if groups.isEmpty && !adjustHint {
                            let message = "No effects match “\(query)”."
                            Text(message)
                                .textRole(.callout).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .truncating(message, lines: 3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                .padding(.top, Space.xl)
                        }
                    }
                    .padding(layout.cardPadding)
                }
                .onAppear {
                    // Show the current pick, not the top of the list.
                    guard let selected else { return }
                    DispatchQueue.main.async { proxy.scrollTo(selected, anchor: .center) }
                }
            }
        }
    }

    private func cell(_ kind: EffectKind) -> some View {
        let isSelected = kind == selected
        let name = kind.displayName
        return VStack(alignment: .leading, spacing: layout.labelGap) {
            swatch(kind)
                .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                    .strokeBorder(isSelected ? accent : .clear, lineWidth: 2.5))
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .textRole(.body)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, accent)
                            .padding(Space.xxs)
                    }
                }
            // The semibold copy (hidden) sets the size for every cell, so selecting one
            // doesn't widen its name into a truncation.
            ZStack(alignment: .topLeading) {
                Text(name).textRole(selectedNameRole).lineLimit(2).hidden()
                Text(name).textRole(isSelected ? selectedNameRole : nameRole)
                    .foregroundStyle(console ? AnyShapeStyle(ConsoleInk.ink) : AnyShapeStyle(.primary))
                    .lineLimit(2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
    }

    private func swatch(_ kind: EffectKind) -> some View {
        Group {
            if let img = thumbnailer.effectImage(kind, source: source) {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                Color.black
            }
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
            .strokeBorder(console ? AnyShapeStyle(ConsoleInk.hairline) : AnyShapeStyle(.primary.opacity(0.12))))
    }
}

/// A category's heading in the effect picker: caption semibold (Classic) or a printed
/// legend (Console).
private struct PickerHeading: ViewModifier {
    @Environment(\.console) private var console
    func body(content: Content) -> some View {
        if console {
            content.textRole(.legend).foregroundStyle(ConsoleInk.legend)
        } else {
            content.textRole(.captionEmphasis).foregroundStyle(.secondary)
        }
    }
}
