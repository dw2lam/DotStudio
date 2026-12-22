//  CustomSceneCompiler.swift — a scene package → Metal source → a render pipeline, at runtime.
//
//  The source handed to Metal's compiler is assembled from:
//    the prelude (this file: metal_stdlib, FXUniforms — EffectUniforms.h's layout, checked by
//    tools/gallery --checks against the Swift struct — and the fullscreen vertex function),
//    each engine's headers (its base engine's first), the package's entry (translated first for
//    glsl-source engines; package-local #includes inlined), and the engine's wrapper, which
//    defines `ds_fragment`. `#line` markers before each part make the compiler report errors in
//    the package's own files and line numbers, never the assembled source's.
//  Compiles happen off the main thread (a renderer never waits on one unless it's a tool), are
//  cached by the assembled source's SHA-256 per GPU (CustomScenePipelines), and a failure is remembered with its
//  diagnostics until the source changes. A pipeline whose command buffer faults on the GPU (a
//  timeout, a page fault) is disabled until the package is edited (CustomScenes.reportGPUFault).

import Foundation
import Metal
import CryptoKit

/// A package read and assembled, ready to compile (or why it can't be).
struct PreparedScene {
    let id: String
    let packageDir: URL
    let manifest: CustomSceneManifest
    let engine: EngineInfo?
    /// The assembled Metal source (nil: the package can't be compiled — see `diagnostics`).
    let source: String?
    /// SHA-256 of `source` (the pipeline cache's key).
    let hash: String
    /// Problems found before compiling (the manifest, a missing engine, the translator).
    let diagnostics: [Diagnostic]
    var kind: String { engine?.kind ?? "" }
    var isFilm: Bool { kind == "film" }
    var hasErrors: Bool { diagnostics.contains { $0.severity == .error } }
}

/// A compile's diagnostics, as an Error.
struct CompileFailure: Error {
    let diagnostics: [Diagnostic]
    init(_ d: [Diagnostic]) { diagnostics = d }
}

enum CustomSceneCompiler {
    /// FXUniforms as Metal sees it — the same layout as EffectUniforms.h (gallery --checks compares
    /// a compiled scene's buffer(0) reflection with MemoryLayout<FXUniforms>).
    static let prelude = """
    #include <metal_stdlib>
    using namespace metal;
    struct FXUniforms {
        float2 resolution; float time; int effect;
        float4 p0; float4 p1; float4 p2;
        float4 colorA; float4 colorB;
        float2 srcSize; int fillMode; int glyphCount;
        float4 clock; float4 date;
        float4 sun; float4 moon; float4 sky;
        float4 musicPal0; float4 musicPal1; float4 musicPal2; float4 music; float4 musicRect;
        float4 weather; float4 weather2; float4 weather3;
        float4 scene[16];
        float4 still;
    };
    struct DSVOut { float4 pos [[position]]; float2 uv; };
    vertex DSVOut ds_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        DSVOut o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv  = float2(p.x, 1.0 - p.y);
        return o;
    }

    """
    static let vertexFunction = "ds_vertex"
    static let fragmentFunction = "ds_fragment"

    // MARK: Preparing

