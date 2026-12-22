//  EditorView.swift — edit one style: a big live preview floating over the style's own
//  ambient wash, and a glass inspector on the right.

import SwiftUI

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperSlot.shared
    @Environment(\.heroNamespace) private var hero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let id: UUID
    @State private var tab: Tab = .effects
    @State private var confirmDelete = false
    /// The live Metal view fades in once the zoom from the tile has landed.
    @State private var live = false

    enum Tab: String, CaseIterable, Identifiable {
        case effects = "Effects", source = "Source"
        var id: String { rawValue }
    }

    var body: some View {
        let _ = Perf.body("EditorView")
        let binding = model.presetBinding(id)
        let preset = binding.wrappedValue
        // Two columns, one margin on every side and between them (20 · 32 · 48 by width): the
        // preview takes all the room the inspector leaves and grows with the window; the
        // inspector keeps its comfortable width range. Both start on the same top edge.
        HStack(alignment: .top, spacing: layout.pagePadding) {
            previewPane(preset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            inspector(binding, name: preset.name)
                .frame(width: layout.inspectorWidth)
                .frame(maxHeight: .infinity)
                .modifier(InspectorSurface(console: console))
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
        }
        .padding(layout.pagePadding)
        .toolbar { toolbar(preset) }
        // Console: the header strip carries the name and its kind tag itself (see the toolbar)
        .modifier(ConsoleHidesWindowTitle(console: console))
        .confirmationDialog("Delete “\(preset.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.delete(id) }
        } message: {
            Text("This can't be undone.")
        }
        .onChange(of: preset.isScene) { _, isScene in if isScene { tab = .effects } }
        .onAppear {
            if reduceMotion { live = true; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45 * Motion.slow) {
                withAnimation(.easeIn(duration: 0.3)) { live = true }
            }
        }
    }

    // MARK: Preview

    /// The preview on the inspector's top edge, as big as the column allows (by width, or by
    /// the height left after the destination row), with the destination row right under it.
    private func previewPane(_ preset: Preset) -> some View {
        VStack(spacing: layout.itemGap) {
            ZStack {
                // The still only until the live preview is up: under it, it would re-render on
                // every edit for nothing. The hero geometry stays on the (black) frame.
                Color.black
                    .heroGeometry(id, in: hero)
                if !live || DemoHooks.livePreviewsPaused {
                    StyleThumb(preset: preset)
                        // Gone only once the live view has faded in over it (no dip to black).
                        .transition(.asymmetric(insertion: .identity,
                                                removal: .opacity.animation(.linear(duration: 0.01).delay(0.6))))
                }
                if live && !DemoHooks.livePreviewsPaused {
                    MetalPreview(preset: preset, source: model.library.source,
                                 location: model.locationTuple, store: model.store,
                                 music: model.library.musicSettings)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                // Console: the design's status tag — real facts (kind, source, the rate it
                // plays at), or what the fader in your hand is changing while you move it
                if console { ConsoleStatusTag(facts: statusFacts(preset)) }
            }
            .aspectRatio(screenAspect, contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: console ? Self.consoleRadius : Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: console ? Self.consoleRadius : Radius.l, style: .continuous)
                .strokeBorder(console ? ConsoleInk.hairline : Color.white.opacity(0.12)))
            // Layered shadow: a tight contact shadow plus a wide, soft lift. Console sits flat
            // on the chassis: its hairline and a 1-pt contact shadow, no lift. (Values, not an
            // if/else: a different view tree would restart the live Metal preview.)
            .shadow(color: .black.opacity(console ? 0.12 : 0.18), radius: console ? 1 : 3, y: console ? 1 : 2)
            .shadow(color: .black.opacity(console ? 0 : 0.30), radius: console ? 0 : 34, y: console ? 0 : 18)
            .onTapGesture(count: 2) {
                ScreensaverPreviewController.shared.present(
                    preset: preset, source: model.library.source, store: model.store)
            }
            .help("Double-click for a full-screen preview")

            DestinationBar(id: id)
                .layoutPriority(1)   // its full height first; the preview fits what's left
        }
    }

    /// Console: the design's panel corners (its rounded-md).
    static let consoleRadius: CGFloat = 6

    /// Console: the preview tag's facts — "SCENE // 60 FPS", "LOOK // SLIDESHOW // 30 FPS".
    private func statusFacts(_ preset: Preset) -> String {
        var parts = [preset.isScene ? "Scene" : "Look"]
        if !preset.isScene {
            switch model.library.source.kind {
            case .collection: parts.append("Slideshow")
            case .image: parts.append("Photo")
            case .video: parts.append("Video")
            case .gradient: parts.append("Gradient")
            }
        }
        parts.append("\(preset.playFPS(limit: model.library.frameRate ?? 120)) fps")
        return parts.joined(separator: " // ")
    }

    private var screenAspect: CGFloat {
        guard let f = NSScreen.main?.frame, f.height > 0 else { return 16.0 / 10.0 }
        return f.width / f.height
    }

    // MARK: Inspector

    @ViewBuilder
    private func inspector(_ binding: Binding<Preset>, name: String) -> some View {
        let isScene = binding.wrappedValue.isScene
        VStack(spacing: 0) {
            if console {
                consoleHeader(binding, name: name, isScene: isScene)
            } else {
                VStack(alignment: .leading, spacing: layout.itemGap) {
                    // A long name wraps (up to 3 lines) instead of running off the card.
                    TextField("Name", text: binding.name, axis: .vertical)
                        .textFieldStyle(.plain)
                        .textRole(.inspectorTitle)
                        .lineLimit(1...3)
                        .help(name)
                    // Scenes draw themselves (no shared source), so they have no tabs: just the
                    // name, and the list starts right under it.
                    if !isScene {
                        SegmentedChoice(title: "Section",
                                        selection: $tab.animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion)),
                                        options: Tab.allCases.map { ($0.rawValue, $0) })
                    }
                }
                .padding([.horizontal, .top], layout.cardPadding)
                .padding(.bottom, layout.itemGap)
                Divider().opacity(0.6)
                    .padding(.horizontal, layout.cardPadding)
            }

            ZStack {
                if tab == .source && !isScene {
                    // Same edges as the Effects list: content on edge A, and its first line
                    // as far below the divider as the list's first row, so switching tabs
                    // doesn't shift anything. The inspector's own metrics (not a new root),
                    // so both tabs share one set of gaps.
                    ScrollView {
                        SourceEditor(source: model.sourceBinding, model: model, isLayoutRoot: false)
                            .padding(.horizontal, layout.cardPadding)
                            .padding(.top, EffectStackView.listTopInset + layout.labelGap)
                            .padding(.bottom, layout.cardPadding)
                    }
                    .transition(.opacity)
                } else {
                    EffectStackView(preset: binding, model: model)
                        .transition(.opacity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: console ? Self.consoleRadius : Radius.card, style: .continuous))
    }

    /// Console: the design's inspector header — the name in the display face with the
    /// INSPECTOR legend at its end, a hairline under them; then (a Look) its Effects | Source
    /// keys.
    private func consoleHeader(_ binding: Binding<Preset>, name: String, isScene: Bool) -> some View {
        VStack(alignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                TextField("Name", text: binding.name, axis: .vertical)
                    .textFieldStyle(.plain)
                    .textRole(.consoleHeadline)
                    .foregroundStyle(ConsoleInk.ink)
                    .lineLimit(1...3)
                    .help(name)
                Text("Inspector")
                    .textRole(.legend)
                    .foregroundStyle(ConsoleInk.legend)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            .padding(.bottom, Space.xs)
            .overlay(alignment: .bottom) { Rectangle().fill(ConsoleInk.hairline).frame(height: 1) }
            if !isScene {
                SegmentedChoice(title: "Section",
                                selection: $tab.animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion)),
                                options: Tab.allCases.map { ($0.rawValue, $0) })
            }
        }
        .padding([.horizontal, .top], layout.cardPadding)
        .padding(.bottom, Space.xxs)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ preset: Preset) -> some ToolbarContent {
        if console {
            consoleToolbar(preset)
        } else {
            classicToolbar(preset)
        }
    }

    /// Console: the design's header strip — a square back key, the name with its kind tag;
    /// at the end ▶ (full-screen preview) and ••• keys. The same actions and menu as Classic.
    @ToolbarContentBuilder
    private func consoleToolbar(_ preset: Preset) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: Space.s) {
                Button { model.closeEditor() } label: {
                    HeaderKeyGlyph(systemImage: "chevron.left")
                }
                .buttonStyle(.iconKeycap)
                .keyboardShortcut("[", modifiers: .command)
                .help("Back to all styles (⌘[)")
                .accessibilityLabel("Library")
                HStack(spacing: Space.xs) {
                    Text(preset.name)
                        .textRole(.consoleTitle)
                        .foregroundStyle(ConsoleInk.ink)
                        .lineLimit(1)
                    ConsoleTag(text: preset.isScene ? "Scene" : "Look").fixedSize()
                }
                .padding(.bottom, ConsoleKeycapStyle.skirt)   // on the keys' faces, not their skirts
                .accessibilityElement(children: .combine)
            }
            .fixedSize()
        }
        .consoleBareToolbarItem()
        // (with the window title gone, nothing else pushes the keys to the strip's end)
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible)
        }
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: Space.xxs) {
                Button {
                    ScreensaverPreviewController.shared.present(
                        preset: preset, source: model.library.source, store: model.store)
                } label: {
                    HeaderKeyGlyph(systemImage: "play.fill")
                }
                .buttonStyle(.iconKeycap)
                .help("Full-screen preview — move the mouse or press any key to exit")
                .accessibilityLabel("Preview")
                ConsoleMenuButton(title: "More", edge: .trailing) { moreEntries } label: { HeaderMenuKey() }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Duplicate, export, or delete this style")
                    .accessibilityLabel("More")
            }
        }
        .consoleBareToolbarItem()
    }

    /// The ••• menu (both appearances: Classic's toolbar menu, Retro's header key).
    private var moreEntries: [MenuEntry] {
        EditorMenus.more(model, id: id, wallpaper: wallpaper) { confirmDelete = true }
    }

    @ToolbarContentBuilder
    private func classicToolbar(_ preset: Preset) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.closeEditor() } label: {
                Label("Library", systemImage: "chevron.left")
            }
            .keyboardShortcut("[", modifiers: .command)
            .help("Back to all styles (⌘[)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                ScreensaverPreviewController.shared.present(
                    preset: preset, source: model.library.source, store: model.store)
            } label: {
                Label("Preview", systemImage: "play.fill")
            }
            .help("Full-screen preview — move the mouse or press any key to exit")

            Menu {
                NativeMenuItems(moreEntries)
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .help("Duplicate, export, or delete this style")
        }
    }
}

