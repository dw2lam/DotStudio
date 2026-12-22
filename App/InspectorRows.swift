//  InspectorRows.swift — the inspector's shared pieces: its metrics, the label + control row,
//  color wells, segmented choices and pop-ups. The layout grid is described in Inspector.swift.

import SwiftUI

// MARK: - Shared metrics

/// Fixed design lengths the inspector rows share, at the default text size. Each view
/// reads them through `@ScaledLength`, so they grow with the text. (Layout.swift has no
/// per-row inspector tokens; these are on the 4-pt grid and live here.)
enum InspectorMetrics {
    /// The eye toggle's column; also the indent of an effect's parameters (+ iconGap),
    /// so parameter labels line up with the effect's name.
    static let eyeColumn: CGFloat = 20
    /// Parameter labels ("Lake Reflection" is 87 pt at 12 pt). `layout.formLabelWidth`
    /// grows at only half the text rate, which is too slow for a text column.
    static let labelColumn: CGFloat = 92
    /// Slider value readouts ("100%" is 27 pt at 10 pt).
    static let valueColumn: CGFloat = 40
    /// One color well plus its caption underneath.
    static let wellColumn: CGFloat = 64
    /// Disclosure chevron and "…" menu glyph boxes at the end of an effect row.
    static let glyphColumn: CGFloat = 16
    /// A regular stock segmented control's height at the default text size; the
    /// role-sized segments keep that proportion to their titles.
    static let segmentHeight: CGFloat = Space.grid(6)   // 24
}

extension LayoutMetrics {
    /// Between parameter rows. When a row stacks (label above its control, `labelGap`
    /// apart), rows sit a full item gap apart so each label reads with its own control.
    var inspectorRowGap: CGFloat { prefersStacking ? itemGap : controlGap }
}

extension TextRole {
    /// Section headers inside the inspector list ("Effects", "Motion"): 11 pt semibold,
    /// the size macOS gives inset-list headers.
    static let inspectorSection = TextRole(style: .subheadline, weight: .semibold)
    /// The small outlined "SCENE" tag after a scene layer's name.
    static let inspectorTag = TextRole(style: .caption2, weight: .bold, tracking: 0.6, uppercase: true)
    /// A small (`.small` control size) button's title: 11 pt, the stock small-control font.
    static let inspectorSmallControl = TextRole(style: .subheadline)
}

/// A button title (and symbol) that follows the text size. On macOS a stock control keeps
/// its own 13-pt title (11 pt small) at every text size, and `adaptiveControlSize` only
/// grows the bezel; but a Label/Text that carries its own font is drawn at that font, and
/// the bezel grows to fit. At the default size the role IS the stock font, so nothing
/// changes there. `role`: `.body` for regular and larger controls, `.inspectorSmallControl`
/// for small ones.
struct ScaledControlLabel: View {
    let title: String
    var systemImage: String? = nil
    var role: TextRole = .body

    var body: some View {
        if let systemImage {
            Label { Text(title) } icon: { Image(systemName: systemImage) }
                .textRole(role)
        } else {
            Text(title).textRole(role)
        }
    }
}

