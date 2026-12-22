//  SegmentTrack.swift — a segmented control drawn here, because a stock control's titles can't take
//  a font: the inspector's (SegmentedChoice) and, from the large text sizes, Settings' and
//  onboarding's (ScaledSegmentedPicker).

import SwiftUI

/// Segments side by side at one shared width while every title fits on one line; when they
/// don't (long titles, accessibility sizes, a narrow column) the same segments stack into a
/// column, so a title never breaks mid-word. At the default size it matches a regular stock
/// control (24 pt, 13-pt titles).
struct SegmentTrack<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    /// Before the column, a row with each segment as wide as its own title (the inspector's
    /// narrow column: a stock control's segments can't be sized to their titles).
    var sizesToTitles = false
    var animation: Animation = .easeOut(duration: 0.18)
    /// A regular stock segmented control is this tall at the default text size; the track
    /// keeps that proportion to its title as the text grows.
    @ScaledLength(relativeTo: .body) private var height: CGFloat = InspectorMetrics.segmentHeight

    /// Same fills as the stock control (light: 228 on a 247 row, 200 selected; dark: 54 on 37,
    /// 80 selected) — `primary` keeps them right in both appearances.
    private static var trackFill: Color { Color.primary.opacity(0.078) }
    private static var selectedFill: Color { Color.primary.opacity(0.13) }
    private static var separatorFill: Color { Color.primary.opacity(0.15) }

    /// A capsule for a one-line segment; a rounded rectangle for a column of them.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: height / 2, style: .continuous) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            SegmentRowLayout(equal: true) { segments(.horizontal) }
            if sizesToTitles {
                SegmentRowLayout(equal: false) { segments(.horizontal) }
            }
            VStack(spacing: 0) { segments(.vertical) }
        }
        .background(shape.fill(Self.trackFill))
        .animation(animation, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segments(_ axis: Axis) -> some View {
        ForEach(options.indices, id: \.self) { i in segment(i, axis: axis) }
    }

    private func segment(_ i: Int, axis: Axis) -> some View {
        let isOn = options[i].value == selection
        // The stock control draws a hairline between two unselected neighbours.
        let separates = i > 0 && !isOn && options[i - 1].value != selection
        return Button { selection = options[i].value } label: {
            Text(options[i].title)
                .textRole(.body)
                .foregroundStyle(.primary)   // a Form styles a row's value secondary; stock segments ignore that
                .lineLimit(axis == .horizontal ? 1 : nil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, height / 2)
                .padding(.vertical, Space.xxs)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(shape.fill(Self.selectedFill).opacity(isOn ? 1 : 0))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .overlay(alignment: axis == .horizontal ? .leading : .top) {
            if separates {
                Rectangle()
                    .fill(Self.separatorFill)
                    .frame(width: axis == .horizontal ? 1 : nil, height: axis == .horizontal ? height / 2 : 1)
                    .padding(.horizontal, axis == .vertical ? height / 2 : 0)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Segments in one row across the proposed width: `equal` gives each the widest title's
/// width (ideally `count × widest`), otherwise each gets its own title's width plus an
/// equal share of the spare room. Its ideal width is what `ViewThatFits` compares with the
/// column, so a row is only chosen when no title would truncate.
private struct SegmentRowLayout: Layout {
    var equal: Bool

    private func widths(_ subviews: Subviews, total: CGFloat?) -> [CGFloat] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let n = CGFloat(subviews.count)
        if equal {
            let each = max(ideal.max() ?? 0, (total ?? 0) / n)
            return Array(repeating: each, count: subviews.count)
        }
        let spare = max(0, (total ?? 0) - ideal.reduce(0, +)) / n
        return ideal.map { $0 + spare }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let total = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let ws = widths(subviews, total: total)
        let height = zip(subviews, ws)
            .map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: ws.reduce(0, +), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (sv, w) in zip(subviews, widths(subviews, total: bounds.width)) {
            sv.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w
        }
    }
}
