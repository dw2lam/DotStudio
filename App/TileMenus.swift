//  TileMenus.swift — a style tile's menus (StyleTile.swift): the hover bar's "…", the context
//  menu, and the AppKit pop-up that shows the first in Classic.

import SwiftUI
import AppKit

/// The hover bar's "…" (and "Set as…") menu as items — Classic's AppKit menu (ActionMenu),
/// Retro's dropdown, UIShots' capture.
enum TileMenus {
    static func more(_ model: AppModel, preset: Preset, badges: TileBadges, lineup: ScreensaverLineup,
                     wallpaper: WallpaperSlot, roster: DisplayRoster,
                     includeDestinations: Bool, includeStyle: Bool) -> [MenuEntry] {
        let id = preset.id
        // The playlist is just this style (it can't be removed) — and it's on screen: not when
        // every connected display plays a style of its own (then Play as Screensaver gives the
        // one display back to it). Both: the wallpaper follows the screensaver too.
        let isOnly = lineup.playlist == [id]
        let isPlayingAlone = isOnly && !badges.lineupOffScreen
        let isBoth = isPlayingAlone && WallpaperController.shared.followsScreensaver && wallpaper.styleID != nil
        var items: [MenuEntry] = []
        if includeDestinations {
            items.append(.button("Set as Screensaver", checked: isPlayingAlone, enabled: !isPlayingAlone) {
                Motion.run { model.playAsScreensaver(id) }
            })
            if wallpaper.isAvailable {
                items.append(.button(badges.wallpaper ? "Stop Wallpaper" : "Set as Wallpaper") {
                    Motion.run { wallpaper.toggle(id) }
                })
            }
        }
        if wallpaper.isAvailable {
            // Screensaver + wallpaper in sync (the top section's Sync).
            items.append(.button("Set as Both", checked: isBoth, enabled: !isBoth) {
                Motion.run(Motion.sync) {
                    model.playAsScreensaver(id)
                    WallpaperController.shared.setFollowsScreensaver(true)
                }
            })
        }
        items.append(.divider)
        items.append(.button(badges.onScreensaver ? "Remove from Screensaver Playlist" : "Add to Screensaver Playlist",
                             enabled: !isOnly) { Motion.run { model.togglePlaylist(id) } })
        items.append(.divider)
        // Several displays: which ones play it (DisplayStyles.swift).
        let displays = roster.displays
        if roster.showsControls(model.screensaverPins, wallpaper.pins, alive: { model.preset($0) != nil }) {
            items.append(.submenu("Set as Screensaver on",
                                  items: DisplayChoices.entries(DisplayChoices.screensaver(id, model: model, displays: displays))))
            if wallpaper.isAvailable {
                items.append(.submenu("Set as Wallpaper on",
                                      items: DisplayChoices.entries(DisplayChoices.wallpaper(id, model: model, slot: wallpaper,
                                                                                            displays: displays))))
            }
            if includeStyle { items.append(.divider) }
        }
        if includeStyle {
            items.append(.button("Preview Full Screen") {
                ScreensaverPreviewController.shared.present(preset: preset, source: model.library.source, store: model.store)
            })
            items.append(.button("Edit") { model.edit(id) })
        }
        return items
    }
}

// MARK: - Context menu

/// Grouped so new destinations slot in as one more section.
struct TileMenu: View {
    /// Actions only (a plain reference: the menu never observes the model).
    let model: AppModel
    @ObservedObject private var wallpaper = WallpaperSlot.shared
    @ObservedObject private var roster = DisplayRoster.shared
    let preset: Preset
    let lineup: ScreensaverLineup
    @Binding var confirmDelete: Bool

    var body: some View {
        screensaverSection
        Divider()
        wallpaperSection
        Divider()
        styleSection
        Divider()
        Button("Delete…", role: .destructive) { confirmDelete = true }
    }

