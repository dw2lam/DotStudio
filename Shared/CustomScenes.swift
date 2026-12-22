//  CustomScenes.swift — scene packages the user (or an AI, through DotStudio's MCP server) makes,
//  and the engines that turn them into render pipelines. The contract: docs/ai/CONTRACT.md.
//
//  On disk, in the shared store (so the sandboxed screensaver reads them like media/):
//    <store>/scenes/<id>/            scene.json (CustomSceneManifest), the entry source, assets/
//    <store>/engines/<id>/<version>/ engine.json (EngineManifest) + headers / wrapper / guide
//  Built-in engines ship in the app and the saver: Resources/Engines/<id>/<version>/ (Shared/Engines).
//
//  An engine is DATA: Metal headers, a wrapper that turns the package's function into a fragment
//  function, a guide and examples. Its `kind` picks what this build does with them:
//    metal-source  the package is Metal: float4 dsScene(float2 uv, DSContext ctx)
//    cells         the same function, drawn as LED dots / pixels / glyphs (the CellKit look)
//    glsl-source   Shadertoy-style GLSL (mainImage), rewritten to Metal by GLSLTranslator
//    film          looping video clips picked by sun and weather (CustomFilm.swift) — no shader
//  Nothing an engine or a package holds is ever run as native code: sources are compiled by
//  Metal's runtime compiler into GPU functions, like every other shader here.
//
//  The pieces: this file (reports, the packages in the store, the MCP-facing API),
//  CustomSceneManifest.swift (scene.json), CustomSceneEngines.swift (engine.json, built-in and
//  pulled engines), CustomSceneStyles.swift (a style made from a package), CustomSceneCompiler.swift
//  (source assembly, diagnostics, the pipeline cache, validate's bench), CustomSceneLink.swift
//  (what each MetalRenderer uses to draw one), GLSLTranslator.swift, CustomFilm.swift.

import Foundation

// MARK: - Reports

struct Diagnostic: Codable, Equatable, Hashable {
    enum Severity: String, Codable { case error, warning, note }
    /// 1-based, in the package's file `file` (0 = not tied to a line).
    var line: Int
    var column: Int
    var message: String
    var severity: Severity
    /// The package file it's in (the entry, an included file, scene.json), or an engine header.
    var file: String?

    init(line: Int = 0, column: Int = 0, message: String, severity: Severity = .error, file: String? = nil) {
        self.line = line; self.column = column; self.message = message; self.severity = severity; self.file = file
    }

    var formatted: String {
        let loc = line > 0 ? "\(file ?? "scene"):\(line):\(column): " : (file.map { "\($0): " } ?? "")
        return "\(loc)\(severity.rawValue): \(message)"
    }
}

struct CustomSceneReport {
    var ok: Bool
    var diagnostics: [Diagnostic]
    /// GPU ms per frame at 5120×2880 (median of a few frames), when it compiled.
    var gpuMsAt5K: Double?
    var warnings: [String]
    // Additive (beyond the contract):
    /// The manifest as read and sanitized.
    var manifest: CustomSceneManifest? = nil
    /// The engine it resolved to.
    var engine: String? = nil
}

enum CustomSceneError: LocalizedError {
    case invalid([Diagnostic])
    case notFound(String)
    case engine(String)
    case download(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let d): return d.map(\.formatted).joined(separator: "\n")
        case .notFound(let s), .engine(let s), .download(let s): return s
        }
    }
}

// MARK: - API

enum CustomScenes {
    static let maxParams = 16
    /// Scene inputs (ctx.input[0…7]).
    static let maxInputs = 8
    static let maxSourceBytes = 256 * 1024
    static let maxAssetBytes = 8 * 1024 * 1024
    static let maxAssets = 4
    /// Film clips can be large; they're video, played by AVFoundation.
    static let maxClipBytes = 400 * 1024 * 1024
    static let maxEngineBytes = 4 * 1024 * 1024
    static let fallbackShaderID: Int32 = 90

    /// Where pullable engines are listed. DOTSTUDIO_ENGINES_INDEX overrides it (an https or
    /// file:// URL, or a plain path) — for testing offline.
    static var indexURL: URL {
        if let s = ProcessInfo.processInfo.environment["DOTSTUDIO_ENGINES_INDEX"], !s.isEmpty {
            return s.contains("://") ? (URL(string: s) ?? URL(fileURLWithPath: s)) : URL(fileURLWithPath: s)
        }
        return URL(string: "https://github.com/dw2lam/DotStudio/releases/download/engines/engines-index.json")!
    }

