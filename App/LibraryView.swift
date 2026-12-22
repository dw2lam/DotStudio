//  LibraryView.swift — the gallery: where styles play (destination cards), a pinned
//  glass filter bar, and every style as a tile.
//
//  Styles split into two kinds:
//    • Scenes — self-contained generative pieces (Universe, Black Hole…). Pick and go.
//    • Looks  — effect stacks that restyle the shared source (slideshow/photo/video/gradient).
//
//  Layout (all from Layout.swift): one page column — `pagePadding` from the window edges,
//  capped at `contentMaxWidth` and centred — shared by the cards, the filter bar and the
//  grid, so the cards' glass edges, the search field, the section titles and the tiles all
//  start (and end) on the same two lines. Blocks are `sectionGap` apart; a section header
//  sits `itemGap` above its tiles. The pinned filter bar's backing spans the whole window. A
//  big window gets more tiles, not bigger type.

import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperSlot.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @Environment(\.console) private var console
    @State private var filter: GalleryFilter = DemoHooks.filter ?? .all
    @State private var query = DemoHooks.search ?? ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        let _ = Perf.body("LibraryView")
        // Re-read once a minute so "playing now" follows the rotation and the sun. (Music never
        // changes what plays: it's presented over the style.)
        TimelineView(.everyMinute) { _ in
            GalleryPage(state: GalleryState(model: model, wallpaperID: wallpaper.styleID,
                                            displays: DisplayLineup(model: model, displays: roster.displays,
                                                                    wallpaperShared: wallpaper.styleID,
                                                                    wallpaperPins: wallpaper.pins,
                                                                    synced: wallpaper.follows)),
                        filter: $filter, query: $query, searchFocused: $searchFocused)
        }
        .toolbar {
            if model.editingID == nil && console {
                consoleToolbar
            } else if model.editingID == nil {
                ToolbarItemGroup(placement: .primaryAction) {
                    UpdateReadyButton()
                    newMenu
                    MCPToolbarButton()      // connect an AI assistant (MCPPopover.swift)
                    Button { model.openSettings() } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .help("Settings (⌘,)")
                }
            }
        }
        .modifier(HubToolbarBackground(console: console))
        .background {
            // ⌘F jumps to search; Esc in the field clears it.
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f")
                .opacity(0).allowsHitTesting(false)
                .disabled(model.editingID != nil)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            var found = false
            for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                found = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension.lowercased() == "dotstudiopreset" else { return }
                    DispatchQueue.main.async { model.importPresets(from: [url]) }
                }
            }
            return found
        }
    }

    // MARK: Toolbar

    /// Console (the Stitch header strip): a hairline after the traffic lights, the orange
    /// light, "DotStudio" and the app's version on a tag; on the right, New / MCP / Settings as
    /// 32 pt square keys (no toolbar glass behind them). The window's own title is hidden while
    /// this shows (ContentView), so the name isn't printed twice.
    @ToolbarContentBuilder
    private var consoleToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HubWordmark()
        }
        .consoleBareToolbarItem()
        // With the window's title hidden nothing pushes the keys right: a flexible space does.
        HubToolbarSpace()
        ToolbarItem(placement: .primaryAction) {
            HubUpdateKey()
        }
        .consoleBareToolbarItem()
        ToolbarItem(placement: .primaryAction) {
            // the same items as Classic's New menu, as the Retro dropdown
            ConsoleMenuButton(title: "New", edge: .trailing) { newEntries } label: {
                Label("New", systemImage: "plus")
            }
            .help("New Look or Scene, or import a style")
            .hubHeaderKey()
        }
        .consoleBareToolbarItem()
        ToolbarItem(placement: .primaryAction) {
            MCPToolbarButton()
                .hubHeaderKey()
        }
        .consoleBareToolbarItem()
        ToolbarItem(placement: .primaryAction) {
            Button { model.openSettings() } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings (⌘,)")
            .hubHeaderKey()
        }
        .consoleBareToolbarItem()
    }

    private var newMenu: some View {
        Menu {
            NativeMenuItems(newEntries)
        } label: {
            Label("New", systemImage: "plus")
        }
        .help("New Look or Scene, or import a style")
    }

    private var newEntries: [MenuEntry] { LibraryMenus.new(model) }
}

