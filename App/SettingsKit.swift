//  SettingsKit.swift — the pieces Settings' panes share (and onboarding with them): metrics,
//  headers and notes, control sizes, segmented pickers and value rows. Console's own parts are
//  in ConsoleSettingsKit.swift.

import SwiftUI

/// Settings' own metrics, at the default text size — local constants derived from the
/// Layout.swift scale. Views scale them with `@ScaledLength`.
enum SettingsMetrics {
    /// The Settings page's sidebar.
    static let sidebarWidth = Space.grid(54)      // 216
    /// A single section on its own (offscreen previews): wide enough for a demo beside its text.
    static let width: CGFloat = 640
    /// Every segmented picker is this wide, so their leading edges line up in the value
    /// column (fits "Balanced · 30 fps | Smooth · display rate").
    static let segmentWidth = Space.grid(76)      // 304
    /// A regular stock segmented control's height (the scaled segmented control's track).
    static let segmentHeight = Space.grid(6)      // 24
    /// How much more a grouped Form insets custom row content (top and bottom) than a
    /// LabeledContent row — measured: 44.5 vs 40.5 pt rows around a 24-pt control.
    static let customRowInsetExcess = Space.xxs / 2   // 2
    /// Where `adaptiveControlSize` starts growing bezels — and so where stock 13-pt control
    /// titles fall behind the role-sized labels around them. Below it the panels use stock
    /// controls at stock sizes; from it, role-sized stand-ins (segmented, the Style pull-down).
    static let scaledControlsFrom: DynamicTypeSize = .xxLarge
    /// The size a grouped Form gives its switches when nothing sets one.
    static let switchSize: ControlSize = .mini
    /// The Style pop-up's widest; a long style name truncates (full name in the tooltip).
    static let popUpMaxWidth = Space.grid(60)     // 240
    /// Minimum width of a slider's value readout ("1.5 s").
    static let valueWidth = Space.grid(9)         // 36
    /// The Updates status icon's column.
    static let iconBox = Space.grid(5)            // 20
}

/// A section header at a role size (a Form's own headers never follow the text size).
struct SettingsHeader: View {
    let title: String
    var beta = false
    init(_ title: String, beta: Bool = false) { self.title = title; self.beta = beta }
    @Environment(\.consoleSettings) private var console

    /// Console before macOS 15: the Form can't split into sections there (ConsoleFormSections
    /// lays the parts out in one column at the row gap), so the header brings the gap between
    /// sections (Space.xl) itself. Nothing on macOS 15+, where the sections space themselves.
    private static var legacySectionGap: CGFloat {
        if #available(macOS 15.0, *) { return 0 }
        return Space.xl - Space.s
    }

    var body: some View {
        if console {
            // Console: a printed mono-caps legend ("PRESET", "GENERAL").
            HStack(spacing: Space.xs) {
                Text(title).textRole(.legend).foregroundStyle(ConsoleInk.legend)
                if beta { BetaTag() }
            }
            .padding(.top, Self.legacySectionGap)
        } else {
            HStack(spacing: Space.xs) {
                Text(title).textRole(.headline)
                if beta { BetaTag() }
            }
        }
    }
}

/// Help text under a section's card — the Form's secondary style, without a row separator.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .settingsText(.caption)
            .foregroundStyle(.secondary)
            .wrapping()
    }
}

extension View {
    /// Stock control sizes at the standard text sizes, then `adaptiveControlSize(base)` from
    /// .xxLarge. Below that it sets nothing: any explicit control size on a grouped Form
    /// replaces the Form's own (smaller) switches.
    func formControlSize(_ base: ControlSize = .regular) -> some View {
        modifier(FormControlSize(base: base))
    }

    /// A Form switch: the grouped Form's own switch size, a step up per text bump from .xxLarge.
    func formSwitchSize() -> some View { formControlSize(SettingsMetrics.switchSize) }
}

