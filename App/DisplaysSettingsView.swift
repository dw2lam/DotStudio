//  DisplaysSettingsView.swift — Settings › Displays (issues #7, #5 and #9), in both looks.
//
//    1. The display map (DisplayMap.swift): every connected display to scale, numbered as
//       Identify shows them. A click selects a display; ⇧/⌘-click selects several, to span them.
//       Displays that aren't connected aren't shown (owner, #9): their own settings stay with
//       them (Library.knownDisplays) and come back when plugged in.
//    2. The selected display's panel, right under the map (no desk-wide mode first — #9):
//         • its header: the number, the name, Reset All while it has settings of its own;
//         • Screensaver and Wallpaper: Same as Others (the default) · a style · Colour · Image ·
//           Off, each surface separately, with the colour well or the picture under it — for
//           the surfaces its span doesn't cover;
//         • Span: Not Spanned · Span with <a display> · Join Span (Displays 2 + 3) — or, in a
//           span, Spanned with … · Leave Span; then the span's own section (SpanArrangeEditor:
//           Covers, Style, Fill, Bezel gap, its Size; the map arranges it);
//         • More (closed until opened): frame rate, quality, music and the lock screen picture.
//       A display's own settings always apply (Shared/DisplaySetup.swift, "The 1.8 rule"); they
//       belong to the display (Library.knownDisplays) and come back on any desk.
//       Several displays selected: "Span These Displays" instead.
//    3. Music (two displays or more): on every display, or on one (Main / a chosen display) with
//       what the others do meanwhile — DisplaySetup.music. With music on every display and the
//       selected display in a span, which member carries music inside it (SpanGroup.musicDisplay).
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

    /// The display whose panel shows: the one picked on the map, else the first connected one.
    private var selectedKey: String? {
        if let s = center.selected, roster.display(s) != nil { return s }
        return roster.displays.first?.key
    }

    private func number(_ key: String) -> Int? { roster.displays.firstIndex { $0.key == key }.map { $0 + 1 } }

    var body: some View {
        let setup = center.current
        let sel = selectedKey
        let multi = center.multi.filter { roster.display($0) != nil }
        let group = multi.count < 2 ? sel.flatMap { setup?.span(containing: $0) } : nil
        Section {
            DisplayMap(setup: setup, selected: sel, multi: multi.count >= 2 ? multi : [],
                       group: group ?? setup?.spans.first, editing: group != nil)
        } header: {
            SettingsHeader("Displays", beta: true)
        }
        .consoleModuleSection()

        if multi.count >= 2 {
            SpanTheseSection(keys: multi)
        } else if let setup, let sel, let d = roster.display(sel) {
            DisplayPanel(display: d, number: number(d.key) ?? 1, setup: setup, own: model.library.ownSettings(d.key))
        }
        // One display: what spanning is, for when a second one connects.
        if roster.displays.count < 2 {
            OnePictureTeaser()
                .consoleModuleSection()
        }
        if let setup, roster.displays.count > 1 {
            MusicPlacementSection(setup: setup, group: group)
        }

        SetupsSection(current: setup)
    }
}

/// The selected (connected) display: its own rows and the Span pop-up; the span's section when
/// it's in one; More.
private struct DisplayPanel: View {
    @ObservedObject private var roster = DisplayRoster.shared
    let display: DisplayInfo
    let number: Int
    let setup: DisplaySetup
    let own: DisplayOverrides

    var body: some View {
        let group = setup.span(containing: display.key)
        // Its own rows for what no span draws on it (a member keeps the other surface's).
        let free = DisplaySurface.allCases.filter { !(group?.covers($0) ?? false) }
        Section {
            DisplayOwnRows(key: display.key, overrides: own, surfaces: free)
            if roster.displays.count > 1 {
                SpanRow(key: display.key, setup: setup)
            }
            // (In this section, not one of its own: a header-less section leaves an empty band
            // in Console.)
            DisplayMoreRows(key: display.key, overrides: own)
        } header: {
            DisplayHeader(number: number, name: display.name) {
                if !own.isEmpty { ResetAllButton(key: display.key) }
            }
        }
        if let group {
            SpanSection(group: group, display: display)
        }
    }
}