    @ViewBuilder private var screensaverSection: some View {
        let id = preset.id
        let inPlaylist = lineup.playlist.contains(id)
        // (One display playing a style of its own: playing this one there is a change.)
        let lonePin = roster.displays.count == 1 && model.screensaverPins[roster.displays[0].key] != nil
        Button("Play as Screensaver") { Motion.run { model.playAsScreensaver(id) } }
            .disabled(lineup.playlist == [id] && !lonePin)
        if inPlaylist {
            Button("Remove from Screensaver") { Motion.run { model.removeFromPlaylist(id) } }
                .disabled(lineup.playlist.count == 1)
        } else {
            Button("Add to Screensaver") { Motion.run { model.addToPlaylist(id) } }
        }
        if lineup.night == id {
            Button("Stop Playing at Night") { Motion.run { model.setNight(nil) } }
        } else {
            Button("Play at Night") { Motion.run { model.setNight(id) } }
        }
        if roster.showsControls(model.screensaverPins) {
            DisplayChoiceMenu(title: "Set as Screensaver on",
                              choices: DisplayChoices.screensaver(id, model: model, displays: roster.displays))
        }
    }

    @ViewBuilder private var wallpaperSection: some View {
        if wallpaper.isAvailable {
            if wallpaper.styleID == preset.id {
                Button("Stop Wallpaper") { Motion.run { wallpaper.stop() } }
            } else {
                Button("Set as Wallpaper") { Motion.run { wallpaper.set(preset.id) } }
            }
            if roster.showsControls(wallpaper.pins, alive: { model.preset($0) != nil }) {
                DisplayChoiceMenu(title: "Set as Wallpaper on",
                                  choices: DisplayChoices.wallpaper(preset.id, model: model, slot: wallpaper,
                                                                    displays: roster.displays))
            }
        }
    }

    @ViewBuilder private var styleSection: some View {
        let id = preset.id
        Button("Edit") { model.edit(id) }
        Button("Preview Full Screen") {
            ScreensaverPreviewController.shared.present(
                preset: preset, source: model.library.source, store: model.store)
        }
        Button("Duplicate") { Motion.run { _ = model.duplicate(id) } }
        Button("Export Style…") { model.exportPreset(id) }
        Button("Save Image…") { model.exportSelectedAsImage(id) }
    }
}

/// An AppKit menu popped up at the pointer from a SwiftUI button (TileActionBar's "…" in
/// Classic), built from the same items (MenuEntry) Retro's dropdown shows.
enum ActionMenu {
    private final class Target: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func run() { action() }
    }

    static func popUp(_ items: [MenuEntry]) {
        var targets: [Target] = []
        let menu = build(items, targets: &targets)
        // The targets outlive the menu's tracking (an item's action can arrive after popUp
        // returns); the next menu replaces them.
        live = targets
        // Screen coordinates (in: nil).
        _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static var live: [Target] = []

    private static func build(_ items: [MenuEntry], targets: inout [Target]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, checked: Bool, enabled: Bool, _ action: @escaping () -> Void) {
            let t = Target(action)
            targets.append(t)
            let mi = NSMenuItem(title: title, action: #selector(Target.run), keyEquivalent: "")
            mi.target = t
            mi.isEnabled = enabled
            mi.state = checked ? .on : .off
            menu.addItem(mi)
        }
        for item in items {
            switch item.kind {
            case .submenu(let children):
                let mi = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                mi.submenu = build(children, targets: &targets)
                mi.isEnabled = item.enabled
                menu.addItem(mi)
            case .action(let run):
                add(item.title, checked: item.checked, enabled: item.enabled, run)
            case .toggle(let on, let set):
                add(item.title, checked: on, enabled: item.enabled) { set(!on) }
            case .choice(let on, let pick):
                add(item.title, checked: on, enabled: item.enabled, pick)
            case .section(let title, let children):
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
                if let title { menu.addItem(.sectionHeader(title: title)) }
                for c in build(children, targets: &targets).items { c.menu?.removeItem(c); menu.addItem(c) }
            case .divider:
                menu.addItem(.separator())
            case .note:
                let mi = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                mi.isEnabled = false
                menu.addItem(mi)
            }
        }
        return menu
    }
}
