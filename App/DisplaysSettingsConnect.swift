//  DisplaysSettingsConnect.swift — what the Screensaver card and the menu bar say about displays
//  (issue #7), one thing at a time, never a nag loop:
//    1. a new display (Ask): "<Name> connected. DotStudio isn't its screensaver yet."
//       [Set Up] [Use Same as Others] [Not Now] — once per display;
//    2. a saved setup came back: "Switched to Home desk" — once, it fades after a while;
//    3. DotStudio is the screensaver on some displays but not this one (macOS keeps the choice
//       per display and Space): "Not set on LG HDR 4K" with Show Me How — a status, not a prompt.
//  The model is DisplaySetupCenter (DisplaysSettingsModel.swift).

import SwiftUI

/// The Screensaver card's displays line (its banner slot), in both looks.
struct DisplaysBanner: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Kind: Equatable {
        case newDisplay(DisplayInfo)
        case switched(String)
        case notSet([String])
    }

    private var kind: Kind? {
        if let d = center.newDisplay { return .newDisplay(d) }
        if let note = center.switchNote { return .switched(note) }
        let missing = center.notChosenNames
        if model.setupStatus == .ready, !missing.isEmpty { return .notSet(missing) }
        return nil
    }

    var body: some View {
        Group {
            if let kind {
                content(kind)
                    .padding(.top, layout.itemGap)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: kind)
    }

    @ViewBuilder private func content(_ kind: Kind) -> some View {
        switch kind {
        case .newDisplay(let d):
            NewDisplayCard(display: d)
        case .switched(let text):
            line(symbol: "display.2", text: text, action: nil) { center.dismissSwitchNote() }
        case .notSet(let names):
            line(symbol: "exclamationmark.triangle", text: "Not set on \(Self.list(names))",
                 action: ("Show Me How", { SetupGuidePanel.shared.show(model: model, on: DisplayRoster.shared.displays.first { names.contains($0.name) }?.key) }),
                 dismiss: nil)
        }
    }

    /// "LG HDR 4K", "LG HDR 4K and Dell U2720Q", "3 displays".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names.count) displays"
        }
    }

    /// One quiet line: an icon, the words, a link-like action, and ✕ to dismiss.
    private func line(symbol: String, text: String, action: (String, () -> Void)?, dismiss: (() -> Void)?) -> some View {
        ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.controlGap) {
            HStack(spacing: layout.iconGap) {
                Image(systemName: symbol)
                    .foregroundStyle(console ? ConsoleInk.legend : .secondary)
                    .accessibilityHidden(true)
                Text(text)
                    .textRole(console ? .consoleBodySmall : .callout)
                    .foregroundStyle(console ? ConsoleInk.ink : .primary)
                    .wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: layout.controlGap) {
                if let action {
                    Button(action: action.1) {
                        Text(action.0).textRole(console ? .consoleBodySmall : .callout).underline(console)
                    }
                    .buttonStyle(.link)
                }
                if let dismiss {
                    Button(action: dismiss) { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Dismiss")
                }
            }
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}

/// The new-display card: who connected, that DotStudio isn't its screensaver yet, three answers.
struct NewDisplayCard: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let display: DisplayInfo

    private var sentence: String { "DotStudio isn't its screensaver yet." }

    var body: some View {
        if console { consoleBody } else { classicBody }
    }

    private var consoleBody: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .center, spacing: Space.s) {
                ConsoleIconSquare(symbol: "display", fill: ConsoleInk.signal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(display.name) connected").textRole(.legend).foregroundStyle(ConsoleInk.signalInk)
                    Text(sentence).textRole(.consoleBodySmall).foregroundStyle(ConsoleInk.ink).wrapping()
                }
            }
            ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: Space.xs) {
                Button { center.answer(.notNow, for: display) } label: { Text("Not Now").textRole(.consoleKey) }
                    .buttonStyle(.keycap(padding: HubMetrics.smallKey))
                Button { center.answer(.sameAsOthers, for: display) } label: { Text("Use Same as Others").textRole(.consoleKey) }
                    .buttonStyle(.keycap(padding: HubMetrics.smallKey))
                Button { center.answer(.setUp, for: display) } label: { Text("Set Up").textRole(.consoleKey) }
                    .buttonStyle(.keycap(.signal, padding: HubMetrics.smallKey))
                    .accessibilityHint("Opens the setup guide for this display")
            }
        }
        .padding(Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(ConsoleInk.surface))
        .overlay(shape.strokeBorder(ConsoleInk.signal.opacity(0.7), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(display.name) connected")
    }

    private var classicBody: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        return VStack(alignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: layout.itemGap) {
                Image(systemName: "display")
                    .scaledFont { .scaled(points: 20, $0) }
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                (Text("\(display.name) connected. ").bold() + Text(sentence))
                    .textRole(.callout)
                    .wrapping()
            }
            ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.controlGap) {
                Button { center.answer(.notNow, for: display) } label: { Text("Not Now").textRole(.body) }
                    .buttonStyle(.link)
                Button { center.answer(.sameAsOthers, for: display) } label: { Text("Use Same as Others").textRole(.body) }
                    .glassButton()
                    .adaptiveControlSize()
                Button { center.answer(.setUp, for: display) } label: { Text("Set Up").textRole(.body) }
                    .glassButton(.prominent)
                    .adaptiveControlSize()
                    .accessibilityHint("Opens the setup guide for this display")
            }
        }
        .padding(layout.itemGap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Color.accentColor.opacity(0.10)))
        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.22)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(display.name) connected")
    }
}

/// The same, in the DotStudio menu-bar menu: a line and the three answers (real menu items).
struct DisplaysMenuItems: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = DisplaySetupCenter.shared

    var body: some View {
        if let d = center.newDisplay {
            // Two short lines: a real menu item never wraps.
            Text("\(menuName(d.name, limit: 28)) connected")
            Text("DotStudio isn't its screensaver yet")
            Button("Set Up \(menuName(d.shortName, limit: 20))\u{2026}") { center.answer(.setUp, for: d) }
            Button("Use Same as Others") { center.answer(.sameAsOthers, for: d) }
            Button("Not Now") { center.answer(.notNow, for: d) }
            Divider()
        } else if let note = center.switchNote {
            Text(note)
            Divider()
        }
    }
}
