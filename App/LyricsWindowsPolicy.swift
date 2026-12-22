//  LyricsWindowsPolicy.swift — which lyrics windows are up, where their words go and what's behind them
//  (pure: tools/lyrics-windows-selftest; LyricsWindows.swift applies it), and the menu's edits.

import CoreGraphics
import Foundation

enum LyricsWindowsPolicy {
    enum Mode: Equatable { case desktop, floating, lockScreen }
    enum Words: Equatable { case none, searching, ready }

    struct Input {
        var settings = LyricsSpec()
        var locked = false
        var screensaver = false
        /// The displays or the Mac asleep, or another user's session on screen.
        var away = false
        var lockScreenSupported = true
        var playing = false
        /// Seconds since the song was paused.
        var pausedFor: Double?
        var words = Words.none
        /// What's up now (nil: no windows).
        var showing: Mode?
        /// The connected displays' keys.
        var displays: [String] = []
        /// Those the owner keeps music off (LyricsWindows.withoutMusic).
        var withoutMusic: Set<String> = []
        /// Those whose live wallpaper shows the lyrics already.
        var onWallpaper: Set<String> = []
        /// Every desktop window is behind others: nobody can see the words.
        var covered = false
    }

    struct Plan: Equatable {
        var mode: Mode?
        var displays: [String] = []
        /// The words move: frames are drawn.
        var moving = false
        var awake = false
        /// Follow the music: a window is up, or would be with the right song.
        var follows = false
        /// Windows that go may fade (else they're gone at once: unlocked, locked, asleep…).
        var fades = false
    }

    /// Paused, the line stays up this long before it fades.
    static let pausedHold = 4.0

    static func plan(_ i: Input) -> Plan {
        var p = Plan()
        let s = i.settings
        guard !i.away, !i.screensaver else { return p }
        let possible: Mode? = i.locked ? (s.showsOnLockScreen && i.lockScreenSupported ? .lockScreen : nil)
            : (s.showsWhileUnlocked ? (s.floatsOverWindows ? .floating : .desktop) : nil)
        let allowed = i.displays.filter { s.shows(onDisplay: $0) && !i.withoutMusic.contains($0) }
        guard let possible, !allowed.isEmpty else { return p }
        p.follows = true
        let displays = possible == .desktop ? allowed.filter { !i.onWallpaper.contains($0) } : allowed
        guard !displays.isEmpty else { return p }
        p.fades = i.showing == possible
        let up = i.showing == possible
        let shows: Bool
        switch i.words {
        case .none: shows = false
        // The next song's words are on their way: stay, but never open for a maybe.
        case .searching: shows = up && (i.playing || (i.pausedFor ?? .infinity) < pausedHold)
        case .ready: shows = i.playing || (up && (i.pausedFor ?? .infinity) < pausedHold)
        }
        guard shows else { return p }
        p.mode = possible
        p.displays = displays
        p.moving = i.playing && i.words == .ready
        p.awake = p.moving && s.keepsAwake && !(possible == .desktop && i.covered)
        return p
    }

    /// At most 60 a second; 30 on battery, in Low Power Mode or on a hot Mac.
    static func frameRate(onBattery: Bool, lowPower: Bool, hot: Bool) -> Float {
        onBattery || lowPower || hot ? 30 : 60
    }

    static func words(_ s: MusicSnapshot) -> Words {
        if s.lyrics?.lines.isEmpty == false { return .ready }
        return s.state?.lyricsStatus == .searching ? .searching : .none
    }

    /// Why DotStudio stays in the menu bar once its last window closes (menu-bar mode off), as its
    /// one-time notice puts it; nil: it doesn't, and quits.
    static func stayLine(wallpaper: Bool, lyrics: Bool) -> String? {
        switch (wallpaper, lyrics) {
        case (true, false): return "Your live wallpaper keeps playing from the menu bar. Stop it or quit DotStudio there whenever you like."
        case (false, true): return "Your lyrics keep showing from the menu bar. Turn them off or quit DotStudio there whenever you like."
        case (true, true): return "Your live wallpaper and lyrics keep going from the menu bar. Stop them or quit DotStudio there whenever you like."
        case (false, false): return nil
        }
    }

