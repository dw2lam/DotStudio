//  ShotsDemos.swift — what the offscreen UI renders (Shots.swift, ShotsCatalogue.swift) show in
//  place of the real thing: pinned setup, coach, location, signal and input states, menus drawn
//  as columns, and the theme films' separate parts.

import SwiftUI

/// The guided setup's checklist states for UI shots (SetupGuide.swift): pinned snapshots,
/// never read from this Mac.
enum SetupDemo {
    case notInstalled, notChosen, chosen, partial, idleNever, sleepWarning, loginApproval, unknownChoice

    var snapshot: SetupSnapshot {
        var s = SetupSnapshot(installed: true, choice: .chosen(on: 1, of: 1), idleSeconds: 300,
                              displaySleep: DisplaySleepTimers(battery: 10, ac: 10), login: .off)
        switch self {
        case .notInstalled: s.installed = false; s.choice = .chosen(on: 0, of: 1)
        case .notChosen: s.choice = .chosen(on: 0, of: 1)
        case .chosen: s.login = .enabled
        case .partial: s.choice = .chosen(on: 1, of: 2)
        case .idleNever: s.idleSeconds = 0
        case .sleepWarning: s.displaySleep = DisplaySleepTimers(battery: 2, ac: 10)
        case .loginApproval: s.login = .requiresApproval
        case .unknownChoice: s.choice = .unknown; s.idleSeconds = nil
        }
        return s
    }

    /// A pinned guide (never polls, never commits). Shots run on the main thread.
    var guide: SetupGuideModel {
        let s = snapshot
        return MainActor.assumeIsolated { SetupGuideModel(demo: s, wantsLogin: true) }
    }
}

/// The setup coach's panel states for UI shots: a pinned SetupCoach (never starts, never asks
/// for Accessibility, never reads System Settings) with the checklist state that goes with it.
enum CoachDemo: String, CaseIterable {
    case offer, waiting, closed, elsewhere, step2, otherDisplay = "step2-other-display", step3, step4, done = "step4-done",
         degraded, blocked = "blocked-by-guide", accessibilityOff = "accessibility-off", manual, finished, finishedAttention = "finished-attention"

    var guide: SetupDemo {
        switch self {
        case .otherDisplay: return .partial
        case .finished: return .chosen
        case .finishedAttention: return .idleNever
        default: return .notChosen
        }
    }

    var coach: SetupCoach {
        let r = CGRect(x: 0, y: 0, width: 100, height: 24)
        let d: CoachDecision
        var mode = SetupCoach.Mode.coaching
        var override: CoachStep?
        var degraded = false
        var ring = true
        var blocked = false, axOff = false
        switch self {
        case .offer: mode = .off; d = CoachDecision(step: .openWallpaper, situation: .settingsClosed)
        case .waiting: mode = .waitingForPermission; d = CoachDecision(step: .openWallpaper, situation: .settingsClosed)
        case .closed: d = CoachDecision(step: .openWallpaper, situation: .settingsClosed); ring = false
        case .elsewhere: d = CoachDecision(step: .openWallpaper, situation: .elsewhere, target: r, callout: "Click Wallpaper")
        case .step2: d = CoachDecision(step: .openChooser, target: r, callout: "Click Screen Saver\u{2026}")
        case .otherDisplay: d = CoachDecision(step: .openChooser, situation: .otherDisplay, target: r, callout: "Click Screen Saver\u{2026}")
        case .step3: d = CoachDecision(step: .scrollToTile, target: r, kind: .area, callout: "Scroll down to Other")
        case .step4: d = CoachDecision(step: .chooseTile, target: r, callout: "Click DotStudio")
        case .done: d = CoachDecision(step: .clickDone, target: r, callout: "Click Done")
        case .degraded: d = CoachDecision(step: .chooseTile); degraded = true; ring = false
        case .blocked: d = CoachDecision(step: .openChooser, target: r, callout: "Click Screen Saver\u{2026}"); degraded = true; ring = false; blocked = true
        case .accessibilityOff: d = CoachDecision(step: .scrollToTile); degraded = true; ring = false; axOff = true
        case .manual: d = CoachDecision(step: .openChooser, target: r, callout: "Click Screen Saver\u{2026}"); override = .scrollToTile; ring = false
        case .finished, .finishedAttention: d = CoachDecision(step: .finished); ring = false
        }
        return MainActor.assumeIsolated {
            SetupCoach(demoMode: mode, decision: d, override: override, degraded: degraded, ringShown: ring,
                       blockedByGuide: blocked, accessibilityOff: axOff)
        }
    }
}

