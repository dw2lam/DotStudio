//  DisplaysSettingsView.swift — Settings › Displays (issues #7 and #5), in both looks.
//
//    1. The display map (DisplayMap.swift): every connected display to scale, numbered as
//       Identify shows them; remembered displays that aren't connected under it, dimmed. A click
//       selects a display.
//    2. One question: how the displays play — Same on each · Different on each · Span across —
//       and only that choice's rows under it:
//         • Same on each: nothing more;
//         • Different on each: the selected display's own settings, each "Default" until it's
//           changed (a dot and Reset when it is): what its screensaver and its wallpaper show,
//           each separately — the default, a style, a colour, an image (a built-in photo or a
//           file copied into the store's media/) or Off — then the wallpaper's frame rate,
//           quality, music and the lock screen picture. They belong to the display: stored once
//           per display (Library.knownDisplays) and back on any desk it's plugged into;
//         • Span across: the map edits the arrangement; the picture's rows (Style, Span: Both /
//           Screensaver / Wallpaper, Fill, Bezel gap) and the selected display's: Part of the
//           picture, its size — and its own rows for what the span doesn't cover (a display
//           left out: all of them, so two can span while the third is off / a colour / an
//           image / its own style) — SpanArrangeEditor.swift.
//       A remembered display that isn't connected shows its own settings (and Forget) whatever
//       the desk plays.
//    3. Music (two displays or more): on every display, or on one (Main / a chosen display) with
//       what the others do meanwhile (Keep playing · Backdrop continues · Artwork spans · Off) —
//       DisplaySetup.music. While a span plays and music is on every display, which member
//       carries music inside the span (SpanGroup.musicDisplay) is asked here too, so music has
//       one place.
//    4. Setups: when a new display connects, and every saved combination (renamable, Delete).
//
//  No prose under the sections (owner, 2026-12): a short inline flag only where something
//  needs action (Size estimated, a style that can't span).
//
//  The pane shows whenever a display other than the built-in has ever been seen
//  (SettingsPane.showsDisplays).

import AppKit
import SwiftUI

struct DisplaysSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var roster = DisplayRoster.shared
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var wallpaper = WallpaperController.shared
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth

    /// The display whose rows show: the one picked on the map (connected or remembered), else
    /// the first connected one.
    private var selectedKey: String? {
        if let s = center.selected, roster.display(s) != nil || model.library.knownDisplay(s) != nil { return s }
        return roster.displays.first?.key
    }

    private func number(_ key: String) -> Int? { roster.displays.firstIndex { $0.key == key }.map { $0 + 1 } }

    var body: some View {
        let setup = center.current
        let play = setup?.play ?? .same
        let sel = selectedKey
        let group = play == .picture ? (sel.flatMap { setup?.span(containing: $0) } ?? setup?.spans.first) : nil
        Section {
            DisplayMap(setup: setup, selected: sel, group: group)
            if setup != nil {
                SettingsValueRow("How they play", valueWidth: segmentWidth) {
                    ScaledSegmentedPicker(title: "How they play",
                                          selection: Binding(get: { play }, set: { p in
                                              // Span across needs a second display: with one, the
                                              // choice stays put and the preview below says why
                                              guard p != .picture || roster.displays.count > 1 else { return }
                                              Motion.run { center.setPlay(p) }
                                          }),
                                          options: playOptions, fills: true)
                }
            }
        } header: {
            SettingsHeader("Displays", beta: true)
        }
        .consoleModuleSection()
        if roster.displays.count < 2 {
            OnePictureTeaser()
                .consoleModuleSection()
        }

        if let sel, roster.display(sel) == nil, let known = model.library.knownDisplay(sel) {
            DisplayOwnSettingsSection(key: sel, number: nil, name: known.name ?? "Display", connected: false,
                                      overrides: known.own)
        } else if let setup, let sel, let d = roster.display(sel) {
            switch play {
            case .same:
                EmptyView()
            case .each:
                DisplayOwnSettingsSection(key: d.key, number: number(d.key), name: d.name, connected: true,
                                          overrides: model.library.ownSettings(d.key))
            case .picture:
                if let group {
                    PictureSection(group: group, setup: setup)
                    PictureDisplaySection(display: d, number: number(d.key) ?? 0, group: group, setup: setup,
                                          own: model.library.ownSettings(d.key))
                }
            }
        }
        if let setup, roster.displays.count > 1 {
            MusicPlacementSection(setup: setup, group: group)
        }

        SetupsSection(current: setup)
    }

    /// Named for what each does (owner, 2026-12-01: "Same on all" read as one screen; span must be
    /// an explicit choice). Span across is always offered; with one display it explains instead.
    private var playOptions: [(title: String, value: DisplaySetup.Play)] {
        [("Same on each", .same), ("Different on each", .each), ("Span across", .picture)]
    }
}