/// The editor's menus as items (MenuEntry), for both looks and UIShots' captures.
enum EditorMenus {
    @MenuBuilder
    static func more(_ model: AppModel, id: UUID, wallpaper: WallpaperSlot, delete: @escaping () -> Void) -> [MenuEntry] {
        MenuEntry.button("Duplicate") { model.duplicate(id).map { model.edit($0) } }
        MenuEntry.button("Export Style…") { model.exportPreset(id) }
        MenuEntry.divider
        if wallpaper.isAvailable {
            if wallpaper.styleID == id {
                MenuEntry.button("Stop Wallpaper") { wallpaper.stop() }
            } else {
                MenuEntry.button("Set as Wallpaper") { wallpaper.set(id) }
            }
        }
        MenuEntry.button("Save Image…") { model.exportSelectedAsImage(id) }
        MenuEntry.button("Set as Desktop Picture (Still)") { model.setSelectedAsWallpaper(id) }
        MenuEntry.divider
        MenuEntry.button("Delete…", destructive: true, delete)
    }

    /// The wallpaper key's menu under the preview (DestinationBar).
    @MenuBuilder
    static func wallpaper(id: UUID, wallpaper: WallpaperSlot, controller: WallpaperController,
                          synced: Bool, isOurs: Bool) -> [MenuEntry] {
        MenuEntry.button(isOurs ? "Stop Wallpaper" : "Set as Wallpaper") {
            Motion.run { if isOurs { wallpaper.stop() } else { wallpaper.set(id) } }
        }
        MenuEntry.toggle("Same as Screensaver", isOn: synced) { on in Motion.run { controller.setFollowsScreensaver(on) } }
        if synced {
            MenuEntry.divider
            MenuEntry.button("Stop Wallpaper") { Motion.run { wallpaper.stop() } }
        }
    }
}

