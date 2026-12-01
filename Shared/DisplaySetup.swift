//  DisplaySetup.swift — how DotStudio uses the displays it knows (issues #7 and #5).
//
//  The shared contract between per-display settings (#7) and spanning one picture across
//  several displays (#5). Every display DotStudio has seen is remembered by its stable key
//  (DisplayIdentity.key — CGDisplayCreateUUIDFromDisplayID, "#2"/"#3" for identical monitors),
//  and in a setup each connected display is in exactly ONE state:
//    • default — it plays what every display plays ("Same on every display");
//    • custom  — it has overrides of its own (each setting nil = same as the default);
//    • spanned — it's a member of a span group: one picture across the group's displays.
//
//  A *setup* (a desk) is one set of displays: plugging into a set seen before brings its whole
//  arrangement back — mode, overrides, span groups and their hand tuning. Stored in library.json
//  (Library.displaySetups) because the sandboxed screensaver reads it too (its own display's
//  screensaver style, and its slice of a span).
//
//  This file holds the data model only (pure, Codable, no AppKit beyond CGGeometry). The span
//  geometry lives in SpanGeometry.swift; the UI in App/DisplaysSettings*.swift; applying it in
//  WallpaperController / the saver. Older builds ignore the field (Library is decoded leniently).

import CoreGraphics
import Foundation

/// A set of displays used together, and how DotStudio drives them.
struct DisplaySetup: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// The user's name for it; nil = named from its displays ("Built-in + LG HDR 4K").
    var name: String?
    /// The display keys in this setup, sorted — the setup's identity. A setup matches when
    /// exactly this set is connected (DisplaySetups.match).
    var displays: [String]
    /// The displays' names when last seen (key → name), for menus while unplugged.
    var names: [String: String] = [:]
    /// One setup for every display, or each display its own.
    var mode: Mode = .same
    /// Per-display overrides (custom mode only; ignored in .same). Keyed by display key.
    var custom: [String: DisplayOverrides] = [:]
    /// Span groups (#5). A display in a group is neither default nor custom while spanned.
    var spans: [SpanGroup] = []
    /// Last time this exact set was connected (seconds since 1970), for capping old setups.
    var seen: Double?

    enum Mode: String, Codable, CaseIterable {
        /// Same on every display (the default).
        case same
        /// Customise each display.
        case custom
    }

    /// The span group a display belongs to, if any.
    func span(containing key: String) -> SpanGroup? {
        spans.first { $0.members.contains { $0.key == key } }
    }

    /// A display's state in this setup.
    func state(of key: String) -> DisplayState {
        if let g = span(containing: key) { return .spanned(g.id) }
        if mode == .custom, let o = custom[key], !o.isEmpty { return .custom }
        return .default
    }
}

enum DisplayState: Equatable {
    case `default`
    case custom
    case spanned(UUID)
}

/// One display's own settings. Every field nil = "Same as default"; only settings that change
/// that display's output (owner rule: show only real settings).
struct DisplayOverrides: Codable, Equatable {
    /// Screensaver style on this display (replaces the old Library.displayStyles pin).
    var screensaverStyle: UUID?
    /// Live wallpaper style on this display (replaces WallpaperSettings.displayStyles).
    var wallpaperStyle: UUID?
    /// Live wallpaper on this display at all (off on a projector or a TV).
    var wallpaperOn: Bool?
    /// Frame rate limit (frames a second; 0 = the display's own rate).
    var frameRateLimit: Double?
    /// Music: off / compact / full screen on this display.
    var music: MusicSpec.Display?
    /// Wallpaper render quality (WallpaperSettings quality raw value: full / balanced / efficient).
    var quality: String?
    /// Use this display's wallpaper as its lock & login screen picture.
    var lockPicture: Bool?

    var isEmpty: Bool { self == DisplayOverrides() }
}

/// One picture across several displays (#5). Geometry is physical (millimetres on the desk),
/// not pixels: two 27" monitors, one 4K and one 1080p, show the picture at the same size.
struct SpanGroup: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// The displays in the group, with their hand-tuned placement.
    var members: [SpanMember]
    /// The style spanned across the group; nil = what the setup plays by default.
    var style: UUID?
    /// The gap the frames hide between neighbouring panels, in mm: the picture continues behind
    /// the bezels instead of jumping at the seam.
    var bezelMM: Double = 0
    /// How the style fills the combined canvas when its aspect differs.
    var fill: Fill = .fill
    /// Also span the screensaver (each saver instance draws its display's slice); otherwise the
    /// screensaver plays per display.
    var screensaver: Bool = true
    /// The member that carries music's foreground (Full Screen's artwork and type, Compact's card
    /// in the centre) and where Full Screen's backdrop is strongest (it fades across the others).
    /// nil = macOS's main display if it's in the group, else the largest member
    /// (SpanGeometry.musicKey). Added for #5's music decisions; optional, so older files decode.
    var musicDisplay: String?

    enum Fill: String, Codable, CaseIterable {
        /// Cover the whole canvas (crop the overflow).
        case fill
        /// Fit inside it (letterbox in the style's field).
        case fit
        /// Stretch to it.
        case stretch
    }
}

/// A display's place in a span group, on the desk, in millimetres.
struct SpanMember: Codable, Equatable {
    /// DisplayIdentity.key.
    var key: String
    /// Its name when added, for the UI while unplugged.
    var name: String?
    /// Top-left corner of the panel's active area on the desk canvas (mm; y grows downward).
    /// nil = derived from the macOS arrangement and the panel's physical size (SpanGeometry).
    var originMM: CGPoint?
    /// The panel's active area (mm). nil = from EDID (CGDisplayScreenSize), or an estimate when
    /// that's missing or wrong — the user can correct it.
    var sizeMM: CGSize?
    /// Rotation as macOS reports it (0, 90, 180, 270).
    var rotation: Int = 0
}

extension Library {
    /// The setup for exactly this set of connected display keys, if one was saved.
    func displaySetup(for connected: [String]) -> DisplaySetup? {
        let set = connected.sorted()
        return (displaySetups ?? []).first { $0.displays == set }
    }
}