/// The display's number in a small key.
struct DisplayNumberBadge: View {
    let number: Int
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var size: CGFloat = 18

    var body: some View {
        Text("\(number)")
            .textRole(console ? .readout : .captionEmphasis)
            .monospacedDigit()
            .frame(minWidth: size, minHeight: size)
            .background(RoundedRectangle(cornerRadius: console ? 3 : 5, style: .continuous)
                .fill(console ? ConsoleInk.surfaceHigh : Color.secondary.opacity(0.16)))
            .accessibilityLabel("Display \(number)")
    }
}

/// A row's title with the dot and Reset while it's changed.
struct OverrideLabel: View {
    let title: String
    let overridden: Bool
    let reset: () -> Void
    @Environment(\.consoleSettings) private var console

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(title).lineLimit(1)
            if overridden {
                OwnSettingsDot()
                Button(action: reset) {
                    Text("Reset").settingsText(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
                .help("Back to the default")
            }
        }
    }
}

/// One display's own settings (Each its own, a display beside a span, or a remembered display):
/// each "Default" until it's changed.
private struct DisplayOwnSettingsSection: View {
    @State private var confirmForget = false
    @ObservedObject private var center = DisplaySetupCenter.shared
    let key: String
    let number: Int?
    let name: String
    let connected: Bool
    let overrides: DisplayOverrides

    var body: some View {
        Section {
            DisplayOwnRows(key: key, overrides: overrides)
        } header: {
            DisplayHeader(number: number, name: name, detail: connected ? nil : "Not connected") {
                HStack(spacing: Space.s) {
                    if !overrides.isEmpty { ResetAllButton(key: key) }
                    if !connected {
                        Button { confirmForget = true } label: { Text("Forget").settingsText(.caption) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red)
                            .fixedSize()
                            .help("Forget this display and its settings")
                            .confirmationDialog("Forget \(name)?", isPresented: $confirmForget) {
                                Button("Forget", role: .destructive) { Motion.run { center.forget(key) } }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Its own settings are removed. If you plug it in again it starts with the default.")
                            }
                    }
                }
            }
        }
    }
}

/// "Reset All": every one of a display's own settings back to the default.
struct ResetAllButton: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    let key: String

    var body: some View {
        Button { Motion.run { center.reset(key) } } label: { Text("Reset All").settingsText(.caption) }
            .buttonStyle(.plain)
            .foregroundStyle(console ? ConsoleInk.signalInk : Color.accentColor)
            .fixedSize()
            .help("Every setting of this display back to the default")
    }
}