    // MARK: Geometry

    /// Where the words may go (and the floating window is): the screen less the menu bar, the Dock and a notch.
    static func floatingFrame(screen f: CGRect, visible v: CGRect, notch: CGFloat) -> CGRect {
        let r = f.intersection(v)
        guard !r.isNull, r.width > 1, r.height > 1 else { return f }
        let top = min(r.maxY, f.maxY - notch)
        return CGRect(x: r.minX, y: r.minY, width: r.width, height: max(top - r.minY, 1))
    }

    /// The lock screen's own parts, as shares of the screen's height: the date and clock at the
    /// top, the picture, name and password at the bottom. Words stay between them, and the
    /// backdrop is clear over both.
    static let lockClock: CGFloat = 0.28, lockPassword: CGFloat = 0.25

    /// Where anything but the backdrop may draw on the lock screen, in a window of `size`.
    static func lockStage(_ size: CGSize) -> CGRect {
        CGRect(x: 0, y: lockPassword * size.height, width: size.width, height: (1 - lockClock - lockPassword) * size.height)
    }

    static func lockInsets(height: CGFloat) -> MusicOverlayLayer.Insets {
        .init(top: lockClock * height, bottom: lockPassword * height)
    }

    /// What's behind the words in `mode`. An Album Art style has the cover itself, and Sky its sky: black then.
    static func ground(_ mode: Mode, _ s: LyricsSpec) -> LyricsGround.Kind {
        guard mode != .floating else { return .none }
        switch s.windowBackdropPreference {
        case .none: return .none
        case .black: return .black
        case .cover: return s.stylePreference.isItsOwnBackdrop ? .black : .cover
        }
    }

    /// The scene has the whole screen: on the desktop, with something behind it. (Over the lock
    /// screen it never does: the clock and the password are under the window.)
    static func fillsScreen(_ mode: Mode, _ s: LyricsSpec) -> Bool { mode == .desktop && ground(mode, s) != .none }

    /// The settings a window draws with: the waiting words lifted (not over black, the
    /// grey of words to come is too dim), and a pause that lasts as long as the hold.
    static func drawn(_ m: MusicSpec, mode: Mode, palette: [RGBA]) -> MusicSpec {
        var m = m, l = m.lyricsSettings
        var c = l.colors(palette: palette)
        if ground(mode, l) != .black { c.secondary = c.secondary.mixed(RGBA(1, 1, 1), 0.45) }
        l.matchCover = false
        l.text = c.text; l.highlight = c.highlight; l.secondary = c.secondary
        m.lyrics = l
        m.lingerMinutes = max(m.linger, 1)
        return m
    }
}

/// What the menu bar's Lyrics items change.
enum LyricsMenuEdits {
    static let step = 0.1

    static func resize(_ s: inout LyricsSpec, by d: Double) {
        let v = ((s.scale + d) * 100).rounded() / 100
        s.size = min(max(v, LyricsSpec.sizes.lowerBound), LyricsSpec.sizes.upperBound)
    }

    /// Which displays show them is a choice with several, and with one that's hidden: the other may
    /// have been unplugged since, and this is the way to have them back.
    static func offersDisplays(_ s: LyricsSpec, connected: [String]) -> Bool {
        connected.count > 1 || connected.contains { !s.shows(onDisplay: $0) }
    }

    /// Other displays' choices stay, connected or not.
    static func show(_ s: inout LyricsSpec, _ on: Bool, display key: String) {
        var hidden = (s.hiddenDisplays ?? []).filter { $0 != key }
        if !on { hidden.append(key) }
        s.hiddenDisplays = hidden.isEmpty ? nil : hidden
    }
}
