//  CustomSceneManifest.swift — scene.json: what a Custom Scene package says about itself
//  (CustomScenes.swift; the contract: docs/ai/CONTRACT.md §2).

import Foundation

/// scene.json. Decoding is tolerant (a toggle's default may be a bool, numbers may be strings of
/// numbers…) and keeps fields it doesn't know (`unknownFields`), written back by `encode`.
struct CustomSceneManifest: Codable, Equatable {
    struct EngineRequirement: Codable, Equatable {
        var id: String
        /// "1", ">=1", "^1" or nil (any). Versions are dotted integers.
        var version: String?
    }

    struct Param: Codable, Equatable {
        enum Kind: String, Codable { case slider, toggle, menu }
        var key: String
        var label: String
        var kind: Kind
        var min: Double?
        var max: Double?
        var step: Double?
        var defaultValue: Double?
        var options: [String]?

        private enum CodingKeys: String, CodingKey { case key, label, kind, min, max, step, defaultValue = "default", options }

        init(key: String, label: String, kind: Kind, min: Double? = nil, max: Double? = nil, step: Double? = nil,
             defaultValue: Double? = nil, options: [String]? = nil) {
            self.key = key; self.label = label; self.kind = kind; self.min = min; self.max = max
            self.step = step; self.defaultValue = defaultValue; self.options = options
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            label = (try? c.decode(String.self, forKey: .label)) ?? key
            let k = (try? c.decode(String.self, forKey: .kind))?.lowercased() ?? "slider"
            kind = Kind(rawValue: k) ?? (k == "bool" || k == "switch" ? .toggle : k == "choice" || k == "select" ? .menu : .slider)
            min = CustomSceneManifest.number(c, .min)
            max = CustomSceneManifest.number(c, .max)
            step = CustomSceneManifest.number(c, .step)
            defaultValue = CustomSceneManifest.number(c, .defaultValue)
            options = try? c.decode([String].self, forKey: .options)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(key, forKey: .key)
            try c.encode(label, forKey: .label)
            try c.encode(kind, forKey: .kind)
            try c.encodeIfPresent(min, forKey: .min)
            try c.encodeIfPresent(max, forKey: .max)
            try c.encodeIfPresent(step, forKey: .step)
            try c.encodeIfPresent(defaultValue, forKey: .defaultValue)
            try c.encodeIfPresent(options, forKey: .options)
        }

        /// This param as the Inspector's (and SafeNumbers') ParamSpec: ranges made sane.
        var spec: ParamSpec {
            switch kind {
            case .toggle:
                return ParamSpec(key, label, 0, 1, def: (defaultValue ?? 0) > 0.5 ? 1 : 0, toggle: true)
            case .menu:
                let opts = (options ?? []).isEmpty ? ["Default"] : options!
                let d = Double(Swift.min(Swift.max(Int(saturating: defaultValue ?? 0, .toNearestOrAwayFromZero), 0), opts.count - 1))
                return ParamSpec(menu: key, label, opts, def: d)
            case .slider:
                var lo = (min ?? 0).finite(or: 0), hi = (max ?? 1).finite(or: 1)
                if lo > hi { swap(&lo, &hi) }
                if lo == hi { hi = lo + 1 }
                let d = Swift.min(Swift.max((defaultValue ?? lo).finite(or: lo), lo), hi)
                let st = (step ?? 0).finite(or: 0)
                return ParamSpec(key, label, lo, hi, step: st > 0 && st <= hi - lo ? st : 0, def: d)
            }
        }
    }

    /// A scene input (docs/signals-design.md §4): a live value a style connects to a signal, read
    /// as ctx.input[i] in declared units (eased, clamped to `range`; `default` while unconnected
    /// or stale) and ctx.inputLive[i] (0…1). At most 8. Tolerant like Param: numbers may be strings.
    ///     {"key": "aqi", "label": "Air quality", "range": [0, 300], "default": 0, "unit": "AQI",
    ///      "suggest": "weather.tempC"}
    struct Input: Codable, Equatable {
        var key: String
        var label: String
        var range: [Double]?
        var defaultValue: Double?
        var unit: String?
        /// A built-in signal id that fits (the Inspector lists it first).
        var suggest: String?

        private enum CodingKeys: String, CodingKey { case key, label, range, defaultValue = "default", unit, suggest }

