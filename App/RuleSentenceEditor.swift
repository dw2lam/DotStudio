//  RuleSentenceEditor.swift — a When rule as one sentence (its test, a time of day, its style), with
//  its pop-ups, fields and buttons in both looks.

import SwiftUI

/// [Signal ▾] [is above ▾] [value] [any time ▾] → play [Style ▾], then Save.
struct RuleSentenceEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @Binding var draft: RuleDraft
    let onDone: () -> Void
    @State private var problem: String?

    var body: some View {
        let lib = model.library
        let info = lib.signalInfo(draft.signal)
        VStack(alignment: .leading, spacing: layout.controlGap) {
            FlowLayout(spacing: layout.controlGap, lineSpacing: layout.controlGap, alignment: .leading) {
                Text("When").textRole(console ? .consoleBody : .body)
                DropdownMenu(title: "Signal") {
                    RuleMenus.signals(lib) { draft.pick($0, in: lib) }
                } label: { RuleMenuLabel(title: info?.name ?? "Signal") }
                .modifier(RuleMenuStyle())
                .fixedSize()
                valueControls(info)
                DropdownMenu(title: "Time of day") {
                    RuleMenus.timeOfDay { draft.timeOfDay = $0 }
                } label: { RuleMenuLabel(title: timeLabel) }
                .modifier(RuleMenuStyle())
                .fixedSize()
                Text("play").textRole(console ? .consoleBody : .body)
                DropdownMenu(title: "Style") {
                    StyleMenu.entries(model, current: draft.style) { draft.style = $0 }
                } label: { RuleMenuLabel(title: draft.style.flatMap { model.preset($0)?.name } ?? "Style") }
                .modifier(RuleMenuStyle())
                .fixedSize()
            }
            if let extras {
                Text(extras)
                    .textRole(console ? .consoleBodySmall : .caption).foregroundStyle(.secondary).wrapping()
            }
            TextField("Name (optional)", text: $draft.name)
                .modifier(RuleFieldStyle())
            if let problem {
                Text(problem).textRole(console ? .consoleBodySmall : .caption)
                    .foregroundStyle(console ? ConsoleInk.signalInk : .orange).wrapping()
            }
            HStack(spacing: layout.controlGap) {
                if lib.rules?.contains(where: { $0.id == draft.id }) == true {
                    Button(scaled: "Delete") { model.deleteRule(draft.id); onDone() }
                        .modifier(RuleKeyStyle())
                }
                Spacer(minLength: 0)
                Button(scaled: "Cancel") { onDone() }
                    .modifier(RuleKeyStyle())
                Button(scaled: "Save") {
                    if let why = model.saveRule(draft.rule(in: lib)) { problem = why } else { onDone() }
                }
                .modifier(RuleKeyStyle(tint: .signal))
                .keyboardShortcut(.defaultAction)
                .disabled(draft.style == nil)
            }
        }
        .padding(layout.controlGap)
        .background {
            if console {
                // Console: a module on the surface colour with a hairline edge
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ConsoleInk.surface)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(ConsoleInk.hairline, lineWidth: 1))
            } else {
                RoundedRectangle(cornerRadius: Radius.s, style: .continuous).fill(Color.primary.opacity(0.05))
            }
        }
    }

    private var timeLabel: String {
        switch draft.timeOfDay { case "day": return "by day"; case "night": return "only at night"; default: return "any time" }
    }

    /// "…and 2 more tests and 1 more style, kept as they are."
    private var extras: String? {
        var parts: [String] = []
        if draft.extraTests > 0 { parts.append("\(draft.extraTests) more test\(draft.extraTests == 1 ? "" : "s")") }
        if draft.extraStyles > 0 { parts.append("\(draft.extraStyles) more style\(draft.extraStyles == 1 ? "" : "s")") }
        return parts.isEmpty ? nil : "…and " + parts.joined(separator: " and ") + ", kept as they are."
    }

    /// How the test compares (RuleText's words; an assistant's rule can use any of them).
    private var comparison: String {
        switch draft.op {
        case .gt: return "is above"
        case .gte: return "is at least"
        case .lt: return "is below"
        case .lte: return "is at most"
        case .eq, .in: return "is"
        case .neq: return "isn't"
        case .between: return "is between"
        }
    }

    /// After the field: "and 30" of a range, "or 5 or 9" of several values.
    private var moreValues: String? {
        guard draft.op == .between || draft.op == .in, !draft.moreValues.isEmpty else { return nil }
        let link = draft.op == .between ? "and " : "or "
        return draft.moreValues.map { link + $0.display }.joined(separator: " ")
    }

    @ViewBuilder
    private func valueControls(_ info: (name: String, type: SignalValueType, unit: String?, range: ClosedRange<Double>?, options: [String]?)?) -> some View {
        switch info?.type ?? .number {
        case .number:
            DropdownMenu(title: "Comparison") {
                MenuEntry.button("is above") { draft.op = .gt }
                MenuEntry.button("is below") { draft.op = .lt }
            } label: { RuleMenuLabel(title: comparison) }
            .modifier(RuleMenuStyle())
            .fixedSize()
            HStack(spacing: Space.xxs) {
                TextField("Value", value: $draft.number, format: .finiteNumber)
                    .modifier(RuleFieldStyle())
                    .frame(width: layout.scaled(64))
                if let moreValues { Text(moreValues).textRole(console ? .consoleBody : .body) }
                if let u = info?.unit, !u.isEmpty { Text(u).textRole(console ? .consoleBody : .body).foregroundStyle(.secondary) }
            }
        case .bool:
            DropdownMenu(title: "Value") {
                MenuEntry.button("is yes") { draft.yes = true }
                MenuEntry.button("is no") { draft.yes = false }
            } label: { RuleMenuLabel(title: draft.yes ? "is yes" : "is no") }
            .modifier(RuleMenuStyle())
            .fixedSize()
        case .string:
            if let opts = info?.options {
                DropdownMenu(title: "Values") {
                    opts.map { o in
                        MenuEntry.toggle(RuleText.word(o), isOn: draft.words.contains(o)) { on in
                            if on, draft.op == .neq { draft.words = [o] }      // "isn't" one word
                            else if on { draft.words.insert(o) } else if draft.words.count > 1 { draft.words.remove(o) }
                        }
                    }
                } label: { RuleMenuLabel(title: draft.words.count > 1 ? "is one of" : comparison) }
                .modifier(RuleMenuStyle())
                .fixedSize()
                Text(draft.words.sorted().map(RuleText.word).joined(separator: " or "))
                    .textRole(console ? .consoleBody : .body).foregroundStyle(.secondary)
            } else {
                Text(comparison).textRole(console ? .consoleBody : .body)
                TextField("Word", text: $draft.text)
                    .modifier(RuleFieldStyle())
                    .frame(width: layout.scaled(96))
                if let moreValues { Text(moreValues).textRole(console ? .consoleBody : .body) }
            }
        }
    }
}

