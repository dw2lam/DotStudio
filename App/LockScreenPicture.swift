//  LockScreenPicture.swift — "Use as lock & login screen picture" (Settings › Live Wallpaper).
//
//  A live wallpaper can't run on the lock or login screen; macOS shows the desktop picture
//  there. So, opt-in, a still of the wallpaper's style becomes each screen's desktop picture —
//  invisible on the desktop itself (the live wallpaper's window covers it), shown when the Mac
//  locks and at the login window. The same still is set, whatever that switch says, while the
//  wallpaper covers a screen: the menu bar's tint comes from the desktop picture.
//
//  This file is the mechanism, with the desktop behind a protocol so it is tested against a
//  fake (tools/wallpaper-selftest) and never touches the real desktop there:
//    • DesktopStills — which screens show a still: every screen the live wallpaper covers (the
//      "menu-bar still": macOS tints the menu bar from the desktop picture, not our window), and
//      while locked / after quitting only those whose lock-screen picture is on; each screen's
//      own picture recorded first (WallpaperSettings.savedDesktopPictures), never one of ours.
//    • prepare       — renders one still per (style, native pixel size), off the main thread, and
//      writes it into each screen's own still file.
//    • set           — points each screen at its file.
//    • apply         — carries out a plan's records and restores.
//
//  Files: each display has TWO still files at stable paths (still-<display>-a / -b.heic). A
//  refresh rewrites the one not on screen (macOS caches pictures by URL: a new still needs the
//  other name) and points the screen at it. Desktop pictures are per Space, and only the active
//  Space's can be read or set: another Space may still show either file. So a display's files
//  are never deleted while it is on record, and records are kept after a restore — a Space
//  that still shows our still gets its own picture back when it becomes active
//  (WallpaperController re-syncs on every Space switch). collectGarbage deletes only files no
//  Space can be showing any more: older than 30 days and of a display neither connected nor on
//  record (and the pre-1.7.2 lock-<size>-<stamp> files, after the same 30 days).
//  WallpaperController decides when (lock, unlock, style change, every 15 min for time-of-day
//  styles, screen and Space changes, quit) — see its "Desktop stills" section.

import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The desktop as the lock-screen picture sees it. Real: NSWorkspace (WorkspaceDesktopPictures);
/// tests: a fake.
protocol DesktopPictures {
    /// The connected screens: a stable key (the display's UUID) and native pixel size.
    func screens() -> [LockScreenPicture.Screen]
    /// The picture a screen shows now (on the active Space), or nil if macOS doesn't say (no file URL).
    func picture(for key: String) -> SavedDesktopPicture?
    func setPicture(_ picture: SavedDesktopPicture, for key: String) throws
}

final class LockScreenPicture {
    struct Screen: Equatable {
        var key: String
        var pixelWidth: Int
        var pixelHeight: Int
    }

    /// A rendered still on disk, for one screen.
    struct Prepared {
        var url: URL
        var screens: [String]
    }

    /// Our files: <store>/lockscreen.
    let dir: URL
    let desktop: DesktopPictures

    init(dir: URL, desktop: DesktopPictures) {
        self.dir = dir.standardizedFileURL
        self.desktop = desktop
    }

    /// Whether a picture URL is one of ours.
    func isOurs(_ url: String) -> Bool {
        guard let u = URL(string: url), u.isFileURL else { return false }
        // Compared with symlinks resolved on both sides (standardizing alone drops /private from
        // /private/var… only once the file exists, so the two spellings of one folder differ).
        let parent = u.deletingLastPathComponent()
        return parent.path == dir.path
            || parent.resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path
    }

    /// How a desktop picture of ours points at a file.
    static func picture(_ url: URL) -> SavedDesktopPicture {
        SavedDesktopPicture(url: url.absoluteString, scaling: Int(NSImageScaling.scaleProportionallyUpOrDown.rawValue),
                            allowClipping: true, fillColor: nil)
    }

    // MARK: Each display's two files

    /// A display key as a file name part (UUIDs, plus "#2" where identical monitors share one).
    static func fileKey(_ key: String) -> String {
        String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }

    /// The display's two still files.
    func slots(for key: String) -> [URL] {
        let k = Self.fileKey(key)
        return ["a", "b"].map { dir.appendingPathComponent("still-\(k)-\($0).heic") }
    }

    /// The file to write a display's next still into: one that isn't on screen (`shown`), and —
    /// when it can — not the one it showed last either (other Spaces are likeliest to show that).
    func slot(for key: String, avoiding urls: [String?]) -> URL {
        let names = Set(urls.compactMap { $0.flatMap(URL.init(string:)) }.filter { isOurs($0.absoluteString) }
                            .map(\.lastPathComponent))
        let both = slots(for: key)
        if let free = both.first(where: { !names.contains($0.lastPathComponent) }) { return free }
        // Both avoided: never the one on screen now.
        let shown = urls.first.flatMap { $0 }.flatMap(URL.init(string:))?.lastPathComponent
        return both.first { $0.lastPathComponent != shown } ?? both[0]
    }