enum LibraryMenus {
    /// The header's New menu (Classic's toolbar menu; Retro's New key): a Look, a Scene of any
    /// kind, the built-in styles, an import.
    @MenuBuilder
    static func new(_ model: AppModel) -> [MenuEntry] {
        MenuEntry.button("New Look") { model.addPreset() }
        MenuEntry.submenu("New Scene") {
            EffectKind.allCases.filter { $0.isScene && !$0.isRetired }.map { kind in
                MenuEntry.button(kind.displayName) { model.addScene(kind) }
            }
        }
        MenuEntry.divider
        MenuEntry.button("Add Built-in Styles") { model.addDemoPack() }
        MenuEntry.button("Import Style…") { model.importPresetsViaPanel() }
    }
}

/// The scrolling page: destination cards, the pinned filter bar, the grid.
private struct GalleryPage: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let state: GalleryState
    @Binding var filter: GalleryFilter
    @Binding var query: String
    var searchFocused: FocusState<Bool>.Binding

    var body: some View {
        let _ = Perf.body("GalleryPage")
        gallery(state)
    }

    /// Space above the cards, under the toolbar.
    private var topInset: CGFloat { layout.widthClass.pick(Space.m, Space.m, Space.l) }
    /// Between the page's blocks. Console's boxes sit close (owner: "keep sections closer"):
    /// each box carries its own padding, so a small gap is enough to separate them.
    private var blockGap: CGFloat { console ? layout.widthClass.pick(Space.s, Space.s, Space.m) : layout.sectionGap }

    private func gallery(_ state: GalleryState) -> some View {
        let matcher = StyleMatcher(filter: filter, query: query, playing: state.playingIDs)
        let ordered = displayOrder()
        let sections = sections(matcher, ordered: ordered)
        return ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                DestinationRow(state: state)
                    .pageColumn(layout)
                    .padding(.top, topInset)
                    .padding(.bottom, blockGap - FilterBar.verticalInset)

                Section {
                    grid(sections, state: state, matcher: matcher)
                        .pageColumn(layout)
                        .padding(.top, blockGap - FilterBar.verticalInset)
                        .padding(.bottom, Space.xxl)
                } header: {
                    FilterBar(filter: $filter, query: $query, searchFocused: searchFocused,
                              counts: counts(state))
                }
            }
        }
        .onAppear {
            // DOTSTUDIO_DEMO_SCROLL=<style name>: scroll that tile to the top (pinned-bar review).
            guard let name = ProcessInfo.processInfo.environment["DOTSTUDIO_DEMO_SCROLL"],
                  let id = model.library.presets.first(where: { $0.name == name })?.id else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(id, anchor: .top) }
        }
        }
        // Every first still renders in the background now, not on the main thread when a
        // scroll brings its tile into view (styles added later: when they arrive).
        .onAppear { prewarmStills() }
        .onChange(of: model.library.presets.count) { prewarmStills() }
        .coordinateSpace(name: FilterBar.space)
        .pageScrollEdges(hidden: console)
        .motion(Motion.smooth, value: filter)
        .motion(Motion.smooth, value: query)
    }

    private func prewarmStills() {
        model.thumbnailer.prewarm(model.library.presets, source: model.library.source,
                                  music: model.library.musicSettings)
    }

    // MARK: Sections

    struct GallerySection: Identifiable {
        enum Kind { case scenes, looks, results }
        let kind: Kind
        let title: String
        let subtitle: String
        let presets: [Preset]
        /// The search a results section matched (Console prints it beside the count).
        var query = ""
        var id: Kind { kind }
    }

    /// Every style in gallery order: live styles lead (live weather, Golden Hour first, then
    /// live sky, then clocks), library order within a rank.
    private func displayOrder() -> [Preset] {
        let lib = model.library.presets
        // Not uniqueKeysWithValues: a library holding two styles with one id (a broken merge;
        // the click probe's "dupes" scenario) must still draw the gallery, not trap.
        let ranks = Dictionary(lib.map { ($0.id, LiveTraits.of($0).rank) }, uniquingKeysWith: { first, _ in first })
        return lib.enumerated().sorted { a, b in
            let ra = ranks[a.element.id] ?? 3, rb = ranks[b.element.id] ?? 3
            return ra != rb ? ra < rb : a.offset < b.offset    // stable: library order within a rank
        }.map(\.element)
    }

    private func sections(_ matcher: StyleMatcher, ordered all: [Preset]) -> [GallerySection] {
        guard matcher.isFiltering else {
            return [
                GallerySection(kind: .scenes, title: "Scenes", subtitle: "",
                               presets: all.filter(\.isScene)),
                GallerySection(kind: .looks, title: "Looks", subtitle: "",
                               presets: all.filter { !$0.isScene }),
            ]
        }
        let hits = all.filter(matcher.matches)
        let noun = hits.count == 1 ? "style" : "styles"
        var title = filter == .all ? "Results" : filter.title
        if filter == .playing { title = "Playing" }
        let q = query.trimmingCharacters(in: .whitespaces)
        let subtitle = q.isEmpty ? "\(hits.count) \(noun)" : "\(hits.count) \(noun) matching “\(q)”"
        return [GallerySection(kind: .results, title: title, subtitle: subtitle, presets: hits, query: q)]
    }

    private func counts(_ state: GalleryState) -> [GalleryFilter: Int] {
        // Counts reflect the search, so chips say what you'd get.
        var out: [GalleryFilter: Int] = [:]
        for f in GalleryFilter.chips {
            let m = StyleMatcher(filter: f, query: query, playing: state.playingIDs)
            out[f] = model.library.presets.filter(m.matches).count
        }
        return out
    }

    /// Between grid rows. Console's pads are closed boxes (their labels inside), so rows sit
    /// one column gutter apart — a square grid; Classic tiles hang their label under the
    /// picture and take a step more (layout.gridRowGap).
    private var rowGap: CGFloat { console ? layout.gridColumnGap : layout.gridRowGap }

    @ViewBuilder
    private func grid(_ sections: [GallerySection], state: GalleryState, matcher: StyleMatcher) -> some View {
        if console {
            consoleModules(sections, state: state, matcher: matcher)
        } else {
            classicGrid(sections, state: state, matcher: matcher)
        }
    }

    /// Console: the page as a stack of boxed modules under the filter box — each section (its
    /// header at the top, its tiles under it) in its own panel, `sectionGap` apart, as the
    /// destination cards and the filter row are. The pads inside drop their own panel: the box
    /// is the surface, a pad only shows its edge under the pointer or when selected. The grid
    /// reaches a pad's inset (Space.xs) into the box's padding, so the pictures start on the
    /// same line as the header, the search well and the cards' contents (`cardPadding` in).
    @ViewBuilder
    private func consoleModules(_ sections: [GallerySection], state: GalleryState, matcher: StyleMatcher) -> some View {
        VStack(alignment: .leading, spacing: blockGap) {
            if sections.allSatisfy({ $0.presets.isEmpty }) && matcher.isFiltering {
                EmptyResults(filter: filter, query: query) {
                    Motion.run { query = ""; filter = .all }
                }
                .padding(layout.cardPadding)
                .consolePanel(cornerRadius: HubMetrics.panelRadius)
                .transition(.lift(reduceMotion: reduceMotion))
            } else {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: layout.itemGap) {
                        SectionHeader(section: section)
                        LazyVGrid(columns: consoleColumns, alignment: .leading, spacing: consolePadGap) {
                            tiles(section, state: state)
                        }
                        .padding(.horizontal, -Space.xs)
                        .padding(.bottom, -Space.xs)
                    }
                    .padding(layout.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .consolePanel(cornerRadius: HubMetrics.panelRadius)
                    .transition(.lift(reduceMotion: reduceMotion))
                }
            }
        }
    }

    /// Console pads carry a Space.xs inset of their own (their edge sits that far outside the
    /// picture), so the grid's gutter is the column gap less two insets: pictures stay one
    /// column gap apart, and two neighbouring edges never touch.
    private var consolePadGap: CGFloat { max(layout.gridColumnGap - 2 * Space.xs, Space.xxs) }

    private var consoleColumns: [GridItem] {
        [GridItem(.adaptive(minimum: layout.tileMinWidth), spacing: consolePadGap, alignment: .top)]
    }

    @ViewBuilder
    private func tiles(_ section: GallerySection, state: GalleryState) -> some View {
        ForEach(section.presets) { preset in
            StyleTile(model: model, preset: preset,
                      badges: state.badges(for: preset.id), lineup: state.lineup)
                .equatable()
                .id(preset.id)
                .transition(.lift(reduceMotion: reduceMotion))
        }
        switch section.kind {
        case .scenes: NewSceneTile()
        case .looks: NewTile(title: "New Look", symbol: "plus") { model.addPreset() }
        case .results: EmptyView()
        }
    }

    @ViewBuilder
    private func classicGrid(_ sections: [GallerySection], state: GalleryState, matcher: StyleMatcher) -> some View {
        if sections.allSatisfy({ $0.presets.isEmpty }) && matcher.isFiltering {
            EmptyResults(filter: filter, query: query) {
                Motion.run { query = ""; filter = .all }
            }
            .transition(.lift(reduceMotion: reduceMotion))
        } else {
            // One grid for every section, so a tile glides to its new place when the filter
            // changes. Columns are added as the window widens (layout.tileColumns).
            LazyVGrid(columns: layout.tileColumns, alignment: .leading, spacing: rowGap) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                    Section {
                        tiles(section, state: state)
                    } header: {
                        SectionHeader(section: section)
                            // The grid puts its row gap around every row, header rows too. Re-space
                            // the header so it sits sectionGap below the previous tiles and only
                            // itemGap above its own (closer to what it titles than to what it ends).
                            .padding(.top, i == 0 ? 0 : max(layout.sectionGap - rowGap, 0))
                            .padding(.bottom, layout.itemGap - rowGap)
                    }
                }
            }
        }
    }
}

