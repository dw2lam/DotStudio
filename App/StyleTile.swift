//  StyleTile.swift — one style in the gallery: thumbnail (live on hover), state
//  badges and a glass action bar on hover. Its menus are in TileMenus.swift.

import SwiftUI

/// Shared namespace for the tile → editor zoom (set by ContentView).
private struct HeroNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var heroNamespace: Namespace.ID? {
        get { self[HeroNamespaceKey.self] }
        set { self[HeroNamespaceKey.self] = newValue }
    }
}

extension View {
    /// The tile thumbnail and the editor preview share this id, so opening a style
    /// zooms its thumbnail into the editor (and closing flies it back).
    @ViewBuilder
    func heroGeometry(_ id: UUID, in ns: Namespace.ID?) -> some View {
        if let ns {
            self.matchedGeometryEffect(id: id, in: ns, properties: .frame, anchor: .center)
        } else {
            self
        }
    }
}

/// Everything a tile shows comes in as plain values (no observed model), and the tile is
/// Equatable: a model change — a selection, an edit in the editor, a slider tick — re-renders
/// only the tiles whose values changed, not every tile in the gallery. A still landing
/// repaints just its own thumbnail (Thumbnailer's per-style signal).
struct StyleTile: View, Equatable {
    /// Actions and the thumbnailer. A plain reference: the tile never observes it.
    let model: AppModel
    @Environment(\.heroNamespace) private var hero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.console) private var console
    @Environment(\.colorScheme) private var scheme
    let preset: Preset
    let badges: TileBadges
    let lineup: ScreensaverLineup
    let selected: Bool
    /// This style is open in the editor (its image lives there).
    let isOpen: Bool
    /// Some style is open in the editor (the gallery is behind it: no live previews).
    let editorOpen: Bool
    let source: SourceSpec
    let music: MusicSpec
    let location: GeoPoint?

    @State private var hovering: Bool
    /// The pointer is over the tile (hover effects wait while the gallery scrolls).
    @State private var pointerInside = false
    @State private var live = false
    @State private var confirmDelete = false
    /// The selection as of the last render (a ring appearing now was just selected: it
    /// animates in; one already selected when the tile appears just shows).
    @State private var wasSelected: Bool
    /// Deselected, its ring still fading out (SelectionRing removes itself when done).
    @State private var ringFading = false

    init(model: AppModel, preset: Preset, badges: TileBadges, lineup: ScreensaverLineup) {
        self.model = model
        self.preset = preset
        self.badges = badges
        self.lineup = lineup
        selected = model.selectedID == preset.id
        isOpen = model.editingID == preset.id
        editorOpen = model.editingID != nil
        source = model.library.source
        music = model.library.musicSettings
        location = model.locationTuple.map { GeoPoint(lat: $0.lat, lon: $0.lon) }
        _hovering = State(initialValue: DemoHooks.hoverName == preset.name)
        _wasSelected = State(initialValue: model.selectedID == preset.id)
    }

    static func == (a: StyleTile, b: StyleTile) -> Bool {
        a.model === b.model && a.preset == b.preset && a.badges == b.badges && a.lineup == b.lineup
            && a.selected == b.selected && a.isOpen == b.isOpen && a.editorOpen == b.editorOpen
            && a.source == b.source && a.music == b.music && a.location == b.location
    }

    private static let radius = Radius.tile

    var body: some View {
        let _ = Perf.body("StyleTile")
        Group {
            if console { pad } else { classic }
        }
        .contentShape(Rectangle())
        .motion(Motion.snappy, value: hovering)
        .onChange(of: selected) { _, now in
            // (A pad has no ring to fade: flagging one would play a ghost fade-out back in Classic.)
            if !now && !console { ringFading = true }
            wasSelected = now
        }
        .onHover { h in
            pointerInside = h
            // While the gallery scrolls, tiles slide under a still pointer: no lift, no action
            // bar, no live preview spinning up per tile — they catch up when the scroll ends.
            if ScrollActivity.isScrolling && h { return }
            setHover(h)
        }
        .onReceive(ScrollActivity.changes) { scrolling in
            if scrolling {
                if hovering && DemoHooks.hoverName != preset.name { setHover(false) }
            } else if pointerInside != hovering {
                setHover(pointerInside)
            }
        }
        .onTapGesture(count: 2) { open() }
        .onTapGesture { select() }
        .contextMenu { TileMenu(model: model, preset: preset, lineup: lineup, confirmDelete: $confirmDelete) }
        .help("\(preset.name) — double-click to edit")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("\(preset.name), \(summary ?? (preset.isScene ? "Scene" : "Look"))"))
        .confirmationDialog("Delete “\(preset.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Motion.run { model.delete(preset.id) } }
        } message: {
            Text("This can't be undone.")
        }
    }

    /// The picture with its hover / selection behaviour (both looks share it).
    private func picture(radius: CGFloat) -> some View {
        ZStack {
            // While this style is open in the editor, its image lives there.
            if !isOpen {
                thumbnail
                    .heroGeometry(preset.id, in: hero)
                    .transition(.opacity)
            }
            overlays
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .background {   // DEV harness only (ClickProbe)
            if TileProbe.enabled {
                TileProbeReporter(id: preset.id, select: select, open: open,
                                  hover: { h in pointerInside = h; setHover(h) })
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Console (the owner's Stitch main hub): a flat panel with the picture in a recessed
    /// well, the name in Instrument Sans with the style's live capabilities printed beside it
    /// (WEATHER, LIVE SKY, DAY/NIGHT), a Look's effects on a legend line under it. Where it
    /// plays is a tag on the picture (HubTileTags). The selected pad's edge prints in signal,
    /// a hovered one's half as strong. Selecting switches instantly, as Classic does on the
    /// SwiftUI side: a spring here would re-run the window's view graph every frame of it (see
    /// SelectionRing). A pad fills its grid row's height, so a row's panels end on one line.
    /// It sits inside its section's box (LibraryView), so at rest it has no panel or edge of
    /// its own — the box is the surface; under the pointer it sinks to the chassis colour.
    private var pad: some View {
        let shape = RoundedRectangle(cornerRadius: HubMetrics.panelRadius, style: .continuous)
        let edge = selected ? ConsoleInk.signal.opacity(0.9) : hovering ? ConsoleInk.signal.opacity(0.4) : Color.clear
        // the selected pad's edge is lit: a soft, wide orange glow behind its line (one pad,
        // so two shadows), a touch stronger on graphite
        let glow = scheme == .dark ? 0.6 : 0.45   // (a shadow, not a blur: the same in offscreen renders)
        return VStack(alignment: .leading, spacing: Space.xs) {
            picture(radius: HubMetrics.wellRadius)
                .background(ConsoleInk.well)
                .overlay(RoundedRectangle(cornerRadius: HubMetrics.wellRadius, style: .continuous)
                    .strokeBorder(ConsoleInk.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: Space.xxs) {
                HubNameRow(name: preset.name, traits: LiveTraits.of(preset))
                if let summary {
                    Text(summary)
                        .textRole(.legend)
                        .foregroundStyle(ConsoleInk.legend)
                        .truncating(summary)
                }
            }
            .padding(.horizontal, Space.xxs / 2)
        }
        .padding(Space.xs)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(shape.fill(hovering ? ConsoleInk.chassis : Color.clear))
        .background {
            if selected {
                shape.strokeBorder(ConsoleInk.signal, lineWidth: 1.5)
                    .shadow(color: ConsoleInk.signal.opacity(glow), radius: 5)
                    .shadow(color: ConsoleInk.signal.opacity(glow * 0.6), radius: 14)
                    .allowsHitTesting(false)
            }
        }
        .overlay(shape.strokeBorder(edge, lineWidth: 1))
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: TileLabel.gapAbove) {
            picture(radius: Self.radius)
            .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1))
            .overlay { selectionRing }
            // A shadow only on the lifted tile: one resting shadow per tile was an offscreen
            // pass per tile for every frame of a scroll.
            .shadow(color: .black.opacity(hovering ? 0.25 : 0), radius: hovering ? 16 : 0, y: hovering ? 8 : 0)
            .scaleEffect(hovering && !reduceMotion ? 1.025 : 1)
            .offset(y: hovering && !reduceMotion ? -2 : 0)

            TileLabel(title: preset.name, summary: summary, traits: LiveTraits.of(preset))
        }
    }

    /// A click: select this style.
    private func select() { model.selectedID = preset.id }

    /// A double-click: open it in the editor.
    private func open() { model.edit(preset.id) }

    private func setHover(_ h: Bool) {
        hovering = h || DemoHooks.hoverName == preset.name
        // Animate the tile live after a short dwell; one live preview at a time.
        if h {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if hovering && !ScrollActivity.isScrolling && !DemoHooks.livePreviewsPaused { live = true }
            }
        } else {
            live = false
        }
    }

    @ViewBuilder private var thumbnail: some View {
        ZStack {
            TileThumb(thumbnailer: model.thumbnailer, preset: preset, source: source, music: music)
            if live && !editorOpen {
                MetalPreview(preset: preset, source: source,
                             location: location.map { ($0.lat, $0.lon) }, store: model.store,
                             music: music)
                    .allowsHitTesting(false)
                    .transition(.opacity.animation(.easeIn(duration: 0.25)))
            }
        }
    }

    /// Only while selected, or fading out after (SelectionRing: a Core Animation ring).
    @ViewBuilder private var selectionRing: some View {
        if selected || ringFading {
            SelectionRing(selected: selected, animatesIn: selected && !wasSelected, hovering: hovering,
                          reduceMotion: reduceMotion) { ringFading = false }
                // The ring sits Space.xxs outside the thumbnail; the view reaches further, for
                // its shadow.
                .padding(-(Space.xxs + SelectionRing.margin))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var overlays: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                if console {
                    HubTileTags(badges: badges, rotates: lineup.rotates)
                } else {
                    TileBadgeCluster(badges: badges, rotates: lineup.rotates)
                }
                Spacer(minLength: 0)
                // Customize, right on the tile (issue #2): on the selected tile, and on hover —
                // the editor (colours, effects, speed) is otherwise a double-click or a menu away.
                if selected || hovering {
                    CustomizeButton(name: preset.name, flat: console, action: open)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 0)
            if hovering {
                TileActionBar(preset: preset, badges: badges, lineup: lineup)
                    .transition(reduceMotion ? .opacity
                                : .opacity.combined(with: .offset(y: 10)).combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
        }
        .padding(Space.xs)
    }

    /// The line under the name, only when it says something the name and picture don't: a
    /// Look's effect stack, or what's layered on a scene ("Bloom"). A bare scene has none —
    /// the gallery's sections already say it's a scene.
    private var summary: String? {
        let names = preset.effects.filter(\.enabled).map(\.kind.displayName)
        if preset.isScene { return names.count > 1 ? names.dropFirst().joined(separator: " · ") : nil }
        return names.isEmpty ? "Source only" : names.joined(separator: " · ")
    }
}

// MARK: - Label

/// A tile's name and, when it adds something, a one-line summary under its thumbnail.
/// Shared by the style tiles and the New Look / New Scene tiles, so every label in the grid
/// starts on the thumbnail's leading edge (the section header's edge too) and uses the
/// same type. Tiles in a row are top-aligned, so thumbnails and names line up whether or
/// not a neighbour has a summary.
struct TileLabel: View {
    /// Thumbnail → label.
    static let gapAbove = Space.xs
    @Environment(\.layout) private var layout
    let title: String
    let summary: String?
    var dimmed = false
    /// Follows the time / the live weather: small icons after the name.
    var traits = LiveTraits()

    var body: some View {
        let _ = Perf.body("TileLabel")
        VStack(alignment: .leading, spacing: layout.labelGap) {
            // The name, then (on the right) what makes it live — as labelled tags while they fit
            // beside the name on one line, else as icons only, so the name never gets squeezed.
            ViewThatFits(in: .horizontal) {
                nameLine(compactTags: false)
                nameLine(compactTags: true)
            }
            if let summary {
                Text(summary)
                    .textRole(.caption)
                    .foregroundStyle(.secondary)
                    .truncating(summary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nameLine(compactTags: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(title)
                .textRole(.itemTitle)
                .foregroundStyle(dimmed ? .secondary : .primary)
                .lineLimit(compactTags ? 2 : 1)
                .help(title)
            if traits.sky || traits.weather || traits.dayNight {
                Spacer(minLength: Space.xs)
                HStack(spacing: Space.xxs) {
                    if traits.weather {
                        LiveTag(text: "Live weather", symbol: "cloud.sun.rain.fill", tint: .orange, compact: compactTags,
                                help: "Live weather — shows your real weather (rain, clouds, fog) as it changes")
                    }
                    if traits.sky {
                        LiveTag(text: "Live sky", symbol: "sun.horizon.fill", tint: .blue, compact: compactTags,
                                help: "Live sky — its light follows the real sun: sunrise, day, sunset and night")
                    }
                    if traits.dayNight {
                        LiveTag(text: "Day & night", symbol: "circle.lefthalf.filled", tint: .indigo, compact: compactTags,
                                help: "Day & night — a day version and a night version, switching at sunrise and sunset")
                    }
                }
                .fixedSize()
            }
        }
    }
}

/// A small tinted tag beside a tile's name: what makes the style live.
private struct LiveTag: View {
    let text: String
    let symbol: String
    let tint: Color
    var compact = false
    let help: String

    var body: some View {
        Group {
            if compact { Label(text, systemImage: symbol).labelStyle(.iconOnly) }
            else { Label(text, systemImage: symbol).labelStyle(.titleAndIcon) }
        }
            .textRole(.captionEmphasis)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.12)))
            .help(help)
    }
}

// MARK: - Badges

/// Subtle top-left state: on the screensaver (playing now), in the playlist, night,
/// wallpaper. Wraps onto a second line rather than running off a narrow tile.
struct TileBadgeCluster: View {
    let badges: TileBadges
    let rotates: Bool

    var body: some View {
        let _ = Perf.body("TileBadgeCluster")
        if !badges.isEmpty {
            // With several displays, a style that plays on just one of them says which:
            // "Screensaver · LG".
            let ssOn = badges.screensaverDisplay.map { " \u{00B7} \($0)" } ?? ""
            let wpOn = badges.wallpaperDisplay.map { " \u{00B7} \($0)" } ?? ""
            FlowLayout(spacing: GlassBadge.spacing, lineSpacing: GlassBadge.spacing) {
                if let rule = badges.rule, badges.showsRule {
                    // A When rule plays it in the lineup's place (the Screensaver card says
                    // "When: <rule>"). Of several, the one on screen says so; the rest wait.
                    GlassBadge(text: badges.playingNow ? "When" + ssOn : nil, symbol: rule.symbol)
                        .help(badges.playingNow ? "Playing now for the When rule \u{201C}\(rule.name)\u{201D}"
                                                : "Plays for the When rule \u{201C}\(rule.name)\u{201D}")
                        .accessibilityLabel(badges.playingNow ? "Playing for When rule \(rule.name)" : "When rule \(rule.name)")
                } else if badges.onScreensaver && badges.showsLineup {
                    if rotates {
                        // On screen now: the lineup's pick, or a display's own style.
                        let now = badges.playingNow || badges.pinnedScreensaver
                        GlassBadge(text: now ? "Playing" + ssOn : nil,
                                   symbol: now ? "play.fill" : "play.square.stack.fill")
                            .help(badges.playingNow ? "In the screensaver playlist — on screen now" : "In the screensaver playlist")
                    } else {
                        GlassBadge(text: "Screensaver" + ssOn, symbol: "play.fill")
                            .help("Plays as your screensaver\(badges.screensaverDisplay.map { " on \($0)" } ?? "")")
                    }
                } else if badges.pinnedScreensaver {
                    GlassBadge(text: "Screensaver" + ssOn, symbol: "play.fill")
                        .help("Plays as the screensaver\(badges.screensaverDisplay.map { " on \($0)" } ?? " on some displays")")
                }
                if badges.night && badges.showsLineup {
                    GlassBadge(text: badges.onScreensaver || badges.pinnedScreensaver ? nil : "Night", symbol: "moon.fill")
                        .help("Plays at night")
                }
                if (badges.wallpaper && !badges.sharedWallpaperOffScreen) || badges.pinnedWallpaper {
                    GlassBadge(text: badges.isOnlyWallpaper ? "Wallpaper" + wpOn : badges.wallpaperDisplay,
                               symbol: "photo.artframe")
                        .help("Playing as your wallpaper\(badges.wallpaperDisplay.map { " on \($0)" } ?? "")")
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topLeading)))
        }
    }
}

/// A small tinted glass capsule over imagery: an icon and an optional word, always white.
/// The tile badges and the Night/Day badge on the Screensaver card's preview.
/// "Customize" on a style's picture — a gallery tile, the Screensaver and Wallpaper cards —
/// opening it in the editor (issue #2: the editor was a double-click or a menu away).
struct CustomizeButton: View {
    let name: String
    /// Console's keycap instead of the dark badge (the gallery's pads and both decks).
    var flat = false
    let action: () -> Void

    var body: some View {
        Group {
            if flat {
                Button(action: action) {
                    HubKeyLabel(text: "Customize", symbol: "slider.horizontal.3")
                }
                .buttonStyle(.keycap(padding: HubMetrics.smallKey))
            } else {
                Button(action: action) {
                    GlassBadge(text: "Customize", symbol: "slider.horizontal.3", tint: Color.black.opacity(0.55))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .help("Customize “\(name)” — colours, effects and more")
        .accessibilityLabel("Customize \(name)")
    }
}

struct GlassBadge: View {
    /// Between neighbouring badges (a half step: badges are small).
    static let spacing = Space.xxs + 2
    /// No token for a badge's height: 20 at the default text size, grown with caption text.
    @ScaledLength(relativeTo: .caption) private var height: CGFloat = 20
    let text: String?
    let symbol: String
    var tint: Color? = Color.accentColor.opacity(0.75)

    var body: some View {
        let _ = Perf.body("GlassBadge")
        HStack(spacing: Space.xxs) {
            Image(systemName: symbol)
            if let text { Text(text).lineLimit(1) }
        }
        .textRole(.badge)
        .foregroundStyle(.white)
        .padding(.horizontal, text == nil ? Space.xxs + 2 : Space.xs)
        .frame(minHeight: height)
        .fixedSize()
        // Solid, not glass: a tile can carry two, and glass re-samples while the page scrolls.
        .background(Capsule().fill(tint ?? Color.black.opacity(0.5)))
    }
}

private extension TileBadges {
    var isOnlyWallpaper: Bool {
        let ss = ((onScreensaver || night) && showsLineup) || showsRule
        return ((wallpaper && !sharedWallpaperOffScreen) || pinnedWallpaper) && !ss && !pinnedScreensaver
    }
}

// MARK: - Hover bar

private struct TileActionBar: View {
    @EnvironmentObject var model: AppModel
    /// Console: keycaps on a panel (no glass, no accent blue).
    @Environment(\.console) private var console
    @ObservedObject private var wallpaper = WallpaperSlot.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Retro: where the "…" dropdown hangs from (the whole bar).
    @StateObject private var barAnchor = MenuAnchor()
    let preset: Preset
    let badges: TileBadges
    let lineup: ScreensaverLineup

    /// The playlist is just this style (it can't be removed).
    private var isOnly: Bool { lineup.playlist == [preset.id] }
    /// …and it's on screen: not when every connected display plays a style of its own (then
    /// Play as Screensaver gives the one display back to it).
    private var isPlayingAlone: Bool { isOnly && !badges.lineupOffScreen }

    var body: some View {
        let _ = Perf.body("TileActionBar")
        // Words, not a row of look-alike icons: "Set as  [Screensaver] [Wallpaper]  …", each
        // destination checked while this style plays there. The rest — Set as Both, the
        // playlist, per-display picks, Preview, Edit — is in "…". On a narrow tile (or at large
        // text sizes) "Set as" folds away, then everything folds into "Set as…".
        ViewThatFits(in: .horizontal) {
            bar {
                setAsLabel.padding(.leading, Space.xs)
                destinationButtons
                moreMenu(includeDestinations: false)
            }
            bar { destinationButtons; moreMenu(includeDestinations: false) }
            bar { setAsMenu }
        }
        .background { if console { MenuAnchorView(anchor: barAnchor).accessibilityHidden(true) } }
    }

    @ViewBuilder private var setAsLabel: some View {
        if console {
            Text("Set as").textRole(.legend).foregroundStyle(ConsoleInk.legend)
        } else {
            Text("Set as").textRole(.badge).foregroundStyle(.secondary)
        }
    }

    private func bar<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        let row = HStack(spacing: Space.xxs) { content() }
            .padding(Space.xxs)
        return Group {
            if console {
                row.consolePanel(cornerRadius: Radius.s)
            } else {
                row.glassSurface(.regular, in: Capsule())
            }
        }
        .fixedSize()
    }

    // Console: an orange key while it's the screensaver, a blue one while it's the wallpaper
    // (the decks' and the pads' tags in the same colours).
    @ViewBuilder private var destinationButtons: some View {
        DestinationButton(title: "Screensaver", symbol: "play.rectangle", on: isPlayingAlone,
                          help: isPlayingAlone ? "Playing as your screensaver" : "Set as Screensaver — play only this style") {
            if !isPlayingAlone { Motion.run { model.playAsScreensaver(preset.id) } }
        }

        if wallpaper.isAvailable {
            DestinationButton(title: "Wallpaper", symbol: "photo.on.rectangle", on: badges.wallpaper,
                              help: badges.wallpaper ? "Playing as your wallpaper — click to stop it" : "Set as Wallpaper",
                              tint: .blue) {
                Motion.run { wallpaper.toggle(preset.id) }
            }
        }
    }

    /// The narrowest bar: one "Set as…" button with every action in its menu.
    @ViewBuilder private var setAsMenu: some View {
        if console {
            Button { popUpMore(includeDestinations: true) } label: {
                HubKeyLabel(text: "Set as\u{2026}", trailingSymbol: "chevron.down")
            }
            .buttonStyle(.keycap(padding: HubMetrics.smallKey))
            .help("Set as Screensaver, Wallpaper or both, and more")
        } else {
            Button { popUpMore(includeDestinations: true) } label: {
                HStack(spacing: Space.xxs) {
                    Text("Set as\u{2026}")
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .textRole(.badge)
                .padding(.horizontal, Space.xs)
                .frame(minHeight: 26)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Set as Screensaver, Wallpaper or both, and more")
        }
    }

    /// "…": a SwiftUI button that pops up an AppKit menu. Not a SwiftUI `Menu`: that is an
    /// AppKit pop-up button, and the bar's ViewThatFits measures its variants — a measured
    /// AppKit control being created and dropped mid-layout is what crashed on macOS 26
    /// (see ColorWellsRow).
    private func moreMenu(includeDestinations: Bool, includeStyle: Bool = true) -> some View {
        let button = Button { popUpMore(includeDestinations: includeDestinations, includeStyle: includeStyle) } label: {
            Image(systemName: "ellipsis")
        }
        return Group {
            if console {
                button.buttonStyle(.keycap(padding: HubMetrics.squareKey))
            } else {
                button.buttonStyle(ScaledIconButtonStyle())
            }
        }
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    /// Classic: the AppKit menu at the pointer; Retro: the dropdown under the bar's end (where
    /// "…" and "Set as…" sit), from the anchor on the whole bar — not on a button inside the
    /// ViewThatFits, which measures (and drops) its variants.
    private func popUpMore(includeDestinations: Bool, includeStyle: Bool = true) {
        let items = moreEntries(includeDestinations: includeDestinations, includeStyle: includeStyle)
        if console {
            ConsoleMenu.present(items, title: "More", from: barAnchor, edge: .trailing, typeSize: typeSize)
        } else {
            ActionMenu.popUp(items)
        }
    }

    private func moreEntries(includeDestinations: Bool, includeStyle: Bool) -> [MenuEntry] {
        TileMenus.more(model, preset: preset, badges: badges, lineup: lineup, wallpaper: wallpaper, roster: roster,
                       includeDestinations: includeDestinations, includeStyle: includeStyle)
    }
}

/// One destination in the hover bar: icon + word, in the accent colour with a checkmark
/// while this style plays there. Console: a keycap that turns orange (Screensaver) or blue
/// (Wallpaper) with a check while this style plays there.
private struct DestinationButton: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .body) private var height: CGFloat = 26
    let title: String
    let symbol: String
    let on: Bool
    let help: String
    /// Console: the key's colour while on.
    var tint: ConsoleKeycapStyle.Tint = .signal
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        if console { key } else { classic }
    }

    private var key: some View {
        Button(action: action) {
            HubKeyLabel(text: title, symbol: on ? "checkmark" : nil)
        }
        .buttonStyle(.keycap(on ? tint : .plain, padding: HubMetrics.smallKey))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var classic: some View {
        Button(action: action) {
            HStack(spacing: Space.xxs + 1) {
                Image(systemName: on ? "checkmark" : symbol)
                Text(title)
            }
            .textRole(.badge)
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, Space.xs + 2)
            .frame(minHeight: height)
            .background(Capsule().fill(on ? AnyShapeStyle(Color.accentColor)
                                          : AnyShapeStyle(Color.primary.opacity(hovering && isEnabled ? 0.14 : 0.07))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// GlassIconButtonStyle (Glass.swift) with its size and glyph following the text size:
/// a plain, borderless round icon button for glass bars.
struct ScaledIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { ScaledIconButton(configuration: configuration) }
}

private struct ScaledIconButton: View {
    let configuration: ButtonStyleConfiguration
    @ScaledLength(relativeTo: .body) private var size: CGFloat = 28
    @State private var hovering = false

    var body: some View {
        configuration.label
            .scaledFont { .scaled(points: 12.5, $0, weight: .semibold) }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .background(Circle().fill(Color.white.opacity(hovering ? 0.22 : 0)))
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
            .animation(Motion.snappy, value: hovering)
            .onHover { hovering = $0 }
    }
}

// MARK: - Thumbnail

/// A style's cached still (black until it renders) from plain values, no observed model: it
/// repaints when its own still lands (the Thumbnailer's per-style signal, read inside
/// `image(for:)`), or when its values change. The gallery tiles' thumbnail, and StyleThumb's.
struct TileThumb: View {
    let thumbnailer: Thumbnailer
    let preset: Preset
    let source: SourceSpec
    let music: MusicSpec
    /// Music presented on the still as the screensaver shows it (StyleThumb's `showsMusic`).
    var showsMusic = false

    var body: some View {
        // Takes exactly the size it's offered; the image fills it and is clipped.
        Color.black
            .overlay {
                if let img = thumbnailer.image(for: preset, source: source, music: music, showsMusic: showsMusic) {
                    Image(nsImage: img).resizable().scaledToFill()
                }
            }
            .clipped()
    }
}

/// A location as a comparable value (tiles compare their inputs).
struct GeoPoint: Equatable {
    var lat: Double
    var lon: Double
}
