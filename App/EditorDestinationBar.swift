//  EditorDestinationBar.swift — the buttons under the editor's preview: where the style plays.

import SwiftUI

/// Under the editor preview: where this style plays, as glass buttons. They wrap onto a
/// second centred line when the preview column is too narrow, instead of truncating.
/// Every title is role-sized (`ScaledControlLabel`), so the editor's main actions grow with
/// the text like everything around them; `.adaptiveControlSize` steps the bezels.
/// Console draws them as the design's keycaps instead, with the same actions.
struct DestinationBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var wallpaper = WallpaperSlot.shared
    /// "Same as Screensaver" lives on the controller (the slot only knows styles).
    @ObservedObject private var controller = WallpaperController.shared
    @Environment(\.layout) private var layout
    let id: UUID

    var body: some View {
        let _ = Perf.body("DestinationBar")
        let lineup = model.screensaverLineup
        let only = lineup.playlist == [id]
        let inPlaylist = lineup.playlist.contains(id)
        let playlistLabel = inPlaylist ? "In Playlist" : "Add to Screensaver"
        GlassGroup(spacing: layout.controlGap) {
            FlowLayout(spacing: layout.controlGap, lineSpacing: layout.controlGap, alignment: .center) {
                if only {
                    DestinationPill(title: "Your Screensaver", systemImage: "checkmark.circle.fill")
                } else {
                    Button { Motion.run { model.playAsScreensaver(id) } } label: {
                        DestinationLabel(title: "Play as Screensaver", systemImage: "play.fill")
                    }
                    .modifier(DestinationButtonStyle(kind: .prominent))
                    .help("Play as Screensaver — make this the only style your screensaver shows")
                    Button { Motion.run { model.togglePlaylist(id) } } label: {
                        DestinationLabel(title: playlistLabel, systemImage: inPlaylist ? "checkmark" : "plus")
                    }
                    .modifier(DestinationButtonStyle(latched: inPlaylist))
                    .help(inPlaylist ? "In Playlist — click to remove it from the screensaver playlist"
                                     : "Add to Screensaver — rotate this with the other styles in the playlist")
                }
                if lineup.night == id {
                    DestinationPill(title: "At Night", systemImage: "moon.fill")
                }
                if wallpaper.isAvailable {
                    wallpaperControl
                }
            }
            .adaptiveControlSize(.large)
        }
        .motion(Motion.smooth, value: lineup)
    }

    /// The wallpaper's button. Not following the screensaver: a click sets this style as the
    /// wallpaper (or stops it, when it is), and its menu offers "Same as Screensaver". While the
    /// wallpaper is Same as Screensaver, the button says so and its menu sets this style
    /// instead, turns sync off, or stops the wallpaper.
    @ViewBuilder private var wallpaperControl: some View {
        let synced = controller.isActive && controller.followsScreensaver
        let isOurs = !synced && wallpaper.styleID == id
        if synced {
            GlassMenuPill(title: "Wallpaper: Same as Screensaver", systemImage: "link", lit: true,
                          entries: wallpaperMenu(synced: true, isOurs: false))
            .help("The wallpaper plays whatever the screensaver shows — set this style instead, or stop it")
        } else {
            let title = isOurs ? "Stop Wallpaper" : "Set as Wallpaper"
            GlassMenuPill(title: title, systemImage: "photo.artframe", lit: isOurs,
                          primary: { Motion.run { wallpaper.toggle(id) } },
                          entries: wallpaperMenu(synced: false, isOurs: isOurs))
            .help("\(title) — or, from the arrow, Same as Screensaver")
        }
    }

    private func wallpaperMenu(synced: Bool, isOurs: Bool) -> [MenuEntry] {
        EditorMenus.wallpaper(id: id, wallpaper: wallpaper, controller: controller, synced: synced, isOurs: isOurs)
    }
}

