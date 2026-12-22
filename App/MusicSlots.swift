//  MusicSlots.swift — where the music feature plugs into the app's chrome (the call sites
//  place these types; MusicNow.swift has the model, MusicUI.swift the shared views, and
//  MusicSettings.swift the section itself).
//
//  ┌ MUSIC SLOT: menu bar ─────────────────────────────────────────────────────────────────┐
//  │ MenuBarMusicSlot — the TOP of the DotStudio menu-bar menu (MenuBarMenu.swift,          │
//  │ DotStudioMenu): the current track as a disabled line with its cover ("Song — Artist", │
//  │ one line, each part shortened on its own — menuTrackLine),                            │
//  │ Play/Pause (Space), Previous, Next, and — when the player refused Automation — the     │
//  │ controls disabled plus "Allow DotStudio to Control <app>…"; then a Divider. While      │
//  │ nothing is playing (or lingering paused) it renders nothing, not even the divider.    │
//  │ Real menus can't scale text; UIShots renders it as a column (MenuPreview).            │
//  └───────────────────────────────────────────────────────────────────────────────────────┘
//  ┌ MUSIC SLOT: Settings ─────────────────────────────────────────────────────────────────┐
//  │ MusicSettingsSlot — the Music section, right after Settings › General: each player's  │
//  │ status and permission (with its fix-it), what's playing with controls, Show music     │
//  │ (Off / Corner / Full Screen) and that mode's options — corner + size, or what's       │
//  │ layout (Album/Stage/Cover/Lyrics miniatures) + behind the music — then, while music  │
//  │ shows,                                                                                 │
//  │ also on the wallpaper,                                                                 │
//  │ the paused linger and the source; the privacy note. Then the Lyrics section           │
//  │ (LyricsSettings.swift). As WallpaperSettingsSection.                                   │
//  └───────────────────────────────────────────────────────────────────────────────────────┘

import SwiftUI

// MARK: - Menu bar

/// MUSIC SLOT (menu bar): track + Play/Pause, Previous, Next, then its own Divider().
struct MenuBarMusicSlot: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var now = MusicNow.shared

    var body: some View {
        let _ = Perf.body("MenuBarMusicSlot")
        if now.isVisible(model.library.musicSettings) {
            Label {
                Text(menuTrackLine(title: now.title, artist: now.artist))
            } icon: {
                if let art = MenuArt.image(now.artwork, palette: now.state.palette ?? []) {
                    Image(nsImage: art)
                } else {
                    Image(systemName: "music.note")
                }
            }
            Button(now.isPlaying ? "Pause" : "Play") { now.playPause() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!now.canControl)
            Button("Previous") { now.previous() }
                .disabled(!now.canControl)
            Button("Next") { now.next() }
                .disabled(!now.canControl)
            if now.needsAutomationFix, let source = now.source {
                Button("Allow DotStudio to Control \(source.displayName)\u{2026}") { now.allowControl(source) }
            }
            Divider()
        }
    }
}

/// "Song — Artist" short enough for one menu line (real menu items never wrap). Each part is
/// shortened on its own, from its end, so the separator and the start of the artist's name
/// always survive (menuName's middle cut would run the song into the artist's last word).
func menuTrackLine(title: String, artist: String, limit: Int = 40) -> String {
    func clip(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        var head = String(s.prefix(max(n - 1, 1)))
        // End on a whole word when one ends close enough, never on a dangling "&" or "(".
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) >= n * 3 / 5 {
            head = String(head[..<space])
        }
        let dangling = CharacterSet.whitespaces.union(.punctuationCharacters).union(.symbols)
        while let last = head.unicodeScalars.last, dangling.contains(last), head.count > 1 { head.removeLast() }
        return head + "\u{2026}"
    }
    guard !artist.isEmpty else { return clip(title, limit) }
    let room = limit - 3                                    // " — "
    guard title.count + artist.count > room else { return "\(title) \u{2014} \(artist)" }
    // The artist keeps up to 16 characters (more beside a short title); the song gets the rest.
    let a = clip(artist, max(16, room - title.count))
    let t = clip(title, max(12, room - a.count))
    return "\(t) \u{2014} \(a)"
}

/// The cover as a menu item's image: a small rounded square at the menu's icon size (menu
/// items draw their image at its own size). Cached for the current cover.
enum MenuArt {
    static let side: CGFloat = 18
    private static var last: (art: CGImage, image: NSImage)?

    static func image(_ art: CGImage?, palette: [RGBA]) -> NSImage? {
        guard let art else { return nil }
        if let last, last.art === art { return last.image }
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5)
            path.addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            NSImage(cgImage: art, size: .zero).draw(in: rect)
            NSColor.black.withAlphaComponent(0.12).setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        last = (art, img)
        return img
    }
}

// MARK: - Settings

/// MUSIC SLOT (Settings): the Music section, after General.
struct MusicSettingsSlot: View {
    var body: some View {
        MusicSettingsSection()
        LyricsSettingsSection()         // LyricsSettings.swift
    }
}
