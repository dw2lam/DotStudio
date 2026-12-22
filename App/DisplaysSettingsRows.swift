//  DisplaysSettingsRows.swift — Settings › Displays: a display's own rows (what its screensaver
//  and its wallpaper show, then More) and the pop-up they use.

import AppKit
import SwiftUI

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
        return ms.drawsOnWallpaper ? ms.show.label : "Off"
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
