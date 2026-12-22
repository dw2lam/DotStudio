//  Preset.swift — the document model shared by the app and the saver.

import Foundation
import simd

struct RGBA: Codable, Equatable, Hashable {
    var r: Double, g: Double, b: Double, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    var simd: simd_float4 { simd_float4(Float(r), Float(g), Float(b), Float(a)) }

    static let black = RGBA(0, 0, 0)
    static let white = RGBA(1, 1, 1)
    static let crtGreen = RGBA(0.18, 1.0, 0.36)
    static let amber = RGBA(1.0, 0.72, 0.20)
    static let ink = RGBA(0.07, 0.08, 0.10)
    static let paper = RGBA(0.93, 0.92, 0.88)
    static let navy = RGBA(0.05, 0.07, 0.16)
    static let cyan = RGBA(0.2, 0.9, 1.0)
}

enum SourceKind: String, Codable, CaseIterable {
    case gradient, image, video
    /// A slowly panning, cross-fading photo slideshow: the built-in curated set, or the
    /// user's own photos when `SourceSpec.mediaFilenames` is non-empty.
    case collection

    /// Unknown kinds (a library written by a newer build) decode as a gradient instead
    /// of failing the whole library.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SourceKind(rawValue: raw) ?? .gradient
    }
}

struct SourceSpec: Codable, Equatable, Hashable {
    var kind: SourceKind = .gradient
    var mediaFilename: String?            // file inside the shared media/ folder
    var colorA: RGBA = .navy              // gradient start
    var colorB: RGBA = .cyan              // gradient end
    var gradientAngle: Double = 1.1
    var gradientDrift: Double = 1.0
    var fillMode: Int = 1                 // 0 fit, 1 cover, 2 stretch

    // Collection (slideshow) settings. Optional so older libraries still decode.
    /// The user's own slideshow photos (files in media/); nil or empty = the built-in set.
    var mediaFilenames: [String]?
    /// Seconds each photo holds before cross-fading to the next; nil = default.
    var slideSeconds: Double?
    /// Ken Burns pan/zoom strength, 0 (still) – 1; nil = default.
    var motion: Double?

    static let defaultSlideSeconds = 24.0
    static let defaultMotion = 1.0
    var slideInterval: Double { max(slideSeconds ?? SourceSpec.defaultSlideSeconds, 4) }
    var motionAmount: Double { min(max(motion ?? SourceSpec.defaultMotion, 0), 1) }
    var usesBuiltInPhotos: Bool { kind == .collection && (mediaFilenames ?? []).isEmpty }

    /// The built-in photo slideshow: the default canvas for Looks.
    static var builtInPhotos: SourceSpec {
        var s = SourceSpec(); s.kind = .collection; return s
    }
}

struct EffectInstance: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var kind: EffectKind
    var enabled: Bool = true
    var params: [String: Double] = [:]
    var colorA: RGBA?                     // overrides palette default when set
    var colorB: RGBA?

    // Bounce (Retro pack): the logo that bounces (BounceLogo in Scenes/Bounce.swift); Penguin
    // (Penguin pack): its custom character (.image; nil = the penguin). All nil (and never
    // written) for every other effect, and for Bounce's built-in DotStudio mark.
    // Optional and add-only, so older libraries decode and save back unchanged.
    /// Which logo: nil = the built-in mark.
    var logoKind: BounceLogoKind?
    /// The Text logo's word (kept while another kind is picked, so switching back restores it).
    var logoText: String?
    /// The Image logo: a file in the shared media/ folder (SharedStore.importMedia).
    var logoFile: String?

    // Custom Scene (EffectKind.custom): which installed scene package draws it (CustomScenes.swift).
    // nil (and never written) for every other effect. Optional and add-only, like logoFile; its
    // params live in `params` under the package manifest's keys, its colours in colorA / colorB.
    /// The package: <store>/scenes/<id>/.
    var custom: CustomSceneRef?
    /// Custom Scene inputs (docs/signals-design.md §4): the package manifest's input key → the
    /// signal that drives it (Shared/Signals/SceneInputs.swift). nil / a missing key = not
    /// connected: the scene reads the input's default. Optional and add-only like `custom`.
    var inputs: [String: InputBinding]?

    init(_ kind: EffectKind) {
        self.kind = kind
        self.params = kind.defaultParams
        self.colorA = kind.defaultColorA
        self.colorB = kind.defaultColorB
    }
}

