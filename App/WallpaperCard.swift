//  WallpaperCard.swift — the Wallpaper destination card: its style (or the screensaver's, synced),
//  Play / Pause / Off, its rows of keys, and the drawn desktop while it's off.

import SwiftUI

/// The live wallpaper — the passenger's zone: Off, Live (a style of its own) or Synced —
/// "Same as Screensaver", the desktop playing whatever the screensaver shows, in step (same
/// playlist slot and night style, on a shared clock), so the screensaver starts exactly where
/// the desktop was. Syncing is the SYNC key on the seam (DestinationRow) and the Style menu's
/// first item; both work while the wallpaper is off (it starts in sync). Picking a style
/// while synced plays that style instead (WallpaperController.use ends syncing).
struct WallpaperCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var slot = WallpaperSlot.shared
    @ObservedObject private var controller = WallpaperController.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.layout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.console) private var console
    let state: GalleryState
    let geometry: DestinationGeometry
    /// The sync morph (DestinationRow): 0 its own readout … 1 following the screensaver.
    var progress: CGFloat = 0
    /// The wallpaper's own style before it followed the screensaver (nil: it was off) — what
    /// the readout rolls from, and back to.
    @State private var lastOwn: UUID?

    /// What the desktop shows: its own style, or — synced — the screensaver's right now
    /// (the slot reports WallpaperController.currentPreset).
    private var style: Preset? {
        // With every connected display on a style of its own (one display, pinned), that's it.
        slot.styleID == nil ? nil : (state.displays.wallpaperNow ?? slot.styleID).flatMap(model.preset)
    }
    /// Live and showing whatever the screensaver shows (WallpaperController.setFollowsScreensaver).
    private var synced: Bool { controller.followsScreensaver && style != nil }
    /// The zone's own readout: its style, or nothing (off).
    private var own: Preset? { synced ? lastOwn.flatMap(model.preset) : style }
    /// The driver's readout: what the screensaver plays now.
    private var driver: Preset? { state.nowPlaying.flatMap(model.preset) }

    var body: some View {
        let _ = Perf.body("WallpaperCard")
        DestinationCardLayout(geometry: geometry, header: header, drawsSurface: false,
                              stateValue: stateValue) {
            preview
        } keys: {
            WallpaperTransport(mode: mode) { select($0) }
            // Synced, the zone's own style recedes: it's following the driver.
            styleKey
                .opacity(1 - 0.4 * progress)
            musicKey
            if roster.showsControls(slot.pins, synced ? model.screensaverPins : [:], alive: { model.preset($0) != nil }) {
                displaysKey
                    .opacity(1 - 0.4 * progress)
            }
        } banner: {
            LoginNudgeBanner(kind: .wallpaper)   // once, after turning it on (SetupGuide.swift)
        }
        .motion(Motion.smooth, value: slot.styleID)
        .motion(Motion.snappy, value: mode)
        .onChange(of: slot.styleID, initial: true) { _, id in
            if !synced { lastOwn = id }
        }
    }

    /// Holding its frame (WallpaperController.togglePause); only while it plays.
    private var paused: Bool { controller.userPaused && style != nil }

    private var mode: WallpaperTransport.Mode {
        style == nil ? .off : paused ? .pause : .play
    }

    private var stateValue: String {
        switch mode {
        case .play: return synced ? "Same as Screensaver" : "On"
        case .pause: return "Paused"
        case .off: return "Off"
        }
    }

    private var header: DestinationHeader {
        let ownSubtitle = own == nil ? "Play any style behind your windows, or the screensaver's."
            : paused ? "Paused on its current frame" : "Playing behind your windows"
        return DestinationHeader(eyebrow: "Wallpaper",
                                 title: driver?.name ?? "Nothing yet",
                                 subtitle: geometry.showsSubtitle ? "Following the screensaver, in step" : nil,
                                 titleFrom: own?.name ?? "Your desktop, alive",
                                 subtitleFrom: ownSubtitle, roll: progress,
                                 badge: DeckBadge(symbol: "photo.fill.on.rectangle.fill", tone: .blue,
                                                  lit: mode == .play))
    }

    /// Its own style (or the drawn desktop when off), with the screensaver's style coming up
    /// over it as the zones sync.
    private var preview: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let own {
                    StyleThumb(preset: own)
                } else {
                    DesktopGlyph()
                }
            }
            .transition(.opacity)
            Group {
                if let driver {
                    StyleThumb(preset: driver)
                } else {
                    Color.black
                }
            }
            .scaleEffect(reduceMotion ? 1 : 1.06 - 0.06 * progress)
            .opacity(progress)
        }
        .overlay(alignment: .topTrailing) {
            // Customize what's on the desktop now: its own style, or the screensaver's when synced.
            if let shown = (progress > 0.5 ? driver : own) ?? style {
                CustomizeButton(name: shown.name, flat: console) { model.edit(shown.id) }
                    .padding(Space.xs)
            }
        }
    }

    // MARK: Keys

    /// Style · its name: "Same as Screensaver" first, then every style.
    private var styleKey: some View {
        let value = synced ? ["Same as Screensaver", "Synced"] : [style?.name ?? "Choose"]
        return DropdownMenu(title: "Wallpaper style") {
            DeckMenus.wallpaperStyle(model, synced: synced, current: style?.id,
                                     sync: { setSynced(true) }, pick: { slot.set($0) })
        } label: {
            // Beside the transport the key is narrower: before its value shortens or
            // truncates, the word "Style" folds away (the icon still names the key).
            ViewThatFits(in: .horizontal) {
                ForEach(value, id: \.self) { v in
                    PanelKeyLabel(symbol: "photo.on.rectangle", title: "Style", values: [v], indicator: .menu)
                    PanelKeyLabel(symbol: "photo.on.rectangle", title: "", values: [v], indicator: .menu)
                }
                PanelKeyLabel(symbol: "photo.on.rectangle", title: "", values: [value[value.count - 1]], indicator: .menu)
            }
        }
        .panelKeyMenu()
        .help(style.map { synced ? "Following the screensaver — pick a style to play one of its own" : $0.name }
              ?? "Choose a style to play behind your windows")
        .accessibilityLabel("Wallpaper style")
        .accessibilityValue(synced ? "Same as Screensaver" : (style?.name ?? "None"))
    }

    /// Music · Off / Corner / Full Screen — what's playing on the wallpaper too ("Also on the live
    /// wallpaper", Settings › Music), shown the way the screensaver shows it.
    private var musicKey: some View {
        let spec = model.library.musicSettings
        let on = spec.drawsOnWallpaper
        return DropdownMenu(title: "Show what's playing on the wallpaper") {
            WallpaperMusicMenu.entries(model)
        } label: {
            PanelKeyLabel(symbol: "music.note", title: "Music", values: [on ? spec.show.label : "Off"],
                          indicator: .menuLED(on))
        }
        .panelKeyMenu()
        .help(on ? "What's playing shows on the wallpaper too — \(spec.show.label.lowercased()), as on the screensaver"
              : "Show what's playing on the wallpaper too, as on the screensaver")
        .accessibilityLabel("Show what's playing on the wallpaper")
        .accessibilityValue(on ? spec.displayMode.label : "Off")
    }

    /// Displays · "Same on all" / "LG: Golden Hour": a style of its own on any display (only with
    /// more than one display connected). Synced, every display follows its screensaver; a pick
    /// here plays a style of its own instead (like the Style menu). Beside the transport the key
    /// is narrow: "Displays" folds away before the value shortens (as the Style key's word does).
    private var displaysKey: some View {
        // Synced, each display shows what its screensaver shows: the screensaver's pins.
        let (values, on) = displayKeyValues(displays: roster.displays,
                                            pins: synced ? (model.library.displayStyles ?? [:]) : slot.pins, model: model)
        return DropdownMenu(title: "Wallpaper on each display") {
            DeckMenus.wallpaperDisplays(model, slot: slot, displays: roster.displays, synced: synced)
        } label: {
            ViewThatFits(in: .horizontal) {
                ForEach(values, id: \.self) { v in
                    PanelKeyLabel(symbol: "display.2", title: "Displays", values: [v], indicator: .menuLED(on))
                    PanelKeyLabel(symbol: "display.2", title: "", values: [v], indicator: .menuLED(on))
                }
                PanelKeyLabel(symbol: "display.2", title: "", values: [values[values.count - 1]],
                              indicator: .menuLED(on))
            }
        }
        .panelKeyMenu()
        .help(synced ? "Every display follows its screensaver — pick a style for a display to play one of its own"
              : on ? "Some displays play a wallpaper of their own — \(values[0])"
              : "Every display plays the same wallpaper — or give a display a style of its own")
        .accessibilityLabel("Wallpaper on each display")
        .accessibilityValue(values[0])
    }

    /// The transport (WallpaperTransport): Play starts the wallpaper when it's off — what it
    /// played before, in sync if it was — or resumes it; Pause holds the current frame; Off
    /// stops it.
    private func select(_ m: WallpaperTransport.Mode) {
        switch m {
        case .play:
            if style == nil {
                Motion.run {
                    if controller.followsScreensaver {
                        controller.setFollowsScreensaver(true)
                    } else if controller.settings.presetID.flatMap(model.preset) != nil {
                        // Off keeps the pick (and the displays' own): on again, not a new pick.
                        controller.setEnabled(true)
                    } else if let id = lastOwn ?? driver?.id ?? model.library.presets.first?.id {
                        slot.set(id)
                    }
                }
            }
            // Starting clears a pause in the controller; a pause left over (or the playing
            // wallpaper's) is lifted here.
            if controller.userPaused { controller.togglePause() }
        case .pause:
            if style != nil && !controller.userPaused { controller.togglePause() }
        case .off:
            if style != nil { Motion.run { slot.stop() } }
        }
    }

    private func setSynced(_ on: Bool) {
        Motion.run(Motion.sync) { controller.setFollowsScreensaver(on) }
    }
}