/// The DotStudio menu-bar menu's items laid out as a plain column, standing in for the real
/// menu (menus can't be drawn offscreen). Shows what each item says — submenus as pull-down
/// buttons — at the current text size, not the system menu's own metrics.
struct MenuPreview<Items: View>: View {
    @ViewBuilder var items: () -> Items

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            items()
        }
        .textRole(.body)
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .padding(Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
    }
}

/// A per-display submenu's items as a column, checked like the menu (DisplayChoices).
struct ChoiceColumn: View {
    let choices: [DisplayChoice]

    var body: some View {
        ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
            Label(c.title, systemImage: c.checked ? "checkmark" : "circle.dotted")
                .symbolRenderingMode(.hierarchical)
                .padding(.leading, Space.s)
        }
    }
}

/// One Settings section in the Form Settings uses (settingsForm: Classic's grouped Form, or
/// Console's ruled sections on the pane's panel colour), at the Settings window's width.
struct SettingsSectionPreview<Content: View>: View {
    @Environment(\.console) private var console
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form { content() }
            .settingsForm()
            .scrollDisabled(true)
            .background(console ? ConsoleInk.panel : .clear)
    }
}

/// The location picker for the UI shots: Open-Meteo-shaped results, never fetched.
enum LocationDemo {
    static let results: [PlaceResult] = [
        PlaceResult(id: "6167865", name: "Toronto", admin1: "Ontario", country: "Canada", lat: 43.70011, lon: -79.4163),
        PlaceResult(id: "4672059", name: "Toronto", admin1: "Ohio", country: "United States", lat: 40.46423, lon: -80.60091),
        PlaceResult(id: "4413258", name: "Toronto", admin1: "Kansas", country: "United States", lat: 37.79892, lon: -95.94861),
        PlaceResult(id: "5175081", name: "Toronto", admin1: "South Dakota", country: "United States", lat: 44.57191, lon: -96.64199),
        PlaceResult(id: "2146268", name: "Toronto", admin1: "New South Wales", country: "Australia", lat: -33.01427, lon: 151.59336),
    ]
    static var toronto: PlaceResult { results[0] }

    static func picker(query: String, state: PlaceSearchModel.State, current: NamedPlace?, highlighted: Int = 0) -> some View {
        LocationPicker(current: current, search: PlaceSearchModel(demoQuery: query, state: state),
                       highlighted: highlighted, pick: { _ in }, automatic: {})
            .background(Color(nsColor: .windowBackgroundColor))   // (a popover brings its own)
            .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))   // its edge, to judge its width
            .padding(Space.m)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
    }
}

/// Signals and When rules for the UI shots: definitions in the library, values and statuses in
/// SignalService's demo state (it never fetches here).
enum SignalsDemo {
    static let air = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000001")!
    static let office = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000002")!
    static let pollen = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000003")!
    static let tide = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000004")!
    static let snowRule = UUID(uuidString: "5A1E0000-0000-4000-8000-0000000000A1")!

    static var testResult: SignalFetchResult {
        SignalFetchResult(value: SignalValue(v: 42, at: Date().timeIntervalSince1970), status: 200, ms: 184, bytes: 3_412,
                          outline: [SignalOutlineItem(pointer: "/data/aqi", value: .number(42)),
                                    SignalOutlineItem(pointer: "/data/city/name", value: .string("Toronto")),
                                    SignalOutlineItem(pointer: "/data/iaqi/pm25/v", value: .number(11.5)),
                                    SignalOutlineItem(pointer: "/status", value: .string("ok"))])
    }

