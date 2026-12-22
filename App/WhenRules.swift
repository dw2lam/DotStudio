//  WhenRules.swift — "When ⟨condition⟩, play ⟨style⟩" on the Screensaver card (docs/signals-design.md
//  §7): the When key (its menu and its popover editor), and AppModel's rule edits; a rule's
//  sentence is RuleSentenceEditor.swift. The rules are stored in library.json (Library.rules,
//  Shared/Signals/PlayRule.swift); the app's SignalService decides which one plays and every
//  host follows its lease.
//  Console (\.console): the popover on the panel colour, rules as ruled rows with a printed
//  tag, a Console switch and an edit key; the sentence editor's pop-ups, fields and buttons
//  as keys and wells (the Signal editor's look). Classic unchanged.

import SwiftUI

// MARK: - Model edits

extension AppModel {
    /// Add or replace a rule (the user's own). nil = saved; else why not.
    @discardableResult
    func saveRule(_ r: PlayRule) -> String? {
        var lib = library
        if let why = lib.upsertRule(r) { return why }
        Breadcrumbs.note("When rule saved: \(r.name)")
        library = lib
        save()
        SignalService.shared.evaluate()
        return nil
    }

    func deleteRule(_ id: UUID) {
        guard library.deleteRule(id) else { return }
        save()
        SignalService.shared.evaluate()
    }

    func setRuleEnabled(_ id: UUID, _ on: Bool) {
        guard let i = library.rules?.firstIndex(where: { $0.id == id }) else { return }
        library.rules?[i].enabled = on
        save()
        SignalService.shared.evaluate()
    }
}

// MARK: - The card's key

/// When · "Snow day" / "2 rules" / "Off": its LED lit while a rule plays. The menu toggles each
/// rule and opens the editor.
struct WhenKey: View {
    @EnvironmentObject var model: AppModel
    @State private var editing = false

    var body: some View {
        let rules = model.library.rules ?? []
        let active = model.activeRule
        let values: [String] = active.map { [RuleText.short($0, in: model.library), "On"] }
            ?? (rules.isEmpty ? ["Off"] : [rules.count == 1 ? "1 rule" : "\(rules.count) rules", "\(rules.count)"])
        return DropdownMenu(title: "When rules") {
            Self.entries(model) { DispatchQueue.main.async { editing = true } }
        } label: {
            PanelKeyLabel(symbol: "arrow.triangle.branch", title: "When", values: values, indicator: .menuLED(active != nil))
        }
        .panelKeyMenu()
        .help(active.map { "Playing now because of “\(RuleText.short($0, in: model.library))” — \(RuleText.condition($0.when, in: model.library))" }
              ?? "Play a style when something happens — snow, low battery, a value you watch")
        .accessibilityLabel("When rules")
        .accessibilityValue(values[0])
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            WhenRulesEditor()
                .adaptiveLayout()
        }
    }

    /// The key's menu: Edit When Rules…, then each rule as a switch.
    @MenuBuilder
    static func entries(_ model: AppModel, edit: @escaping () -> Void) -> [MenuEntry] {
        let rules = model.library.rules ?? []
        MenuEntry.button("Edit When Rules\u{2026}", edit)
        if !rules.isEmpty {
            MenuEntry.section("Rules") {
                rules.map { r in
                    MenuEntry.toggle(RuleText.short(r, in: model.library) + " \u{2192} " + playName(r, model),
                                     isOn: r.enabled) { model.setRuleEnabled(r.id, $0) }
                }
            }
        }
    }

    private static func playName(_ r: PlayRule, _ model: AppModel) -> String {
        let names = r.play.compactMap { model.preset($0)?.name }
        return names.count <= 1 ? (names.first ?? "—") : "\(names.count) styles"
    }
}

// MARK: - The editor (a popover)

struct WhenRulesEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    /// The rule being written (a new one, or a copy of one to change).
    @State private var draft: RuleDraft?

    var body: some View {
        let rules = model.library.rules ?? []
        let width = layout.popoverWidth
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: layout.labelGap) {
                Text("When Rules").textRole(console ? .consoleHeadline : .headline).wrapping()
                Text("Play a style when something happens. The first rule that matches wins; a display with its own style keeps it.")
                    .textRole(console ? .consoleBodySmall : .caption).foregroundStyle(.secondary).wrapping()
            }
            .padding(layout.cardPadding)
            if console { ConsoleHairline() } else { Divider() }
            ScrollView {
                VStack(alignment: .leading, spacing: layout.itemGap) {
                    if rules.isEmpty && draft == nil {
                        Text("No rules yet.").textRole(console ? .consoleBody : .body).foregroundStyle(.secondary)
                    }
                    ForEach(rules) { r in
                        if draft?.id == r.id {
                            RuleSentenceEditor(draft: binding, onDone: { draft = nil })
                        } else {
                            RuleChipRow(rule: r, active: model.activeRule?.id == r.id,
                                        edit: { draft = RuleDraft(r, in: model.library) })
                        }
                    }
                    if let d = draft, !rules.contains(where: { $0.id == d.id }) {
                        RuleSentenceEditor(draft: binding, onDone: { draft = nil })
                    }
                    if draft == nil {
                        Button(scaled: "Add Rule\u{2026}") { draft = RuleDraft(new: model.library) }
                            .modifier(RuleKeyStyle())
                            .disabled(rules.count >= PlayRule.maxCount || model.library.presets.isEmpty)
                    }
                }
                .padding(layout.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: width.lowerBound, idealWidth: min(max(layout.scaled(440), width.lowerBound), width.upperBound),
               maxWidth: width.upperBound, minHeight: layout.scaled(240), idealHeight: layout.scaled(380), maxHeight: .infinity)
        .modifier(WhenConsolePanel())
    }

    private var binding: Binding<RuleDraft> {
        Binding(get: { draft ?? RuleDraft(new: model.library) }, set: { draft = $0 })
    }
}