private struct FormControlSize: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let base: ControlSize

    func body(content: Content) -> some View {
        if typeSize >= SettingsMetrics.scaledControlsFrom {
            content.adaptiveControlSize(base)
        } else {
            content
        }
    }
}

/// A button title that follows the text size. On macOS a `Button("…")` title keeps the
/// control's own font at every size; a Text label with a role scales (the bezel grows to fit).
struct RoleButtonTitle: View {
    let title: String
    @Environment(\.consoleSettings) private var console

    var body: some View {
        // Console Settings: a key's printed legend (mono caps), as the design's DONE.
        Text(title).textRole(console ? .consoleKey : .body)
    }
}

extension Button where Label == RoleButtonTitle {
    /// `Button(scaled: "Install") { … }`: a real Button (so styles, shortcuts and `.disabled`
    /// apply as usual) whose title follows the text size. Used by Settings and onboarding.
    init(scaled title: String, action: @escaping @MainActor () -> Void) {
        self.init(action: action) { RoleButtonTitle(title: title) }
    }
}

/// A segmented picker whose segment titles follow the text size. Used by Settings and
/// onboarding.
///
/// A stock segmented control keeps 13-pt titles at every text size (macOS never scales control
/// labels), so once `adaptiveControlSize` starts growing bezels (.xxLarge) its titles look
/// undersized next to role-sized labels. Below .xxLarge this IS the stock control, pixel for
/// pixel; from .xxLarge it draws the same capsule track (same fills, measured from the stock
/// control in light and dark) with `.body`-role titles, which never truncate or break mid-word:
/// the segments stack into a column when the titles don't fit side by side.
///
/// `fills`: the segments share the whole proposed width — give it one with a frame — so
/// pickers with different titles line up on both edges; false hugs the titles. Before macOS 26
/// a stock control can't stretch its segments; `alignment` places it in the slot.
struct ScaledSegmentedPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    var fills = false
    var alignment: Alignment = .trailing

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.consoleSettings) private var console

    var body: some View {
        if console {
            // Console Settings: keycaps in a well, the chosen one blue (ConsoleSettingsKit).
            ConsoleSegments(title: title, selection: $selection, options: options, fills: fills)
                .frame(maxWidth: fills ? .infinity : nil, alignment: alignment)
        } else if typeSize < SettingsMetrics.scaledControlsFrom {
            let picker = Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i].title).tag(options[i].value) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if fills {
                picker.modifier(FillingSegments()).frame(maxWidth: .infinity, alignment: alignment)
            } else {
                picker   // a stock segmented control hugs its titles by itself
            }
        } else if fills {
            ScaledSegments(title: title, selection: $selection, options: options)
                .frame(maxWidth: .infinity)
        } else {
            ScaledSegments(title: title, selection: $selection, options: options)
                .fixedSize()
        }
    }
}

/// A Form row whose value has a set width (`valueWidth`): beside its label while both fit, so
/// every such row's value starts on one leading edge; otherwise under the label at the full row
/// width, flush with it. (A plain LabeledContent stacks too, but keeps the value's own width
/// and leaves it trailing, a few points to a few dozen in from the label.) A custom Layout
/// rather than a VStack or ViewThatFits: a grouped Form re-styles a VStack of label and
/// control as its own trailing-value row, and ViewThatFits over a LabeledContent never picks
/// the side-by-side layout.
struct SettingsValueRow<Value: View>: View {
    @Environment(\.layout) private var layout
    let label: String
    let valueWidth: CGFloat
    @ViewBuilder var value: () -> Value

    init(_ label: String, valueWidth: CGFloat, @ViewBuilder value: @escaping () -> Value) {
        self.label = label
        self.valueWidth = valueWidth
        self.value = value
    }