/// A glass button with a menu, among the destination buttons. With `primary`, a split button:
/// the title runs it and the chevron opens the menu; without, the whole capsule opens it.
/// Sized like `DestinationPill` (an invisible glass button with the same label), and drawn
/// plain over it, so the title is role-sized like its neighbours' — a stock pull-down's
/// title is AppKit's and never follows the text size.
/// Console: a keycap (`ConsoleSplitKey`), blue when `lit`.
private struct GlassMenuPill: View {
    let title: String
    let systemImage: String
    /// Console: this style is on the wallpaper (or the wallpaper follows the screensaver).
    var lit = false
    var primary: (() -> Void)? = nil
    let entries: [MenuEntry]
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .body) private var chevronWidth: CGFloat = Space.grid(7)   // 28

    var body: some View {
        if console { consoleKey } else { glass }
    }

    private var glass: some View {
        Button {} label: {
            HStack(spacing: 0) { label; Color.clear.frame(width: chevronWidth, height: 1) }
        }
        .glassButton()
        .hidden()
        .overlay {
            visible
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassSurface(.regular, in: Capsule())
        }
        .accessibilityElement(children: .contain)
    }

    private var label: some View {
        ScaledControlLabel(title: title, systemImage: systemImage).lineLimit(1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.down")
            .textRole(.captionEmphasis)
            .foregroundStyle(.secondary)
            .frame(width: chevronWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var visible: some View {
        if let primary {
            HStack(spacing: 0) {
                Button(action: primary) {
                    label.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                Rectangle()
                    .fill(Color.primary.opacity(0.15))
                    .frame(width: 1)
                    .padding(.vertical, Space.xs)
                    .accessibilityHidden(true)
                menu { chevron }
                    .accessibilityLabel("More wallpaper options")
            }
        } else {
            menu {
                HStack(spacing: 0) {
                    label.frame(maxWidth: .infinity)
                    chevron
                }
                .frame(maxHeight: .infinity)
                .contentShape(Capsule())
            }
            .accessibilityLabel(title)
        }
    }

    /// A plain-styled menu draws its own (role-sized) label.
    private func menu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu { NativeMenuItems(entries) } label: { label() }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
    }

    // MARK: Console

    /// The same split key (title runs `primary`, the chevron opens the menu) or menu key, as
    /// a Console keycap with travel — blue while the wallpaper plays this style (or follows the
    /// screensaver), as the design's "playing behind your windows" colour.
    private var consoleKey: some View {
        ConsoleSplitKey(title: title, systemImage: systemImage, lit: lit, primary: primary, entries: entries)
    }
}

/// Console: the wallpaper's split key. Its face is drawn here (a Menu can't take a ButtonStyle),
/// and each half sinks on its own press.
private struct ConsoleSplitKey: View {
    let title: String
    let systemImage: String
    let lit: Bool
    var primary: (() -> Void)?
    let entries: [MenuEntry]
    @State private var hovering = false
    @ScaledLength(relativeTo: .body) private var chevronWidth: CGFloat = Space.grid(7)   // 28
    @ScaledInsets(relativeTo: DestinationConsoleMetrics.style) private var padding = DestinationConsoleMetrics.padding

    var body: some View {
        let ink: Color = lit ? .white : (hovering ? ConsoleInk.signalInk : ConsoleInk.ink)
        Group {
            if let primary {
                HStack(spacing: 0) {
                    Button(action: {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        primary()
                    }) {
                        DestinationConsoleLegend(title: title, systemImage: systemImage)
                            .padding(.leading, padding.leading)
                            .padding(.trailing, padding.trailing * 0.75)   // 12 at the default size
                            .padding(.vertical, padding.top)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    Rectangle()
                        .fill(lit ? Color.white.opacity(0.3) : ConsoleInk.hairline)
                        .frame(width: 1)
                        .accessibilityHidden(true)
                    menu { chevron }
                        .accessibilityLabel("More wallpaper options")
                }
            } else {
                menu {
                    HStack(spacing: 0) {
                        DestinationConsoleLegend(title: title, systemImage: systemImage)
                            .padding(.leading, padding.leading)
                            .padding(.vertical, padding.top)
                        chevron
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(title)
            }
        }
        .foregroundStyle(ink)
        .fixedSize()
        .consoleKeyFace(lit ? .blue : .plain, hovering: hovering)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }

    private var chevron: some View {
        Image(systemName: "chevron.down")
            .textRole(.captionEmphasis)
            .opacity(0.75)
            .frame(width: chevronWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    /// The Retro dropdown, hanging from the key's trailing edge.
    private func menu<L: View>(@ViewBuilder label: @escaping () -> L) -> some View {
        ConsoleMenuButton(title: "Wallpaper", edge: .trailing) { entries } label: { label() }
            .buttonStyle(.plain)
    }
}

/// A status capsule among the destination buttons ("Your Screensaver", "At Night"). It is
/// sized by an invisible glass button with the same label, so at every control size and
/// text size a pill is exactly as tall, padded and round as the buttons beside it; the
/// visible capsule is plain (non-interactive) glass with a medium-weight title.
/// Console: a key held down with its LED lit — a state, not a control.
private struct DestinationPill: View {
    let title: String
    let systemImage: String
    @Environment(\.console) private var console
    @ScaledInsets(relativeTo: DestinationConsoleMetrics.style) private var padding = DestinationConsoleMetrics.padding

    var body: some View {
        if console {
            HStack(spacing: Space.xs) {
                ConsoleLED(on: true)
                DestinationConsoleLegend(title: title, systemImage: nil)
            }
            .foregroundStyle(ConsoleInk.ink)
            .padding(padding)
            // held down as a state: the face rests in its skirt, the footprint level with
            // the keys beside it
            .consoleKeyFace(latched: true)
            .help(title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        } else {
            glass
        }
    }

    private var glass: some View {
        Button {} label: { label }
            .glassButton()
            .hidden()
            .overlay {
                label
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glassSurface(.regular, in: Capsule())
            }
            .help(title)
            .accessibilityElement(children: .combine)
    }

    private var label: some View {
        ScaledControlLabel(title: title, systemImage: systemImage, role: .bodyEmphasis)
            .lineLimit(1)
    }
}

// MARK: - Destination buttons: glass (Classic) or Console keys

/// A destination button's title: role-sized with its symbol (Classic), or a Console key's
/// mono-caps legend with its symbol.
private struct DestinationLabel: View {
    let title: String
    let systemImage: String
    @Environment(\.console) private var console

    var body: some View {
        if console {
            DestinationConsoleLegend(title: title, systemImage: systemImage)
        } else {
            ScaledControlLabel(title: title, systemImage: systemImage)
        }
    }
}

/// A destination button's style: glass (Classic) or a Console keycap — orange for the main
/// action, held down while `latched` (In Playlist).
private struct DestinationButtonStyle: ViewModifier {
    var kind: GlassButtonKind = .normal
    var latched = false
    @Environment(\.console) private var console
    @ScaledInsets(relativeTo: DestinationConsoleMetrics.style) private var padding = DestinationConsoleMetrics.padding

    func body(content: Content) -> some View {
        if console {
            content.buttonStyle(.keycap(kind == .prominent ? .signal : .plain, latched: latched,
                                        padding: padding))
        } else {
            content.glassButton(kind)
        }
    }
}

/// Console key metrics under the preview (the design's px-16 py-8 keys) at the default text
/// size. Each key reads them through `@ScaledInsets` relative to its legend's role
/// (consoleKeyLarge, a callout), so the margins grow with the text.
private enum DestinationConsoleMetrics {
    static let padding = EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16)
    static let style: Font.TextStyle = .callout
}

/// A Console destination key's legend: its symbol and the words in mono caps (12 pt, the
/// design's label-lg). The words carry the state ("In Playlist", "Stop Wallpaper"); in a
/// narrow column (big text) a legend takes a second line before it ever truncates.
private struct DestinationConsoleLegend: View {
    let title: String
    let systemImage: String?

    var body: some View {
        HStack(spacing: Space.xs - 2) {
            if let systemImage {
                Image(systemName: systemImage).imageScale(.small)
            }
            Text(title)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textRole(.consoleKeyLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