/// A display's own rows, for the surfaces no span covers (`surfaces`): what its screensaver and
/// its wallpaper show — Default · a style · Colour · Image · Off, with the colour or the picture
/// under it — then, while the wallpaper isn't Off, its frame rate, quality and music, and the
/// lock screen picture. Rows only (the caller's Section holds them).
struct DisplayOwnRows: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperController.shared
    let key: String
    let overrides: DisplayOverrides
    var surfaces: [DisplaySurface] = DisplaySurface.allCases

    var body: some View {
        let o = overrides
        let w = wallpaper.settings
        if surfaces.contains(.screensaver) {
            DisplayContentRows(key: key, surface: .screensaver, content: o.screensaver, styles: model.library.presets,
                               defaultName: screensaverDefault)
        }
        if surfaces.contains(.wallpaper), w.enabled {
            DisplayContentRows(key: key, surface: .wallpaper, content: o.wallpaper,
                               styles: w.followsScreensaver ? model.library.presets.filter { $0.id == o.wallpaper?.styleID }
                                                            : model.library.presets,
                               defaultName: w.followsScreensaver ? "Same as Screensaver" : wallpaper.currentPreset?.name)
            if o.wallpaperContent != .off { wallpaperRows(o, w) }
            Toggle(isOn: Binding(get: { o.lockPicture ?? w.lockScreen },
                                 set: { v in set { $0.lockPicture = v == w.lockScreen ? nil : v } })) {
                OverrideLabel(title: "Lock screen picture", overridden: o.lockPicture != nil) { set { $0.lockPicture = nil } }
            }
            .formSwitchSize()
        }
    }

    private func set(_ change: @escaping (inout DisplayOverrides) -> Void) {
        let k = key
        Motion.run { DisplaySetupCenter.shared.setOverride(k, change) }
    }

    @ViewBuilder
    private func wallpaperRows(_ o: DisplayOverrides, _ w: WallpaperSettings) -> some View {
        LabeledContent {
            SettingsPopUp(title: "Frame rate", selection: Binding(get: { o.frameRateLimit },
                                                                  set: { v in set { $0.frameRateLimit = v } }),
                          options: frameRateOptions)
        } label: {
            OverrideLabel(title: "Frame rate", overridden: o.frameRateLimit != nil) { set { $0.frameRateLimit = nil } }
        }
        LabeledContent {
            SettingsPopUp(title: "Quality", selection: Binding(get: { o.quality }, set: { v in set { $0.quality = v } }),
                          options: [("Default (\(w.quality.title))", String?.none)]
                            + WallpaperSettings.Quality.allCases.map { ($0.title, String?.some($0.rawValue)) })
        } label: {
            OverrideLabel(title: "Quality", overridden: o.quality != nil) { set { $0.quality = nil } }
        }
        LabeledContent {
            SettingsPopUp(title: "Music", selection: Binding(get: { o.music }, set: { v in set { $0.music = v } }),
                          options: [("Default (\(defaultMusic))", MusicSpec.Display?.none)]
                            + MusicSpec.Display.allCases.map { ($0.label, MusicSpec.Display?.some($0)) })
        } label: {
            OverrideLabel(title: "Music", overridden: o.music != nil) { set { $0.music = nil } }
        }
    }

    /// The screensaver's default by name: its one style, else "Playlist".
    private var screensaverDefault: String? {
        let l = model.library.screensaverLineup
        guard !l.rotates, l.night == nil, let id = l.playlist.first else { return l.playlist.isEmpty ? nil : "Playlist" }
        return model.preset(id)?.name
    }

    private var defaultMusic: String {
        let ms = model.library.musicSettings
        return ms.drawsOnWallpaper ? ms.displayMode.label : "Off"
    }

    /// Default, the display's own rate, then every exact divisor under it.
    private var frameRateOptions: [(title: String, value: Double?)] {
        let refresh = DisplayRefresh.rate(key)
        let limit = model.library.frameRate ?? 120
        var out: [(String, Double?)] = [("Default (\(min(limit, Int(refresh))) fps)", nil),
                                        ("Display Rate (\(Int(refresh)) fps)", 0)]
        for f in WallpaperBudget.ladder where f < refresh - 0.5 { out.append(("\(Int(f)) fps", f)) }
        return out
    }
}