extension TextRole {
    /// The style's name at the top of the inspector (macOS .title3, 15 pt semibold).
    /// Layout.swift has no title3 role; this one is local to the editor.
    static let inspectorTitle = TextRole(style: .title3, weight: .semibold)
}

/// The inspector's card: glass (Classic) or a flat panel (Console).
private struct InspectorSurface: ViewModifier {
    let console: Bool
    func body(content: Content) -> some View {
        if console { content.consolePanel(cornerRadius: EditorView.consoleRadius) }
        else { content.glassCard(cornerRadius: Radius.card) }
    }
}

/// Console: the header strip names the style itself (name + kind tag), so the window's own
/// title and subtitle leave the toolbar while the editor is up (macOS 15+; before that both
/// show). Classic: nothing changes.
private struct ConsoleHidesWindowTitle: ViewModifier {
    let console: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbar(removing: console ? .title : nil)
        } else {
            content
        }
    }
}

extension ToolbarContent {
    /// Console: a toolbar item without the system's shared glass backing (macOS 26), so its
    /// keycaps sit straight on the header strip.
    @ToolbarContentBuilder
    func consoleBareToolbarItem() -> some ToolbarContent {
        if #available(macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// A header keycap's glyph (back, ▶): a 34 pt square face (36 pt with its 2 pt skirt; 32 + 4, and 28 + 4, before).
private struct HeaderKeyGlyph: View {
    let systemImage: String
    @ScaledLength(relativeTo: .body) private var side: CGFloat = 34

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13.5, weight: .semibold))
            .frame(width: side, height: side)
            .contentShape(Rectangle())
    }
}

