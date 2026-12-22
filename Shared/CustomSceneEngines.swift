//  CustomSceneEngines.swift — the engines that turn Custom Scene packages into pipelines
//  (CustomScenes.swift): engine.json, the built-in ones, and the ones pulled into the store.

import Foundation
import CryptoKit

/// engine.json.
struct EngineManifest: Codable, Equatable {
    var id: String
    var version: String
    /// metal-source, cells, glsl-source, film.
    var kind: String
    var name: String?
    var summary: String?
    /// Headers prepended (in order) before the package's source.
    var headers: [String]?
    /// The fragment function's source, appended after the package's (defines ds_fragment).
    var wrapper: String?
    /// Another engine whose headers come first (cells and shadertoy build on metal's DSContext).
    var base: CustomSceneManifest.EngineRequirement?
    /// Params the engine adds to every scene (cells: Render, Cell Size, Glow) → u.scene[8], ≤ 4.
    var params: [CustomSceneManifest.Param]?
    var entryExtensions: [String]?
    var guide: String?
    var examples: [String]?
    var minApp: String?
}

/// An engine this build can use: built in, or pulled into the store.
struct EngineInfo: Equatable {
    var id: String
    var version: String
    var kind: String
    var builtIn: Bool
    /// The engine's folder (engine.json, headers, guide, examples).
    var url: URL
    var manifest: EngineManifest

    var name: String { manifest.name ?? id }
    var summary: String { manifest.summary ?? "" }
    var guideURL: URL? { manifest.guide.map { url.appendingPathComponent($0) } }
    var exampleURLs: [URL] { (manifest.examples ?? []).map { url.appendingPathComponent($0, isDirectory: true) } }
    var minApp: String? { manifest.minApp }
    /// The params the engine adds (cells), at most 4.
    var engineParamSpecs: [ParamSpec] { (manifest.params ?? []).prefix(4).map(\.spec) }
}

/// One entry of engines-index.json (a GitHub release of dw2lam/DotStudio, tag `engines`).
struct EngineIndexEntry: Codable, Equatable {
    var id: String
    var version: String
    /// The engine bundle (.dsengine.json); relative to the index's own URL when not absolute.
    var url: String
    var sha256: String
    var size: Int
    var minApp: String?
    var summary: String?
}

/// engines-index.json.
struct EngineIndex: Codable, Equatable {
    var format: Int?
    var engines: [EngineIndexEntry]
}

/// A downloadable engine: its files, base64, in one JSON document (tools/engines/build-index.sh).
/// No archive format to unpack, so nothing can land outside the engine's folder.
struct EngineBundle: Codable {
    var format: Int
    var id: String
    var version: String
    var files: [String: String]
}

extension CustomScenes {
    // MARK: Engines