/// One surface's content on one display: the pop-up (Default · styles · Colour · Image · Off)
/// and, for a colour, its well; for an image, the picture (a built-in photo or Choose…) and how
/// it fills the display.
private struct DisplayContentRows: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    let key: String
    let surface: DisplaySurface
    /// The display's own content (nil = the default).
    let content: DisplayContent?
    let styles: [Preset]
    let defaultName: String?

    /// What the pop-up chooses: a style (nil = the default), or a kind whose value is below it.
    private enum Choice: Hashable { case style(UUID?), color, image, off }

    private var title: String { surface == .screensaver ? "Screensaver" : "Wallpaper" }
    /// The last colour / picture chosen here this session, so Off and back brings it back.
    private var memoryKey: String { "\(key).\(surface.rawValue)" }

    private func set(_ c: DisplayContent?) {
        let k = key, s = surface
        if let c { switch c { case .color, .image: ContentMemory.shared.last[memoryKey] = c; default: break } }
        Motion.run { center.setContent(k, c, for: s) }
    }

    var body: some View {
        let c = content ?? .style(nil)
        LabeledContent {
            ContentPopUp(title: title, selection: Binding(get: { choice(c) }, set: pick), groups: choices)
        } label: {
            OverrideLabel(title: title, overridden: content != nil) { set(nil) }
        }
        switch c {
        case .color(let hex):
            LabeledContent {
                colorWell(hex)
            } label: {
                Text("Colour")
            }
        case .image(let img):
            LabeledContent {
                HStack(spacing: Space.xs) {
                    ContentPopUp(title: "\(title) picture", selection: Binding(get: { Self.token(img) }, set: { t in
                        guard let i = Self.image(t, fill: img.fill), i != img else { return }
                        set(.image(i))
                    }), groups: pictureChoices(img))
                    Button(scaled: "Choose…") { choose() }
                        .help("Pick an image file — it's copied into DotStudio's library")
                }
            } label: {
                Text("Picture")
            }
            SettingsValueRow("Fill", valueWidth: segmentWidth) {
                ScaledSegmentedPicker(title: "\(title) fill", selection: Binding(get: { img.fill }, set: { f in
                    var i = img
                    i.fill = f
                    set(.image(i))
                }), options: [("Fill", SpanGroup.Fill.fill), ("Fit", .fit), ("Stretch", .stretch)], fills: true)
            }
        default:
            EmptyView()
        }
    }

    private func choice(_ c: DisplayContent) -> Choice {
        switch c {
        case .style(let id): return .style(id)
        case .color: return .color
        case .image: return .image
        case .off: return .off
        }
    }

    private func pick(_ ch: Choice) {
        let c = content ?? .style(nil)
        guard ch != choice(c) else { return }
        switch ch {
        case .style(let id):
            set(id.map { .style($0) })
        case .color:
            if case .color? = ContentMemory.shared.last[memoryKey] { set(ContentMemory.shared.last[memoryKey]) } else { set(.color("#000000")) }
        case .image:
            if case .image? = ContentMemory.shared.last[memoryKey] {
                set(ContentMemory.shared.last[memoryKey])
            } else if let first = DisplayImage.builtInNames().first {
                set(.image(DisplayImage(file: first, builtIn: true)))
            } else {
                choose()
            }
        case .off:
            set(.off)
        }
    }

    private var choices: [[(title: String, value: Choice)]] {
        let first = defaultName.map { "Default (\(menuName($0, limit: 24)))" } ?? "Default"
        var head: [(title: String, value: Choice)] = [(first, .style(nil))]
        head += styles.map { (menuName($0.name), Choice.style($0.id)) }
        // A style of its own that's gone from the list still reads as itself (not blank).
        if let id = content?.styleID, !styles.contains(where: { $0.id == id }) { head.append(("Its Own Style", .style(id))) }
        return [head, [("Colour", .color), ("Image", .image), ("Off", .off)]]
    }

    // MARK: Colour

    @ViewBuilder
    private func colorWell(_ hex: String) -> some View {
        let binding = Binding<Color>(get: {
            let rgb = DisplayContent.color(hex).rgb ?? (0, 0, 0)
            return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
        }, set: { color in
            guard let h = Self.hex(color), h != DisplayContent.normalizedHex(hex) else { return }
            let k = key, s = surface
            ContentMemory.shared.last[memoryKey] = .color(h)
            center.setContent(k, .color(h), for: s)        // (no animation: a well drags continuously)
        })
        if console {
            ConsoleColorWell(title: hex.uppercased(), color: binding)
        } else {
            ColorPicker("\(title) colour", selection: binding, supportsOpacity: false)
                .labelsHidden()
        }
    }

    static func hex(_ c: Color) -> String? {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return nil }
        func b(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", b(n.redComponent), b(n.greenComponent), b(n.blueComponent))
    }

    // MARK: Picture

    private static func token(_ i: DisplayImage) -> String { (i.builtIn ? "b:" : "f:") + i.file }

    private static func image(_ token: String, fill: SpanGroup.Fill) -> DisplayImage? {
        guard token.count > 2 else { return nil }
        return DisplayImage(file: String(token.dropFirst(2)), builtIn: token.hasPrefix("b:"), fill: fill)
    }

    /// The user's own picture (when that's what shows), then the built-in photos.
    private func pictureChoices(_ img: DisplayImage) -> [[(title: String, value: String)]] {
        let builtIns = DisplayImage.builtInNames().map { (Self.photoName($0), "b:" + $0) }
        var own: [(title: String, value: String)] = []
        if !img.builtIn { own.append(("Your Image", Self.token(img))) }
        else if !builtIns.contains(where: { $0.1 == Self.token(img) }) { own.append((Self.photoName(img.file), Self.token(img))) }
        return [own, builtIns].filter { !$0.isEmpty }
    }

    /// "01-calahonda-cliff.jpg" → "Calahonda Cliff".
    static func photoName(_ file: String) -> String {
        var stem = (file as NSString).deletingPathExtension
        if let dash = stem.firstIndex(of: "-"), stem[..<dash].allSatisfy(\.isNumber) { stem = String(stem[stem.index(after: dash)...]) }
        return stem.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    /// Choose an image file (images only), copied into the library's media folder.
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a picture for this display's \(surface == .screensaver ? "screensaver" : "wallpaper")"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if center.importImage(url, for: key, surface: surface), case .image(let i) = center.ownSettings(key).content(surface) {
            ContentMemory.shared.last[memoryKey] = .image(i)
        }
    }
}