    /// Render one still per distinct (style, native pixel size) and write it into each screen's
    /// own file (replaced atomically: a Space showing the file never sees half of one).
    /// Thread-safe (no shared state but the file system); call it off the main thread.
    /// - style: a screen's style identity (equal = one shared render).
    /// - slot: the file each screen's still goes into (`slot(for:avoiding:)`, decided on the main thread).
    /// - render: the first screen of a group → the frame (nil = failed; that group is skipped).
    func prepare(screens: [Screen], style: (Screen) -> String = { _ in "" }, slot: (Screen) -> URL,
                 render: (Screen) -> CGImage?) -> [Prepared] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var groups: [String: [Screen]] = [:]
        var order: [String] = []
        for s in screens {
            let k = "\(s.pixelWidth)x\(s.pixelHeight)|" + style(s)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(s)
        }
        var out: [Prepared] = []
        for k in order {
            guard let group = groups[k], let first = group.first, let image = render(first) else { continue }
            for s in group {
                let url = slot(s)
                if Self.writeReplacing(image, to: url) { out.append(Prepared(url: url, screens: [s.key])) }
            }
        }
        return out
    }

    /// Point each screen at its new still. Returns the keys of the screens set.
    @discardableResult
    func set(_ prepared: [Prepared]) -> [String] {
        var done: [String] = []
        for p in prepared {
            for key in p.screens where (try? desktop.setPicture(Self.picture(p.url), for: key)) != nil {
                done.append(key)
            }
        }
        return done
    }

    /// Carry out a plan's records and restores (DesktopStills.plan); the stills themselves are
    /// rendered by the caller. Returns the screens that want a still, and what happened on each
    /// screen the plan touched (for the log). A restored screen's record is KEPT: another Space
    /// may still show our still there, and gets this picture back when it becomes active.
    func apply(_ actions: [DesktopStills.Action], saved: inout [String: SavedDesktopPicture])
        -> (stills: [String], outcomes: [String: String]) {
        var stills: [String] = []
        var outcomes: [String: String] = [:]
        for a in actions {
            switch a {
            case .record(let key, let p):
                if !isOurs(p.url) { saved[key] = p }            // never one of ours
            case .still(let key):
                stills.append(key)
            case .restore(let key):
                guard let p = saved[key] else { continue }
                outcomes[key] = (try? desktop.setPicture(p, for: key)) != nil ? "restored" : "restore failed"
            case .skip(let key):
                outcomes[key] = "skipped (macOS gives no picture to put back)"
            }
        }
        return (stills, outcomes)
    }

    // MARK: Files

    /// Our still files (each display's two, and any pre-1.7.2 lock-<size>-<stamp> files), by name.
    func files() -> [URL] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("still-") || $0.lastPathComponent.hasPrefix("lock-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Delete only the files no Space can still be showing: a display's two files once it is
    /// neither connected nor on record AND they are older than `window`; older-scheme lock-*
    /// files after the same window (unless on screen now); leftovers of interrupted writes after
    /// an hour. A file a display on record may still show is never deleted (a desktop picture
    /// pointing at a missing file shows macOS's fallback).
    /// - keep: the displays connected or on record.
    /// - shown: the pictures on screen now (URL strings).
    /// Returns the names deleted.
    @discardableResult
    func collectGarbage(keep: Set<String>, shown: Set<String>, now: Date = Date(),
                        window: TimeInterval = 30 * 86_400) -> [String] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let kept = Set(keep.flatMap { slots(for: $0).map(\.lastPathComponent) })
        let onScreen = Set(shown.compactMap { URL(string: $0)?.lastPathComponent })
        var deleted: [String] = []
        for url in urls {
            let name = url.lastPathComponent
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            let age = now.timeIntervalSince(modified)
            let goes: Bool
            if name.hasPrefix(".tmp-") {
                goes = age > 3600
            } else if name.hasPrefix("still-") || name.hasPrefix("lock-") {
                goes = !kept.contains(name) && !onScreen.contains(name) && age > window
            } else {
                goes = false
            }
            if goes, (try? fm.removeItem(at: url)) != nil { deleted.append(name) }
        }
        return deleted
    }

    /// Write to a temporary file beside `url`, then rename it over `url` (atomic).
    static func writeReplacing(_ image: CGImage, to url: URL) -> Bool {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".tmp-\(UUID().uuidString).heic")
        guard write(image, to: tmp) else { try? FileManager.default.removeItem(at: tmp); return false }
        guard Darwin.rename(tmp.path, url.path) == 0 else { try? FileManager.default.removeItem(at: tmp); return false }
        return true
    }

    /// HEIC (what macOS's own pictures use; hardware-encoded, a fraction of a PNG's size),
    /// falling back to PNG where HEIC can't be written.
    static func write(_ image: CGImage, to url: URL) -> Bool {
        if let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            if CGImageDestinationFinalize(d) { return true }
        }
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, image, nil)
        return CGImageDestinationFinalize(d)
    }
}

// MARK: - Which screens show a still