    /// The built-in engines' folder: Resources/Engines in the app and the saver; DOTSTUDIO_ENGINES_DIR
    /// overrides it (the tools put a copy next to their binary).
    static var builtInEnginesDir: URL? {
        if let s = ProcessInfo.processInfo.environment["DOTSTUDIO_ENGINES_DIR"], !s.isEmpty {
            return URL(fileURLWithPath: s, isDirectory: true)
        }
        for b in [Bundle(for: MetalRenderer.self), Bundle.main] {
            if let u = b.resourceURL?.appendingPathComponent("Engines", isDirectory: true),
               FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    private static func loadEngines(in dir: URL, builtIn: Bool) -> [EngineInfo] {
        let fm = FileManager.default
        var out: [EngineInfo] = []
        for id in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where !id.hasPrefix(".") {
            let idDir = dir.appendingPathComponent(id, isDirectory: true)
            for v in ((try? fm.contentsOfDirectory(atPath: idDir.path)) ?? []).sorted() where !v.hasPrefix(".") {
                let vDir = idDir.appendingPathComponent(v, isDirectory: true)
                guard let data = try? Data(contentsOf: vDir.appendingPathComponent("engine.json")),
                      let m = try? JSONDecoder().decode(EngineManifest.self, from: data),
                      m.id == id, m.version == v else { continue }
                out.append(EngineInfo(id: id, version: v, kind: m.kind, builtIn: builtIn, url: vDir, manifest: m))
            }
        }
        return out
    }

    private static var builtInCache: [EngineInfo]?

    /// Built-in engines, then the ones pulled into `store` (a pulled engine never shadows a
    /// built-in one of the same id).
    static func engines(store: URL) -> [EngineInfo] {
        cacheLock.lock()
        var builtIns = builtInCache
        cacheLock.unlock()
        if builtIns == nil {
            builtIns = builtInEnginesDir.map { loadEngines(in: $0, builtIn: true) } ?? []
            cacheLock.lock(); builtInCache = builtIns; cacheLock.unlock()
        }
        let ids = Set(builtIns!.map(\.id))
        let pulled = loadEngines(in: enginesDir(store), builtIn: false).filter { !ids.contains($0.id) }
        return builtIns! + pulled
    }

    /// The newest engine meeting `req`.
    static func resolveEngine(_ req: CustomSceneManifest.EngineRequirement, store: URL) -> EngineInfo? {
        engines(store: store).filter { $0.id == req.id && satisfies($0.version, req.version) }
            .max { compareVersions($0.version, $1.version) < 0 }
    }

    /// Dotted-integer comparison ("1.10" > "1.9").
    static func compareVersions(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    /// "1" (that major version), ">=1", "^1" (same major, at least), nil / "" / "*" (any).
    static func satisfies(_ version: String, _ requirement: String?) -> Bool {
        guard var r = requirement?.trimmingCharacters(in: .whitespaces), !r.isEmpty, r != "*" else { return true }
        if r.hasPrefix(">=") { r.removeFirst(2); return compareVersions(version, r.trimmingCharacters(in: .whitespaces)) >= 0 }
        if r.hasPrefix("^") {
            r.removeFirst()
            let major = r.split(separator: ".").first.map(String.init) ?? r
            return version.split(separator: ".").first.map(String.init) == major && compareVersions(version, r) >= 0
        }
        if r.hasPrefix("=") { r.removeFirst() }
        // "1" matches 1, 1.2, …; "1.2" matches exactly 1.2(.x)
        let want = r.split(separator: ".")
        let have = version.split(separator: ".")
        return have.count >= want.count && zip(have, want).allSatisfy { Int($0) == Int($1) }
    }

    /// This build's version (nil in the tools: then nothing is too new).
    static var appVersion: String? {
        for b in [Bundle.main, Bundle(for: MetalRenderer.self)] {
            if let v = b.infoDictionary?["CFBundleShortVersionString"] as? String, !v.isEmpty, !v.contains("$") { return v }
        }
        return nil
    }

    static func isCompatible(minApp: String?) -> Bool {
        guard let min = minApp, let app = appVersion else { return true }
        return compareVersions(app, min) >= 0
    }

    // MARK: Pullable engines

    /// engines-index.json, from `indexURL`.
    static func availableEngines() async throws -> [EngineIndexEntry] {
        let data = try await fetch(indexURL, limit: 1024 * 1024)
        do {
            return try JSONDecoder().decode(EngineIndex.self, from: data).engines
        } catch {
            throw CustomSceneError.download("engines-index.json isn't readable: \(error.localizedDescription)")
        }
    }

    /// Downloads the newest compatible version of engine `id`, verifies its size and SHA-256
    /// against the index, and installs it into `<store>/engines/<id>/<version>/`.
    @discardableResult
    static func pullEngine(id: String, store: URL) async throws -> EngineInfo {
        let index = try await availableEngines()
        guard let entry = index.filter({ $0.id == id && isCompatible(minApp: $0.minApp) })
                .max(by: { compareVersions($0.version, $1.version) < 0 }) else {
            throw CustomSceneError.engine("no engine \"\(id)\" for this version of DotStudio in the index")
        }
        if engines(store: store).contains(where: { $0.id == id && $0.builtIn }) {
            throw CustomSceneError.engine("\"\(id)\" is built in")
        }
        guard entry.size > 0, entry.size <= maxEngineBytes else { throw CustomSceneError.download("engine size \(entry.size) out of range") }
        let url = URL(string: entry.url, relativeTo: indexURL)?.absoluteURL ?? indexURL
        let data = try await fetch(url, limit: maxEngineBytes)
        guard data.count == entry.size else { throw CustomSceneError.download("size mismatch: \(data.count) bytes, the index says \(entry.size)") }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == entry.sha256.lowercased() else { throw CustomSceneError.download("SHA-256 mismatch: the download isn't the engine the index lists") }
        return try installEngineBundle(data, expecting: entry, store: store)
    }

    /// Unpacks a verified engine bundle into the store (atomically: a temp folder moved in).
    static func installEngineBundle(_ data: Data, expecting entry: EngineIndexEntry, store: URL) throws -> EngineInfo {
        guard let bundle = try? JSONDecoder().decode(EngineBundle.self, from: data), bundle.format == 1 else {
            throw CustomSceneError.download("not an engine bundle")
        }
        guard bundle.id == entry.id, bundle.version == entry.version,
              bundle.id.range(of: "^[a-z0-9-]{1,32}$", options: .regularExpression) != nil,
              bundle.version.range(of: "^[0-9]+(\\.[0-9]+){0,2}$", options: .regularExpression) != nil else {
            throw CustomSceneError.download("the bundle is \(bundle.id) \(bundle.version), not \(entry.id) \(entry.version)")
        }
        let allowed = Set(["json", "h", "metal", "md", "glsl", "txt", "png", "jpg"])
        let fm = FileManager.default
        let root = enginesDir(store).appendingPathComponent(bundle.id, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let tmp = root.appendingPathComponent(".pull-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        do {
            for (path, b64) in bundle.files {
                guard isSafeRelativePath(path, maxDepth: 4),
                      allowed.contains((path as NSString).pathExtension.lowercased()),
                      let bytes = Data(base64Encoded: b64) else {
                    throw CustomSceneError.download("the bundle has a file this build won't install: \(path)")
                }
                let dst = tmp.appendingPathComponent(path)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: dst)
            }
            guard let mdata = try? Data(contentsOf: tmp.appendingPathComponent("engine.json")),
                  let m = try? JSONDecoder().decode(EngineManifest.self, from: mdata),
                  m.id == bundle.id, m.version == bundle.version,
                  ["metal-source", "cells", "glsl-source", "film"].contains(m.kind) else {
                throw CustomSceneError.download("the bundle's engine.json is missing or doesn't match")
            }
            let dst = root.appendingPathComponent(bundle.version, isDirectory: true)
            if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: tmp) }
            else { try fm.moveItem(at: tmp, to: dst) }
            return EngineInfo(id: m.id, version: m.version, kind: m.kind, builtIn: false, url: dst, manifest: m)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    private static func fetch(_ url: URL, limit: Int) async throws -> Data {
        if url.isFileURL {
            guard let d = try? Data(contentsOf: url) else { throw CustomSceneError.download("can't read \(url.path)") }
            guard d.count <= limit else { throw CustomSceneError.download("\(url.lastPathComponent) is too large") }
            return d
        }
        guard url.scheme == "https" else { throw CustomSceneError.download("only https downloads: \(url)") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("DotStudio", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let h = response as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw CustomSceneError.download("HTTP \(h.statusCode) for \(url.lastPathComponent)")
        }
        guard data.count <= limit else { throw CustomSceneError.download("\(url.lastPathComponent) is too large") }
        return data
    }
}