/// Span: whether the display is in a span, and the way in or out — Not Spanned · Span with <a
/// display> · Join Span (Displays 2 + 3); in a span: Spanned with … · Leave Span.
private struct SpanRow: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let key: String
    let setup: DisplaySetup

    private enum Choice: Hashable { case none, with(String), join(UUID), current(UUID) }

    private func number(_ k: String) -> Int { (roster.displays.firstIndex { $0.key == k } ?? -1) + 1 }
    private func name(_ k: String) -> String { roster.display(k)?.name ?? setup.names[k] ?? "Display" }

    /// "LG HDR 4K" for one display, "Displays 2 + 3" for several.
    private func names(_ keys: [String]) -> String {
        keys.count == 1 ? menuName(name(keys[0]), limit: 28)
                        : "Displays " + keys.map { "\(number($0))" }.sorted().joined(separator: " + ")
    }

    var body: some View {
        let g = setup.span(containing: key)
        LabeledContent {
            ContentPopUp(title: "Span", selection: Binding(get: { g.map { .current($0.id) } ?? .none }, set: pick),
                         groups: choices(g))
        } label: {
            Text("Span")
        }
    }

    private func choices(_ g: SpanGroup?) -> [[(title: String, value: Choice)]] {
        if let g {
            let others = g.members.map(\.key).filter { $0 != key }
            return [[("Spanned with \(names(others))", .current(g.id))], [("Leave Span", .none)]]
        }
        var ways: [(title: String, value: Choice)] = []
        for d in roster.displays where d.key != key && setup.span(containing: d.key) == nil {
            ways.append(("Span with \(menuName(d.name, limit: 28))", .with(d.key)))
        }
        for sg in setup.spans {
            ways.append(("Join Span (\(names(sg.members.map(\.key))))", .join(sg.id)))
        }
        return [[("Not Spanned", .none)], ways].filter { !$0.isEmpty }
    }

    private func pick(_ c: Choice) {
        let k = key
        switch c {
        case .current: return
        case .none:
            Motion.run { center.leaveSpan(k) }
        case .with(let other):
            let order = roster.displays.map(\.key)
            let pair = [k, other].sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
            Motion.run { _ = center.createSpan(pair) }
        case .join(let id):
            Motion.run { center.joinSpan(k, id) }
        }
    }
}

/// Several displays selected on the map (⇧/⌘-click): span them.
private struct SpanTheseSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let keys: [String]

    var body: some View {
        let numbers = keys.compactMap { k in roster.displays.firstIndex { $0.key == k }.map { $0 + 1 } }.sorted()
        Section {
            LabeledContent {
                Button(scaled: "Span These Displays") { Motion.run { center.spanSelected() } }
                    .fixedSize()
            } label: {
                HStack(spacing: Space.xxs) {
                    ForEach(numbers, id: \.self) { DisplayNumberBadge(number: $0) }
                }
            }
        } header: {
            SettingsHeader("\(keys.count) Displays Selected")
        }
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
                .help("Back to the same as the others")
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
            .help("Every setting of this display back to the same as the others")
    }
}

/// A display's own content rows, for the surfaces no span covers (`surfaces`): what its
/// screensaver and its wallpaper show — Same as Others · a style · Colour · Image · Off, with the
/// colour or the picture under it. Rows only (the caller's Section holds them).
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
                               defaultName: w.followsScreensaver ? nil : wallpaper.currentPreset?.name)
        }
    }

    /// The screensaver's default by name: its one style, else "Playlist".
    private var screensaverDefault: String? {
        let l = model.library.screensaverLineup
        guard !l.rotates, l.night == nil, let id = l.playlist.first else { return l.playlist.isEmpty ? nil : "Playlist" }
        return model.preset(id)?.name
    }
}

/// More (closed until opened), the last rows of the display's section: its frame rate,
/// quality and music on the wallpaper — while its wallpaper isn't Off — and the lock screen
/// picture. Only with the live wallpaper on (they're all about it). Rows only.
struct DisplayMoreRows: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperController.shared
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let key: String
    let overrides: DisplayOverrides

    /// Settings of its own in here (the header says so while it's closed).
    private var changed: Bool {
        let o = overrides
        return o.frameRateLimit != nil || o.quality != nil || o.music != nil || o.lockPicture != nil
    }

    var body: some View {
        let w = wallpaper.settings
        if w.enabled {
            let o = overrides
            Group {
                Button {
                    withAnimation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion)) { center.moreOpen.toggle() }
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(console ? ConsoleInk.legend : Color.secondary)
                            .rotationEffect(.degrees(center.moreOpen ? 90 : 0))
                        Text("More")
                        if changed && !center.moreOpen { OwnSettingsDot() }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More")
                .accessibilityValue(center.moreOpen ? "Expanded" : "Collapsed")
                if center.moreOpen {
                    if o.wallpaperContent != .off { wallpaperRows(o, w) }
                    Toggle(isOn: Binding(get: { o.lockPicture ?? w.lockScreen },
                                         set: { v in set { $0.lockPicture = v == w.lockScreen ? nil : v } })) {
                        OverrideLabel(title: "Lock screen picture", overridden: o.lockPicture != nil) { set { $0.lockPicture = nil } }
                    }
                    .formSwitchSize()
                }
            }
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
                          options: [("Same as Others (\(w.quality.title))", String?.none)]
                            + WallpaperSettings.Quality.allCases.map { ($0.title, String?.some($0.rawValue)) })
        } label: {
            OverrideLabel(title: "Quality", overridden: o.quality != nil) { set { $0.quality = nil } }
        }
        LabeledContent {
            SettingsPopUp(title: "Music", selection: Binding(get: { o.music }, set: { v in set { $0.music = v } }),
                          options: [("Same as Others (\(defaultMusic))", MusicSpec.Display?.none)]
                            + MusicSpec.Display.allCases.map { ($0.label, MusicSpec.Display?.some($0)) })
        } label: {
            OverrideLabel(title: "Music", overridden: o.music != nil) { set { $0.music = nil } }
        }
    }

    private var defaultMusic: String {
        let ms = model.library.musicSettings
        return ms.drawsOnWallpaper ? ms.displayMode.label : "Off"
    }

    /// Same as others, the display's own rate, then every exact divisor under it.
    private var frameRateOptions: [(title: String, value: Double?)] {
        let refresh = DisplayRefresh.rate(key)
        let limit = model.library.frameRate ?? 120
        var out: [(String, Double?)] = [("Same as Others (\(min(limit, Int(refresh))) fps)", nil),
                                        ("Display Rate (\(Int(refresh)) fps)", 0)]
        for f in WallpaperBudget.ladder where f < refresh - 0.5 { out.append(("\(Int(f)) fps", f)) }
        return out
    }
}