/// The last colour / picture picked per display and surface, this session (not stored: the
/// display's own settings hold what plays).
private final class ContentMemory {
    static let shared = ContentMemory()
    var last: [String: DisplayContent] = [:]
}

/// A pop-up whose options come in groups, a divider between them — SettingsPopUp's look in
/// both looks (Console: the Console dropdown; Classic: the stock pop-up, or a menu button at the
/// larger text sizes).
struct ContentPopUp<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let groups: [[(title: String, value: Value)]]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.console) private var console

    private var current: String { groups.joined().first { $0.value == selection }?.title ?? "" }

    var body: some View {
        if console {
            ConsoleMenuButton(title: title) {
                entries
            } label: {
                HStack(spacing: Space.xs) {
                    Text(current).textRole(.consoleBody).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ConsoleInk.legend)
                }
            }
            .buttonStyle(.keycap)
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(current)
        } else if typeSize < SettingsMetrics.scaledControlsFrom {
            picker.labelsHidden().fixedSize()
        } else {
            Menu {
                picker.pickerStyle(.inline).labelsHidden()
            } label: {
                Text(current).textRole(.body).lineLimit(1)
            }
            .menuStyle(.button)
            .fixedSize()
        }
    }

    private var entries: [MenuEntry] {
        var out: [MenuEntry] = []
        for (i, g) in groups.enumerated() {
            if i > 0 { out.append(.divider) }
            out += MenuEntry.choices(g, selection: $selection)
        }
        return out
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(groups.indices, id: \.self) { g in
                if g > 0 { Divider() }
                ForEach(groups[g].indices, id: \.self) { i in Text(groups[g][i].title).tag(groups[g][i].value) }
            }
        }
    }
}

enum DisplayRefresh {
    /// A connected display's refresh rate (60 for one that isn't a real screen: shots, demos,
    /// a remembered display).
    static func rate(_ key: String) -> Double {
        let s = NSScreen.screens.first { DisplayIdentity.key($0) == key }
        return Double(s?.maximumFramesPerSecond ?? 60)
    }
}

