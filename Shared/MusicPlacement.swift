//  MusicPlacement.swift — where music shows across a desk's displays, and what each display does
//  while it plays (owner: "show on one and have the gradient fill to the rest, or the image span
//  to the rest, or have one display turn off").
//
//  Stored per desk (DisplaySetup.music, library.json; older builds ignore it). nil — or
//  {"where": "all"} — is exactly the behaviour before it existed: music on every display, each
//  with its own Off / Compact / Full Screen where its own settings apply (Library.musicSpec), a
//  span's foreground on one member (SpanGeometry.presentation).
//
//  {"where": "<display key>" | "main", "others": …} puts music's foreground on ONE display
//  ("main" = macOS's main display, else the largest — SpanGeometry.musicKey) and says what the
//  other displays do while music plays:
//    keepPlaying  their own screensaver / wallpaper, no music;
//    backdrop     music's backdrop (living art / gradient) continues onto them as one picture
//                 spanning from the music display (an implicit span over the connected displays);
//    artwork      the album art spans across them (fill, blurred: the renderer's choice);
//    off          black.
//
//  Precedence (one rule): the placement decides WHICH display shows music's foreground and what the
//  others show; the foreground's mode (Compact / Full Screen / Off) is the music display's spec —
//  the shared music settings, or that display's own override where its own settings apply. A
//  music display whose spec is Off means no music anywhere (the others keep playing). Another
//  display whose own music override (in effect) is Off is left alone too (keepPlaying): Off means
//  "music never touches this display". Compact / Full Screen overrides on the others don't add a
//  second foreground.
//
//  Library.musicRole is the one resolution (app, saver, dotstudio-mcp). Pure: the displays are
//  passed in (SpanDisplay.current() in the app and the saver; a test's).

import CoreGraphics
import Foundation

struct MusicPlacement: Equatable {
    enum Target: Equatable {
        /// Every display (the default).
        case all
        /// One display: its key; nil = automatic (macOS's main display, else the largest).
        case one(String?)
    }

    enum Others: String, Codable, CaseIterable {
        case keepPlaying, backdrop, artwork, off
    }

    var target: Target = .all
    /// What the other displays do while music plays (only with `.one`).
    var others: Others = .keepPlaying

    init(target: Target = .all, others: Others = .keepPlaying) {
        self.target = target
        self.others = others
    }

    /// Today's behaviour (not written).
    var isDefault: Bool { target == .all }
}

extension MusicPlacement: Codable {
    private enum Keys: String, CodingKey { case `where`, others }

    /// Lenient: a missing or unreadable "where" = all; an unknown "others" = keepPlaying.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let w = (try? c.decodeIfPresent(String.self, forKey: .where)) ?? nil
        switch w {
        case nil, ""?, "all"?: target = .all
        case "main"?: target = .one(nil)
        case let k?: target = .one(k)
        }
        others = (try? c.decodeIfPresent(String.self, forKey: .others)).flatMap { $0.flatMap(Others.init(rawValue:)) } ?? .keepPlaying
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch target {
        case .all:
            try c.encode("all", forKey: .where)
        case .one(let k):
            try c.encode(k ?? "main", forKey: .where)
            try c.encode(others.rawValue, forKey: .others)
        }
    }
}

/// One display's part in the music backdrop / artwork spanning from the music display.
struct MusicSpan: Equatable {
    /// The display showing music's foreground.
    var musicKey: String
    /// The connected displays solved as one picture (SpanGeometry.solve on an implicit group).
    var layout: SpanLayout
    /// This display's part of it.
    var slice: SpanSlice
}