/// A Custom Scene's package: the folder name of an installed scene package, `<store>/scenes/<id>/`
/// (`[a-z0-9-]{1,48}-<8 hex>`; CustomScenes.isValidID). Anything else renders the calm stand-in.
struct CustomSceneRef: Codable, Hashable {
    var id: String
}

extension EffectInstance {
    private enum CodingKeys: String, CodingKey {
        case id, kind, enabled, params, colorA, colorB, logoKind, logoText, logoFile, custom, inputs
    }

    /// As the synthesized decoder did (an unknown kind or a malformed field still throws: the
    /// preset keeps the effect verbatim as an UnknownEffect), except `inputs`, which is tolerant:
    /// a binding map this build can't read is dropped, never the whole effect.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(EffectKind.self, forKey: .kind)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        params = try c.decode([String: Double].self, forKey: .params)
        colorA = try c.decodeIfPresent(RGBA.self, forKey: .colorA)
        colorB = try c.decodeIfPresent(RGBA.self, forKey: .colorB)
        logoKind = try c.decodeIfPresent(BounceLogoKind.self, forKey: .logoKind)
        logoText = try c.decodeIfPresent(String.self, forKey: .logoText)
        logoFile = try c.decodeIfPresent(String.self, forKey: .logoFile)
        custom = try c.decodeIfPresent(CustomSceneRef.self, forKey: .custom)
        inputs = InputBinding.decodeMap(c, .inputs)
    }
}

/// A named effect style. The source it renders is global (see Library.source).
struct Preset: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var effects: [EffectInstance] = []
    /// The style's own frame rate — never above Power Saving's limit for the power source.
    var fps: Int = 30
    /// Frame rate Auto: play at Power Saving's limit — or the scene's natural rate when it is a
    /// slow drift that needs fewer frames (`naturalFPS`, Shared/RenderScale.swift) — (`fps` is then
    /// only what an older build reads). See `playFPS(limit:)`.
    var fpsAuto = false

    /// The rate this style plays at under `limit`: for Auto the limit (or the scene's natural rate
    /// under it), else its own, capped.
    func playFPS(limit: Int) -> Int { Swift.min(ownFPS > 0 ? ownFPS : limit, limit) }
    /// For WallpaperBudget / the saver: the style's own rate — for Auto its natural rate, 0 when it
    /// has none (= the limit).
    var ownFPS: Int { fpsAuto ? (naturalFPS ?? 0) : fps }

    /// Legacy per-style source — only decoded so old libraries can migrate.
    var source: SourceSpec?

    /// Effects of a kind this build doesn't know (a library or share file written by a newer
    /// DotStudio), kept verbatim with their place in the stack: never drawn or shown, but
    /// written back on save, so opening a newer library here doesn't destroy them.
    var unknownEffects: [UnknownEffect] = []
}

/// An effect this build can't decode, as it was in the file (see Preset.unknownEffects).
struct UnknownEffect: Equatable, Hashable {
    /// Its position in the stored `effects` array.
    var index: Int
    var json: JSONValue
}

extension Preset {
    /// Scene = the first enabled effect generates its own image (no source needed).
    var isScene: Bool { effects.first(where: { $0.enabled })?.kind.isScene ?? false }
}

/// Sun-driven day/night preset scheduling.
struct ScheduleSpec: Codable, Equatable {
    var enabled: Bool = false
    var dayPresetID: UUID?
    var nightPresetID: UUID?
}