        init(key: String, label: String, range: [Double], defaultValue: Double? = nil, unit: String? = nil, suggest: String? = nil) {
            self.key = key; self.label = label; self.range = range; self.defaultValue = defaultValue
            self.unit = unit; self.suggest = suggest
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = (try? c.decode(String.self, forKey: .key)) ?? ""
            label = (try? c.decode(String.self, forKey: .label)) ?? key
            if let r = try? c.decode([Double].self, forKey: .range) { range = r }
            else if let r = try? c.decode([String].self, forKey: .range) { range = r.compactMap(Double.init) }
            else { range = nil }
            defaultValue = CustomSceneManifest.number(c, .defaultValue)
            unit = try? c.decode(String.self, forKey: .unit)
            suggest = try? c.decode(String.self, forKey: .suggest)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(key, forKey: .key)
            try c.encode(label, forKey: .label)
            try c.encodeIfPresent(range, forKey: .range)
            try c.encodeIfPresent(defaultValue, forKey: .defaultValue)
            try c.encodeIfPresent(unit, forKey: .unit)
            try c.encodeIfPresent(suggest, forKey: .suggest)
        }

        /// The range made sane (0…1 when it's missing or broken; validation reports that).
        var lo: Double { bounds.lowerBound }
        var hi: Double { bounds.upperBound }
        var bounds: ClosedRange<Double> {
            guard let r = range, r.count == 2, r[0].isFinite, r[1].isFinite, r[0] < r[1] else { return 0...1 }
            return r[0]...r[1]
        }
        /// The default, clamped into the range (the range's low end when absent).
        var def: Double { Swift.min(Swift.max((defaultValue ?? lo).finite(or: lo), lo), hi) }
        /// A value clamped into the range (non-finite → the default).
        func clamp(_ v: Double) -> Double { v.isFinite ? Swift.min(Swift.max(v, lo), hi) : def }
    }

    struct ColorSlot: Codable, Equatable {
        var label: String?
        var defaultValue: [Double]?
        private enum CodingKeys: String, CodingKey { case label, defaultValue = "default" }

        /// The default as RGBA (each channel clamped 0…1; a 3-channel colour is opaque).
        var rgba: RGBA? {
            guard let v = defaultValue, v.count >= 3 else { return nil }
            func ch(_ x: Double) -> Double { Swift.min(Swift.max(x.finite(or: 0), 0), 1) }
            return RGBA(ch(v[0]), ch(v[1]), ch(v[2]), v.count > 3 ? ch(v[3]) : 1)
        }
    }

    struct Colors: Codable, Equatable {
        var a: ColorSlot?
        var b: ColorSlot?
    }

    /// Film engine: one looping clip (CustomFilm.swift). `variant`: day, golden, night, rain, any.
    struct Clip: Codable, Equatable {
        var variant: String
        var file: String
        var loop: Bool?
        /// "hevc" / "h264" (informational; AVFoundation reads the file's own).
        var codec: String?
    }

    /// Film engine ≥ 1.1: one video of light layers mixed live (docs/film-layers.md, CustomFilm).
    ///     "layers": { "file": "clips/layers.mov", "grid": [3, 2],
    ///                 "tiles": ["sun", "sun_low", "sky", "cabin", "city", "mask"], "encoding": "pow4",
    ///                 "scale": { "sun": 1.13, … }, "exposure": { "day": 1.5, "night": 3.2 },
    ///                 "tint": { "sun_low": [1.0, 0.52, 0.22] } }
    /// Fields this build doesn't know are kept verbatim (like the manifest's own).
    struct Layers: Codable, Equatable {
        struct Exposure: Codable, Equatable {
            var day: Double?
            var night: Double?
        }
        static let lightTiles = ["sun", "sun_low", "sky", "cabin", "city"]
        static let knownTiles = Set(lightTiles + ["mask"])

        var file: String
        /// [columns, rows]; default 3×2.
        var grid: [Int]?
        var tiles: [String]
        /// "pow4" (the only one so far).
        var encoding: String?
        var scale: [String: Double]?
        var exposure: Exposure?
        var tint: [String: [Double]]?
        /// Pixels between neighbouring tiles (edge-replicated by the toolkit, so 4:2:0 chroma
        /// never bleeds across); 0 when absent.
        var gutter: Int?
        var unknownFields: [String: JSONValue] = [:]

        private enum CodingKeys: String, CodingKey { case file, grid, tiles, encoding, scale, exposure, tint, gutter }

