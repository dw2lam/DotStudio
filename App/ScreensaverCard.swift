//  ScreensaverCard.swift — the Screensaver destination card: what plays (a playlist + optional
//  night style), its rows of keys, and the setup strip while DotStudio isn't the screensaver.

import SwiftUI
import Combine

struct ScreensaverCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var roster = DisplayRoster.shared
    let state: GalleryState
    let geometry: DestinationGeometry
    var mirrored = false
    var drawsSurface = true
    @State private var editingPlaylist = false
    /// A song is showing (playing, or paused within the linger). The card follows only this
    /// from MusicNow — the track itself is NowPlayingKey's — so a song change re-renders the
    /// one key that shows it, not the card.
    @State private var songVisible = MusicNow.shared.state.isVisible(lingerMinutes: MusicNow.shared.lingerMinutes)

    private var lineup: ScreensaverLineup { state.lineup }
    private var playing: Preset? { state.nowPlaying.flatMap(model.preset) }

    var body: some View {
        let _ = Perf.body("ScreensaverCard")
        let spec = model.library.musicSettings
        // The song only while music shows: Off shows nothing on screen, so neither does this.
        let showsSong = spec.displayMode != .off && songVisible
        DestinationCardLayout(geometry: geometry, header: header, mirrored: mirrored, drawsSurface: drawsSurface,
                              stateValue: stateValue) {
            hero
        } keys: {
            playlistKey
            nightKey
            WhenKey()            // When rules (WhenRules.swift)
            musicKey
            if roster.showsControls(model.screensaverPins) { displaysKey }
            if showsSong {
                NowPlayingKey()
                    .transition(.lift(reduceMotion: reduceMotion))
            }
        } banner: {
            if model.setupStatus != .ready {
                SetupStrip(status: model.setupStatus)
                    .padding(.top, layout.itemGap)
                    .transition(.reveal(reduceMotion: reduceMotion, edge: .bottom))
            }
            DisplaysBanner()                 // a new display, a setup restored, "Not set on …" (DisplaysSettingsConnect.swift)
            LoginNudgeBanner(kind: .music)   // once, after turning the music display on (SetupGuide.swift)
            LyricsNudgeBanner()              // once, while a song plays: music has lyrics (LyricsNudge.swift)
        }
        .motion(Motion.smooth, value: lineup)
        .motion(Motion.smooth, value: model.setupStatus)
        .motion(Motion.brief, value: showsSong)
        .onReceive(Self.musicChanges) { _ in updateSongVisible(spec) }
        .onChange(of: spec.linger) { updateSongVisible(spec) }
    }

    /// MusicNow changed: `objectWillChange` is sent before the change, so this arrives a
    /// main-queue turn later, once it has.
    private static let musicChanges = MusicNow.shared.objectWillChange
        .receive(on: DispatchQueue.main).eraseToAnyPublisher()

    private func updateSongVisible(_ spec: MusicSpec) {
        let v = MusicNow.shared.isVisible(spec)
        if v != songVisible { songVisible = v }
    }

    // MARK: Live preview

    private var hero: some View {
        ZStack {
            Group {
                if let p = playing {
                    // A still, never a live Metal view: a CAMetalLayer inside the scrolling page
                    // presented out of step with the scroll (torn, "staticky" frames) and kept the
                    // GPU busy for the whole time the gallery was up. Preview plays it live.
                    StyleThumb(preset: p, showsMusic: true)
                } else {
                    Color.black
                }
            }
            .id(playing?.id)
            .transition(.opacity)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if let p = playing { model.edit(p.id) } }
            .help(playing.map { "\($0.name) — double-click to edit" } ?? "")

            if console {
                consoleHeroKeys
            } else {
                classicHeroKeys
            }
        }
        .motion(Motion.smooth, value: playing?.id)
    }

    /// Console: When / Night / Day and Customize share the top row — the tag shortens (its
    /// full text in the tooltip) before it would run under the key in a narrow deck — and
    /// Preview sits bottom right.
    private var consoleHeroKeys: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.xs) {
                if let rule = model.activeRule {
                    HubTag(text: "When: " + RuleText.short(rule, in: model.library),
                           symbol: RuleText.symbol(rule, in: model.library), truncates: true)
                } else if lineup.night != nil {
                    HubTag(text: model.isNightNow ? "Night" : "Day",
                           symbol: model.isNightNow ? "moon.fill" : "sun.max.fill", truncates: true)
                }
                Spacer(minLength: 0)
                if let p = playing {
                    CustomizeButton(name: p.name, flat: true) { model.edit(p.id) }
                        .layoutPriority(1)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                previewButton
            }
        }
        .padding(Space.xs)
    }

    /// Classic: Customize top right; When / Night / Day top left; Preview (what it previews,
    /// right on it) bottom right.
    @ViewBuilder private var classicHeroKeys: some View {
        // Customize (the style playing now) top right.
        if let p = playing {
            CustomizeButton(name: p.name, flat: false) { model.edit(p.id) }
                .padding(Space.xs)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        VStack(alignment: .leading, spacing: 0) {
            if let rule = model.activeRule {
                // A When rule plays now: it outranks the night style and the playlist.
                GlassBadge(text: "When: " + RuleText.short(rule, in: model.library),
                           symbol: RuleText.symbol(rule, in: model.library))
            } else if lineup.night != nil {
                GlassBadge(text: model.isNightNow ? "Night" : "Day",
                           symbol: model.isNightNow ? "moon.fill" : "sun.max.fill")
            }
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                previewButton
            }
        }
        .padding(Space.xs)
    }

    @ViewBuilder private var previewButton: some View {
        if console {
            // The Stitch PREVIEW key: orange, bottom right of the screen.
            Button(action: preview) { HubKeyLabel(text: "Preview", symbol: "play.fill") }
                .buttonStyle(.keycap(.signal, padding: HubMetrics.smallKey))
                .previewKeyTraits(disabled: playing == nil)
        } else {
            Button(action: preview) {
                GlassBadge(text: "Preview", symbol: "play.fill", tint: Color.black.opacity(0.45))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .previewKeyTraits(disabled: playing == nil)
        }
    }

    private func preview() {
        if let p = playing {
            ScreensaverPreviewController.shared.present(
                preset: p, source: model.library.source, store: model.store)
        }
    }

    // MARK: Header

    private var header: DestinationHeader {
        DestinationHeader(eyebrow: "Screensaver",
                          title: playing?.name ?? "Nothing yet",
                          subtitle: geometry.showsSubtitle ? subtitle : nil,
                          badge: DeckBadge(symbol: "play.rectangle.fill", tone: .signal,
                                           lit: model.setupStatus == .ready && playing != nil))
    }

    /// The glow's state in words (the setup strip says what to do about it).
    private var stateValue: String {
        switch model.setupStatus {
        case .ready: return "On"
        case .notChosen: return "Not selected"
        case .notInstalled: return "Not installed"
        }
    }

    private var subtitle: String {
        if model.activeRule != nil { return "Playing for a When rule" }
        let n = lineup.playlist.count
        if n <= 1 { return lineup.night == nil ? "Plays all the time" : "Plays by day" }
        // A no-break space before the dot: a wrapped line never starts with "·".
        return lineup.night == nil ? "Now playing\u{00A0}· one of \(n) styles" : "Now playing\u{00A0}· \(n) styles by day"
    }

    // MARK: Keys

    /// Playlist · "4 styles · 5 min": edit the playlist (a popover), and — while it rotates —
    /// how often it changes and whether it shuffles.
    private var playlistKey: some View {
        let n = lineup.playlist.count
        let styles = n == 1 ? "1 style" : "\(n) styles"
        let every = DeckMenus.intervalLabel(model.rotation.intervalMinutes, short: true)
        return DropdownMenu(title: "Playlist") {
            DeckMenus.playlist(model, lineup: lineup) { DispatchQueue.main.async { editingPlaylist = true } }
        } label: {
            PanelKeyLabel(symbol: "square.stack", title: "Playlist",
                          values: lineup.rotates ? ["\(styles) · \(every)", styles, "\(n)"] : [styles],
                          indicator: .menu)
        }
        .panelKeyMenu()
        .help("Choose which styles the screensaver plays\(lineup.rotates ? ", how often it changes and whether it shuffles" : "")")
        .accessibilityLabel("Playlist")
        .accessibilityValue(lineup.rotates ? "\(styles), changes every \(every)" : styles)
        .popover(isPresented: $editingPlaylist, arrowEdge: .bottom) {
            PlaylistEditor()
                .environment(\.console, console)
                .adaptiveLayout()   // the popover is its own root
        }
    }

    /// Night · style name (dimmed while off).
    private var nightKey: some View {
        let night = lineup.night.flatMap(model.preset)
        return DropdownMenu(title: "Different style at night") {
            DeckMenus.night(model, current: night?.id)
        } label: {
            PanelKeyLabel(symbol: "moon.stars", title: "Night",
                          values: [night?.name ?? "Off"], indicator: .menuLED(night != nil))
        }
        .panelKeyMenu()
        .help(night.map { "Different style at night: \($0.name) — \(model.isNightNow ? "playing now" : "after sunset")" }
              ?? "Different style at night: off")
        .accessibilityLabel("Different style at night")
        .accessibilityValue(night?.name ?? "Off")
    }

    /// Music · Off / Compact / Full Screen / Lyrics — "Show what's playing", with the mode's options.
    private var musicKey: some View {
        let mode = model.library.musicSettings.show
        return DropdownMenu(title: "Show what's playing") {
            MusicDisplayMenu.entries(model)
        } label: {
            PanelKeyLabel(symbol: "music.note", title: "Music", values: [mode.label],
                          indicator: .menuLED(mode != .off))
        }
        .panelKeyMenu()
        .help("Show what's playing: while Spotify or Apple Music plays, nothing, the song as a compact card on the screensaver (in a corner, an edge's middle or the centre), the song full screen over it, or its lyrics — with that mode's options")
        .accessibilityLabel("Show what's playing")
        .accessibilityValue(mode.label)
    }

    /// Displays · "Same on all" / "LG: Golden Hour": a style of its own on any display (only
    /// with more than one display connected). See DisplayStyles.swift.
    private var displaysKey: some View {
        let pins = model.library.displayStyles ?? [:]
        let (values, on) = displayKeyValues(displays: roster.displays, pins: pins, model: model)
        return DropdownMenu(title: "Style on each display") {
            DeckMenus.screensaverDisplays(model, displays: roster.displays)
        } label: {
            PanelKeyLabel(symbol: "display.2", title: "Displays", values: values, indicator: .menuLED(on))
        }
        .panelKeyMenu()
        .help(on ? "Some displays play a style of their own — \(values[0])" : "Every display plays the same — or give a display a style of its own")
        .accessibilityLabel("Style on each display")
        .accessibilityValue(values[0])
    }
}