/// What one display does with music (while music plays; with nothing playing every display just
/// plays its screensaver / wallpaper).
enum MusicRole: Equatable {
    /// Music's foreground with this spec (its displayMode may be .off: no music here). `span`:
    /// the backdrop continues onto the other displays (others = backdrop / artwork) — draw this
    /// display's backdrop as `span.slice` of that picture (only others = backdrop continue the
    /// music display's own backdrop; with artwork they span the album art among themselves).
    /// With music on every display (Library.musicDisplayKey nil) a real span group's
    /// presentation still applies (SpanHosting.presentation). With music placed on ONE display
    /// (musicDisplayKey set) this is that display's alone (#9): no span group it shares with
    /// others moves its foreground or cuts its backdrop into a slice — music shows on the other
    /// displays only as their own roles say (keepPlaying: not at all).
    case foreground(MusicSpec, span: MusicSpan?)
    /// No foreground; music's backdrop continues here as this part of one picture.
    case backdrop(MusicSpan)
    /// No foreground; the album art spans across the other displays, this part of it.
    case artwork(MusicSpan)
    /// No music here: the display keeps playing what it plays.
    case keepPlaying
    /// Black while music plays.
    case off
}

extension Library {
    /// The music placement of the desk for `connected` (the default — every display — when it
    /// has none or there's no setup).
    func musicPlacement(connected: [String]) -> MusicPlacement {
        displaySetup(for: connected)?.music ?? MusicPlacement()
    }

    /// The display music's foreground sits on, when the desk places music on one display (nil =
    /// every display, or fewer than two drawable displays). A named display that isn't connected
    /// falls back to the automatic pick (macOS's main display, else the largest).
    func musicDisplayKey(displays: [SpanDisplay]) -> String? {
        let connected = displays.map(\.key)
        guard let setup = displaySetup(for: connected), let p = setup.music, case .one(let want) = p.target else { return nil }
        let drawn = displays.filter { $0.mirrorOf == nil }
        guard drawn.count >= 2 else { return nil }
        if let want, drawn.contains(where: { $0.key == want }) { return want }
        if let k = musicLayout(setup, displays: displays, musicKey: nil)?.musicKey { return k }
        return drawn.first(where: \.isMain)?.key ?? drawn.first?.key
    }

    /// The connected displays as one picture for music's backdrop / artwork: an implicit span
    /// group over every drawable display, placed like the desk's largest span group (playing,
    /// else kept) where it has those displays — its hand-tuned origins, sizes and bezel — and
    /// from the macOS arrangement elsewhere. Fill = cover. nil with fewer than two displays.
    func musicLayout(_ setup: DisplaySetup, displays: [SpanDisplay], musicKey: String?) -> SpanLayout? {
        let groups = setup.spans + (setup.spansOff ?? [])
        let model = groups.max { $0.members.count < $1.members.count }
        var members: [SpanMember] = []
        for d in displays where d.mirrorOf == nil && !members.contains(where: { $0.key == d.key }) {
            members.append(model?.members.first { $0.key == d.key } ?? SpanMember(key: d.key, name: d.name))
        }
        let g = SpanGroup(members: members, bezelMM: model?.bezelMM ?? 0, fill: .fill, musicDisplay: musicKey)
        return SpanGeometry.solve(g, displays: displays, minimumMembers: 2)
    }