/// What each screen's desktop picture should be, decided from plain facts (no AppKit; tested in
/// tools/wallpaper-selftest).
///
/// The menu-bar still: while the live wallpaper covers a screen, that screen's desktop picture is
/// a still of what it plays — whatever the lock-screen picture switch says. macOS draws the menu
/// bar's backing (the macOS 26 gradient under a transparent menu bar) and picks its text colour
/// from the DESKTOP PICTURE, not from our window above it: a light picture under a dark wallpaper
/// shows as a white band below the menu bar.
///
/// The lock-screen picture switch keeps its meaning: whether the still stays while the Mac is
/// locked (the lock screen shows the desktop picture) and after DotStudio quits. Everywhere else
/// a screen gets its own picture back: the wallpaper stopped or off on that display.
enum DesktopStills {
    enum Phase: String {
        /// The wallpaper plays: every covered screen shows a still.
        case awake
        /// The Mac is locked: only screens whose lock-screen picture is on keep theirs.
        case locked
        /// DotStudio is quitting: likewise.
        case quitting
    }

    struct Screen: Equatable {
        var key: String
        /// The live wallpaper's window covers it (running, on for this display, a window up).
        var covered: Bool
        /// Its lock-screen picture is on (its own switch, else the shared one).
        var lockPicture: Bool
        /// What macOS shows on it now (nil: macOS gives no file URL — nothing could be put back).
        var shown: SavedDesktopPicture?
        /// `shown` is one of our stills.
        var shownIsOurs: Bool
    }

    enum Action: Equatable {
        /// Record (or update) the screen's own picture: the user's latest choice is what comes back.
        case record(String, SavedDesktopPicture)
        /// Show (or refresh) our still.
        case still(String)
        /// Put the recorded picture back (on a screen showing ours; the record is kept for other Spaces).
        case restore(String)
        /// Covered, but its own picture can't be recorded: never replaced.
        case skip(String)
    }

    static func wantsStill(_ s: Screen, phase: Phase) -> Bool {
        guard s.covered else { return false }
        return phase == .awake || s.lockPicture
    }

    /// The actions for the connected `screens` (records of screens not connected are left for later).
    static func plan(_ screens: [Screen], saved: [String: SavedDesktopPicture], phase: Phase) -> [Action] {
        var out: [Action] = []
        for s in screens {
            if wantsStill(s, phase: phase) {
                // Its own picture, recorded first (and again when the user picked a new one
                // meanwhile) — never one of ours.
                var original = saved[s.key]
                if let shown = s.shown, !s.shownIsOurs, shown != original {
                    out.append(.record(s.key, shown))
                    original = shown
                }
                // Nothing on record and macOS doesn't say what it shows: replacing it would lose it.
                // (Already ours with nothing on record — a lost record — can only be refreshed.)
                if original != nil || s.shownIsOurs {
                    out.append(.still(s.key))
                } else {
                    out.append(.skip(s.key))
                }
            } else if s.shownIsOurs, saved[s.key] != nil {
                // Ours on a screen that shouldn't show it (on this Space — a Space left showing our
                // still is restored when it becomes active). The user's own picture is left alone.
                out.append(.restore(s.key))
            }
        }
        return out
    }
}

// MARK: - The real desktop

/// NSWorkspace's desktop pictures, one per screen, screens keyed by display UUID (stable across
/// reconnects and reboots, unlike CGDirectDisplayID). Main thread.
struct WorkspaceDesktopPictures: DesktopPictures {
    func screens() -> [LockScreenPicture.Screen] {
        NSScreen.screens.compactMap { screen in
            guard let key = Self.key(screen) else { return nil }
            let s = screen.backingScaleFactor
            return .init(key: key, pixelWidth: Int((screen.frame.width * s).rounded()),
                         pixelHeight: Int((screen.frame.height * s).rounded()))
        }
    }

    func picture(for key: String) -> SavedDesktopPicture? {
        guard let screen = Self.screen(key), let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let o = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        var fill: [Double]?
        if let c = (o[.fillColor] as? NSColor)?.usingColorSpace(.sRGB) {
            fill = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map(Double.init)
        }
        return SavedDesktopPicture(url: url.absoluteString,
                                   scaling: (o[.imageScaling] as? NSNumber)?.intValue,
                                   allowClipping: (o[.allowClipping] as? NSNumber)?.boolValue,
                                   fillColor: fill)
    }

    func setPicture(_ p: SavedDesktopPicture, for key: String) throws {
        guard let screen = Self.screen(key), let url = URL(string: p.url) else { return }
        var o: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
        if let s = p.scaling { o[.imageScaling] = NSNumber(value: s) }
        if let c = p.allowClipping { o[.allowClipping] = NSNumber(value: c) }
        if let f = p.fillColor, f.count == 4 {
            o[.fillColor] = NSColor(srgbRed: f[0], green: f[1], blue: f[2], alpha: f[3])
        }
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: o)
    }

    /// The display's UUID — told apart (#2…) where identical monitors share one, so each has its
    /// own picture and `screen(_:)` finds exactly one (DisplayIdentity.keys).
    static func key(_ screen: NSScreen) -> String? {
        DisplayIdentity.key(screen)
    }

    private static func screen(_ key: String) -> NSScreen? {
        NSScreen.screens.first { Self.key($0) == key }
    }
}