    /// The store the app side uses when a caller doesn't pass one (the Inspector, validate).
    static var defaultStore: URL { SharedStore.appBaseDir }

    static func scenesDir(_ store: URL) -> URL { store.appendingPathComponent("scenes", isDirectory: true) }
    static func enginesDir(_ store: URL) -> URL { store.appendingPathComponent("engines", isDirectory: true) }
    /// Where package `id` is read from: the store's copy, else a built-in package with that id
    /// (Resources/Films), else the store path (missing).
    static func packageDir(id: String, store: URL) -> URL {
        let mine = storePackageDir(id: id, store: store)
        if FileManager.default.fileExists(atPath: mine.path) { return mine }
        return builtInPackageDir(id: id) ?? mine
    }
    /// The store's own copy of package `id` (install and remove write only here, never a bundle).
    static func storePackageDir(id: String, store: URL) -> URL { scenesDir(store).appendingPathComponent(id, isDirectory: true) }

    // MARK: Built-in packages (film scenes rendered offline that ship with the app)

    /// Built-in scene packages ship ONCE, inside the saver (Resources/Films), like the slideshow
    /// photos; the app and dotstudio-mcp read them from the embedded DotStudio.saver. The tools put
    /// a Films folder next to their binary; DOTSTUDIO_FILMS_DIR overrides.
    static var builtInPackagesDirs: [URL] {
        var dirs: [URL] = []
        if let s = ProcessInfo.processInfo.environment["DOTSTUDIO_FILMS_DIR"], !s.isEmpty {
            dirs.append(URL(fileURLWithPath: s, isDirectory: true))
        }
        if let r = Bundle(for: MetalRenderer.self).resourceURL { dirs.append(r.appendingPathComponent("Films", isDirectory: true)) }
        if let r = Bundle.main.resourceURL {
            dirs.append(r.appendingPathComponent("DotStudio.saver/Contents/Resources/Films", isDirectory: true))
            dirs.append(r.appendingPathComponent("Films", isDirectory: true))
        }
        return dirs
    }

    static func builtInPackageDir(id: String) -> URL? {
        guard isValidID(id) else { return nil }
        for d in builtInPackagesDirs {
            let u = d.appendingPathComponent(id, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.appendingPathComponent("scene.json").path) { return u }
        }
        return nil
    }

    /// The built-in packages' manifests (first folder that has any), by name.
    static func builtInManifests() -> [CustomSceneManifest] {
        let fm = FileManager.default
        for d in builtInPackagesDirs {
            guard let ids = try? fm.contentsOfDirectory(atPath: d.path) else { continue }
            let ms = ids.filter(isValidID).sorted().compactMap { id -> CustomSceneManifest? in
                guard let m = readManifest(packageAt: d.appendingPathComponent(id, isDirectory: true)).0, m.id == id else { return nil }
                return m
            }
            if !ms.isEmpty { return ms }
        }
        return []
    }

    static func isBuiltIn(id: String) -> Bool { builtInPackageDir(id: id) != nil }

    /// `[a-z0-9-]{1,48}` + "-" + 8 hex.
    static func isValidID(_ id: String) -> Bool {
        let b = Array(id.utf8)
        guard b.count >= 10, b.count <= 57, b[b.count - 9] == UInt8(ascii: "-") else { return false }
        let hex = b.suffix(8), head = b.prefix(b.count - 9)
        func isHex(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || (c >= 97 && c <= 102) }
        func ok(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || (c >= 97 && c <= 122) || c == 45 }
        return !head.isEmpty && head.allSatisfy(ok) && hex.allSatisfy(isHex)
    }