/// Automatic preset rotation for the screensaver.
struct RotationSpec: Codable, Equatable {
    var enabled: Bool = false
    var intervalMinutes: Double = 5
    var shuffle: Bool = false
    var transitionSeconds: Double = 1.5
    /// Restrict rotation to these presets; nil = rotate through all.
    var presetIDs: [UUID]?
}

/// The whole on-disk library: one shared source + the saved styles.
struct Library: Codable, Equatable {
    var presets: [Preset] = []
    var source: SourceSpec = SourceSpec()
    var activeID: UUID?
    var version: Int = 4          // 3 = slideshow source era, 4 = seenBuiltIns (see AppModel.migrate)
    /// The location every reader uses (the sky and sun, the Universe marker, the live weather,
    /// Signals' {lat}/{lon}, previews): the IP lookup's answer, or the user's own place
    /// (`manualPlace`) while `locationMode` is "manual" — the app keeps these two in step.
    var locationLat: Double?
    var locationLon: Double?
    /// "manual" = the user set the place (Settings ▸ Weather ▸ Location; no IP lookup);
    /// nil / "auto" / anything else = from the internet connection. Additive: an older build
    /// keeps these three in unknownFields (and may refresh locationLat/Lon by IP meanwhile —
    /// AppModel.migrate puts the manual place back).
    var locationMode: String?
    var manualPlace: NamedPlace?
    /// The last IP lookup's answer, with its city name (shown in Settings while automatic).
    var autoPlace: NamedPlace?
    /// Saver render resolution as a fraction of native (1 = full Retina). Optional so
    /// older builds still decode the library; nil means full quality.
    var renderScale: Double?
    /// One frame rate for everything — the screensaver and the live wallpaper — instead of each
    /// style's own (Settings › Power Saving). nil = each style's own rate (and the wallpaper's
    /// Balanced / Smooth). Battery, Low Power Mode and Slow Down still cap it lower.
    var frameRate: Int?
    /// Automatic preset rotation; nil = show the active preset only.
    var rotation: RotationSpec?
    /// Day/night scheduling; when enabled it overrides rotation.
    var schedule: ScheduleSpec?
    /// Music card / take-over settings (Shared/Music/MusicSpec.swift); nil = defaults.
    var music: MusicSpec?
    /// Names of built-in presets this library has already been offered, so new built-ins
    /// (e.g. Now Playing, Tidewater) are added to existing libraries exactly once (migration v4).
    var seenBuiltIns: [String]?
    /// "Match Screensaver" sync: the saver (and a wallpaper that follows it) animate on the
    /// shared wall-clock time base (MetalRenderer.TimeBase.wallClock), so the screensaver
    /// starts on exactly the frame the desktop was showing. nil/false = per-instance time.
    var syncTimeBase: Bool?
    /// A style of its own on some displays (Shared/DisplayPins.swift), keyed by display UUID;
    /// nil/missing = every display plays the lineup (activeID / rotation / schedule). Additive:
    /// a build without it ignores the field.
    var displayStyles: [String: DisplayPin]?
    /// How DotStudio drives each set of displays it has seen (Shared/DisplaySetup.swift, issues
    /// #7 and #5): same on every display or each its own, per-display overrides, span groups.
    /// nil/missing = none yet (every display the default). Additive.
    var displaySetups: [DisplaySetup]?
    /// Every display DotStudio has seen, with its last-seen name and its own settings
    /// (Shared/DisplaySetup.swift: KnownDisplay) — they belong to the display, not to a desk.
    /// nil/missing = none yet (an older library's per-setup overrides are moved here when it's
    /// read). Additive.
    var knownDisplays: [KnownDisplay]?
    /// What happens when a display connects, and the displays waiting for that answer
    /// (Shared/DisplaySetup.swift, issue #7). nil/missing = the defaults (Ask). Additive.
    var displayPrefs: DisplayPrefs?
    /// Live values DotStudio watches (Shared/Signals/Signal.swift): definitions only — their
    /// values live in signal-values.json, never here. nil/missing = none. Additive.
    var signals: [Signal]?
    /// When rules (Shared/Signals/PlayRule.swift): an overlay on the lineup — display pin > active
    /// rule > night > rotation (Playback). nil/missing = none. Additive.
    var rules: [PlayRule]?