private extension View {
    /// The Screensaver deck's Preview key, either look.
    func previewKeyTraits(disabled: Bool) -> some View {
        self.disabled(disabled)
            .help("Full-screen preview of what's playing now — move the mouse or press a key to exit")
            .accessibilityLabel("Preview")
    }
}

/// Folded-in setup step on the Screensaver card until it's on: full width of the card's
/// content, between the preview row and the footer.
struct SetupStrip: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let status: Installer.Status

    var body: some View {
        if console { consoleStrip } else { classicStrip }
    }

    /// Console: the same strip as a printed notice — a thin signal edge on a faint signal
    /// wash, the hub's faces, and an orange key.
    private var consoleStrip: some View {
        let shape = RoundedRectangle(cornerRadius: HubMetrics.wellRadius, style: .continuous)
        return ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: layout.itemGap) {
                Image(systemName: status == .notInstalled ? "arrow.down.circle.fill" : "hand.point.up.left.fill")
                    .scaledFont { .scaled(points: 18, $0) }
                    .foregroundStyle(ConsoleInk.signalInk)
                VStack(alignment: .leading, spacing: layout.labelGap) {
                    Text(headline)
                        .textRole(.consoleTitle)
                        .foregroundStyle(ConsoleInk.ink)
                        .wrapping()
                    Text(detail)
                        .textRole(.consoleBodySmall)
                        .foregroundStyle(ConsoleInk.legend)
                        .wrapping()
                }
            }
            .frame(idealWidth: layout.scaled(240), maxWidth: .infinity, alignment: .leading)
            HStack(spacing: layout.controlGap) {
                Button { SetupGuidePanel.shared.show(model: model) } label: {
                    Text("Show Me How").textRole(.consoleBodySmall).underline()
                        .foregroundStyle(ConsoleInk.signalInk)
                }
                .buttonStyle(.plain)
                .help("A step-by-step guide to choosing DotStudio in System Settings")
                if status == .notInstalled {
                    Button { model.installScreensaver() } label: { HubKeyLabel(text: "Install") }
                        .buttonStyle(.keycap(.signal))
                } else {
                    Button { Installer.openScreenSaverSettings() } label: { HubKeyLabel(text: "Open Settings") }
                        .buttonStyle(.keycap(.signal))
                }
            }
            .fixedSize()
        }
        .padding(layout.itemGap)
        .background(shape.fill(ConsoleInk.signal.opacity(0.07)))
        .overlay(shape.strokeBorder(ConsoleInk.signal.opacity(0.45), lineWidth: 1))
    }

    private var headline: String {
        status == .notInstalled ? "Install the screensaver to start playing"
                                : "One more step: choose DotStudio in System Settings"
    }

    private var detail: String {
        status == .notInstalled ? "It's added to your Mac once — after that, everything is controlled from here."
                                : "Wallpaper ▸ Screen Saver ▸ DotStudio. Repeat for each display you want it on."
    }

    @ViewBuilder private var classicStrip: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        // The button sits beside the text while the text keeps a comfortable column
        // (it wraps as needed); in a narrower strip it moves under the text.
        // One layout, never a swap: the button is an AppKit control (see ReflowStack).
        ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            message
                .frame(idealWidth: layout.scaled(240), maxWidth: .infinity, alignment: .leading)
            button
        }
        .padding(.horizontal, layout.itemGap)
        .padding(.vertical, layout.itemGap)
        .background(shape.fill(Color.accentColor.opacity(0.10)))
        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.22)))
    }

    private var message: some View {
        HStack(alignment: .center, spacing: layout.itemGap) {
            Image(systemName: status == .notInstalled ? "arrow.down.circle.fill" : "hand.point.up.left.fill")
                .scaledFont { .scaled(points: 20, $0) }
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: layout.labelGap) {
                Text(headline)
                    .textRole(.calloutEmphasis)
                    .wrapping()
                Text(detail)
                    .textRole(.caption)
                    .foregroundStyle(.secondary)
                    .wrapping()
            }
        }
    }

    private var button: some View {
        HStack(spacing: layout.controlGap) {
            // The guided setup (SetupGuide.swift): the illustrated walkthrough + live checklist.
            Button { SetupGuidePanel.shared.show(model: model) } label: { Text("Show Me How").textRole(.body) }
                .buttonStyle(.link)
                .help("A step-by-step guide to choosing DotStudio in System Settings")
            Group {
                if status == .notInstalled {
                    Button { model.installScreensaver() } label: { Text("Install").textRole(.body) }
                } else {
                    Button { Installer.openScreenSaverSettings() } label: { Text("Open Settings").textRole(.body) }
                }
            }
            .glassButton(.prominent)
            .adaptiveControlSize()
        }
        .fixedSize()
    }
}