/// Console: the popover on the panel colour with the Console inks (Classic: the popover's own).
private struct WhenConsolePanel: ViewModifier {
    @Environment(\.console) private var console
    func body(content: Content) -> some View {
        if console {
            content
                .background(ConsoleInk.panel)
                .presentationBackground(ConsoleInk.panel)
                .foregroundStyle(ConsoleInk.ink, ConsoleInk.legend)
        } else {
            content
        }
    }
}

/// One rule as a chip: "❄ Snow day → Golden Hour", its sentence, on/off, edit.
struct RuleChipRow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let rule: PlayRule
    let active: Bool
    let edit: () -> Void

    var body: some View {
        if console { consoleBody } else { classicBody }
    }

    /// Console: a ruled row — the rule as a printed tag (its symbol, "Snow day → Aurora"; an
    /// orange edge and a lit PLAYING light while it plays), its sentence under it in the legend
    /// grey, a Console switch and an edit key at the end.
    private var consoleBody: some View {
        let lib = model.library
        let names = rule.play.compactMap { model.preset($0)?.name }
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        return HStack(alignment: .center, spacing: layout.controlGap) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: Space.xs) {
                    Label {
                        Text(RuleText.short(rule, in: lib) + " \u{2192} " + (names.count == 1 ? names[0] : "\(names.count) styles"))
                            .lineLimit(2)
                    } icon: {
                        Image(systemName: RuleText.symbol(rule, in: lib)).foregroundStyle(ConsoleInk.legend)
                    }
                    .textRole(.consoleBodySmallEmphasis)
                    .foregroundStyle(ConsoleInk.ink)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, Space.xxs)
                    .background(shape.fill(active ? ConsoleInk.signal.opacity(0.16) : ConsoleInk.keyFace))
                    .overlay(shape.strokeBorder(active ? ConsoleInk.signal : ConsoleInk.hairline, lineWidth: 1))
                    .opacity(rule.enabled ? 1 : 0.55)
                    if active {
                        ConsoleLED(on: true, color: ConsoleInk.signal, label: "Playing")
                    }
                }
                Text("When " + RuleText.condition(rule.when, in: lib))
                    .textRole(.consoleBodySmall).foregroundStyle(ConsoleInk.legend).wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ConsoleSwitch(isOn: Binding(get: { rule.enabled }, set: { model.setRuleEnabled(rule.id, $0) }))
                .accessibilityLabel("\(rule.name) on")
            Button(action: edit) {
                Image(systemName: "pencil").scaledFont { .scaled(points: 11, $0, weight: .semibold) }
            }
            .buttonStyle(.keycap(padding: HubMetrics.squareKey))
            .help("Change this rule").accessibilityLabel("Edit \(rule.name)")
        }
        .padding(.bottom, Space.s)
        .overlay(alignment: .bottom) { ConsoleHairline() }
    }

    private var classicBody: some View {
        let lib = model.library
        let names = rule.play.compactMap { model.preset($0)?.name }
        return HStack(alignment: .center, spacing: layout.controlGap) {
            VStack(alignment: .leading, spacing: layout.labelGap) {
                HStack(spacing: Space.xs) {
                    Label {
                        Text(RuleText.short(rule, in: lib) + " \u{2192} " + (names.count == 1 ? names[0] : "\(names.count) styles"))
                            .lineLimit(2)
                    } icon: {
                        Image(systemName: RuleText.symbol(rule, in: lib))
                    }
                    .textRole(.bodyEmphasis)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, Space.xxs)
                    .background(Capsule().fill(active ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.06)))
                    .opacity(rule.enabled ? 1 : 0.55)
                    if active {
                        Text("Playing").textRole(.badge).foregroundStyle(Color.accentColor)
                    }
                }
                Text("When " + RuleText.condition(rule.when, in: lib))
                    .textRole(.caption).foregroundStyle(.secondary).wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("On", isOn: Binding(get: { rule.enabled }, set: { model.setRuleEnabled(rule.id, $0) }))
                .toggleStyle(.switch).labelsHidden().adaptiveControlSize(.mini)
                .accessibilityLabel("\(rule.name) on")
            Button(action: edit) { Image(systemName: "pencil") }
                .buttonStyle(.borderless).help("Change this rule").accessibilityLabel("Edit \(rule.name)")
        }
    }
}