    /// Top-level fields this build doesn't know (a library written by a newer DotStudio), kept
    /// verbatim and written back on save, so a newer build's settings survive a round trip here.
    var unknownFields: [String: JSONValue] = [:]

    /// Styles made only of effects this build doesn't know (Preset.isUnknownToThisBuild), with
    /// their place in the stored list: left out of `presets` (nothing here can draw them), but
    /// written back on save.
    var unknownPresets: [UnknownPreset] = []
}

/// A style this build can't draw, kept for the newer DotStudio that wrote it (Library.unknownPresets).
struct UnknownPreset: Equatable {
    /// Its position in the stored `presets` array.
    var index: Int
    var preset: Preset
}

/// Forward compatibility: an effect whose kind this build doesn't know is skipped, not fatal
/// (a newer DotStudio adds kinds; an unknown one used to make the whole library undecodable).
/// Every other field decodes exactly as the synthesized Codable did.
extension Preset {
    private enum CodingKeys: String, CodingKey { case id, name, effects, fps, fpsAuto, source }
    private enum KindKey: String, CodingKey { case kind }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        var items = try c.nestedUnkeyedContainer(forKey: .effects)
        var index = 0
        while !items.isAtEnd {
            let item = try items.superDecoder()
            let kind = try item.container(keyedBy: KindKey.self).decode(String.self, forKey: .kind)
            if EffectKind(rawValue: kind) != nil {
                effects.append(try EffectInstance(from: item))
            } else {
                unknownEffects.append(UnknownEffect(index: index, json: try JSONValue(from: item)))
            }
            index += 1
        }
        fps = try c.decode(Int.self, forKey: .fps)
        fpsAuto = (try? c.decodeIfPresent(Bool.self, forKey: .fpsAuto)) ?? false
        source = try c.decodeIfPresent(SourceSpec.self, forKey: .source)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        var list = c.nestedUnkeyedContainer(forKey: .effects)
        var known = effects[...]
        var unknown = unknownEffects[...]
        var index = 0
        // Each unknown effect back at its stored position (or at the end, if the stack shrank).
        while !known.isEmpty || !unknown.isEmpty {
            if let u = unknown.first, u.index <= index || known.isEmpty {
                try list.encode(u.json); unknown = unknown.dropFirst()
            } else {
                try list.encode(known.first!); known = known.dropFirst()
            }
            index += 1
        }
        try c.encode(fps, forKey: .fps)
        if fpsAuto { try c.encode(true, forKey: .fpsAuto) }
        try c.encodeIfPresent(source, forKey: .source)
    }

    /// Every stored effect was of an unknown kind: nothing this build could draw.
    var isUnknownToThisBuild: Bool { effects.isEmpty && !unknownEffects.isEmpty }
}