    /// Reads and assembles the package at `dir` (installed or not).
    static func prepare(packageAt dir: URL, store: URL) -> PreparedScene {
        let (manifest, mdiags) = CustomScenes.readManifest(packageAt: dir)
        guard let m = manifest else {
            return PreparedScene(id: "", packageDir: dir, manifest: CustomSceneManifest(id: "", name: "", engine: .init(id: "", version: nil), entry: nil),
                                 engine: nil, source: nil, hash: "", diagnostics: mdiags)
        }
        var diags = mdiags
        do { _ = try CustomScenes.packageFiles(dir, manifest: m) } catch CustomSceneError.invalid(let d) { diags += d } catch {}
        guard let engine = CustomScenes.resolveEngine(m.engine, store: store) else {
            let have = CustomScenes.engines(store: store).map { "\($0.id) \($0.version)" }.joined(separator: ", ")
            diags.append(Diagnostic(message: "unknown engine \"\(m.engine.id)\"\(m.engine.version.map { " (\($0))" } ?? "") — installed: \(have.isEmpty ? "none" : have). A pullable engine installs with pullEngine.",
                                    file: "scene.json"))
            return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: nil, source: nil, hash: "", diagnostics: diags)
        }
        guard ["metal-source", "cells", "glsl-source", "film"].contains(engine.kind) else {
            diags.append(Diagnostic(message: "engine kind \"\(engine.kind)\" isn't supported by this build", file: "scene.json"))
            return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
        }
        if diags.contains(where: { $0.severity == .error }) {
            return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
        }
        var parts = [prelude]
        var headerNames = Set(["DotStudio.h"])
        // The engine chain: bases first.
        var chain: [EngineInfo] = [engine]
        var seen = Set([engine.id])
        while let b = chain.first?.manifest.base, chain.count < 4 {
            guard let be = CustomScenes.resolveEngine(b, store: store), seen.insert(be.id).inserted else {
                diags.append(Diagnostic(message: "engine \(engine.id) needs base engine \(b.id) \(b.version ?? ""), which isn't installed", file: "scene.json"))
                return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
            }
            chain.insert(be, at: 0)
        }
        parts.append("#define DS_ENGINE_\(engine.kind.uppercased().replacingOccurrences(of: "-", with: "_")) 1\n")
        // a film of light layers compiles the engine's layer shaders (variant clips: the lean one)
        if engine.kind == "film", m.layers != nil { parts.append("#define DS_FILM_LAYERS 1\n") }
        for e in chain {
            for h in e.manifest.headers ?? [] {
                guard CustomScenes.isSafeRelativePath(h), let text = try? String(contentsOf: e.url.appendingPathComponent(h), encoding: .utf8) else {
                    diags.append(Diagnostic(message: "engine \(e.id) \(e.version) is missing its header \(h)"))
                    return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
                }
                headerNames.insert((h as NSString).lastPathComponent)
                parts.append("#line 1 \"\(e.id)/\(h)\"\n" + text + "\n")
            }
        }
        // The package's source (a film has none: its engine's wrapper is the whole shader).
        let entry = m.entry ?? ""
        if let exts = engine.manifest.entryExtensions, !exts.isEmpty, engine.kind != "film",
           !exts.contains((entry as NSString).pathExtension.lowercased()) {
            diags.append(Diagnostic(message: "the \(engine.id) engine expects a .\(exts.joined(separator: " / ."))) entry, not \"\(entry)\" — is this the right engine?",
                                    severity: .warning, file: "scene.json"))
        }
        if engine.kind == "film" {
            // (falls through to the wrapper)
        } else if let raw = readText(dir, entry) {
            var body = raw
            if engine.kind == "glsl-source" {
                let t = GLSLTranslator.translate(raw, file: entry)
                body = t.source
                diags += t.diagnostics
            }
            var included = Set([entry])
            body = expandIncludes(body, file: entry, dir: dir, headerNames: headerNames, depth: 0, seen: &included, diags: &diags)
            parts.append("#line 1 \"\(entry)\"\n" + body + "\n")
        } else {
            diags.append(Diagnostic(message: "can't read the entry \"\(entry)\" (UTF-8 text)", file: entry))
            return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
        }
        // The wrapper.
        if let w = engine.manifest.wrapper {
            guard CustomScenes.isSafeRelativePath(w), let text = try? String(contentsOf: engine.url.appendingPathComponent(w), encoding: .utf8) else {
                diags.append(Diagnostic(message: "engine \(engine.id) \(engine.version) is missing its wrapper \(w)"))
                return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
            }
            parts.append("#line 1 \"\(engine.id)/\(w)\"\n" + text + "\n")
        }
        let source = parts.joined()
        let hash = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        if diags.contains(where: { $0.severity == .error }) {
            return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: nil, hash: "", diagnostics: diags)
        }
        return PreparedScene(id: m.id, packageDir: dir, manifest: m, engine: engine, source: source, hash: hash, diagnostics: diags)
    }

    private static func readText(_ dir: URL, _ rel: String) -> String? {
        guard CustomScenes.isSafeRelativePath(rel) else { return nil }
        let u = dir.appendingPathComponent(rel)
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path), (a[.type] as? FileAttributeType) == .typeRegular,
              ((a[.size] as? Int) ?? 0) <= CustomScenes.maxSourceBytes else { return nil }
        return try? String(contentsOf: u, encoding: .utf8)
    }

    /// Package-local `#include "file"` inlined (with #line markers), the engine's own headers
    /// (`#include <DotStudio.h>`) dropped — they're already in — line count kept.
    private static func expandIncludes(_ text: String, file: String, dir: URL, headerNames: Set<String>, depth: Int,
                                       seen: inout Set<String>, diags: inout [Diagnostic]) -> String {
        var out: [String] = []
        var lineNo = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNo += 1
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#"), let r = t.range(of: "^#\\s*include\\s*[<\"]([^>\"]+)[>\"]", options: .regularExpression) else {
                out.append(String(line)); continue
            }
            let inc = t[r]
            let name = inc.split(whereSeparator: { $0 == "<" || $0 == ">" || $0 == "\"" }).dropFirst().first.map(String.init) ?? ""
            let base = (name as NSString).lastPathComponent
            if headerNames.contains(base) { out.append("// (engine header \(base))"); continue }
            if inc.contains("<") {
                if name.hasPrefix("metal_") || name.hasPrefix("simd/") { out.append(String(line)) }
                else {
                    diags.append(Diagnostic(line: lineNo, column: 1, message: "#include <\(name)>: only the engine's headers and <metal_*> are available", severity: .error, file: file))
                    out.append("")
                }
                continue
            }
            guard depth < 4, CustomScenes.isSafeRelativePath(name), !seen.contains(name), let sub = readText(dir, name) else {
                diags.append(Diagnostic(line: lineNo, column: 1, message: "#include \"\(name)\": not a readable file of this package (or included twice)", severity: .error, file: file))
                out.append("")
                continue
            }
            seen.insert(name)
            let expanded = expandIncludes(sub, file: name, dir: dir, headerNames: headerNames, depth: depth + 1, seen: &seen, diags: &diags)
            out.append("#line 1 \"\(name)\"\n" + expanded + "\n#line \(lineNo + 1) \"\(file)\"")
        }
        return out.joined(separator: "\n")
    }

    // MARK: Diagnostics

    /// Metal's compiler log → diagnostics in the package's files. Lines from the engine's own
    /// headers keep their header's name; lines from the prelude say "engine".
    static func parseLog(_ log: String, prepared: PreparedScene) -> [Diagnostic] {
        var out: [Diagnostic] = []
        let re = try! NSRegularExpression(pattern: "^(.*?):(\\d+):(\\d+): (fatal error|error|warning|note): (.*)$", options: [.anchorsMatchLines])
        let ns = log as NSString
        for mt in re.matches(in: log, range: NSRange(location: 0, length: ns.length)) {
            var file = ns.substring(with: mt.range(at: 1))
            if let r = file.range(of: "program_source") { file = String(file[r]) }
            let line = Int(ns.substring(with: mt.range(at: 2))) ?? 0
            let col = Int(ns.substring(with: mt.range(at: 3))) ?? 0
            let sev = ns.substring(with: mt.range(at: 4))
            let msg = ns.substring(with: mt.range(at: 5))
            let severity: Diagnostic.Severity = sev.contains("error") ? .error : sev == "warning" ? .warning : .note
            if severity == .note && out.count > 40 { continue }
            let d = Diagnostic(line: line, column: col, message: msg, severity: severity,
                               file: file == "program_source" ? "engine" : file)
            if !out.contains(d) { out.append(d) }
            if out.count >= 60 { break }
        }
        if out.isEmpty, !log.isEmpty {
            out.append(Diagnostic(message: String(log.prefix(2000)), severity: .error))
        }
        return out
    }

    // MARK: Compiling

    static func compileOptions() -> MTLCompileOptions {
        let o = MTLCompileOptions()
        if #available(macOS 15.0, *) { o.mathMode = .fast } else { o.fastMathEnabled = true }
        return o
    }

    /// Compiles the prepared source into a pipeline for `format` (blocking: call off the main
    /// thread). Errors come back mapped to the package's lines.
    /// - fragment / extraFormats: another fragment function of the same source and its further
    ///   colour attachments (the film engine's layer-mix pass).
    static func build(_ p: PreparedScene, device: MTLDevice, format: MTLPixelFormat, fragment: String = fragmentFunction,
                      extraFormats: [MTLPixelFormat] = []) -> Result<MTLRenderPipelineState, CompileFailure> {
        guard let source = p.source, !p.hasErrors else {
            return .failure(CompileFailure(p.diagnostics.isEmpty ? [Diagnostic(message: "nothing to compile")] : p.diagnostics))
        }
        let lib: MTLLibrary
        do { lib = try device.makeLibrary(source: source, options: compileOptions()) } catch {
            let log = (error as NSError).userInfo[NSLocalizedDescriptionKey] as? String ?? "\(error)"
            return .failure(CompileFailure(parseLog(log, prepared: p)))
        }
        guard let v = lib.makeFunction(name: vertexFunction), let f = lib.makeFunction(name: fragment) else {
            return .failure(CompileFailure([Diagnostic(message: "the engine's wrapper defines no \(fragment)")]))
        }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = v
        d.fragmentFunction = f
        d.colorAttachments[0].pixelFormat = format
        for (i, x) in extraFormats.enumerated() { d.colorAttachments[i + 1].pixelFormat = x }
        do { return .success(try device.makeRenderPipelineState(descriptor: d)) } catch {
            return .failure(CompileFailure([Diagnostic(message: "pipeline: \(error.localizedDescription)")]))
        }
    }
}
