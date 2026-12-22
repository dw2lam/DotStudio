//  SpanGroup.swift — one picture across several displays (#5), and each display's place in it.
//  The geometry is SpanGeometry.swift's; see DisplaySetup.swift for how a setup uses it.

import CoreGraphics
import Foundation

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
    /// The surfaces the group spans: both (the default), the screensaver only, or the live
    /// wallpaper only. A member's own settings apply to the surface the group doesn't cover.
    /// Written as `covers`, and as 1.7.1's `screensaver` Bool (covers != .wallpaper) — 1.7.1
    /// can't span the screensaver alone: it spans both there.
    var covers: Covers = .both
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

    enum Covers: String, Codable, CaseIterable {
        case both
        case screensaver
        case wallpaper
    }

    init(id: UUID = UUID(), members: [SpanMember], style: UUID? = nil, bezelMM: Double = 0, fill: Fill = .fill,
         covers: Covers = .both, musicDisplay: String? = nil) {
        self.id = id
        self.members = members
        self.style = style
        self.bezelMM = bezelMM
        self.fill = fill
        self.covers = covers
        self.musicDisplay = musicDisplay
    }

    /// The group spans this surface.
    func covers(_ surface: DisplaySurface) -> Bool {
        covers == .both || covers.rawValue == surface.rawValue
    }

    /// 1.7.1's switch, "also span the screensaver": covers != .wallpaper. Setting true from
    /// wallpaper-only spans both; false spans the wallpaper only. The saver's check
    /// (`group.screensaver`) keeps meaning "this group draws the screensaver".
    var screensaver: Bool {
        get { covers != .wallpaper }
        set {
            if newValue { if covers == .wallpaper { covers = .both } } else { covers = .wallpaper }
        }
    }

    private enum CodingKeys: String, CodingKey { case id, members, style, bezelMM, fill, covers, screensaver, musicDisplay }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(members, forKey: .members)
        try c.encodeIfPresent(style, forKey: .style)
        try c.encode(bezelMM, forKey: .bezelMM)
        try c.encode(fill, forKey: .fill)
        try c.encode(covers, forKey: .covers)
        try c.encode(screensaver, forKey: .screensaver)
        try c.encodeIfPresent(musicDisplay, forKey: .musicDisplay)
    }
}

/// A display's place in a span group, on the desk, in millimetres.
struct SpanMember: Codable, Equatable {
    /// DisplayIdentity.key.
    var key: String
    /// Its name when added, for the UI while unplugged (and to find it again under a new key).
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

// Lenient decoding (in extensions, so the memberwise initialisers stay): a missing field is its
// default, so a group written by hand or by another build never drops out of the setup.
extension SpanGroup {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        members = try c.decode([SpanMember].self, forKey: .members)
        style = (try? c.decodeIfPresent(UUID.self, forKey: .style)) ?? nil
        bezelMM = (try? c.decode(Double.self, forKey: .bezelMM)) ?? 0
        fill = (try? c.decode(String.self, forKey: .fill)).flatMap(Fill.init(rawValue:)) ?? .fill
        if let v = (try? c.decode(String.self, forKey: .covers)).flatMap(Covers.init(rawValue:)) {
            covers = v
        } else {
            covers = (try? c.decode(Bool.self, forKey: .screensaver)) == false ? .wallpaper : .both
        }
        musicDisplay = (try? c.decodeIfPresent(String.self, forKey: .musicDisplay)) ?? nil
    }
}

extension SpanMember {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        originMM = (try? c.decodeIfPresent(CGPoint.self, forKey: .originMM)) ?? nil
        sizeMM = (try? c.decodeIfPresent(CGSize.self, forKey: .sizeMM)) ?? nil
        rotation = (try? c.decode(Int.self, forKey: .rotation)) ?? 0
    }
}