// MARK: - Wallpaper transport

/// Play · Pause · Off: the wallpaper's three states as one row ("Playback" and a small
/// segmented strip of icon keys, the current one pressed in). Each key says what it does in
/// its tooltip and to VoiceOver.
private struct WallpaperTransport: View {
    enum Mode: CaseIterable { case play, pause, off }

    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var consoleKey: CGFloat = 26
    @ScaledLength(relativeTo: .caption2) private var legendIconBox: CGFloat = 15
    @ScaledLength(relativeTo: .callout) private var height: CGFloat = 30
    let mode: Mode
    let select: (Mode) -> Void

    @ScaledLength(relativeTo: .callout) private var iconBox: CGFloat = 16

    var body: some View {
        if console { consoleRow } else { classicRow }
    }

    /// Console (the Stitch transport): the PLAYBACK legend, and ▶ ‖ ⏻ as three small keys in a
    /// recessed well — Play a blue key while the wallpaper plays, Pause an amber key held down
    /// while it's paused (owner, 2026-11-27: blue reads "go", red "stop", green is a toggle's on —
    /// amber is the hold), Off held down while it's off.
    private var consoleRow: some View {
        HStack(spacing: Space.xs - 2) {
            Image(systemName: "playpause")
                .scaledFont { .scaled(points: 11.5, $0, weight: .medium) }
                .foregroundStyle(ConsoleInk.legend)
                .frame(width: legendIconBox)
            ViewThatFits(in: .horizontal) {
                Text("Playback").textRole(.legend).foregroundStyle(ConsoleInk.legend).lineLimit(1).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: ConsoleKeycapStyle.wellSpacing) {
                ForEach(Mode.allCases, id: \.self) { m in consoleKey(m) }
            }
            .padding(EdgeInsets(top: ConsoleKeycapStyle.wellInset, leading: ConsoleKeycapStyle.wellInset,
                                    bottom: ConsoleKeycapStyle.wellBottomInset - 2, trailing: ConsoleKeycapStyle.wellInset))
            .consoleWell(cornerRadius: HubMetrics.wellRadius)
            .fixedSize()
            .padding(.vertical, Space.xxs)
        }
        .modifier(PanelKey.Frame())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wallpaper playback")
    }