extension View {
    /// The page's content column: inset `pagePadding` from the window edges, at most
    /// `contentMaxWidth` wide, centred in wider windows.
    func pageColumn(_ layout: LayoutMetrics) -> some View {
        frame(maxWidth: layout.contentMaxWidth, alignment: .leading)
            .padding(.horizontal, layout.pagePadding)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Section header

private struct SectionHeader: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .body) private var swatchWidth: CGFloat = 32
    @ScaledLength(relativeTo: .body) private var swatchHeight: CGFloat = 20
    @Environment(\.console) private var console
    let section: GalleryPage.GallerySection
    @State private var showSource = false

    /// Console (the Stitch "Scenes" header): the title in the display face, its real count in
    /// a mono legend beside it (and what a search matched), the Looks' Source key at the right.
    private var consoleHeader: some View {
        let n = section.presets.count
        let q = section.query.isEmpty ? nil : "matching \u{201C}\(section.query)\u{201D}"
        let titles = HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(section.title)
                .textRole(.consoleHeadline)
                .foregroundStyle(ConsoleInk.ink)
                .lineLimit(1)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Text("\(n) \(n == 1 ? "style" : "styles")")
                .textRole(.legend)
                .foregroundStyle(ConsoleInk.legend)
                .fixedSize()
                .contentTransition(.numericText())
            if let q {
                Text(q)
                    .textRole(.consoleValue)
                    .foregroundStyle(ConsoleInk.legend)
                    .truncating(q)
            }
        }
        return Group {
            if section.kind == .looks {
                // The Source key sits at the line's end when it fits, else under the title.
                ReflowStack(rowAlignment: .center, columnAlignment: .leading,
                            spacing: layout.itemGap, columnSpacing: layout.labelGap, spread: true) {
                    titles
                    consoleSourceButton
                }
            } else {
                titles.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var consoleSourceButton: some View {
        Button { showSource.toggle() } label: {
            HStack(spacing: Space.xs) {
                SourceSwatch(source: model.library.source)
                    .frame(width: swatchWidth * 0.75, height: swatchHeight * 0.7)
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(ConsoleInk.hairline))
                HubKeyLabel(text: "Source: \(model.library.source.displayName)", trailingSymbol: "chevron.down")
            }
        }
        .buttonStyle(.keycap(padding: HubMetrics.smallKey))
        .fixedSize()
        .help("The slideshow, photo, video or gradient every Look restyles")
        .popover(isPresented: $showSource, arrowEdge: .bottom) {
            SourcePopover()
                .adaptiveLayout()   // the popover is its own root
        }
    }

    var body: some View {
        let _ = Perf.body("SectionHeader")
        if console {
            consoleHeader
        } else if section.kind == .looks {
            // The Source button sits on the title's line when it fits, else under the text.
            ReflowStack(rowAlignment: .firstTextBaseline, columnAlignment: .leading,
                        spacing: layout.controlGap * 2 + layout.itemGap, columnSpacing: layout.itemGap,
                        spread: true) {
                titles
                sourceButton
            }
        } else {
            titles
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: layout.labelGap) {
            Text(section.title)
                .textRole(.sectionTitle)
                .wrapping()
            if !section.subtitle.isEmpty {   // only search/filter results carry one (a count)
                Text(section.subtitle)
                    .textRole(.callout)
                    .foregroundStyle(.secondary)
                    .wrapping()
                    .contentTransition(.numericText())
            }
        }
        .readableWidth(layout)
    }

    private var sourceButton: some View {
        Button { showSource.toggle() } label: {
            HStack(spacing: layout.iconGap) {
                SourceSwatch(source: model.library.source)
                    .frame(width: swatchWidth, height: swatchHeight)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(.primary.opacity(0.15)))
                Text("Source: \(model.library.source.displayName)")
                    .textRole(.body)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .scaledFont { .scaled(.caption2, $0, weight: .semibold) }
                    .foregroundStyle(.secondary)
            }
        }
        .glassButton()
        .adaptiveControlSize()
        .fixedSize()
        .help("The slideshow, photo, video or gradient every Look restyles")
        .popover(isPresented: $showSource, arrowEdge: .bottom) {
            SourcePopover()
                .adaptiveLayout()   // the popover is its own root
        }
    }
}