/// The header's ••• key: a Menu can't take the keycap ButtonStyle, so its face is drawn.
private struct HeaderMenuKey: View {
    @State private var hovering = false
    @ScaledLength(relativeTo: .body) private var side: CGFloat = 34

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(hovering ? ConsoleInk.signalInk : ConsoleInk.ink)
            .frame(width: side, height: side)
            .consoleKeyFace(hovering: hovering)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Console: the preview's status tag (the design's top-left readout): a blue light and the
/// style's real facts in mono caps; while a dial is turned, a light in its cap's colour, what
/// it is and its value. Its own view, so only it redraws as the value moves.
private struct ConsoleStatusTag: View {
    let facts: String
    @ObservedObject private var touch = ConsoleTouch.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLength(relativeTo: .caption2) private var dot: CGFloat = 8

    var body: some View {
        let t = touch.current
        HStack(spacing: Space.xxs + 2) {
            Circle().fill(t.map { ConsoleInk.knobs[$0.colorIndex % ConsoleInk.knobs.count] } ?? ConsoleInk.blue)
                .overlay(Circle().strokeBorder(ConsoleInk.hairline, lineWidth: 0.5))   // (the white cap's light)
                .frame(width: dot, height: dot)
            if let t {
                Text(t.label).textRole(.legend).foregroundStyle(ConsoleInk.legend)
                Text(t.value).textRole(.legend).foregroundStyle(ConsoleInk.ink)
                    .contentTransition(.numericText())
            } else {
                Text(facts).textRole(.legend).foregroundStyle(ConsoleInk.legend)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, Space.xs)
        .padding(.vertical, Space.xxs)
        .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(ConsoleInk.panel))
        .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(ConsoleInk.hairline))
        .padding(Space.s)
        .animation(Motion.pick(Motion.brief, reduceMotion: reduceMotion), value: t?.label)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(facts)
    }
}