    static func apply(_ model: AppModel, signals: Bool, hero: UUID, other: UUID, active: Bool = false) {
        SignalEditorSheet.demoResult = nil
        let t = Date().timeIntervalSince1970
        guard signals else {
            model.library.signals = nil
            model.library.rules = nil
            SignalService.shared.setDemo(values: [:], rule: nil, statuses: [:])
            return
        }
        var a = Signal(id: air, name: "Air quality")
        a.url = "https://api.waqi.info/feed/here/"; a.pointer = "/data/aqi"; a.unit = "AQI"; a.range = [0, 300]; a.createdBy = "ai"
        var o = Signal(id: office, name: "Office temperature", kind: .file)
        o.file = "office.json"; o.pointer = "/temp"; o.unit = "°C"
        var p = Signal(id: pollen, name: "Pollen")
        p.url = "https://api.pollen.example/v2/now"; p.pointer = "/index"; p.auth = SignalAuth(placement: .header, name: "X-API-Key")
        var d = Signal(id: tide, name: "Tide height")
        d.url = "https://tides.example.org/station/9414290.json"; d.pointer = "/height"; d.unit = "m"
        model.library.signals = [a, o, p, d]
        let rules = [
            PlayRule(id: snowRule, name: "Snow day", when: RuleCondition(all: [RuleClause(signal: "weather.condition", op: .in, values: [.string("snow"), .string("sleet")])]), play: [other]),
            PlayRule(name: "Bad air", when: RuleCondition(all: [RuleClause(signal: air.uuidString, op: .gt, value: .number(150))], timeOfDay: "night"), play: [hero]),
            PlayRule(name: "Low battery", enabled: false, when: RuleCondition(all: [RuleClause(signal: "power.battery", op: .lt, value: .number(20))]), play: [hero]),
            PlayRule(name: "High tide", when: RuleCondition(all: [RuleClause(signal: tide.uuidString, op: .gt, value: .number(2))]), play: [other]),
            PlayRule(name: "Pollen", when: RuleCondition(all: [RuleClause(signal: pollen.uuidString, op: .gt, value: .number(6))]), play: [other]),
        ]
        model.library.rules = rules
        let values: [String: SignalValue] = [
            air.uuidString: SignalValue(v: 42, at: t - 180, stale: 2700),
            office.uuidString: SignalValue(v: 23.5, at: t - 600, stale: 10 * 365 * 86400),
            tide.uuidString: SignalValue(v: 1.4, at: t - 3 * 3600, error: "HTTP 503", stale: 2700),
            "weather.condition": SignalValue(s: "snow", at: t - 300, stale: 10800),
        ]
        var st: [UUID: SignalService.Status] = [:]
        st[pollen] = SignalService.Status(lastAttempt: Date(), error: "Key needs re-entry", key: .needsReentry)
        st[tide] = SignalService.Status(lastAttempt: Date(), error: "HTTP 503")
        SignalService.shared.setDemo(values: values, rule: active ? snowRule : nil, statuses: st)
        model.objectWillChange.send()
    }
}

/// The Bounce effect's row, expanded, editing the library's Bounce style (UI shots).
struct BounceLogoShot: View {
    @ObservedObject var model: AppModel
    let id: UUID?
    @State private var open = true

    var body: some View {
        if let id, let i = model.library.presets.firstIndex(where: { $0.id == id }) {
            EffectRow(effect: $model.library.presets[i].effects[0], isExpanded: $open, isFirst: true,
                      onDuplicate: {}, onRemove: {}, model: model)
                .padding(Space.m)
                .background(.regularMaterial)    // the inspector's ground (dark shots read on it)
        }
    }
}

/// UI shots: the Haze example package (metal engine examples) installed into the throwaway store
/// with a second input, and a style using it whose Air quality input follows SignalsDemo's
/// "Air quality" signal.
enum InputsDemo {
    static let style = UUID(uuidString: "5A1E0000-0000-4000-8000-0000000000B1")!

    static func apply(_ model: AppModel) {
        let store = CustomScenes.defaultStore
        guard let engine = CustomScenes.resolveEngine(.init(id: "metal", version: ">=1.1"), store: store) else { return }
        let src = engine.url.appendingPathComponent("examples/haze", isDirectory: true)
        guard var m = CustomScenes.readManifest(packageAt: src).0 else { return }
        m.inputs = (m.inputs ?? []) + [CustomSceneManifest.Input(key: "temp", label: "Temperature", range: [-10, 40], defaultValue: 15,
                                                                  unit: "°C", suggest: "weather.tempC")]
        let dst = CustomScenes.storePackageDir(id: m.id, store: store)
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        try? fm.copyItem(at: src.appendingPathComponent("scene.metal"), to: dst.appendingPathComponent("scene.metal"))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(m).write(to: dst.appendingPathComponent("scene.json"))
        CustomScenes.clearCaches(id: m.id)
        var p = Preset.customScene(m)
        p.id = style
        p.effects[0].inputs = ["aqi": InputBinding(signal: SignalsDemo.air.uuidString)]
        model.library.presets.removeAll { $0.id == style }
        model.library.presets.append(p)
        model.objectWillChange.send()
    }
}