/// One surface's content on one display: the pop-up (Same as Others · styles · Colour · Image · Off)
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
        let first = defaultName.map { "Same as Others (\(menuName($0, limit: 24)))" } ?? "Same as Others"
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
    /// The selected display's span, if any.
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

/// When a new display connects, and every saved combination of displays. A setup that isn't in
/// use is deleted by swiping its row (either way, on a trackpad: Delete shows on the side it
/// uncovers — tap it, or swipe all the way) or from its context menu (Delete…, confirmed); a
/// delete can be undone for a few seconds. Clicking a row does nothing; Rename… is in the menu.
private struct SetupsSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    let current: DisplaySetup?
    @State private var undo: (setup: DisplaySetup, index: Int)?

    var body: some View {
        Section {
            LabeledContent("When a new display connects") {
                SettingsPopUp(title: "When a new display connects",
                              selection: Binding(get: { center.newDisplayPolicy }, set: { center.setNewDisplayPolicy($0) }),
                              options: [("Ask", DisplayPrefs.NewDisplay.ask), ("Use Same as Others", .same),
                                        ("Do Nothing", .nothing)])
            }
            ForEach(center.setups) { s in
                SetupRow(setup: s, isCurrent: s.id == current?.id) {
                    if let gone = center.delete(s.id) { withAnimation(.easeOut(duration: 0.2)) { undo = gone } }
                }
            }
            if let u = undo {
                HStack(spacing: Space.s) {
                    Text("Deleted “\(u.setup.title)”").settingsText(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: Space.s)
                    Button(scaled: "Undo") {
                        center.restore(u.setup, at: u.index)
                        withAnimation(.easeOut(duration: 0.2)) { undo = nil }
                    }
                    .fixedSize()
                }
                .task(id: u.setup.id) {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    if undo?.setup.id == u.setup.id { withAnimation(.easeOut(duration: 0.2)) { undo = nil } }
                }
            }
        } header: {
            SettingsHeader("Setups")
        }
    }
}