// MARK: - Console pieces

/// The rule editor's menus as items (MenuEntry): its pop-ups in either look, and UIShots.
enum RuleMenus {
    /// When ▸ the signal: the built-ins, then the user's own.
    @MenuBuilder
    static func signals(_ lib: Library, pick: @escaping (String) -> Void) -> [MenuEntry] {
        MenuEntry.section("Built in") {
            BuiltInSignals.all.map { b in MenuEntry.button(b.name) { pick(b.id) } }
        }
        let mine = lib.signals ?? []
        if !mine.isEmpty {
            MenuEntry.section("Yours") { mine.map { s in MenuEntry.button(s.name) { pick(s.key) } } }
        }
    }

    /// …any time / by day / only at night.
    @MenuBuilder
    static func timeOfDay(_ set: @escaping (String?) -> Void) -> [MenuEntry] {
        MenuEntry.button("any time") { set(nil) }
        MenuEntry.button("by day") { set("day") }
        MenuEntry.button("only at night") { set("night") }
    }
}

/// A pop-up's title: Classic's plain title (the stock pop-up draws its own arrows); Console's
/// title and up-down chevron on a key (ConsoleMenuPicker's look).
private struct RuleMenuLabel: View {
    let title: String
    @Environment(\.console) private var console
    var body: some View {
        if console {
            HStack(spacing: Space.xs) {
                Text(title).textRole(.consoleBody).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ConsoleInk.legend)
            }
        } else {
            Text(title)
        }
    }
}

/// Console: a pop-up as a grey key (its own chevron, no stock indicator).
private struct RuleMenuStyle: ViewModifier {
    @Environment(\.console) private var console
    func body(content: Content) -> some View {
        if console {
            content
                .menuStyle(.button)
                .buttonStyle(.keycap(padding: HubMetrics.smallKey))
                .menuIndicator(.hidden)
        } else {
            content
        }
    }
}

/// Console: a button as a key (`tint` for Save); Classic's stock button.
struct RuleKeyStyle: ViewModifier {
    var tint: ConsoleKeycapStyle.Tint = .plain
    @Environment(\.console) private var console
    func body(content: Content) -> some View {
        if console {
            content.buttonStyle(.keycap(tint, padding: HubMetrics.smallKey))
                .environment(\.consoleSettings, true)   // Button(scaled:) prints a key legend
        } else {
            content
        }
    }
}

/// A text field: the stock rounded field (Classic); the inspector's recessed well (Console).
private struct RuleFieldStyle: ViewModifier {
    @Environment(\.console) private var console
    func body(content: Content) -> some View {
        if console { content.modifier(InspectorTextFieldStyle()) } else { content.textFieldStyle(.roundedBorder) }
    }
}
