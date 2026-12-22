//  CustomSceneStyles.swift — a style made from a Custom Scene package (CustomScenes.swift).

import Foundation

extension EffectInstance {
    /// A Custom Scene effect for an installed package, at the manifest's defaults.
    static func customScene(_ m: CustomSceneManifest) -> EffectInstance {
        var e = EffectInstance(.custom)
        e.custom = CustomSceneRef(id: m.id)
        e.params = [:]
        for s in m.paramSpecs { e.params[s.key] = s.def }
        e.colorA = m.defaultColorA
        e.colorB = m.defaultColorB
        // A film package from the Blender toolkit carries its look ("look": {grain, bloom,
        // halation}): its grain is the style's starting Grain (the engine adds it live); bloom and
        // halation are baked into its clips, so the engine's Halation starts at 0.
        if m.engine.id == "film", case .object(let look)? = m.unknownFields["look"] {
            func num(_ v: JSONValue?) -> Double? {
                switch v { case .number(let d)?: return d; case .integer(let i)?: return Double(i); default: return nil }
            }
            if let g = num(look["grain"]), g.isFinite { e.params["ds.grain"] = Swift.min(Swift.max(g, 0), 1) }
            if m.isLayeredFilm {
                // light layers carry no look: the engine draws halation (and bloom) live
                if let h = num(look["halation"]), h.isFinite { e.params["ds.halation"] = Swift.min(Swift.max(h, 0), 1) }
            } else if look["halation"] != nil { e.params["ds.halation"] = 0 }
        }
        if m.isLayeredFilm, e.params["ds.halation"] == nil { e.params["ds.halation"] = 0.15 }
        return e
    }

    /// This effect's package manifest (Custom Scene only), from the app's store.
    var customManifest: CustomSceneManifest? {
        guard kind == .custom, let id = custom?.id else { return nil }
        return CustomScenes.manifest(id: id, store: CustomScenes.defaultStore)
    }

    // What the Inspector shows: the kind's metadata, or for a Custom Scene its package's.
    var paramSpecs: [ParamSpec] {
        guard kind == .custom else { return kind.params }
        guard let m = customManifest else { return [] }
        let engineParams = CustomScenes.resolveEngine(m.engine, store: CustomScenes.defaultStore)?.engineParamSpecs ?? []
        return m.paramSpecs + CustomFilm.editableParams(m, engine: engineParams)   // only settings that do something
    }
    var defaultParamValues: [String: Double] {
        var d: [String: Double] = [:]
        for p in paramSpecs { d[p.key] = p.def }
        return d
    }
    var defaultColorAValue: RGBA? { kind == .custom ? (customManifest?.defaultColorA ?? kind.defaultColorA) : kind.defaultColorA }
    var defaultColorBValue: RGBA? { kind == .custom ? (customManifest?.defaultColorB ?? kind.defaultColorB) : kind.defaultColorB }
    var colorALabelText: String { kind == .custom ? (customManifest?.colorALabel ?? "Colour A") : kind.colorALabel }
    var colorBLabelText: String { kind == .custom ? (customManifest?.colorBLabel ?? "Colour B") : kind.colorBLabel }
    var displayNameText: String { kind == .custom ? (customManifest?.name ?? kind.displayName) : kind.displayName }
    var blurbText: String { kind == .custom ? (customManifest?.description ?? kind.blurb) : kind.blurb }
}

extension Preset {
    /// A new style drawing an installed scene package (its name, frame rate and defaults).
    static func customScene(_ m: CustomSceneManifest) -> Preset {
        var p = Preset(name: m.name, effects: [.customScene(m)])
        p.fps = Swift.min(Swift.max(m.fps ?? 30, 1), 120)
        return p
    }

    /// The scene packages this style draws.
    var customSceneIDs: [String] { effects.compactMap { $0.enabled && $0.kind == .custom ? $0.custom?.id : nil } }

    /// Whether a Custom Scene in this style reads `feature` ("sun", "weather", "music"), from the
    /// manifests read so far (CustomScenes.knownManifest). "weather" means the LIVE weather (the
    /// app fetches it only for a style that reads it): a film whose Weather menu is pinned to a
    /// condition (ds.weather ≠ Live, CustomFilm.pinnedCondition) never reads it, whatever its
    /// manifest declares.
    func customUses(_ feature: String) -> Bool {
        effects.contains { inst in
            guard inst.enabled, inst.kind == .custom, let id = inst.custom?.id,
                  let m = CustomScenes.knownManifest(id: id) else { return false }
            if m.engine.id == "film" {
                // a film follows the sun, and the live weather when it has a rain clip or light
                // layers — unless the style pins its weather
                switch feature {
                case "sun": return CustomFilm.timeMode(inst) == 0   // pinned to day / night / appearance: not the sun
                case "weather":
                    guard CustomFilm.pinnedCondition(inst) == nil else { return false }
                    return m.usesSet.contains(feature) || m.layers != nil
                        || (m.clips ?? []).contains { $0.variant.lowercased() == "rain" }
                default: break
                }
            }
            return m.usesSet.contains(feature)
        }
    }

    /// Whether this style's first scene is a film package (video clips: the wallpaper holds a
    /// still on battery Efficient, where decoding would cost more than the reduced frame rate saves).
    var isFilmScene: Bool {
        guard let first = effects.first(where: \.enabled), first.kind == .custom, let id = first.custom?.id else { return false }
        return CustomScenes.knownManifest(id: id)?.engine.id == "film"
    }
}