/// Where music shows on this desk (DisplaySetup.music, MusicPlacement): on every display, or on
/// one — and what the others do while it plays. With a span playing and music on every display,
/// the span's member that carries it (SpanGroup.musicDisplay): one place for music.
private struct MusicPlacementSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let setup: DisplaySetup
    /// The span shown on the map (Span across), if any.
    let group: SpanGroup?

    private var placement: MusicPlacement { setup.music ?? MusicPlacement() }

    /// The pop-up's value for a target: "all", "main", or "k:" + a display key.
    private static func token(_ t: MusicPlacement.Target) -> String {
        switch t {
        case .all: return "all"
        case .one(nil): return "main"
        case .one(let k?): return "k:" + k
        }
    }

    private static func target(_ token: String) -> MusicPlacement.Target {
        switch token {
        case "all": return .all
        case "main": return .one(nil)
        default: return .one(String(token.dropFirst(2)))
        }
    }

    var body: some View {
        let p = placement
        Section {
            LabeledContent("Music on") {
                SettingsPopUp(title: "Music on", selection: Binding(get: { Self.token(p.target) }, set: { t in
                    var next = p
                    next.target = Self.target(t)
                    Motion.run { center.setMusic(next) }
                }), options: targetOptions(p))
            }
            if p.target != .all {
                LabeledContent("Other displays") {
                    SettingsPopUp(title: "Other displays", selection: Binding(get: { p.others }, set: { o in
                        var next = p
                        next.others = o
                        Motion.run { center.setMusic(next) }
                    }), options: [("Keep Playing", MusicPlacement.Others.keepPlaying), ("Backdrop Continues", .backdrop),
                                  ("Artwork Spans", .artwork), ("Off", .off)])
                }
            } else if let group, setup.spans.contains(where: { $0.id == group.id }) {
                LabeledContent("In the span") {
                    SettingsPopUp(title: "In the span",
                                  selection: Binding(get: { group.musicDisplay }, set: { v in
                                      let id = group.id
                                      Motion.run { center.updateSpan(id) { $0.musicDisplay = v } }
                                  }),
                                  options: spanOptions(group))
                }
            }
        } header: {
            SettingsHeader("Music")
        }
    }

    private func name(_ key: String) -> String {
        roster.display(key)?.name ?? setup.names[key] ?? "Display"
    }

    private func targetOptions(_ p: MusicPlacement) -> [(title: String, value: String)] {
        var out: [(title: String, value: String)] = [("All Displays", "all"), ("Main Display", "main")]
        out += roster.displays.map { (menuName($0.name, limit: 30), "k:" + $0.key) }
        // A display picked before that isn't connected now still reads as itself.
        if case .one(let k?) = p.target, roster.display(k) == nil { out.append((menuName(name(k), limit: 30), "k:" + k)) }
        return out
    }

    /// Automatic (macOS's main display if it's in the span, else the largest), then each member.
    private func spanOptions(_ group: SpanGroup) -> [(title: String, value: String?)] {
        var auto = group
        auto.musicDisplay = nil
        let autoKey = SpanGeometry.solve(auto, displays: center.spanDisplays)?.musicKey
        let autoTitle = autoKey.map { "Automatic (\(menuName(name($0), limit: 22)))" } ?? "Automatic"
        return [(autoTitle, nil)] + group.members.map { (menuName(name($0.key), limit: 30), String?.some($0.key)) }
    }
}

/// When a new display connects, and every saved combination of displays.
private struct SetupsSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    let current: DisplaySetup?

    var body: some View {
        Section {
            LabeledContent("When a new display connects") {
                SettingsPopUp(title: "When a new display connects",
                              selection: Binding(get: { center.newDisplayPolicy }, set: { center.setNewDisplayPolicy($0) }),
                              options: [("Ask", DisplayPrefs.NewDisplay.ask), ("Use Same as Others", .same),
                                        ("Do Nothing", .nothing)])
            }
            ForEach(center.setups) { s in SetupRow(setup: s, isCurrent: s.id == current?.id) }
        } header: {
            SettingsHeader("Setups")
        }
    }
}