/// Library: as the synthesized Codable, except `presets` (see unknownPresets).
extension Library {
    private enum CodingKeys: String, CodingKey {
        case presets, source, activeID, version, locationLat, locationLon, renderScale, frameRate, rotation,
             schedule, music, seenBuiltIns, syncTimeBase, displayStyles, displaySetups, knownDisplays, displayPrefs, signals, rules,
             locationMode, manualPlace, autoPlace
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let all = try decoder.container(keyedBy: JSONValue.AnyKey.self)
        for k in all.allKeys where CodingKeys(stringValue: k.stringValue) == nil {
            unknownFields[k.stringValue] = try all.decode(JSONValue.self, forKey: k)
        }
        let stored = try c.decode([Preset].self, forKey: .presets)
        for (i, p) in stored.enumerated() {
            if p.isUnknownToThisBuild { unknownPresets.append(UnknownPreset(index: i, preset: p)) }
            else { presets.append(p) }
        }
        source = try c.decode(SourceSpec.self, forKey: .source)
        activeID = try c.decodeIfPresent(UUID.self, forKey: .activeID)
        version = try c.decode(Int.self, forKey: .version)
        locationLat = try c.decodeIfPresent(Double.self, forKey: .locationLat)
        locationLon = try c.decodeIfPresent(Double.self, forKey: .locationLon)
        // Tolerant: a malformed place never costs the user the library (it's just dropped).
        locationMode = (try? c.decodeIfPresent(String.self, forKey: .locationMode)) ?? nil
        manualPlace = ((try? c.decodeIfPresent(NamedPlace.self, forKey: .manualPlace)) ?? nil).flatMap { $0.isValid ? $0 : nil }
        autoPlace = ((try? c.decodeIfPresent(NamedPlace.self, forKey: .autoPlace)) ?? nil).flatMap { $0.isValid ? $0 : nil }
        renderScale = try c.decodeIfPresent(Double.self, forKey: .renderScale)
        frameRate = (try? c.decodeIfPresent(Int.self, forKey: .frameRate)) ?? nil
        rotation = try c.decodeIfPresent(RotationSpec.self, forKey: .rotation)
        schedule = try c.decodeIfPresent(ScheduleSpec.self, forKey: .schedule)
        music = try c.decodeIfPresent(MusicSpec.self, forKey: .music)
        seenBuiltIns = try c.decodeIfPresent([String].self, forKey: .seenBuiltIns)
        syncTimeBase = try c.decodeIfPresent(Bool.self, forKey: .syncTimeBase)
        // Tolerant: a malformed map never costs the user the whole library.
        displayStyles = (try? c.decodeIfPresent([String: DisplayPin].self, forKey: .displayStyles)) ?? nil
        displaySetups = (try? c.decodeIfPresent([DisplaySetup].self, forKey: .displaySetups)) ?? nil
        knownDisplays = (try? c.decodeIfPresent([KnownDisplay].self, forKey: .knownDisplays)) ?? nil
        displayPrefs = (try? c.decodeIfPresent(DisplayPrefs.self, forKey: .displayPrefs)) ?? nil
        // An older library kept display overrides per setup: they move to the displays now, so
        // the app, the saver and dotstudio-mcp all read one model (written back on the next save).
        adoptSetupOverrides()
        // Signals and rules: tolerant like the pins — and one this build can't read (a newer
        // build's op or kind) keeps the whole list verbatim for that build instead of dropping it.
        if c.contains(.signals) {
            if let v = try? c.decodeIfPresent([Signal].self, forKey: .signals) { signals = v }
            else if let raw = try? c.decode(JSONValue.self, forKey: .signals) { unknownFields["signals"] = raw }
        }
        if c.contains(.rules) {
            if let v = try? c.decodeIfPresent([PlayRule].self, forKey: .rules) { rules = v }
            else if let raw = try? c.decode(JSONValue.self, forKey: .rules) { unknownFields["rules"] = raw }
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var stored = presets
        for u in unknownPresets { stored.insert(u.preset, at: min(u.index, stored.count)) }
        try c.encode(stored, forKey: .presets)
        try c.encode(source, forKey: .source)
        try c.encodeIfPresent(activeID, forKey: .activeID)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(locationLat, forKey: .locationLat)
        try c.encodeIfPresent(locationLon, forKey: .locationLon)
        try c.encodeIfPresent(locationMode, forKey: .locationMode)
        try c.encodeIfPresent(manualPlace, forKey: .manualPlace)
        try c.encodeIfPresent(autoPlace, forKey: .autoPlace)
        try c.encodeIfPresent(renderScale, forKey: .renderScale)
        try c.encodeIfPresent(frameRate, forKey: .frameRate)
        try c.encodeIfPresent(rotation, forKey: .rotation)
        try c.encodeIfPresent(schedule, forKey: .schedule)
        try c.encodeIfPresent(music, forKey: .music)
        try c.encodeIfPresent(seenBuiltIns, forKey: .seenBuiltIns)
        try c.encodeIfPresent(syncTimeBase, forKey: .syncTimeBase)
        if let pins = displayStyles, !pins.isEmpty { try c.encode(pins, forKey: .displayStyles) }
        if let setups = displaySetups, !setups.isEmpty { try c.encode(setups, forKey: .displaySetups) }
        if let known = knownDisplays, !known.isEmpty { try c.encode(known, forKey: .knownDisplays) }
        if let prefs = displayPrefs, prefs != DisplayPrefs() { try c.encode(prefs, forKey: .displayPrefs) }
        if let s = signals, !s.isEmpty { try c.encode(s, forKey: .signals) }
        if let r = rules, !r.isEmpty { try c.encode(r, forKey: .rules) }
        if !unknownFields.isEmpty {
            var extra = encoder.container(keyedBy: JSONValue.AnyKey.self)
            for (k, v) in unknownFields {
                // A list this build couldn't read is kept only until this build writes its own.
                if (k == "signals" && !(signals ?? []).isEmpty) || (k == "rules" && !(rules ?? []).isEmpty) { continue }
                try extra.encode(v, forKey: JSONValue.AnyKey(k))
            }
        }
    }