    /// An input key: `[a-z][A-Za-z0-9_]{0,31}` (what MCP's bind_signal and the binding map use).
    static func isInputKey(_ k: String) -> Bool {
        let b = Array(k.utf8)
        guard let f = b.first, b.count <= 32, f >= 97, f <= 122 else { return false }
        return b.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 95 }
    }

    /// A fresh id from a scene name: "aurora-lake-1a2b3c4d".
    static func makeID(name: String) -> String {
        var slug = ""
        var dash = false
        for ch in name.lowercased().unicodeScalars {
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") { slug.unicodeScalars.append(ch); dash = false }
            else if !dash && !slug.isEmpty { slug += "-"; dash = true }
            if slug.count >= 40 { break }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "scene" }
        return slug + "-" + String(format: "%08x", UInt32.random(in: 0...UInt32.max))
    }

    // MARK: Manifest reading + validation

    /// The manifest in a package folder, sanitized, and what's wrong with it (errors fail validate
    /// and install; warnings don't).
    static func readManifest(packageAt url: URL) -> (CustomSceneManifest?, [Diagnostic]) {
        let file = url.appendingPathComponent("scene.json")
        guard let data = try? Data(contentsOf: file) else {
            return (nil, [Diagnostic(message: "no scene.json in \(url.lastPathComponent)", file: "scene.json")])
        }
        guard data.count <= 256 * 1024 else { return (nil, [Diagnostic(message: "scene.json is over 256 KB", file: "scene.json")]) }
        let m: CustomSceneManifest
        do { m = try JSONDecoder().decode(CustomSceneManifest.self, from: data) } catch {
            return (nil, [Diagnostic(message: "scene.json isn't valid JSON: \(describe(error))", file: "scene.json")])
        }
        return sanitize(m)
    }

    private static func describe(_ e: Error) -> String {
        if case DecodingError.dataCorrupted(let c) = e { return c.debugDescription + ((c.underlyingError as NSError?).map { " (\($0.localizedDescription))" } ?? "") }
        return e.localizedDescription
    }

    /// Clamps what can be clamped (SafeNumbers' rules), reports what can't.
    static func sanitize(_ input: CustomSceneManifest) -> (CustomSceneManifest, [Diagnostic]) {
        var m = input
        var d: [Diagnostic] = []
        func err(_ s: String) { d.append(Diagnostic(message: s, severity: .error, file: "scene.json")) }
        func warn(_ s: String) { d.append(Diagnostic(message: s, severity: .warning, file: "scene.json")) }
        if m.format != 1 { warn("format \(m.format): this build reads format 1") }
        m.name = String(m.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if m.name.isEmpty { m.name = "Untitled Scene"; warn("no name: called it \"Untitled Scene\"") }
        if !m.id.isEmpty && !isValidID(m.id) { warn("id \"\(m.id)\" isn't [a-z0-9-]{1,48}-<8 hex>: install gives it a new one") }
        if m.engine.id.isEmpty { err("engine.id is empty") }
        if let f = m.fps { m.fps = Swift.min(Swift.max(f, 1), 120) }
        if m.params.count > maxParams { err("\(m.params.count) params: at most \(maxParams) (p[0…15])") }
        var keys = Set<String>()
        for (i, p) in m.params.enumerated() {
            let okKey = !p.key.isEmpty && p.key.count <= 32 && p.key.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
            } && !p.key.hasPrefix("ds.")
            if !okKey { err("param \(i): key \"\(p.key)\" must be 1–32 letters, digits, _ or - (and not start with ds.)") }
            if !keys.insert(p.key).inserted { err("param \(i): key \"\(p.key)\" is used twice") }
            if p.label.count > 40 { m.params[i].label = String(p.label.prefix(40)) }
            switch p.kind {
            case .slider:
                if p.min == nil || p.max == nil { warn("param \"\(p.key)\": slider without min/max — using 0…1") }
                if let lo = p.min, let hi = p.max, lo >= hi { warn("param \"\(p.key)\": min ≥ max") }
                if let lo = p.min, let hi = p.max, abs(hi - lo) > 1e7 { err("param \"\(p.key)\": range over 1e7") }
            case .menu:
                let n = p.options?.count ?? 0
                if n == 0 { err("param \"\(p.key)\": menu without options") }
                if n > 32 { err("param \"\(p.key)\": over 32 options") }
                m.params[i].options = p.options?.map { String($0.prefix(40)) }
            case .toggle: break
            }
            // Stored clamped, as the Inspector shows them.
            let s = m.params[i].spec
            m.params[i].defaultValue = s.def
            if p.kind == .slider { m.params[i].min = s.min; m.params[i].max = s.max }
        }
        for (slot, c) in [("a", m.colors?.a), ("b", m.colors?.b)] {
            if let c, let v = c.defaultValue, v.count < 3 || v.count > 4 || !v.allSatisfy(\.isFinite) {
                warn("colors.\(slot).default should be [r, g, b] or [r, g, b, a], each 0…1")
            }
        }
        if let ins = m.inputs {
            if ins.count > maxInputs { err("\(ins.count) inputs: at most \(maxInputs) (ctx.input[0…7])") }
            var inKeys = Set<String>()
            for (i, p) in ins.enumerated() {
                if !isInputKey(p.key) { err("input \(i): key \"\(p.key)\" must start with a lowercase letter, then up to 31 letters, digits or _") }
                if !inKeys.insert(p.key).inserted { err("input \(i): key \"\(p.key)\" is used twice") }
                if let r = p.range, r.count == 2, r[0].isFinite, r[1].isFinite {
                    if r[0] >= r[1] { err("input \"\(p.key)\": range [lo, hi] needs lo < hi") }
                    else if r[1] - r[0] > 1e7 { err("input \"\(p.key)\": range over 1e7") }
                    else if let d = p.defaultValue, d < r[0] || d > r[1] {
                        err("input \"\(p.key)\": default \(SignalValue.format(d)) is outside its range \(SignalValue.format(r[0]))…\(SignalValue.format(r[1]))")
                    }
                } else {
                    err("input \"\(p.key)\": needs \"range\": [lo, hi] (two numbers, in the input's units)")
                }
                if p.label.count > 40 { m.inputs?[i].label = String(p.label.prefix(40)) }
                if p.label.trimmingCharacters(in: .whitespaces).isEmpty { m.inputs?[i].label = p.key }
                if let u = p.unit, u.count > 12 { m.inputs?[i].unit = String(u.prefix(12)) }
                if let sg = p.suggest {
                    if let b = BuiltInSignals.find(sg) {
                        if b.type == .string { warn("input \"\(p.key)\": suggest \"\(sg)\" is a word, not a number — inputs take numbers or yes/no signals") }
                    } else {
                        warn("input \"\(p.key)\": suggest \"\(sg)\" isn't a built-in signal (\(BuiltInSignals.all.filter { $0.type != .string }.map(\.id).joined(separator: ", ")))")
                    }
                }
            }
            if !ins.isEmpty {
                if m.engine.id == "film" { warn("inputs: the film engine doesn't read them (they're for metal and cells scenes)") }
                // A package that reads ctx.input needs engine 1.1 (DotStudio 1.6): require it, so an
                // older DotStudio says "unknown engine" instead of failing to compile.
                else if ["metal", "cells"].contains(m.engine.id), satisfies("1", m.engine.version) {
                    warn("inputs need the \(m.engine.id) engine 1.1 (DotStudio 1.6): set \"engine\": {\"id\": \"\(m.engine.id)\", \"version\": \">=1.1\"} so older versions refuse it cleanly")
                }
            }
            if ins.isEmpty { m.inputs = nil }
        }
        if let a = m.assets, a.count > maxAssets { err("\(a.count) assets: at most \(maxAssets)") }
        for a in m.assets ?? [] where !isSafeRelativePath(a) || !(a.hasPrefix("assets/")) || !["png", "jpg", "jpeg"].contains((a as NSString).pathExtension.lowercased()) {
            err("asset \"\(a)\" must be assets/<name>.png|jpg")
        }
        if let e = m.entry, !isSafeRelativePath(e) { err("entry \"\(e)\" must be a file inside the package") }
        if m.engine.id != "film", m.entry == nil { err("no entry: the source file to compile (e.g. \"scene.metal\")") }
        let known = Set(["sun", "weather", "music", "clock"])
        for u in m.uses ?? [] where !known.contains(u.lowercased()) { warn("uses \"\(u)\": known are sun, weather, music, clock") }
        return (m, d)
    }

    /// A plain relative path inside a package: no "..", no absolute path, no hidden parts.
    static func isSafeRelativePath(_ p: String, maxDepth: Int = 3) -> Bool {
        guard !p.isEmpty, p.count <= 200, !p.hasPrefix("/"), !p.contains("\\"), !p.contains("\0") else { return false }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count <= maxDepth && parts.allSatisfy { !$0.isEmpty && $0 != ".." && $0 != "." && !$0.hasPrefix(".") }
    }

    // MARK: Install / remove / list

    /// Copies the package at `url` into `<store>/scenes/<id>/` (replacing a package with the same
    /// id — that's how a scene is edited) and returns its id. The manifest must be valid (compile
    /// errors don't stop an install: the style draws its stand-in; validate first). A missing or
    /// malformed id gets a new one, written into the installed scene.json.
    @discardableResult
    static func install(packageAt url: URL, into store: URL) throws -> String {
        let (manifest, diags) = readManifest(packageAt: url)
        guard var m = manifest, !diags.contains(where: { $0.severity == .error }) else { throw CustomSceneError.invalid(diags) }
        if !isValidID(m.id) { m.id = makeID(name: m.name) }
        let files = try packageFiles(url, manifest: m)
        let fm = FileManager.default
        let scenes = scenesDir(store)
        try fm.createDirectory(at: scenes, withIntermediateDirectories: true)
        let tmp = scenes.appendingPathComponent(".install-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        do {
            for rel in files where rel != "scene.json" {
                let dst = tmp.appendingPathComponent(rel)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: url.appendingPathComponent(rel), to: dst)
            }
            // scene.json as written (every field kept, nested unknown ones too), with only its id
            // replaced when it needed a new one.
            let raw = try Data(contentsOf: url.appendingPathComponent("scene.json"))
            if var obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
                if (obj["id"] as? String) != m.id {
                    obj["id"] = m.id
                    try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
                        .write(to: tmp.appendingPathComponent("scene.json"), options: .atomic)
                } else {
                    try raw.write(to: tmp.appendingPathComponent("scene.json"), options: .atomic)
                }
            } else {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                try enc.encode(m).write(to: tmp.appendingPathComponent("scene.json"), options: .atomic)
            }
            let dst = storePackageDir(id: m.id, store: store)
            if fm.fileExists(atPath: dst.path) {
                _ = try fm.replaceItemAt(dst, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: dst)
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        clearCaches(id: m.id)
        return m.id
    }

    /// The files a package consists of (package-relative), enforcing the size caps. Only what a
    /// scene can use is copied: scene.json, sources (.metal .glsl .h .frag), the listed assets and
    /// clips, a preview image and markdown notes. Symlinks are never followed.
    static func packageFiles(_ url: URL, manifest m: CustomSceneManifest) throws -> [String] {
        let fm = FileManager.default
        var out = ["scene.json"]
        var diags: [Diagnostic] = []
        var sourceBytes = 0, assetBytes = 0, clipBytes = 0
        func size(_ rel: String) -> Int? {
            let p = url.appendingPathComponent(rel)
            guard let a = try? fm.attributesOfItem(atPath: p.path), (a[.type] as? FileAttributeType) == .typeRegular else { return nil }
            return (a[.size] as? Int) ?? 0
        }
        let top = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        for name in top.sorted() where !name.hasPrefix(".") {
            let ext = (name as NSString).pathExtension.lowercased()
            if ["metal", "glsl", "frag", "h", "md"].contains(ext) || name == "preview.png" || name == "preview.jpg" {
                guard let s = size(name) else { continue }
                if ext != "md" && !name.hasPrefix("preview.") { sourceBytes += s } else if s > 2 * 1024 * 1024 { continue }
                out.append(name)
            }
        }
        if let e = m.entry {
            if size(e) == nil { diags.append(Diagnostic(message: "the entry \"\(e)\" isn't in the package", file: e)) }
            else if !out.contains(e) { out.append(e); sourceBytes += size(e) ?? 0 }
        }
        if sourceBytes > maxSourceBytes { diags.append(Diagnostic(message: "sources are \(sourceBytes / 1024) KB: at most \(maxSourceBytes / 1024) KB")) }
        for a in m.assets ?? [] {
            guard let s = size(a) else { diags.append(Diagnostic(message: "asset \"\(a)\" is missing", file: a)); continue }
            assetBytes += s
            out.append(a)
        }
        if assetBytes > maxAssetBytes { diags.append(Diagnostic(message: "assets are \(assetBytes / 1024 / 1024) MB: at most 8 MB")) }
        for c in m.clips ?? [] {
            guard isSafeRelativePath(c.file) else { diags.append(Diagnostic(message: "clip \"\(c.file)\" must be a file inside the package")); continue }
            guard let s = size(c.file) else { diags.append(Diagnostic(message: "clip \"\(c.file)\" is missing", file: c.file)); continue }
            clipBytes += s
            if !out.contains(c.file) { out.append(c.file) }
        }
        if let l = m.layers {
            if !isSafeRelativePath(l.file) { diags.append(Diagnostic(message: "layers \"\(l.file)\" must be a file inside the package")) }
            else if let s = size(l.file) {
                if !out.contains(l.file) { clipBytes += s; out.append(l.file) }
            } else { diags.append(Diagnostic(message: "layers video \"\(l.file)\" is missing", file: l.file)) }
        }
        if clipBytes > maxClipBytes { diags.append(Diagnostic(message: "clips are \(clipBytes / 1024 / 1024) MB: at most \(maxClipBytes / 1024 / 1024) MB")) }
        if !diags.isEmpty { throw CustomSceneError.invalid(diags) }
        return out
    }

    static func remove(id: String, store: URL) throws {
        guard isValidID(id) else { throw CustomSceneError.notFound("no scene \"\(id)\"") }
        let dir = storePackageDir(id: id, store: store)
        guard FileManager.default.fileExists(atPath: dir.path) else { throw CustomSceneError.notFound("no scene \"\(id)\"") }
        try FileManager.default.removeItem(at: dir)
        clearCaches(id: id)
    }

    /// Every installed package's manifest, by name.
    static func installed(store: URL) -> [CustomSceneManifest] {
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: scenesDir(store).path)) ?? []
        return dirs.filter(isValidID).compactMap { manifest(id: $0, store: store) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Manifest cache (the Inspector, FramePacing, WeatherLink read it many times a second)

    static let cacheLock = NSLock()
    private struct CachedManifest { var stamp: FileStamp?; var checked: CFAbsoluteTime; var manifest: CustomSceneManifest? }
    private static var manifestCache: [String: CachedManifest] = [:]

    /// The installed package's manifest (sanitized), re-read when scene.json changes (checked at
    /// most every half second).
    static func manifest(id: String, store: URL) -> CustomSceneManifest? {
        guard isValidID(id) else { return nil }
        let key = store.path + "|" + id
        let now = CFAbsoluteTimeGetCurrent()
        cacheLock.lock()
        if let c = manifestCache[key], now - c.checked < 0.5 { cacheLock.unlock(); return c.manifest }
        cacheLock.unlock()
        let path = packageDir(id: id, store: store).appendingPathComponent("scene.json").path
        let stamp = FileStamp(path: path)
        cacheLock.lock()
        if let c = manifestCache[key], c.stamp == stamp {
            manifestCache[key]?.checked = now
            cacheLock.unlock()
            return c.manifest
        }
        cacheLock.unlock()
        let m = stamp == nil ? nil : readManifest(packageAt: packageDir(id: id, store: store)).0
        cacheLock.lock()
        manifestCache[key] = CachedManifest(stamp: stamp, checked: now, manifest: m)
        if let m { knownByID[id] = m }
        cacheLock.unlock()
        return m
    }

    /// The last manifest read for `id` from any store (callers without a store: FramePacing,
    /// WeatherLink.followsLive). Filled by `manifest(id:store:)`.
    private static var knownByID: [String: CustomSceneManifest] = [:]
    static func knownManifest(id: String) -> CustomSceneManifest? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return knownByID[id]
    }

    /// Changes whenever the installed package's files do (thumbnail cache keys).
    static func revisionKey(id: String, store: URL) -> String {
        let dir = packageDir(id: id, store: store)
        let m = manifest(id: id, store: store)
        var parts = ["scene.json"] + (m?.entry.map { [$0] } ?? []) + (m?.assets ?? [])
        parts += m?.filmFiles ?? []
        return parts.map { rel -> String in
            guard let s = FileStamp(path: dir.appendingPathComponent(rel).path) else { return "-" }
            return "\(s.size).\(s.sec).\(s.nsec).\(s.inode)"
        }.joined(separator: "|")
    }

    static func clearCaches(id: String) {
        cacheLock.lock()
        manifestCache = manifestCache.filter { !$0.key.hasSuffix("|" + id) }
        cacheLock.unlock()
    }
}