/// One saved setup: its name and what it is. Swipe to delete (not the one in use); a context
/// menu with Rename… and Delete…. A click does nothing.
private struct SetupRow: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let setup: DisplaySetup
    let isCurrent: Bool
    /// Delete now (Undo follows).
    let delete: () -> Void
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var text = ""
    @FocusState private var focused: Bool
    /// The swipe under way (points, + = the row moves right); nil = none.
    @State private var swipe: CGFloat?

    @ScaledLength(relativeTo: .body) private var revealWidth: CGFloat = 76
    /// A swipe this long deletes on release, without the tap.
    private var fullSwipe: CGFloat { revealWidth * 2.6 }

    private var revealed: Bool { center.revealedSetup == setup.id }
    /// Where the row sits now.
    private var offset: CGFloat {
        if let swipe { return swipe }
        return revealed ? (center.revealedLeading ? revealWidth : -revealWidth) : 0
    }

    var body: some View {
        let x = offset
        content
            // Uncovering the leading edge pushes the row along; the trailing Delete covers the
            // row's end instead, so the name always reads from its start.
            .offset(x: max(x, 0))
            .padding(.trailing, max(-x, 0))
            .frame(maxWidth: .infinity, alignment: .leading)
            // The red Delete in the room the row uncovers (it never takes part in the layout).
            .overlay(alignment: x >= 0 ? .leading : .trailing) {
                if x != 0 {
                    Button { delete() } label: {
                        Text("Delete")
                            .settingsText(.bodyEmphasis)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: abs(x))
                            .frame(maxHeight: .infinity)
                            .background(Color.red)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete \(setup.title)")
                }
            }
            .clipped()
        .background(SwipeCatcher(enabled: !isCurrent && !renaming, changed: { t in
            swipe = clamp(base + t)
        }, ended: { t in
            let end = clamp(base + t)
            swipe = nil
            withAnimation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion)) {
                if abs(end) >= fullSwipe {
                    center.revealedSetup = nil
                    delete()
                } else if abs(end) >= revealWidth / 2 {
                    center.revealedLeading = end > 0
                    center.revealedSetup = setup.id
                } else if revealed {
                    center.revealedSetup = nil
                }
            }
        }))
        .contextMenu {
            Button("Rename…") { startRename() }
            Button("Delete…", role: .destructive) { confirmDelete = true }
                .disabled(isCurrent)
        }
        .confirmationDialog("Delete “\(setup.title)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Motion.run { delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its arrangement and spans are removed. The displays keep their own settings.")
        }
        .accessibilityAction(named: "Rename") { startRename() }
        .accessibilityActions {
            if !isCurrent { Button("Delete") { confirmDelete = true } }
        }
    }

    /// The row's offset before this swipe.
    private var base: CGFloat { revealed ? (center.revealedLeading ? revealWidth : -revealWidth) : 0 }

    private func clamp(_ v: CGFloat) -> CGFloat { min(max(v, -fullSwipe * 1.1), fullSwipe * 1.1) }

    private var content: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    TextField("Name", text: $text, prompt: Text(setup.autoName))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .focused($focused)
                        .onSubmit(commit)
                        .onExitCommand { renaming = false }
                        .onChange(of: focused) { _, f in if !f { commit() } }
                        .accessibilityLabel("Setup name")
                } else {
                    Text(setup.title).lineLimit(1)
                }
                Text(detail).settingsText(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        // A click closes a row swiped open; otherwise it does nothing.
        .onTapGesture { if revealed { withAnimation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion)) { center.revealedSetup = nil } } }
    }

    private var detail: String {
        let n = setup.displays.count, k = setup.spans.count
        var what = "\(n) display\(n == 1 ? "" : "s")"
        if k > 0 { what += k == 1 ? " · 1 span" : " · \(k) spans" }
        return isCurrent ? "In use · " + what : what
    }

    private func startRename() {
        text = setup.name ?? ""
        renaming = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        guard renaming else { return }
        renaming = false
        guard text != (setup.name ?? "") else { return }
        center.rename(setup.id, to: text)
    }
}

/// A trackpad's horizontal two-finger swipe over the view it backs (either way), reported as the
/// distance the fingers moved (+ = right, whatever the scroll direction setting). Vertical
/// scrolls, mice and wheels pass through untouched. A local event monitor, live while the view
/// is in a window — the Form isn't a List (and Console's isn't a table), so `.swipeActions`
/// can't serve here.
private struct SwipeCatcher: NSViewRepresentable {
    var enabled: Bool
    var changed: (CGFloat) -> Void
    var ended: (CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.enabled = enabled
        v.changed = changed
        v.ended = ended
    }

    final class CatcherView: NSView {
        var enabled = true
        var changed: (CGFloat) -> Void = { _ in }
        var ended: (CGFloat) -> Void = { _ in }
        private var monitor: Any?
        /// nil: not deciding; false: this gesture is vertical (ignored); true: ours.
        private var mine: Bool?
        private var total: CGFloat = 0
        private var swallowMomentum = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // never takes a click

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self else { return e }
                return self.handle(e) ? nil : e
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        /// True: the event is ours (swallowed).
        private func handle(_ e: NSEvent) -> Bool {
            if !e.momentumPhase.isEmpty { return swallowMomentum }
            guard e.hasPreciseScrollingDeltas, e.window === window else { return false }
            let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
            if e.phase.contains(.began) {
                swallowMomentum = false
                total = 0
                let p = convert(e.locationInWindow, from: nil)
                mine = enabled && bounds.contains(p) ? nil : false
                return false
            }
            guard mine != false else { return false }
            if e.phase.contains(.changed) {
                if mine == nil {
                    guard abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) > 0.5 else { return false }
                    mine = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) * 1.5
                    guard mine == true else { return false }
                }
                total += dx
                changed(total)
                return true
            }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
                let was = mine == true
                mine = false
                if was { swallowMomentum = true; ended(total) }
                return was
            }
            return mine == true
        }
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