    /// A lit key's colour: Play blue, Pause amber, Off a plain key held down.
    private func tint(_ m: Mode) -> ConsoleKeycapStyle.Tint {
        switch m {
        case .play: return .blue
        case .pause: return .yellow
        case .off: return .plain
        }
    }

    private func consoleKey(_ m: Mode) -> some View {
        let on = m == mode
        return Button { if !on { select(m) } } label: {
            Image(systemName: symbol(m))
                .scaledFont { .scaled(points: 10.5, $0, weight: .bold) }
                .frame(width: consoleKey, height: consoleKey)
        }
        .buttonStyle(.keycap(on ? tint(m) : .plain, latched: on && m != .play,
                             cornerRadius: 2, padding: EdgeInsets()))
        .disabled(m == .pause && mode == .off)
        .help(help(m))
        .accessibilityLabel(label(m))
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    @ViewBuilder private var classicRow: some View {
        // A row like the other keys: icon · "Playback" ···· [▶ ‖ ⏻], the three as one
        // small segmented strip, the current one pressed in.
        let h = height - Space.xs
        HStack(spacing: layout.controlGap) {
            Image(systemName: "playpause")
                .scaledFont { .scaled(.callout, $0, weight: .medium) }
                .foregroundStyle(PanelInk.secondary)
                .frame(width: iconBox)
            // The word folds away before the strip would push the card wider.
            ViewThatFits(in: .horizontal) {
                Text("Playback").textRole(.control).lineLimit(1).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(Mode.allCases, id: \.self) { m in
                    key(m, height: h)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: PanelKey.radius, style: .continuous)
                .fill(Color.primary.opacity(0.05)))
            .fixedSize()
        }
        .modifier(PanelKey.Frame())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wallpaper playback")
    }

    private func key(_ m: Mode, height h: CGFloat) -> some View {
        let on = m == mode
        return Button { if !on { select(m) } } label: {
            Image(systemName: symbol(m))
                .scaledFont { .scaled(.footnote, $0, weight: .semibold) }
                .foregroundStyle(on ? (m == .off ? Color.primary : m == .pause ? Color.orange : Color.accentColor)
                                    : PanelInk.secondary)
            .frame(width: (h * 1.4).rounded(), height: h)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelKeyStyle(radius: PanelKey.radius - 2, latched: on))
        .disabled(m == .pause && mode == .off)
        .help(help(m))
        .accessibilityLabel(label(m))
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private func symbol(_ m: Mode) -> String {
        switch m {
        case .play: return "play.fill"
        case .pause: return "pause.fill"
        case .off: return "power"
        }
    }

    private func label(_ m: Mode) -> String {
        switch m {
        case .play: return "Play"
        case .pause: return "Pause"
        case .off: return "Off"
        }
    }

    private func help(_ m: Mode) -> String {
        switch (m, mode) {
        case (.play, .play): return "Playing behind your windows"
        case (.play, .pause): return "Resume the wallpaper"
        case (.play, .off): return "Turn the wallpaper on"
        case (.pause, .pause): return "Paused on its current frame"
        case (.pause, .off): return "Pause — turn the wallpaper on first"
        case (.pause, _): return "Pause the wallpaper on its current frame"
        case (.off, .off): return "The wallpaper is off"
        case (.off, _): return "Turn the wallpaper off"
        }
    }
}

/// A tiny drawn desktop: menu bar, dock, a soft gradient — the "off" state. Console: a
/// powered-off display — a dark screen (in Light Mode too: a screen that's off is dark, never
/// a white box), a faint menu bar and dock, a soft glare across the glass.
private struct DesktopGlyph: View {
    @Environment(\.console) private var console

    var body: some View {
        if console { consoleGlyph } else { classicGlyph }
    }

    /// Fixed greys, not the adaptive tokens: the screen is dark in both modes.
    private static func grey(_ v: Double, _ a: Double = 1) -> Color { Color(.sRGB, red: v, green: v, blue: v + 0.012, opacity: a) }

    private var consoleGlyph: some View {
        ZStack {
            Self.grey(0.055)   // #0E0E11, the dark well
            LinearGradient(stops: [.init(color: .white.opacity(0.07), location: 0),
                                   .init(color: .white.opacity(0.02), location: 0.45),
                                   .init(color: .clear, location: 0.46)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                Rectangle().fill(Self.grey(0.165)).frame(height: 6)            // #2A2A2D
                Spacer()
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Self.grey(0.165))
                    .frame(width: 88, height: 10).padding(.bottom, Space.xs)
            }
            Image(systemName: "sparkles")
                .scaledFont { .scaled(points: 20, $0, weight: .light) }
                .foregroundStyle(Self.grey(0.47))                              // #78767A, the outline grey
        }
        .accessibilityHidden(true)
    }

    private var classicGlyph: some View {
        ZStack {
            LinearGradient(colors: [Color.accentColor.opacity(0.28), Color.purple.opacity(0.18), Color.orange.opacity(0.14)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                Rectangle().fill(.primary.opacity(0.10)).frame(height: 7)
                Spacer()
                Capsule().fill(.primary.opacity(0.10)).frame(width: 96, height: 12).padding(.bottom, Space.xs)
            }
            Image(systemName: "sparkles")
                .scaledFont { .scaled(points: 22, $0, weight: .light) }
                .foregroundStyle(.secondary)
        }
    }
}