/// The Source editor in a popover: card padding, and a width that grows with the text.
/// Console: on the panel colour (as the MCP popover), not the popover's material.
private struct SourcePopover: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console

    var body: some View {
        let range = layout.popoverWidth
        let editor = SourceEditor(source: model.sourceBinding, model: model)
            .padding(layout.cardPadding)
            .frame(width: min(max(layout.scaled(320), range.lowerBound), range.upperBound))
        if console {
            editor
                .background(ConsoleInk.panel)
                .presentationBackground(ConsoleInk.panel)
                .foregroundStyle(ConsoleInk.ink, ConsoleInk.legend)
        } else {
            editor
        }
    }
}

// MARK: - Empty state

private struct EmptyResults: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .title3) private var iconCircle: CGFloat = 64
    let filter: GalleryFilter
    let query: String
    let reset: () -> Void

    /// Echoes a long query shortened in the middle; the full text is in the tooltip.
    private var shownQuery: String {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count > 40 else { return q }
        return "\(q.prefix(26))…\(q.suffix(13))"
    }

    private var symbol: String { query.isEmpty ? (filter.symbol ?? "square.grid.2x2") : "magnifyingglass" }
    private var headline: String { query.isEmpty ? "Nothing in \(filter.title) yet" : "No styles match “\(shownQuery)”" }
    private var message: String {
        query.isEmpty ? "Add Built-in Styles from the New menu, or make your own."
                      : "Try a style name, an effect like “Dither”, or a pack like “Clocks”."
    }

    var body: some View {
        if console { consoleBody } else { classicBody }
    }

    /// Console: the glyph in a recessed well, the words in the hub's faces, an orange key.
    private var consoleBody: some View {
        VStack(spacing: layout.itemGap) {
            Image(systemName: symbol)
                .scaledFont { .scaled(points: 24, $0, weight: .light) }
                .foregroundStyle(ConsoleInk.legend)
                .frame(width: iconCircle, height: iconCircle)
                .consoleWell(cornerRadius: HubMetrics.panelRadius)
            VStack(spacing: layout.labelGap) {
                Text(headline)
                    .textRole(.consoleHeadline)
                    .foregroundStyle(ConsoleInk.ink)
                    .wrapping(.center)
                    .help(query)
                Text(message)
                    .textRole(.consoleBodySmall)
                    .foregroundStyle(ConsoleInk.legend)
                    .wrapping(.center)
            }
            Button(action: reset) { HubKeyLabel(text: "Show All Styles") }
                .buttonStyle(.keycap(.signal))
                .padding(.top, Space.xxs)
        }
        .readableWidth(layout, alignment: .center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxl)   // inside its box, which adds cardPadding
    }

    private var classicBody: some View {
        VStack(spacing: layout.itemGap) {
            Image(systemName: symbol)
                .scaledFont { .scaled(points: 30, $0, weight: .light) }
                .foregroundStyle(.secondary)
                .frame(width: iconCircle, height: iconCircle)
                .glassSurface(.regular, in: Circle())
            // Headline and message read as one block; icon and button an item step away.
            VStack(spacing: layout.labelGap) {
                Text(headline)
                    .textRole(.headline)
                    .wrapping(.center)
                    .help(query)
                Text(message)
                    .textRole(.callout)
                    .foregroundStyle(.secondary)
                    .wrapping(.center)
            }
            Button(action: reset) { Text("Show All Styles").textRole(.body) }
                .glassButton()
                .adaptiveControlSize()
                .padding(.top, Space.xxs)
        }
        .readableWidth(layout, alignment: .center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxl + Space.l)
    }
}