/// One saved setup: its name (editable), what it is, Delete.
private struct SetupRow: View {
    @State private var confirmDelete = false
    @ObservedObject private var center = DisplaySetupCenter.shared
    let setup: DisplaySetup
    let isCurrent: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $text, prompt: Text(setup.autoName))
                    .textFieldStyle(.plain)
                    .labelsHidden()          // the name itself, at the row's start (not a "Name" row)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, f in if !f { commit() } }
                    .accessibilityLabel("Setup name")
                Text(detail).settingsText(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isCurrent {
                Button { confirmDelete = true } label: { Text("Delete").settingsText(.caption) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .help("Forget this setup")
                    .confirmationDialog("Delete “\(setup.name ?? setup.autoName)”?", isPresented: $confirmDelete) {
                        Button("Delete", role: .destructive) { Motion.run { center.delete(setup.id) } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Its arrangement and picture are removed. The displays keep their own settings.")
                    }
            }
        }
        .onAppear { text = setup.name ?? "" }
        .onChange(of: setup.name) { _, n in if !focused { text = n ?? "" } }
    }

    private var detail: String {
        let n = setup.displays.count
        let how: String
        switch setup.play {
        case .same: how = "Same on each"
        case .each: how = "Different on each"
        case .picture: how = "Span across"
        }
        let what = "\(n) display\(n == 1 ? "" : "s") · \(how)"
        return isCurrent ? "In use · " + what : what
    }

    private func commit() {
        guard text != (setup.name ?? "") else { return }
        center.rename(setup.id, to: text)
    }
}

/// With one display: what One picture is, so it's known before a second display is plugged in —
/// two screens drawn as one picture (a sun setting across the seam), one line, nothing to press.
private struct OnePictureTeaser: View {
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .body) private var height: CGFloat = 92

    var body: some View {
        Section {
            HStack(alignment: .center, spacing: Space.m) {
                picture
                    .frame(width: height * 2.35, height: height)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Span across")
                        .settingsText(console ? .consoleBodySmallEmphasis : .calloutEmphasis)
                    Text("Connect another display to stretch one wallpaper across both, sized to the real screens.")
                        .settingsText(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Space.xxs)
            .accessibilityElement(children: .combine)
        }
    }

    /// Two panels, one sunset: the sun sits across the bezel so it reads as a single image.
    private var picture: some View {
        Canvas { g, size in
            let gap = size.height * 0.07
            let w = (size.width - gap) / 2, h = size.height * 0.82
            let y = (size.height - h) / 2 - size.height * 0.04
            let left = CGRect(x: 0, y: y, width: w, height: h)
            let right = CGRect(x: w + gap, y: y, width: w, height: h)
            let whole = CGRect(x: 0, y: y, width: size.width, height: h)
            let sky = Gradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.45), Color(red: 0.93, green: 0.48, blue: 0.30),
                                        Color(red: 0.99, green: 0.78, blue: 0.45)])
            for panel in [left, right] {
                var c = g
                c.clip(to: Path(roundedRect: panel, cornerRadius: 3))
                c.fill(Path(whole), with: .linearGradient(sky, startPoint: CGPoint(x: 0, y: whole.minY),
                                                          endPoint: CGPoint(x: 0, y: whole.maxY)))
                let sun = CGRect(x: size.width / 2 - h * 0.22, y: whole.minY + h * 0.42, width: h * 0.44, height: h * 0.44)
                c.fill(Path(ellipseIn: sun), with: .color(Color(red: 1, green: 0.93, blue: 0.75)))
                c.fill(Path(CGRect(x: 0, y: whole.minY + h * 0.72, width: size.width, height: h * 0.28)),
                       with: .color(Color(red: 0.12, green: 0.14, blue: 0.24)))
                g.stroke(Path(roundedRect: panel, cornerRadius: 3), with: .color(.primary.opacity(0.35)), lineWidth: 1)
            }
            // stands
            for panel in [left, right] {
                let s = CGRect(x: panel.midX - w * 0.08, y: panel.maxY, width: w * 0.16, height: size.height - panel.maxY)
                g.fill(Path(s), with: .color(.primary.opacity(0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}