        init(file: String, grid: [Int]? = nil, tiles: [String], encoding: String? = "pow4", scale: [String: Double]? = nil,
             exposure: Exposure? = nil, tint: [String: [Double]]? = nil) {
            self.file = file; self.grid = grid; self.tiles = tiles; self.encoding = encoding
            self.scale = scale; self.exposure = exposure; self.tint = tint
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let all = try decoder.container(keyedBy: JSONValue.AnyKey.self)
            for k in all.allKeys where CodingKeys(stringValue: k.stringValue) == nil {
                unknownFields[k.stringValue] = try all.decode(JSONValue.self, forKey: k)
            }
            file = try c.decode(String.self, forKey: .file)
            grid = try? c.decode([Int].self, forKey: .grid)
            tiles = (try? c.decode([String].self, forKey: .tiles)) ?? []
            encoding = try? c.decode(String.self, forKey: .encoding)
            scale = try? c.decode([String: Double].self, forKey: .scale)
            exposure = try? c.decode(Exposure.self, forKey: .exposure)
            tint = try? c.decode([String: [Double]].self, forKey: .tint)
            gutter = try? c.decode(Int.self, forKey: .gutter)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(file, forKey: .file)
            try c.encodeIfPresent(grid, forKey: .grid)
            try c.encode(tiles, forKey: .tiles)
            try c.encodeIfPresent(encoding, forKey: .encoding)
            try c.encodeIfPresent(scale, forKey: .scale)
            try c.encodeIfPresent(exposure, forKey: .exposure)
            try c.encodeIfPresent(tint, forKey: .tint)
            try c.encodeIfPresent(gutter, forKey: .gutter)
            if !unknownFields.isEmpty {
                var extra = encoder.container(keyedBy: JSONValue.AnyKey.self)
                for (k, v) in unknownFields { try extra.encode(v, forKey: JSONValue.AnyKey(k)) }
            }
        }

        /// Columns × rows, each 1…8 (3×2 when absent or malformed).
        var columns: Int { (grid?.count == 2 && (1...8).contains(grid![0])) ? grid![0] : 3 }
        var rows: Int { (grid?.count == 2 && (1...8).contains(grid![1])) ? grid![1] : 2 }
        /// The gap between tiles in pixels (0…64; 0 when absent or out of range).
        var gutterPixels: Int { min(max(gutter ?? 0, 0), 64) }
        /// One tile's size inside a `videoWidth`×`videoHeight` grid video, gutters excluded.
        func tileSize(videoWidth vw: Int, videoHeight vh: Int) -> (w: Int, h: Int) {
            let g = gutterPixels
            return (max((vw - (columns - 1) * g) / columns, 1), max((vh - (rows - 1) * g) / rows, 1))
        }
        /// The tile's index in the grid (left→right, top→bottom), nil when the video lacks it.
        func index(of tile: String) -> Int? { tiles.firstIndex(of: tile) }
    }

    var format: Int = 1
    var id: String
    var name: String
    var author: String?
    var licence: String?
    var engine: EngineRequirement
    var entry: String?
    var fps: Int?
    var stepped: Bool?
    var params: [Param] = []
    var colors: Colors?
    /// "sun", "weather", "music": what the scene reads (the app fetches the weather only for a
    /// style that uses it).
    var uses: [String]?
    var description: String?
    var guides: [String]?
    /// Asset files (package-relative, `assets/*.png|jpg`), bound to ctx.asset0…3 in this order.
    var assets: [String]?
    /// Film engine only.
    var clips: [Clip]?
    /// Film engine >= 1.1 only: the light layers (preferred over `clips` when present).
    var layers: Layers?
    /// Live inputs a style can connect to signals (metal / cells engine >= 1.1): ctx.input[0…7].
    var inputs: [Input]?

    /// Fields this build doesn't know, kept verbatim.
    var unknownFields: [String: JSONValue] = [:]

    private enum CodingKeys: String, CodingKey {
        case format, id, name, author, licence, engine, entry, fps, stepped, params, colors, uses, description,
             guides, assets, clips, layers, inputs
    }