    /// The effects and styles this build skipped (a library written by a newer DotStudio).
    var unknownCounts: (effects: Int, presets: Int) {
        (presets.reduce(0) { $0 + $1.unknownEffects.count }, unknownPresets.count)
    }
}

/// A place on Earth with a name ("Toronto, Ontario, Canada"): the user's own location
/// (Library.manualPlace) or the IP lookup's answer (Library.autoPlace).
struct NamedPlace: Codable, Equatable, Hashable {
    var name: String
    var lat: Double
    var lon: Double

    static func validCoordinates(_ lat: Double, _ lon: Double) -> Bool {
        lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180
    }
    var isValid: Bool { Self.validCoordinates(lat, lon) }

    /// "43.7° N, 79.4° W" — a name for bare coordinates.
    static func coordinateName(_ lat: Double, _ lon: Double) -> String {
        String(format: "%.1f° %@, %.1f° %@", abs(lat), lat >= 0 ? "N" : "S", abs(lon), lon >= 0 ? "E" : "W")
    }
}

extension Library {
    static let manualLocationMode = "manual"

    /// The user set the location themselves: no IP lookup, locationLat/Lon = manualPlace.
    var usesManualLocation: Bool { locationMode == Self.manualLocationMode && manualPlace != nil }

    /// The user's own place: every reader follows it, and the IP lookup stops.
    mutating func setManualLocation(_ place: NamedPlace) {
        locationMode = Self.manualLocationMode
        manualPlace = place
        locationLat = place.lat
        locationLon = place.lon
    }

    /// Back to the internet connection's location: the last IP answer (if any) until the next
    /// lookup, which the app starts at once.
    mutating func setAutomaticLocation() {
        locationMode = nil
        manualPlace = nil
        if let a = autoPlace { locationLat = a.lat; locationLon = a.lon }
    }

    /// The name of the place in use, when one is known ("Toronto, Ontario"): the user's own, or
    /// the IP lookup's while it still matches locationLat/Lon.
    var locationPlaceName: String? {
        if usesManualLocation { return manualPlace?.name }
        guard let a = autoPlace, a.lat == locationLat, a.lon == locationLon, !a.name.isEmpty else { return nil }
        return a.name
    }