    var body: some View {
        LabelValueLayout(valueWidth: valueWidth, gap: layout.itemGap, stackedGap: layout.controlGap) {
            Text(label)
                .fixedSize(horizontal: false, vertical: true)
            value()
                .frame(maxWidth: .infinity)   // takes the width it is given (a slider row hugs otherwise)
        }
        // A grouped Form insets custom row content 2 pt more per side than a LabeledContent
        // row; take that back so these rows stay as tall as their stock neighbours.
        .padding(.vertical, -SettingsMetrics.customRowInsetExcess)
        .accessibilityElement(children: .contain)
    }
}

private struct LabelValueLayout: Layout {
    let valueWidth: CGFloat
    /// The least room between label and value side by side.
    let gap: CGFloat
    /// Between label and value when stacked.
    let stackedGap: CGFloat

    private func stacks(_ width: CGFloat, _ subviews: Subviews) -> Bool {
        subviews[0].sizeThatFits(.unspecified).width + gap + valueWidth > width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let label = subviews[0].sizeThatFits(.unspecified)
        guard let width = proposal.width, width.isFinite else {
            let value = subviews[1].sizeThatFits(ProposedViewSize(width: valueWidth, height: nil))
            return CGSize(width: label.width + gap + valueWidth, height: max(label.height, value.height))
        }
        if stacks(width, subviews) {
            let l = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let v = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: l.height + stackedGap + v.height)
        }
        let value = subviews[1].sizeThatFits(ProposedViewSize(width: valueWidth, height: nil))
        return CGSize(width: width, height: max(label.height, value.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        if stacks(bounds.width, subviews) {
            let full = ProposedViewSize(width: bounds.width, height: nil)
            let l = subviews[0].sizeThatFits(full)
            subviews[0].place(at: bounds.origin, proposal: full)
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + l.height + stackedGap), proposal: full)
        } else {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                              proposal: ProposedViewSize(width: valueWidth, height: nil))
        }
    }
}

/// The role-sized segmented control (see `ScaledSegmentedPicker`). Segments sit side by side
/// at one shared width while every title fits on one line; when they don't (long titles,
/// accessibility sizes in a narrow window) the same segments stack into a column, so a title
/// never breaks mid-word.
private struct ScaledSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    /// A regular stock segmented control is this tall at the default text size; the track
    /// keeps that proportion to its title as the text grows.
    @ScaledLength(relativeTo: .body) private var height: CGFloat = SettingsMetrics.segmentHeight

    /// Same fills as the stock control (light: 228 on a 247 row, 200 selected; dark: 54 on 37,
    /// 80 selected) — `primary` keeps them right in both appearances.
    private static var trackFill: Color { Color.primary.opacity(0.078) }
    private static var selectedFill: Color { Color.primary.opacity(0.13) }
    private static var separatorFill: Color { Color.primary.opacity(0.15) }

    /// A capsule for a one-line segment; a rounded rectangle for a column of them.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: height / 2, style: .continuous) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            EqualSegmentsLayout {
                ForEach(options.indices, id: \.self) { i in segment(i, axis: .horizontal) }
            }
            VStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { i in segment(i, axis: .vertical) }
            }
        }
        .background(shape.fill(Self.trackFill))
        .animation(.easeOut(duration: 0.18), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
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

/// Equal-width segments in a row: each is as wide as the widest one's single-line title
/// needs (its ideal width), and they share any extra room. Ideally `count × widest`, which is
/// what `ViewThatFits` compares with the room it has — so the row is only chosen when no title
/// would wrap or truncate.
private struct EqualSegmentsLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let ideal = widest * CGFloat(subviews.count)
        let width = max(ideal, proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal)
        let each = ProposedViewSize(width: width / CGFloat(subviews.count), height: nil)
        let height = subviews.map { $0.sizeThatFits(each).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let each = bounds.width / CGFloat(subviews.count)
        for (i, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(i) * each, y: bounds.minY),
                          proposal: ProposedViewSize(width: each, height: bounds.height))
        }
    }
}

private struct FillingSegments: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonSizing(.flexible)
        } else {
            content
        }
    }
}