    init(id: String, name: String, engine: EngineRequirement, entry: String?) {
        self.id = id; self.name = name; self.engine = engine; self.entry = entry
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let all = try decoder.container(keyedBy: JSONValue.AnyKey.self)
        for k in all.allKeys where CodingKeys(stringValue: k.stringValue) == nil {
            unknownFields[k.stringValue] = try all.decode(JSONValue.self, forKey: k)
        }
        format = (try? c.decode(Int.self, forKey: .format)) ?? 1
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? "Untitled Scene"
        author = try? c.decode(String.self, forKey: .author)
        licence = try? c.decode(String.self, forKey: .licence)
        if let e = try? c.decode(EngineRequirement.self, forKey: .engine) { engine = e }
        else if let s = try? c.decode(String.self, forKey: .engine) { engine = EngineRequirement(id: s, version: nil) }
        else { engine = EngineRequirement(id: "metal", version: nil) }
        entry = try? c.decode(String.self, forKey: .entry)
        fps = CustomSceneManifest.number(c, .fps).map { Int(saturating: $0, .toNearestOrAwayFromZero) }
        stepped = try? c.decode(Bool.self, forKey: .stepped)
        params = (try? c.decode([Param].self, forKey: .params)) ?? []
        colors = try? c.decode(Colors.self, forKey: .colors)
        uses = try? c.decode([String].self, forKey: .uses)
        description = try? c.decode(String.self, forKey: .description)
        guides = try? c.decode([String].self, forKey: .guides)
        assets = try? c.decode([String].self, forKey: .assets)
        clips = try? c.decode([Clip].self, forKey: .clips)
        layers = try? c.decode(Layers.self, forKey: .layers)
        inputs = try? c.decode([Input].self, forKey: .inputs)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encodeIfPresent(licence, forKey: .licence)
        try c.encode(engine, forKey: .engine)
        try c.encodeIfPresent(entry, forKey: .entry)
        try c.encodeIfPresent(fps, forKey: .fps)
        try c.encodeIfPresent(stepped, forKey: .stepped)
        try c.encode(params, forKey: .params)
        try c.encodeIfPresent(colors, forKey: .colors)
        try c.encodeIfPresent(uses, forKey: .uses)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(guides, forKey: .guides)
        try c.encodeIfPresent(assets, forKey: .assets)
        try c.encodeIfPresent(clips, forKey: .clips)
        try c.encodeIfPresent(layers, forKey: .layers)
        try c.encodeIfPresent(inputs, forKey: .inputs)
        if !unknownFields.isEmpty {
            var extra = encoder.container(keyedBy: JSONValue.AnyKey.self)
            for (k, v) in unknownFields { try extra.encode(v, forKey: JSONValue.AnyKey(k)) }
        }
    }

    /// A number however it was written: 0.5, "0.5", true / false.
    fileprivate static func number<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ k: K) -> Double? {
        if let d = try? c.decode(Double.self, forKey: k) { return d.isFinite ? d : nil }
        if let b = try? c.decode(Bool.self, forKey: k) { return b ? 1 : 0 }
        if let s = try? c.decode(String.self, forKey: k), let d = Double(s), d.isFinite { return d }
        return nil
    }

    // MARK: What the app and the renderer read

    /// The params as ParamSpecs, in manifest order (at most 16: p[0…15]).
    var paramSpecs: [ParamSpec] { params.prefix(CustomScenes.maxParams).map(\.spec) }
    /// The inputs, in manifest order (at most 8: ctx.input[0…7]).
    var inputSpecs: [Input] { Array((inputs ?? []).prefix(CustomScenes.maxInputs)) }
    var defaultColorA: RGBA { colors?.a?.rgba ?? EffectKind.custom.defaultColorA ?? .black }
    var defaultColorB: RGBA { colors?.b?.rgba ?? EffectKind.custom.defaultColorB ?? .white }
    var colorALabel: String { colors?.a?.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Colour A" }
    var colorBLabel: String { colors?.b?.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Colour B" }
    var usesSet: Set<String> { Set((uses ?? []).map { $0.lowercased() }) }
    /// The frame rate the scene steps its time at, when "stepped" (else nil: smooth). A film that
    /// states its "fps" is stepped at it unless it says "stepped": false: its video and grain only
    /// change that often, so the hosts draw it at that rate where the display allows (24 on 120 Hz
    /// rather than 30, or Smooth's 120; 30 on 60 Hz) — FramePacing.rate.
    var steppedFPS: Double? {
        (stepped ?? (engine.id == "film" && fps != nil)) ? Double(Swift.min(Swift.max(fps ?? 24, 1), 60)) : nil
    }
    /// A film package playing light layers (docs/film-layers.md) rather than variant clips.
    var isLayeredFilm: Bool { engine.id == "film" && layers != nil }
    /// The video files a film package plays (its clips, and its layers video).
    var filmFiles: [String] { (clips ?? []).map(\.file) + (layers.map { [$0.file] } ?? []) }
    /// A number from the manifest's "look" block (film packages), nil when absent.
    func lookValue(_ key: String) -> Double? {
        guard case .object(let look)? = unknownFields["look"] else { return nil }
        switch look[key] {
        case .number(let d)?: return d.isFinite ? d : nil
        case .integer(let i)?: return Double(i)
        default: return nil
        }
    }
}