    /// The renderer time base the screensaver uses for this library.
    var rendererTimeBase: MetalRenderer.TimeBase { (syncTimeBase ?? false) ? .wallClock : .instance }
}

/// Any JSON value, kept verbatim: what this build can't model but must write back unchanged
/// (UnknownEffect).
enum JSONValue: Codable, Equatable, Hashable {
    /// `integer` before `number`: an integer beyond 2^53 (an ID, a timestamp in µs) would lose
    /// digits as a Double.
    case null, bool(Bool), integer(Int64), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        if var a = try? decoder.unkeyedContainer() {
            var out: [JSONValue] = []
            while !a.isAtEnd { out.append(try a.decode(JSONValue.self)) }
            self = .array(out)
        } else if let o = try? decoder.container(keyedBy: AnyKey.self) {
            var out: [String: JSONValue] = [:]
            for k in o.allKeys { out[k.stringValue] = try o.decode(JSONValue.self, forKey: k) }
            self = .object(out)
        } else {
            let v = try decoder.singleValueContainer()
            if v.decodeNil() { self = .null }
            else if let b = try? v.decode(Bool.self) { self = .bool(b) }
            else if let i = try? v.decode(Int64.self) { self = .integer(i) }
            else if let n = try? v.decode(Double.self) { self = .number(n) }
            else { self = .string(try v.decode(String.self)) }
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .array(let a):
            var c = encoder.unkeyedContainer()
            for v in a { try c.encode(v) }
        case .object(let o):
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in o { try c.encode(v, forKey: AnyKey(k)) }
        case .null:
            var c = encoder.singleValueContainer(); try c.encodeNil()
        case .bool(let b):
            var c = encoder.singleValueContainer(); try c.encode(b)
        case .integer(let i):
            var c = encoder.singleValueContainer(); try c.encode(i)
        case .number(let n):
            var c = encoder.singleValueContainer(); try c.encode(n)
        case .string(let s):
            var c = encoder.singleValueContainer(); try c.encode(s)
        }
    }

    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

// MARK: - Undo

extension JSONValue {
    /// `now` with one change (`before` → `after`) taken back, and whatever changed since kept:
    /// Undo of an assistant's change must not take the user's own later edits with it.
    static func undo<T: Codable & Equatable>(_ before: T, _ after: T, now: T) -> T {
        if before == after { return now }
        if now == after { return before }
        func json(_ v: T) -> JSONValue? { (try? JSONEncoder().encode(v)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } }
        guard let b = json(before), let a = json(after), let n = json(now), let out = undoJSON(b, a, now: n),
              let data = try? JSONEncoder().encode(out) else { return now }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? now
    }

    /// The same on JSON (nil = no such field): field by field, lists item by item where the items
    /// have an id. What was changed again since stays as it is now.
    private static func undoJSON(_ before: JSONValue?, _ after: JSONValue?, now: JSONValue?) -> JSONValue? {
        if before == after { return now }
        if now?.unstamped == after?.unstamped { return before }
        if case .object(let b)? = before, case .object(let a)? = after, case .object(var n)? = now {
            for k in Set(b.keys).union(a.keys) { n[k] = undoJSON(b[k], a[k], now: n[k]) }
            return .object(n)
        }
        if let b = before?.items, let a = after?.items, let n = now?.items {
            let ids = Set(n.map(\.id))
            var out: [JSONValue] = n.compactMap { item in
                undoJSON(b.first { $0.id == item.id }?.value, a.first { $0.id == item.id }?.value, now: item.value)
            }
            // …and the ones the change took away, back where they were.
            for (i, item) in b.enumerated() where !ids.contains(item.id) && !a.contains(where: { $0.id == item.id }) {
                out.insert(item.value, at: min(i, out.count))
            }
            return .array(out)
        }
        return now
    }

    /// A list's items by their `id` (or a display's `key`); nil when it isn't a list of such.
    private var items: [(id: String, value: JSONValue)]? {
        guard case .array(let list) = self else { return nil }
        var out: [(id: String, value: JSONValue)] = []
        for v in list {
            guard case .object(let o) = v, case .string(let id)? = o["id"] ?? o["key"],
                  !out.contains(where: { $0.id == id }) else { return nil }
            out.append((id, v))
        }
        return out
    }

    /// Without the "last seen" times, which the app stamps by itself.
    private var unstamped: JSONValue {
        switch self {
        case .object(let o): return .object(o.filter { $0.key != "seen" }.mapValues(\.unstamped))
        case .array(let a): return .array(a.map(\.unstamped))
        default: return self
        }
    }
}
