//  Inspector.swift — the editor's right-hand panel: effect stack + shared source.
//
//  Layout grid (all from Layout.swift tokens; see `InspectorMetrics` for the few fixed
//  design lengths this panel adds):
//    edge A  the panel's content inset (layout.cardPadding): section headers, eye toggles,
//            the Add Effect button, the Source tab.
//    edge B  A + eye column + iconGap: effect names, and every parameter label under them
//            (and the Motion rows, so all parameter controls share one column).
//    Every parameter row — slider, switch, menu, colors, frame rate — is the same two
//    columns: a label column that grows with the text, then the control. At accessibility
//    sizes (layout.prefersStacking) the label moves above a full-width control.

import SwiftUI

struct EffectStackView: View {
    @Binding var preset: Preset
    @ObservedObject var model: AppModel
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .body) private var eyeColumn: CGFloat = InspectorMetrics.eyeColumn
    @Environment(\.console) private var console
    /// The open effects. Starts with the first one open (its main knobs right there) — set
    /// here, before the List exists, never from its onAppear: opening a row as the List
    /// appears changes row heights in the middle of the window's layout, and the table's
    /// constraint passes then never settle within one display cycle. macOS 27 logs that and
    /// moves on; macOS 26 throws ("…more Update Constraints in Window passes than there are
    /// views in the window") and the app crashed on opening any style (1.4.1–1.4.3).
    @State private var expanded: Set<UUID>
    @State private var showAdd = false
    /// Console: the Add Effect key's margins, grown with its legend (consoleKeyLarge).
    @ScaledInsets(relativeTo: .callout) private var addKeyPadding = EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16)

    init(preset: Binding<Preset>, model: AppModel) {
        _preset = preset
        self.model = model
        let effects = preset.wrappedValue.layers
        _expanded = State(initialValue: DemoHooks.expandAllEffects ? Set(effects.map(\.id))
                                        : Set(effects.prefix(1).map(\.id)))
    }

    /// The inset List draws its rows this far in from its own edge on macOS (measured on
    /// the macOS 26 SDK). Row insets make up the rest, so every row's content lands
    /// exactly on the panel's content edge, `cardPadding`.
    private static let listMargin: CGFloat = 16
    /// …and its first row this far below its top (measured the same way). The Source tab
    /// starts its content at the same depth.
    static let listTopInset: CGFloat = 10

    // Section titles, the Add Effect footer and the Motion group are ordinary rows, not
    // List section headers/footers: macOS gives a section header one fixed line of height
    // (a wrapped title or reorder hint would be clipped) and ignores its row insets. As
    // rows they grow with their text, and the vertical rhythm is all on the token scale.
    var body: some View {
        let _ = Perf.body("EffectStackView")
        List {
            effectsHeader
                .listRowInsets(rowInsets(vertical: layout.labelGap))
                .listRowSeparator(.hidden)

            // (The Adjust layer, last in the stack, isn't a row: the Adjust key edits it.)
            ForEach($preset.layers) { $effect in
                EffectRow(effect: $effect,
                          isExpanded: expandedBinding(effect.id),
                          isFirst: preset.layers.first?.id == effect.id,
                          onDuplicate: { duplicate(effect.id) },
                          onRemove: { remove(effect.id) },
                          model: model)
                    .listRowInsets(rowInsets(vertical: console ? Space.xs - 2 : layout.labelGap))
                    // The separator under each effect spans the content edges, edge A to
                    // edge A, like the header divider above the list. (Console: none — each
                    // layer is its own key-like row, its settings ruled by hairlines.)
                    .listRowSeparator(console ? .hidden : .automatic)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            }
            .onMove { preset.layers.move(fromOffsets: $0, toOffset: $1) }

            VStack(alignment: .leading, spacing: layout.itemGap) {
                if preset.layers.isEmpty {
                    Text("No effects yet — this style shows the source as-is.")
                        .modifier(InspectorNote())
                        .wrapping()
                }
                // Add Effect, and the Adjust key beside it (AdjustKey.swift)
                HStack(spacing: console ? Space.xs : layout.controlGap) {
                    addEffectButton
                    .popover(isPresented: $showAdd, arrowEdge: .leading) {
                        AddEffectPicker(source: model.library.source, thumbnailer: model.thumbnailer,
                                        include: { !$0.isScene }) { kind in
                            let e = EffectInstance(kind)
                            preset.layers.append(e)      // (under the Adjust layer, which stays last)
                            expanded = [e.id]
                            showAdd = false
                        }
                    }
                    AdjustKey(preset: $preset)
                }
            }
            .padding(.top, layout.controlGap)
            .listRowInsets(rowInsets(vertical: layout.labelGap))
            .listRowSeparator(.hidden)

            // Motion: a new group, a section gap below Add Effect. (Uneven spacing goes in
            // padding: the List centres a row's content between its vertical insets.)
            // Console: a hairline across the panel, then the legend, as the design rules it.
            Text("Motion")
                .modifier(InspectorSectionHeading())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, console ? Space.xs : max(layout.sectionGap - 2 * layout.labelGap, 0))
                .overlay(alignment: .top) {
                    if console { Rectangle().fill(ConsoleInk.hairline).frame(height: 1) }
                }
                .padding(.top, console ? Space.xs : 0)
                .listRowInsets(rowInsets(vertical: layout.labelGap))
                .listRowSeparator(.hidden)

            VStack(alignment: .leading, spacing: layout.labelGap) {
                if console {
                    ConsoleInspectorRow(label: "Frame rate", divider: false) { frameRateMenu }
                } else {
                    InspectorRow(label: "Frame rate") { frameRateMenu }
                }
                // What it really plays at: its own rate (Auto: the limit) under Power Saving's
                // limit for each power source. One short sentence per line (Console: one
                // flowing sentence, as the design sets it — the same words).
                Text(console ? fpsCaption.replacingOccurrences(of: "\n", with: " ") : fpsCaption)
                    .modifier(InspectorNote())
                    .wrapping()
                    .contentTransition(.opacity)
                    .animation(Motion.brief, value: fpsCaption)
            }
            .padding(.leading, console ? 0 : eyeColumn + layout.iconGap)
            .listRowInsets(rowInsets(vertical: layout.labelGap))
            .listRowSeparator(.hidden)
        }
        .listStyle(.inset)
        // Rows hug their content. (Any minimum above 0: AppKit rejects a 0 row height
        // with a logged error on every layout.)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .background {   // DEV harness only (ClickProbe): open and close rows as a click does
            if TileProbe.enabled {
                Color.clear.onAppear {
                    TileProbe.toggleEffects = {
                        guard let first = preset.layers.first?.id else { return }
                        if expanded.contains(first) { expanded.remove(first) } else { expanded.insert(first) }
                    }
                }
            }
        }
    }

    /// "Effects" (or "Scene & Layers"). How to reorder is in its tooltip, not on screen.
    /// Console: with the design's orange LED at the end, lit while this style is on air (the
    /// screensaver plays it, or the wallpaper) — its tooltip and VoiceOver say which.
    private var effectsHeader: some View {
        HStack(spacing: Space.xs) {
            Text(preset.isScene ? "Scene & Layers" : "Effects")
                .modifier(InspectorSectionHeading())
                .frame(maxWidth: .infinity, alignment: .leading)
            if console {
                ConsoleLED(on: onAir != nil)
                    .help(onAir ?? "Not playing anywhere yet")
            }
        }
        .help(preset.layers.count > 1 ? "Drag effects to reorder them — the top one runs first" : "")
        .accessibilityElement(children: .combine)
        .accessibilityValue(console ? (onAir ?? "") : "")
    }

    /// Console: where this style plays now, in words, or nil.
    private var onAir: String? {
        let lineup = model.screensaverLineup
        var places: [String] = []
        if lineup.playlist.contains(preset.id) { places.append("the screensaver") }
        if lineup.night == preset.id { places.append("the screensaver at night") }
        if WallpaperSlot.shared.styleID == preset.id { places.append("the wallpaper") }
        return places.isEmpty ? nil : "Playing on " + places.joined(separator: " and ")
    }

    private var frameRateMenu: some View {
        InspectorMenu(title: "Frame rate", selection: fpsChoice,
                      options: [("Auto", 0)] + fpsOptions.map { ("\($0) fps", $0) })
    }

    @ViewBuilder private var addEffectButton: some View {
        if console {
            Button { showAdd = true } label: {
                Label("Add Effect", systemImage: "plus")
                    .textRole(.consoleKeyLarge)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.keycap(padding: addKeyPadding))
            .help("Add an effect to the top of this style's stack")
        } else {
            Button { showAdd = true } label: {
                ScaledControlLabel(title: "Add Effect", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveControlSize(.large)
            .help("Add an effect to the top of this style's stack")
        }
    }

    /// Row insets that put list content on the panel's content edge (`cardPadding`).
    private func rowInsets(vertical: CGFloat) -> EdgeInsets {
        let side = max(layout.cardPadding - Self.listMargin, 0)
        return EdgeInsets(top: vertical, leading: side, bottom: vertical, trailing: side)
    }

    /// The menu's value: 0 for Auto, else the style's own rate.
    private var fpsChoice: Binding<Int> {
        Binding(get: { preset.fpsAuto ? 0 : preset.fps },
                set: { v in
                    if v == 0 { preset.fpsAuto = true } else { preset.fpsAuto = false; preset.fps = v }
                })
    }

    /// "Plays at 60 fps plugged in, 30 on battery." — with why, when Power Saving holds it back.
    private var fpsCaption: String {
        let plugged = model.library.frameRate ?? 120
        let battery = WallpaperController.shared.settings.batteryTopFPS
        let a = preset.playFPS(limit: plugged), b = preset.playFPS(limit: battery)
        let plays = a == b ? "Plays at \(a) fps." : "Plays at \(a) fps plugged in,\n\(b) on battery."
        if preset.fpsAuto, let n = preset.naturalFPS, n < plugged {
            return plays + "\nAuto: a slow scene looks as smooth at \(n)."
        }
        if preset.fpsAuto { return plays + "\nAuto follows Power Saving." }
        if preset.fps > plugged { return plays + "\nPower Saving limits it to \(plugged)." }
        return plays + "\nPower Saving sets the limit."
    }

    private var fpsOptions: [Int] {
        var opts = WallpaperBudget.ladder.map { Int($0) }.reversed().map { $0 }
        if !opts.contains(preset.fps) { opts.append(preset.fps); opts.sort() }
        return opts
    }

    private func expandedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    private func duplicate(_ id: UUID) {
        guard let i = preset.effects.firstIndex(where: { $0.id == id }) else { return }
        var copy = preset.effects[i]
        copy.id = UUID()
        preset.effects.insert(copy, at: i + 1)
        expanded.insert(copy.id)
    }

    private func remove(_ id: UUID) {
        preset.effects.removeAll { $0.id == id }
        expanded.remove(id)
    }
}

/// One effect in the stack: eye toggle, name, "…" menu and disclosure chevron, then (when
/// open) its parameters, indented so their labels line up with the name.
struct EffectRow: View {
    @Binding var effect: EffectInstance
    @Binding var isExpanded: Bool
    let isFirst: Bool
    let onDuplicate: () -> Void
    let onRemove: () -> Void
    /// For a Bounce layer's Logo section and Penguin's Character (importing an image into the
    /// shared media folder).
    var model: AppModel? = nil
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .body) private var eyeColumn: CGFloat = InspectorMetrics.eyeColumn
    @ScaledLength(relativeTo: .body) private var glyphColumn: CGFloat = InspectorMetrics.glyphColumn

    var body: some View {
        let _ = Perf.body("EffectRow")
        VStack(alignment: .leading, spacing: console ? Space.s : layout.controlGap) {
            if console { consoleHeader } else { header }
            if isExpanded {
                VStack(alignment: .leading, spacing: console ? Space.s : layout.inspectorRowGap) {
                    if effect.kind == .custom {
                        CustomSceneStatusRow(effect: effect)
                    }
                    // One-click colour themes for a scene (SceneThemes.swift), above its settings.
                    if effect.kind.isScene && effect.kind != .custom && effect.kind.usesColors {
                        SceneThemeStrip(effect: $effect)
                    }
                    // (a Custom Scene's params and colours are its package manifest's)
                    // Console: one ruled group — a hairline over the first row and under each.
                    VStack(alignment: .leading, spacing: console ? 0 : layout.inspectorRowGap) {
                        // (Console: its numeric settings as a bank of dials, then the rest)
                        ParamGroup(specs: effect.paramSpecs, value: paramBinding)
                        if effect.kind.usesColors, !wells.isEmpty {
                            ColorWellsRow(wells: wells)
                        }
                        if effect.kind == .custom {
                            // a package's live inputs: which signal drives each (SceneInputRows.swift)
                            SceneInputsSection(effect: $effect, model: model)
                        }
                        if effect.kind == .bounce || effect.kind == .waddle, let model {
                            BounceLogoSection(effect: $effect, model: model)
                        }
                    }
                    .overlay(alignment: .top) {
                        if console && hasRows { Rectangle().fill(ConsoleInk.hairline).frame(height: 1) }
                    }
                }
                .padding(.leading, console ? 0 : eyeColumn + layout.iconGap)
                .padding(.vertical, console ? 0 : layout.labelGap)
                .disabled(!effect.enabled)
                .opacity(effect.enabled ? 1 : 0.45)
            }
        }
        .contextMenu { NativeMenuItems(menuEntries) }   // right-click: the stock context menu, either look
    }

    /// The layer's menu (its ••• key in both looks, and its context menu).
    private var menuEntries: [MenuEntry] {
        Self.menu(isDefault: isDefault, reset: { reset() }, duplicate: onDuplicate, remove: onRemove)
    }

    static func menu(isDefault: Bool, reset: @escaping () -> Void, duplicate: @escaping () -> Void,
                     remove: @escaping () -> Void) -> [MenuEntry] {
        [.button("Reset to Defaults", enabled: !isDefault, reset),
         .button("Duplicate", duplicate),
         .divider,
         .button("Remove", destructive: true, remove)]
    }

    private var header: some View {
        let name = effect.displayNameText
        return HStack(spacing: layout.iconGap) {
            Button { effect.enabled.toggle() } label: {
                Image(systemName: effect.enabled ? "eye" : "eye.slash")
                    .textRole(.body)
                    .foregroundStyle(effect.enabled ? Color.primary : Color.secondary)
                    .frame(width: eyeColumn)
            }
            .buttonStyle(.borderless)
            .help(effect.enabled ? "Hide this effect" : "Show this effect")
            .accessibilityLabel(effect.enabled ? "Hide \(name)" : "Show \(name)")

            HStack(alignment: .firstTextBaseline, spacing: layout.controlGap) {
                Text(name)
                    .textRole(.bodyEmphasis)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(effect.enabled ? .primary : .secondary)
                    .help("\(name) — \(effect.blurbText)")
                if effect.kind.isScene {
                    Text(effect.kind == .custom ? "Custom" : "Scene")
                        .textRole(.inspectorTag)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.horizontal, Space.xxs)
                        .padding(.vertical, Space.snap(2))
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.5)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { toggleExpanded() }

            Menu {
                NativeMenuItems(menuEntries)
            } label: {
                // A plain-styled menu draws its own label, so the glyph follows the text
                // size (a borderless-button menu keeps a fixed 13 pt glyph).
                Image(systemName: "ellipsis")
                    .textRole(.body)
                    .foregroundStyle(.primary)
                    .frame(width: glyphColumn, height: glyphColumn)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Reset, duplicate or remove \(name)")
            .accessibilityLabel("\(name) options")

            Button { toggleExpanded() } label: {
                Image(systemName: "chevron.right")
                    .textRole(.captionEmphasis)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: glyphColumn)
            }
            .buttonStyle(.borderless)
            .help(isExpanded ? "Hide \(name)'s settings" : "Show \(name)'s settings")
            .accessibilityLabel(isExpanded ? "Collapse \(name)" : "Expand \(name)")
        }
    }

    /// Whether the ruled group under the layer has any row in it.
    private var hasRows: Bool {
        !effect.paramSpecs.isEmpty || (effect.kind.usesColors && !wells.isEmpty)
            || (effect.kind == .custom && !effect.inputSpecs.isEmpty)
            || ((effect.kind == .bounce || effect.kind == .waddle) && model != nil)
    }

    /// Console: the design's layer row — eye, name, SCENE tag, ••• and the chevron, on a
    /// raised surface with a hairline edge. The same controls and menu as Classic's header.
    private var consoleHeader: some View {
        let name = effect.displayNameText
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return HStack(spacing: Space.xs) {
            Button { effect.enabled.toggle() } label: {
                Image(systemName: effect.enabled ? "eye" : "eye.slash")
                    .textRole(.consoleBody)
                    .foregroundStyle(effect.enabled ? ConsoleInk.ink : ConsoleInk.legend)
                    .frame(width: eyeColumn)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(effect.enabled ? "Hide this effect" : "Show this effect")
            .accessibilityLabel(effect.enabled ? "Hide \(name)" : "Show \(name)")

            HStack(alignment: .center, spacing: Space.xs) {
                Text(name)
                    .textRole(.consoleTitle)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(effect.enabled ? ConsoleInk.ink : ConsoleInk.legend)
                    .help("\(name) — \(effect.blurbText)")
                if effect.kind.isScene {
                    ConsoleTag(text: effect.kind == .custom ? "Custom" : "Scene").fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { toggleExpanded() }

            ConsoleMenuButton(title: "\(name) options", edge: .trailing) { menuEntries } label: {
                Image(systemName: "ellipsis")
                    .textRole(.consoleBodySmall)
                    .foregroundStyle(ConsoleInk.legend)
                    .frame(width: glyphColumn, height: glyphColumn)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Reset, duplicate or remove \(name)")
            .accessibilityLabel("\(name) options")

            Button { toggleExpanded() } label: {
                Image(systemName: "chevron.down")
                    .textRole(.consoleBodySmall)
                    .fontWeight(.semibold)
                    .foregroundStyle(ConsoleInk.legend)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    .frame(width: glyphColumn)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide \(name)'s settings" : "Show \(name)'s settings")
            .accessibilityLabel(isExpanded ? "Collapse \(name)" : "Expand \(name)")
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, Space.xxs + 1)
        .background(shape.fill(ConsoleInk.surface))
        .overlay(shape.strokeBorder(ConsoleInk.hairline, lineWidth: 1))
    }

    private func toggleExpanded() {
        withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() }
    }

    private var wells: [ColorWellsRow<EmptyView>.Well] {
        var out: [ColorWellsRow<EmptyView>.Well] = []
        // A scene package shows colour wells only for colours it declares (a film's video can't be
        // recoloured): the kind's fallback colours aren't settings it reads.
        let m = effect.kind == .custom ? effect.customManifest : nil
        let hasA = effect.kind == .custom ? m?.colors?.a != nil : effect.defaultColorAValue != nil
        let hasB = effect.kind == .custom ? m?.colors?.b != nil : effect.defaultColorBValue != nil
        if hasA { out.append(.init(title: effect.colorALabelText, color: colorBinding(isA: true))) }
        if hasB { out.append(.init(title: effect.colorBLabelText, color: colorBinding(isA: false))) }
        return out
    }

    private var isDefault: Bool {
        effect.params == effect.defaultParamValues
            && effect.colorA == effect.defaultColorAValue
            && effect.colorB == effect.defaultColorBValue
            && effect.logoKind == nil && effect.logoText == nil && effect.logoFile == nil
    }

    private func reset() {
        effect.params = effect.defaultParamValues
        effect.colorA = effect.defaultColorAValue
        effect.colorB = effect.defaultColorBValue
        effect.logoKind = nil; effect.logoText = nil; effect.logoFile = nil
    }

    private func paramBinding(_ spec: ParamSpec) -> Binding<Double> {
        Binding(get: { effect.params[spec.key] ?? spec.def },
                set: { effect.params[spec.key] = $0 })
    }

    private func colorBinding(isA: Bool) -> Binding<Color> {
        Binding(
            get: {
                let c = isA ? (effect.colorA ?? effect.defaultColorAValue) : (effect.colorB ?? effect.defaultColorBValue)
                return Color(c ?? .black)
            },
            set: { if isA { effect.colorA = RGBA($0) } else { effect.colorB = RGBA($0) } })
    }
}

/// A Custom Scene's package: what it is, and — when it can't draw — why (its compile errors, a
/// GPU fault, a missing package or engine). Re-checked every second, so an edit made through the
/// MCP server shows here without touching the style.
struct CustomSceneStatusRow: View {
    let effect: EffectInstance
    @Environment(\.layout) private var layout

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let status = effect.custom.map { CustomSceneLink.shared(store: CustomScenes.defaultStore).status($0.id) } ?? .missing
            VStack(alignment: .leading, spacing: layout.labelGap) {
                if let m = effect.customManifest {
                    Text([m.author.map { "by \($0)" }, "\(m.engine.id) engine"].compactMap { $0 }.joined(separator: " · "))
                        .modifier(InspectorNote())
                }
                switch status {
                case .ready:
                    EmptyView()
                case .compiling:
                    Label("Compiling…", systemImage: "hourglass").modifier(InspectorNote())
                case .missing:
                    Label("This scene's package isn't installed — showing a plain gradient.", systemImage: "exclamationmark.triangle")
                        .textRole(.caption).foregroundStyle(.orange)
                case .disabled(let reason):
                    Label("Turned off after a GPU error (\(reason)) — edit the scene to try again.", systemImage: "exclamationmark.triangle")
                        .textRole(.caption).foregroundStyle(.orange)
                case .failed(let d):
                    let errors = d.filter { $0.severity == .error }
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Doesn't compile — showing a plain gradient.", systemImage: "exclamationmark.triangle")
                            .textRole(.caption).foregroundStyle(.orange)
                        ForEach(Array(errors.prefix(3).enumerated()), id: \.offset) { _, e in
                            Text(e.formatted).textRole(.caption2).foregroundStyle(.secondary).lineLimit(3)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// An inspector section's title ("Effects", "Scene & Layers", "Motion"): the inset-list
/// header (Classic), or a printed legend — tiny mono caps in the legend ink (Console).
private struct InspectorSectionHeading: ViewModifier {
    @Environment(\.console) private var console

    func body(content: Content) -> some View {
        if console {
            content.textRole(.legend).foregroundStyle(ConsoleInk.legend)
        } else {
            content.textRole(.inspectorSection)
        }
    }
}
