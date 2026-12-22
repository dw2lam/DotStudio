//  SignalsSettingsSection.swift — Settings ▸ Signals: the live values When rules react to
//  (docs/signals-design.md §7). The built-ins in a line; a row per signal of the user's (where it
//  comes from, its value, how fresh, a status dot, on/off, an AI badge); Add Signal… opens the
//  editor sheet (kind, URL or file, Test with an outline to pick the value from, type and units,
//  and the API key, which goes to the Keychain only — SignalKeychain).

import AppKit
import SwiftUI

struct SignalsSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var service = SignalService.shared
    @Environment(\.layout) private var layout
    @State private var editing: Signal?
    @Environment(\.console) private var console

    var body: some View {
        let signals = model.library.signals ?? []
        Section {
            Text("Built in: weather, sun, time, battery, music")
                .settingsText(.caption).foregroundStyle(.secondary).wrapping()
            if signals.isEmpty {
                Text("Add a value from the web or a file, then use it in a When rule on the Screensaver card, or connect it to a custom scene's input in the editor.")
                    .settingsText(.body).foregroundStyle(.secondary).wrapping()
            }
            ForEach(signals) { s in
                SignalRow(signal: s, status: service.statuses[s.id], value: service.state.values[s.key],
                          used: model.library.referencedSignalKeys.contains(s.key),
                          edit: { editing = s })
            }
            FlowLayout(spacing: layout.controlGap, lineSpacing: layout.controlGap, alignment: .leading) {
                Button(scaled: "Add Signal\u{2026}") { editing = Signal(name: "") }
                    .disabled(signals.count >= Signal.maxCount)
                Button(scaled: "Open Signal Files") { Self.revealFiles(model) }
                    .help("The folder file signals read from: Shortcuts, scripts and cron can write files here")
            }
        } header: {
            SettingsHeader("Signals")
        } footer: {
            SettingsNote("DotStudio fetches a signal only while a When rule or a scene input uses it, at most every 5 minutes, and sends nothing but the address you give (with your location rounded to about 10 km only if it asks for {lat} and {lon}). API keys are kept in your Keychain.")
        }
        .sheet(item: $editing) { s in
            SignalEditorSheet(original: s, isNew: !(model.library.signals ?? []).contains { $0.id == s.id })
                .environmentObject(model)
                .environment(\.console, console)   // the sheet is its own root
                .adaptiveLayout()
        }
    }

    static func revealFiles(_ model: AppModel) {
        let dir = SignalPolicy.filesDir(model.store.baseDir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }
}

/// One signal: icon, name (+ AI), "api.waqi.info · 42 AQI · 3 min ago", a status dot, on/off.
struct SignalRow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .title3) private var iconBox: CGFloat = 20
    @ScaledLength(relativeTo: .caption) private var dot: CGFloat = 8
    let signal: Signal
    let status: SignalService.Status?
    let value: SignalValue?
    let used: Bool
    let edit: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: layout.controlGap) {
            Image(systemName: signal.kind == .web ? "globe" : "doc.text")
                .scaledFont { .scaled(.title3, $0) }
                .foregroundStyle(.secondary)
                .frame(width: iconBox)
            Button(action: edit) {
                VStack(alignment: .leading, spacing: layout.labelGap) {
                    HStack(spacing: Space.xs) {
                        Text(signal.name).settingsText(.bodyEmphasis).lineLimit(2)
                        if signal.createdByAI { AIBadge() }
                    }
                    TimelineView(.periodic(from: .now, by: 60)) { ctx in
                        Text(detail(now: ctx.date))
                            .settingsText(.caption)
                            .foregroundStyle(problem != nil ? AnyShapeStyle(console ? ConsoleInk.signalInk : .orange)
                                                            : AnyShapeStyle(.secondary))
                            .wrapping()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Edit “\(signal.name)”")
            Circle().fill(dotColor).frame(width: dot, height: dot)
                .accessibilityLabel(problem ?? (fresh ? "Up to date" : "Idle"))
            if console {
                ConsoleSwitch(isOn: Binding(get: { signal.enabled }, set: { setEnabled($0) }))
                    .accessibilityLabel("\(signal.name) on")
            } else {
                Toggle("On", isOn: Binding(get: { signal.enabled }, set: { setEnabled($0) }))
                    .labelsHidden()
                    .formSwitchSize()
                    .accessibilityLabel("\(signal.name) on")
            }
        }
    }

    @Environment(\.consoleSettings) private var console

    private var fresh: Bool { value?.isFresh() == true && value?.error == nil }

    /// What's wrong, in a few words (nil = nothing).
    private var problem: String? {
        guard signal.enabled else { return nil }
        if signal.auth != nil {
            switch status?.key {
            case .needsReentry?, .missing?, .failed?: return SignalService.keyStatusText(status!.key!)
            default: break
            }
        }
        return value?.error ?? status?.error
    }

    private var dotColor: Color {
        if !signal.enabled || !used { return Color.secondary.opacity(0.4) }
        if problem != nil { return console ? ConsoleInk.amber : .orange }
        return fresh ? (console ? ConsoleInk.green : .green) : Color.secondary.opacity(0.4)
    }

    private func detail(now: Date) -> String {
        var parts = [signal.whereFrom]
        if !signal.enabled { parts.append("Off"); return parts.joined(separator: " · ") }
        if let v = value, v.hasValue { parts.append(v.display(type: signal.valueType, unit: signal.unit)) }
        if let at = value?.at, value?.hasValue == true {
            let mins = Int(max(0, now.timeIntervalSince1970 - at) / 60)
            parts.append(mins < 1 ? "just now" : mins < 60 ? "\(mins) min ago"
                         : RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: at), relativeTo: now))
        }
        if let p = problem { parts.append(p) }
        else if !used { parts.append("Not used yet") }
        else if value?.hasValue != true { parts.append("Waiting for the first value") }
        return parts.joined(separator: " · ")
    }

    private func setEnabled(_ on: Bool) {
        guard let i = model.library.signals?.firstIndex(where: { $0.id == signal.id }) else { return }
        model.library.signals?[i].enabled = on
        model.save()
    }
}

/// "AI" beside something an assistant made (like BetaTag, accent-tinted).
struct AIBadge: View {
    @Environment(\.console) private var console

    var body: some View {
        if console {
            // Console: a small printed tag, as the hub's (no accent outline)
            ConsoleTag(text: "AI").fixedSize().accessibilityLabel("Made by AI")
        } else {
            classic
        }
    }

    private var classic: some View {
        Label("AI", systemImage: "sparkles")
            .labelStyle(.titleAndIcon)
            .textRole(.badge)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("Made by AI")
    }
}
