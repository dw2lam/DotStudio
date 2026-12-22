//  ParamRows.swift — an effect's parameters in the inspector: menus, switches, sliders, and
//  Console's bank of dials.

import SwiftUI

/// A set of parameters, in the inspector's rows. Classic: one `ParamRow` each, in order.
/// Console: the numeric ones (`ParamSpec.isDial`) as a bank of dials first — a fader is
/// never shown for a parameter that has a dial — then the menus and switches as rows.
struct ParamGroup: View {
    let specs: [ParamSpec]
    let value: (ParamSpec) -> Binding<Double>
    @Environment(\.console) private var console

    var body: some View {
        if console {
            let dials = specs.filter(\.isDial)
            if !dials.isEmpty {
                ConsoleDialBank(specs: dials, value: value)
            }
            ForEach(specs.filter { !$0.isDial }) { spec in
                ParamRow(spec: spec, value: value(spec))
            }
        } else {
            ForEach(specs) { spec in
                ParamRow(spec: spec, value: value(spec))
            }
        }
    }
}

extension ParamSpec {
    /// A setting turned on a dial (Console): a number with some travel — not a menu or a switch.
    var isDial: Bool { options == nil && !isToggle && max > min }
}

/// Console: a style's numeric settings as rotary dials (ConsoleKnob) — the caps cycle blue,
/// green, white, orange in the settings' order, up to four a row (ConsoleDialGrid), the value
/// above each and its name below — ruled by a hairline under the bank like the rows after it.
struct ConsoleDialBank: View {
    let specs: [ParamSpec]
    let value: (ParamSpec) -> Binding<Double>
    @Environment(\.layout) private var layout

    var body: some View {
        ConsoleDialGrid(maxColumns: 4, spacing: Space.xxs, rowSpacing: layout.itemGap) {
            ForEach(Array(specs.enumerated()), id: \.element.key) { i, spec in
                ConsoleKnob(label: spec.label, value: value(spec), range: spec.min...spec.max,
                            step: spec.step, defaultValue: spec.def, colorIndex: i,
                            format: { ParamRow.format(spec, $0) })
                    .contextMenu {
                        let v = value(spec)
                        Button("Reset \(spec.label) to \(ParamRow.format(spec, spec.def))") { v.wrappedValue = spec.def }
                            .disabled(abs(v.wrappedValue - spec.def) <= 1e-6)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.s)
        .padding(.bottom, Space.s)
        .overlay(alignment: .bottom) {
            Rectangle().fill(ConsoleInk.hairline).frame(height: 1).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dials")
    }
}

/// One parameter: menu, switch, or labeled slider with a readable value and reset —
/// all in the same label column + control column.
struct ParamRow: View {
    let spec: ParamSpec
    @Binding var value: Double
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .caption) private var valueColumn: CGFloat = InspectorMetrics.valueColumn
    @Environment(\.console) private var console

    var body: some View {
        let _ = Perf.body("ParamRow")
        if console {
            consoleRow
        } else {
            classic
        }
    }

    /// Console: the design's row — a pop-up key, an inset switch (at the row's end) or a fader.
    private var consoleRow: some View {
        InspectorRow(label: spec.label) {
            if let options = spec.options {
                InspectorMenu(title: spec.label,
                              selection: Binding(get: { Int(value.rounded()) }, set: { value = Double($0) }),
                              options: options.enumerated().map { ($0.element, $0.offset) })
            } else if spec.isToggle {
                InspectorSwitch(label: spec.label, isOn: Binding(get: { value > 0.5 }, set: { value = $0 ? 1 : 0 }))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                InspectorFader(label: spec.label, value: $value, range: spec.min...spec.max, step: spec.step,
                              defaultValue: spec.def, format: format)
            }
        }
        .contextMenu {
            Button("Reset \(spec.label) to \(format(spec.def))") { value = spec.def }
                .disabled(abs(value - spec.def) <= 1e-6)
        }
    }

    private var classic: some View {
        InspectorRow(label: spec.label) {
            if let options = spec.options {
                InspectorMenu(title: spec.label,
                              selection: Binding(get: { Int(value.rounded()) }, set: { value = Double($0) }),
                              options: options.enumerated().map { ($0.element, $0.offset) })
            } else if spec.isToggle {
                Toggle(spec.label, isOn: Binding(get: { value > 0.5 }, set: { value = $0 ? 1 : 0 }))
                    .labelsHidden()
                    .adaptiveControlSize(.small)
            } else {
                HStack(spacing: layout.controlGap) {
                    Group {
                        if spec.step > 0 {
                            Slider(value: $value, in: spec.min...spec.max, step: spec.step)
                        } else {
                            Slider(value: $value, in: spec.min...spec.max)
                        }
                    }
                    // The row's label is a separate Text: name the slider and speak its readout.
                    .accessibilityLabel(spec.label)
                    .accessibilityValue(formatted)
                    HStack(spacing: layout.labelGap) {
                        Text(formatted)
                            .textRole(.value).foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(width: valueColumn, alignment: .trailing)
                        // Every slider row has its reset in the same slot, so the value column
                        // and the row's right edge line up whatever has been changed; at the
                        // default it is a faint, disabled glyph.
                        let isDefault = abs(value - spec.def) <= 1e-6
                        Button { value = spec.def } label: {
                            Image(systemName: "arrow.counterclockwise").textRole(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .opacity(isDefault ? 0.3 : 1)
                        .disabled(isDefault)
                        .help(isDefault ? "At its default (\(format(spec.def)))" : "Reset to \(format(spec.def))")
                        .accessibilityLabel("Reset \(spec.label)")
                        .accessibilityValue(isDefault ? "At its default" : "Default \(format(spec.def))")
                    }
                }
                .adaptiveControlSize(.small)
            }
        }
    }

    private var formatted: String { format(value) }

    private func format(_ v: Double) -> String { Self.format(spec, v) }

    /// A value as the inspector shows it: degrees for angles, whole numbers for wide ranges,
    /// a percentage for 0…1, else two decimals.
    static func format(_ spec: ParamSpec, _ v: Double) -> String {
        let key = spec.key.lowercased()
        if key == "angle" || spec.label.lowercased().contains("angle") {
            return String(format: "%.0f°", v * 180 / .pi)
        }
        if key == "exposure" && spec.min < 0 {   // (Adjust) in stops, signed: fits the readout column
            return abs(v) < 0.05 ? "0" : String(format: "%+.1f", v)
        }
        if spec.step >= 1 || spec.max - spec.min >= 20 { return String(format: "%.0f", v) }
        if spec.max <= 1.0 && spec.min >= 0 { return String(format: "%.0f%%", v * 100) }
        return String(format: "%.2f", v)
    }
}