/// The Custom Scene effect row with its inputs, expanded (UI shots).
struct InputsShot: View {
    @ObservedObject var model: AppModel
    @State private var open = true

    var body: some View {
        if let i = model.library.presets.firstIndex(where: { $0.id == InputsDemo.style }) {
            EffectRow(effect: $model.library.presets[i].effects[0], isExpanded: $open, isFirst: true,
                      onDuplicate: {}, onRemove: {}, model: model)
                .padding(Space.m)
                .background(.regularMaterial)
        }
    }
}

// MARK: - Theme layers (the parts)

/// The Screensaver and Wallpaper deck, as the gallery's top shows it.
struct LayerDeck: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var slot = WallpaperSlot.shared

    var body: some View {
        DestinationRow(state: GalleryState(model: model, wallpaperID: slot.styleID))
    }
}

/// A row of the gallery's style tiles (Golden Hour, Meadow, Commute) in a box of the page's colour.
struct LayerTiles: View {
    @ObservedObject var model: AppModel
    @Environment(\.console) private var console
    @ObservedObject private var slot = WallpaperSlot.shared

    var body: some View {
        let state = GalleryState(model: model, wallpaperID: slot.styleID)
        let scenes = model.library.presets.filter(\.isScene)
        let named = ["Golden Hour", "Meadow", "Commute"].compactMap { n in scenes.first { $0.name == n } }
        let shape = RoundedRectangle(cornerRadius: console ? 6 : 14, style: .continuous)
        HStack(alignment: .top, spacing: 20) {
            ForEach(named.count == 3 ? named : Array(scenes.prefix(3))) { p in
                StyleTile(model: model, preset: p, badges: state.badges(for: p.id), lineup: state.lineup)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(Space.m)
        .background(console ? AnyShapeStyle(ConsoleInk.panel) : AnyShapeStyle(Color(nsColor: .windowBackgroundColor)), in: shape)
        .overlay(shape.strokeBorder(console ? ConsoleInk.hairline : Color.primary.opacity(0.1), lineWidth: 1))
    }
}

/// The editor's inspector: a style's first effect, open, on the inspector's panel.
struct LayerInspector: View {
    @ObservedObject var model: AppModel
    let id: UUID
    @Environment(\.console) private var console
    @State private var open = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: console ? 6 : 12, style: .continuous)
        if let i = model.library.presets.firstIndex(where: { $0.id == id }), !model.library.presets[i].effects.isEmpty {
            EffectRow(effect: $model.library.presets[i].effects[0], isExpanded: $open, isFirst: true,
                      onDuplicate: {}, onRemove: {}, model: model)
                .padding(Space.m)
                .background(console ? AnyShapeStyle(ConsoleInk.panel) : AnyShapeStyle(Color(nsColor: .windowBackgroundColor)),
                            in: shape)
                .overlay(shape.strokeBorder(console ? ConsoleInk.hairline : Color.primary.opacity(0.1), lineWidth: 1))
        }
    }
}

/// A row of each theme's keys: Retro's orange and blue keycaps, a switch and segments; Classic's
/// Preview button, a slider and a segmented control (an NSSwitch would draw unlit offscreen).
struct LayerKeys: View {
    @Environment(\.console) private var console
    @State private var on = true
    @State private var mode = "auto"
    @State private var classicMode = 0
    @State private var level = 0.62

    var body: some View {
        if console {
            HStack(spacing: 12) {
                Button {} label: {
                    Label("preview", systemImage: "play.fill").labelStyle(.titleAndIcon)
                        .textRole(.consoleKey).lineLimit(1).fixedSize()
                }
                .buttonStyle(.keycap(.signal))
                Button {} label: {
                    Label("wallpaper", systemImage: "desktopcomputer").labelStyle(.titleAndIcon)
                        .textRole(.consoleKey).lineLimit(1).fixedSize()
                }
                .buttonStyle(.keycap(.blue))
                ConsoleSwitch(isOn: $on)
                ConsoleSegments(title: "Mode", selection: $mode, options: [("auto", "auto"), ("light", "light"), ("dark", "dark")])
            }
            .padding(14)
            .background(ConsoleInk.panel, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ConsoleInk.hairline, lineWidth: 1))
        } else {
            HStack(spacing: 14) {
                Button {} label: { Label("Preview", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Slider(value: $level).frame(width: 120)
                Picker("Mode", selection: $classicMode) {
                    Text("Auto").tag(0); Text("Light").tag(1); Text("Dark").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .environment(\.controlActiveState, .key)
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }
}