    /// What `display` does with music on `surface`, with `displays` connected (see the header):
    ///   • the desk places music on every display (the default), or there's one display, or no
    ///     setup: `.foreground(musicSpec(display…), span: nil)` — exactly as before;
    ///   • on one display: that display `.foreground(its spec, span: the music picture when the
    ///     others show the backdrop or the artwork)`; the others `.backdrop` / `.artwork` (their
    ///     slice of that picture) / `.keepPlaying` / `.off` as the placement says — `.keepPlaying`
    ///     when the music display's spec is Off, or when their own music override is Off.
    func musicRole(display: String?, displays: [SpanDisplay], surface: DisplaySurface = .screensaver) -> MusicRole {
        let connected = displays.map(\.key)
        let own = musicSpec(display: display, connected: connected, surface: surface)
        guard let display, let key = musicDisplayKey(displays: displays), let setup = displaySetup(for: connected),
              let p = setup.music else { return .foreground(own, span: nil) }
        let keySpec = musicSpec(display: key, connected: connected, surface: surface)
        let spans = p.others == .backdrop || p.others == .artwork
        func span(_ k: String) -> MusicSpan? {
            guard let layout = musicLayout(setup, displays: displays, musicKey: key), let slice = layout.slice(for: k) else { return nil }
            return MusicSpan(musicKey: key, layout: layout, slice: slice)
        }
        if display == key { return .foreground(keySpec, span: spans ? span(key) : nil) }
        guard keySpec.displayMode != .off,
              effectiveOverrides(display, in: setup, surface: surface).music != .off else { return .keepPlaying }
        switch p.others {
        case .keepPlaying: return .keepPlaying
        case .off: return .off
        case .backdrop: return span(display).map(MusicRole.backdrop) ?? .keepPlaying
        case .artwork: return span(display).map(MusicRole.artwork) ?? .keepPlaying
        }
    }
}

/// What one display's host does with music (the screensaver's view and the live wallpaper's
/// display — one rule, so both surfaces agree): what the overlay and the renderer's backdrop show,
/// and how the renderer draws that backdrop.
struct MusicHostPlan: Equatable {
    var presentation: MusicPresentation
    /// MetalRenderer.musicSpan: this display's part of music's backdrop picture (placement).
    var musicSpan: SpanSlice?
    /// MetalRenderer.musicUnspanned: the backdrop is this display's own picture although it is in
    /// a span group (music placed on this one display, #9).
    var unspanned = false
}

extension MusicRole {
    /// The host's plan for this role.
    /// - own: MusicPresentation.resolve for this display (its spec, the style it plays).
    /// - shown: the music display's own presentation (whether music shows now, its layout).
    /// - placed: the desk places music on one display (Library.musicDisplayKey != nil).
    /// - others: what the placement's other displays do.
    /// - legacyScene: this display plays a legacy Now Playing style (its own background).
    /// - inSpan: a span group's presentation for this display (SpanHosting / SpanGeometry
    ///   .presentation: the foreground on one member) — applied only with music on every display.
    func hostPlan(own: MusicPresentation, shown: MusicPresentation, placed: Bool, others: MusicPlacement.Others,
                  legacyScene: Bool, inSpan: (MusicPresentation) -> MusicPresentation) -> MusicHostPlan {
        let showing = shown.overlay != .hidden
        switch self {
        case .foreground(_, let span) where placed:
            // The desk's music display: its foreground here, whatever span group it is in; its
            // backdrop continues onto the others only when they show the backdrop — otherwise
            // (they keep playing, go black, or span the album art) it is its own picture.
            if let span, others == .backdrop { return MusicHostPlan(presentation: own, musicSpan: span.slice) }
            return MusicHostPlan(presentation: own, unspanned: true)
        case .foreground:
            // Music on every display: on a span the backdrop spans and the foreground sits on one
            // member (Full Screen's on the span's music display, Compact's where it falls).
            return MusicHostPlan(presentation: inSpan(own))
        case .keepPlaying:
            return MusicHostPlan(presentation: legacyScene ? own : .none)
        case .off:
            return MusicHostPlan(presentation: MusicPresentation(overlay: .hidden, backdrop: showing ? .black : .none))
        case .backdrop(let ms):
            var layout = MusicLayoutKind.album
            if case .albumArt(let l) = shown.backdrop { layout = l }
            return MusicHostPlan(presentation: MusicPresentation(overlay: .hidden, backdrop: showing ? .albumArt(layout) : .none),
                                 musicSpan: ms.slice)
        case .artwork(let ms):
            var sl = ms.slice
            sl.music = nil                                 // the picture at full strength everywhere
            return MusicHostPlan(presentation: MusicPresentation(overlay: .hidden, backdrop: showing ? .artwork : .none),
                                 musicSpan: sl)
        }
    }
}