/// The inspector's one rule for a segmented choice (Effects | Source tabs, the source
/// kind, media scaling): it spans its column and never runs past it, and stacked choices
/// share one height.
///
/// (Until 1.4.3 the stock control was used where it fits; now always the drawn one, SegmentTrack.)
/// On the macOS 26/27 SDK its segments are each as wide as the widest title and it never
/// shrinks (the 4-way Kind control is 342 pt, 294 pt even when small, against a 288-pt
/// column), so otherwise — and from .xxLarge at every width, since a stock control keeps
/// 13-pt titles while `adaptiveControlSize` grows its bezel and the text around it is 1.2×
/// and up — it draws `SegmentTrack`: the same track, at the same height, with `.body`-role
/// titles; equal segments, then title-sized ones, then a column, so a title never shrinks,
/// truncates or breaks mid-word.
struct SegmentedChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.console) private var console

    var body: some View {
        // Always the drawn control. Measuring the stock one against it (a ViewThatFits that
        // could swap an AppKit segmented control in and out as the width settled) is the
        // pattern that crashed on macOS 26 inside the inspector's list — see ColorWellsRow.
        if console {
            InspectorSegments(title: title, selection: $selection, options: options)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            SegmentTrack(title: title, selection: $selection, options: options, sizesToTitles: true,
                         animation: reduceMotion ? Motion.reduced : .easeOut(duration: 0.18))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension VerticalAlignment {
    /// The vertical centre of a color well, so a row's label lines up with the wells
    /// rather than with the wells + captions underneath them.
    private enum WellCenter: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    static let wellCenter = VerticalAlignment(WellCenter.self)
}

/// The inspector's form row: a label column, then the control. Stacks (label above a
/// full-width control) when the text is big enough that the two can't share a line.
struct InspectorRow<Control: View>: View {
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .callout) private var labelColumn: CGFloat = InspectorMetrics.labelColumn
    let label: String
    var alignment: VerticalAlignment = .center
    /// Console: the legend above a full-width control at every size (segment keys).
    var consoleStacked = false
    @ViewBuilder var control: Control

    @Environment(\.console) private var console

    var body: some View {
        if console {
            ConsoleInspectorRow(label: label, stacked: consoleStacked) { control }
        } else {
            classic
        }
    }

    private var classic: some View {
        let stacked = layout.prefersStacking
        return AdaptiveStack(rowAlignment: alignment, columnAlignment: .leading,
                      spacing: stacked ? layout.labelGap : layout.controlGap) {
            Text(label)
                .textRole(.callout)
                .truncating(label, lines: 2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: stacked ? nil : labelColumn, alignment: .leading)
            control
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Color wells in a row, each with its caption underneath, in fixed scaled columns so the
/// wells line up from one Colors row to the next. Shared by effect rows and the gradient
/// source. `accessory` sits after the wells (the gradient's swap button).
struct ColorWellsRow<Accessory: View>: View {
    struct Well {
        let title: String
        let color: Binding<Color>
    }

    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .caption2) private var wellColumn: CGFloat = InspectorMetrics.wellColumn
    var label = "Colors"
    let wells: [Well]
    @ViewBuilder var accessory: Accessory

    @Environment(\.console) private var console

    var body: some View {
        if console {
            // Console: the design's small swatches with their names, opening the colour panel
            // (no AppKit colour well in the list at all).
            InspectorRow(label: label) {
                FlowLayout(spacing: layout.controlGap, lineSpacing: layout.labelGap) {
                    ForEach(wells.indices, id: \.self) { i in
                        ConsoleColorWell(title: wells[i].title, color: wells[i].color)
                    }
                    accessory
                }
            }
        } else {
            classic
        }
    }

    private var classic: some View {
        InspectorRow(label: label, alignment: .wellCenter) {
            // Row or column by the text size (AdaptiveStack), never by measuring: the wells are
            // AppKit color wells, and a ViewThatFits flipping between two copies of them inside
            // the inspector's list re-created them in the middle of the window's layout, round
            // and round — on macOS 26 that ended in AppKit's display-cycle exception (a crash on
            // opening any style with colours).
            AdaptiveStack(rowAlignment: .wellCenter, columnAlignment: .leading, spacing: layout.controlGap) {
                ForEach(wells.indices, id: \.self) { i in
                    let well = wells[i]
                    VStack(alignment: .leading, spacing: layout.labelGap) {
                        ColorPicker(well.title, selection: well.color)
                            .labelsHidden()
                            .adaptiveControlSize()
                            .alignmentGuide(.wellCenter) { $0[VerticalAlignment.center] }
                        Text(well.title)
                            .textRole(.caption2)
                            .foregroundStyle(.secondary)
                            .truncating(well.title, lines: 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: wellColumn, alignment: .leading)
                    .help(well.title)
                }
                accessory
            }
        }
    }
}

extension ColorWellsRow where Accessory == EmptyView {
    init(label: String = "Colors", wells: [Well]) {
        self.init(label: label, wells: wells) { EmptyView() }
    }
}

/// The inspector's pop-up: the same capsule track as `SegmentedChoice` (fills, height, `.body`
/// title that follows the text size), spanning the control column, with the up-down chevrons
/// of a pop-up — so a Frame rate or a Layout menu sits in the panel like its other controls
/// rather than as a stock white box. The menu itself is the stock checkmarked list.
struct InspectorMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    @Environment(\.console) private var console

    var body: some View {
        if console {
            ConsolePopupKey(title: title, selection: $selection, options: options)
        } else {
            classic
        }
    }

    private var classic: some View {
        let current = options.first { $0.value == selection }?.title ?? ""
        return Menu {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i].title).tag(options[i].value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            InspectorMenuLabel(text: current)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .help("\(title): \(current)")
        .accessibilityLabel(title)
        .accessibilityValue(current)
    }
}

/// The classic face of the inspector's pop-ups (`InspectorMenu`, `SignalPickerMenu`): the current
/// choice and the chevrons on the capsule track. `dim`: nothing is chosen yet. `minimumScale`: how
/// far the title may shrink before it truncates.
struct InspectorMenuLabel: View {
    let text: String
    var dim = false
    var minimumScale: CGFloat = 1
    @ScaledLength(relativeTo: .body) private var height: CGFloat = InspectorMetrics.segmentHeight

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: height / 2, style: .continuous)
        HStack(spacing: Space.xs) {
            Text(text)
                .textRole(.body)
                .foregroundStyle(dim ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(minimumScale)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .textRole(.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, height / 2)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(shape.fill(Color.primary.opacity(0.078)))
        .contentShape(shape)
    }
}
