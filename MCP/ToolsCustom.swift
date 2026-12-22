//  ToolsCustom.swift — the MCP tools for custom shader scenes (CustomScenesAPI).

import Foundation

extension Toolbox {
    static let manifestSchema: JSONObject = [
        "type": "object",
        "description": "scene.json (contract §2). id is generated from name when omitted. Params map to ctx.p[0…15] in order; colours to ctx.colorA / colorB; inputs to ctx.input[0…7].",
        "properties": [
            "id": S.str("Optional: [a-z0-9-]{1,48}-<8 hex>. Omit to generate.", pattern: "^[a-z0-9-]{1,48}-[0-9a-f]{8}$"),
            "name": S.str("Display name.", max: 60),
            "author": S.str("Author."), "licence": S.str("Licence of the source (e.g. \"MIT\", \"CC BY 4.0\", \"own work\")."),
            "engine": S.obj(["id": S.str("metal, cells, or a pulled engine (list_engines)."), "version": S.str("e.g. \">=1\"")], required: ["id"]),
            "entry": S.str("Entry source file name (default scene.metal; scene.glsl for shadertoy).", pattern: "^[A-Za-z0-9._-]{1,64}$"),
            "fps": ["type": "integer", "enum": [15, 24, 30, 60], "description": "Frame rate (24/30 for calm scenes)."],
            "stepped": S.bool("Stepped time (ctx.t advances in whole frames at fps)."),
            "params": S.arr(S.obj(["key": S.str("Param key.", pattern: "^[a-z][A-Za-z0-9_]{0,31}$"), "label": S.str("UI label.", max: 32),
                                   "kind": S.str("slider, toggle or menu", enum: ["slider", "toggle", "menu"]),
                                   "min": S.num("slider min"), "max": S.num("slider max"), "default": S.num("default value (menu: index)"),
                                   "options": S.arr(S.str("option", max: 24), "menu options", min: 2, max: 12)],
                                  required: ["key", "label", "kind", "default"], extra: false), "Up to 16 params.", max: 16),
            "colors": S.obj(["a": S.obj(["label": S.str("Label", max: 24), "default": S.arr(S.num("0…1", min: 0, max: 1), "[r,g,b,a]", min: 3, max: 4)], required: ["label", "default"]),
                             "b": S.obj(["label": S.str("Label", max: 24), "default": S.arr(S.num("0…1", min: 0, max: 1), "[r,g,b,a]", min: 3, max: 4)], required: ["label", "default"])]),
            "uses": S.arr(S.str("what it reads", enum: ["sun", "weather", "music", "clock"]), "What the scene reacts to."),
            "inputs": S.arr(S.obj(["key": S.str("Input key (what bind_signal takes).", pattern: "^[a-z][A-Za-z0-9_]{0,31}$"),
                                   "label": S.str("UI label, e.g. \"Air quality\".", max: 40),
                                   "range": S.arr(S.num("bound"), "[low, high] in the input's units; ctx.input[i] is clamped to it.", min: 2, max: 2),
                                   "default": S.num("The value while the style hasn't connected it, or its signal is stale (inside range)."),
                                   "unit": S.str("Shown after the value (\"AQI\", \"°C\").", max: 12),
                                   "suggest": S.str("A built-in signal that fits, e.g. \"weather.tempC\" (the Inspector lists it first).", max: 40)],
                                  required: ["key", "label", "range", "default"], extra: false),
                            "Live inputs (engine >= 1.1 — set engine.version \">=1.1\"): ctx.input[0…7] in declared units (eased ~20 s, clamped; the default until a style connects a signal with bind_signal), ctx.inputLive[i] 0…1. Modulate colour, density or motion with them — never draw the value as a number (burn-in).", max: 8),
            "description": S.str("One or two sentences.", max: 400),
            "guides": S.arr(S.str("guide id"), "Guides it follows, e.g. [\"style/dotstudio\"]."),
        ],
        "required": ["name", "engine"],
        "additionalProperties": true,
    ]

    static let filesSchema: JSONObject = ["type": "object", "description": "Extra source files by relative name (e.g. {\"common.h\": \"…\"}).",
                                          "additionalProperties": ["type": "string"]]

    // MARK: Custom scenes

    var custom: [Tool] {
        [
            Tool(name: "list_engines", title: "List engines",
                 description: "Rendering engines for custom scenes: built-in (metal: write `float4 dsScene(float2 uv, DSContext ctx)` in Metal; cells: LED/pixel-panel scenes; film: looping video clips that follow the sun and weather, made with the Blender toolkit — film_status) and pullable ones (shadertoy: GLSL mainImage compatibility). Read an engine's guide (read_guide engines/<id>) before writing a scene for it.",
                 input: S.obj(["include_available": S.bool("Also list engines that can be pulled (needs the network).")]),
                 readOnly: true, idempotent: true, openWorld: true) { [unowned self] a in
                guard self.scenes.isAvailable else { throw ToolError(UnavailableCustomScenes.message) }
                let installed: [JSONObject] = self.scenes.engines().map {
                    ["id": $0.id, "version": $0.version, "kind": $0.kind, "builtIn": $0.builtIn, "summary": $0.summary, "guide": "engines/\($0.id)"]
                }
                var o: JSONObject = ["installed": installed]
                if (a["include_available"] as? Bool) == true {
                    o["available"] = try self.scenes.availableEngines().map {
                        ["id": $0.id, "version": $0.version, "summary": $0.summary, "sizeBytes": $0.size, "minApp": $0.minApp] as JSONObject
                    }
                }
                return .ok(installed.map { "- \($0["id"]!) v\($0["version"]!) (\($0["kind"]!))\(($0["builtIn"] as? Bool) == true ? ", built in" : "")" }.joined(separator: "\n"), o)
            },
            Tool(name: "pull_engine", title: "Pull an engine",
                 description: "Download and install an optional engine (e.g. \"shadertoy\") from DotStudio's engine index. Verified by sha256; engines are shader headers, translators and docs, never native code. Built-in engines (metal, cells, film) need no pull.",
                 input: S.obj(["id": S.str("Engine id from list_engines(include_available: true).", pattern: "^[a-z0-9-]{1,32}$")], required: ["id"]),
                 idempotent: true, openWorld: true) { [unowned self] a in
                let e = try self.scenes.pullEngine(id: a["id"] as! String)
                return .ok("Installed engine \(e.id) v\(e.version). Read its guide: read_guide(\"engines/\(e.id)\").",
                           ["id": e.id, "version": e.version, "kind": e.kind, "guide": "engines/\(e.id)"])
            },
            Tool(name: "list_custom_scenes", title: "List custom scenes",
                 description: "Installed custom scene packages (id, name, engine, params, colours, uses). Use one in a style with create_style effects: [{\"kind\": \"custom\", \"scene\": \"<id>\", \"params\": {…}}].",
                 input: S.obj([:]), readOnly: true, idempotent: true) { [unowned self] _ in
                guard self.scenes.isAvailable else { throw ToolError(UnavailableCustomScenes.message) }
                let m = self.scenes.installed()
                return .ok(m.isEmpty ? "No custom scenes installed." : m.map { "- \($0["id"] ?? "?"): \($0["name"] ?? "")" }.joined(separator: "\n"), ["scenes": m])
            },
            Tool(name: "validate_custom_scene", title: "Validate a custom scene",
                 description: "Check a scene package without installing it: manifest rules and a real shader compile, with diagnostics (line, column, message) and the source lines around each error, plus GPU ms at 5K when it compiles. Pass manifest + source, or `id` to re-check an installed one.",
                 input: S.obj(["manifest": Self.manifestSchema, "source": S.str("The entry file's source."), "files": Self.filesSchema,
                               "id": S.str("An installed scene id instead.")]),
                 readOnly: true, idempotent: true) { [unowned self] a in
                guard self.scenes.isAvailable else { throw ToolError(UnavailableCustomScenes.message) }
                if let id = a["id"] as? String {
                    let dir = try self.installedScene(id)
                    let src = self.entrySource(dir)
                    return self.reportResult(try self.scenes.validate(packageAt: dir), source: src, installed: nil)
                }
                guard let m = a["manifest"] as? JSONObject, let src = a["source"] as? String else { throw ToolError("Pass manifest + source, or id.") }
                let (dir, _) = try self.stage(m, source: src, files: a["files"] as? JSONObject, existingID: nil)
                defer { try? FileManager.default.removeItem(at: dir) }
                return self.reportResult(try self.scenes.validate(packageAt: dir), source: src, installed: nil)
            },
            Tool(name: "create_custom_scene", title: "Create a custom scene",
                 description: "Write a new scene as shader source (engine metal: `#include <DotStudio.h>` then `float4 dsScene(float2 uv, DSContext ctx)`; read_guide engines/<engine> first) plus its manifest. It's validated and compiled; on errors you get diagnostics to fix (nothing installed); on success it's installed and you get its id — then create_style with {\"kind\": \"custom\", \"scene\": id} and preview it. Follow style/dotstudio: slow, calm, dark-first, burn-in safe.",
                 input: S.obj(["manifest": Self.manifestSchema, "source": S.str("The entry file's source."), "files": Self.filesSchema],
                              required: ["manifest", "source"])) { [unowned self] a in
                guard self.scenes.isAvailable else { throw ToolError(UnavailableCustomScenes.message) }
                let m = a["manifest"] as! JSONObject, src = a["source"] as! String
                if let id = m["id"] as? String, self.scenes.installed().contains(where: { $0["id"] as? String == id }) {
                    throw ToolError("A scene with id \(id) is installed already: use update_custom_scene, or omit id for a new one.")
                }
                let (dir, _) = try self.stage(m, source: src, files: a["files"] as? JSONObject, existingID: nil)
                defer { try? FileManager.default.removeItem(at: dir) }
                let report = try self.scenes.validate(packageAt: dir)
                guard report.ok else { return self.reportResult(report, source: src, installed: nil) }
                let installed = try self.scenes.install(packageAt: dir)
                return self.reportResult(report, source: src, installed: installed)
            },
            Tool(name: "update_custom_scene", title: "Update a custom scene",
                 description: "Change an installed custom scene's source and/or manifest (same id). Validated first; the installed version is replaced only if the new one compiles. Styles using it pick up the change.",
                 input: S.obj(["id": S.str("Installed scene id."), "manifest": Self.manifestSchema, "source": S.str("New entry source."), "files": Self.filesSchema],
                              required: ["id"])) { [unowned self] a in
                guard self.scenes.isAvailable else { throw ToolError(UnavailableCustomScenes.message) }
                let id = a["id"] as! String
                let dir = try self.installedScene(id)
                guard let d = try? Data(contentsOf: dir.appendingPathComponent("scene.json")), var m = JSON.parse(d) as? JSONObject else {
                    throw ToolError("No installed scene \(id). list_custom_scenes shows them.")
                }
                if let nm = a["manifest"] as? JSONObject { for (k, v) in nm where k != "id" { m[k] = v } }
                m["id"] = id
                let src = a["source"] as? String ?? self.entrySource(dir)
                let (stage, _) = try self.stage(m, source: src, files: a["files"] as? JSONObject, existingID: id, copyFrom: dir)
                defer { try? FileManager.default.removeItem(at: stage) }
                let report = try self.scenes.validate(packageAt: stage)
                guard report.ok else { return self.reportResult(report, source: src, installed: nil) }
                return self.reportResult(report, source: src, installed: try self.scenes.install(packageAt: stage))
            },
        ]
    }

    /// One declared input, for tool output.
    static func inputJSON(_ inp: CustomSceneManifest.Input, index: Int) -> JSONObject {
        var o: JSONObject = ["key": inp.key, "label": inp.label, "range": [inp.lo, inp.hi], "default": inp.def, "index": index]
        if let u = inp.unit { o["unit"] = u }
        if let s = inp.suggest { o["suggest"] = s }
        return o
    }

    /// An installed scene's folder, by its id (never a path to somewhere else).
    func installedScene(_ id: String) throws -> URL {
        let dir = AIStore.scenesDir(store).appendingPathComponent(id)
        guard CustomScenes.isValidID(id), FileManager.default.fileExists(atPath: dir.path) else {
            throw ToolError("No installed scene \(id). list_custom_scenes shows them.")
        }
        return dir
    }

    /// Whether a folder is a link or has one anywhere inside.
    static func hasLinks(_ dir: URL) -> Bool {
        let fm = FileManager.default
        func isLink(_ path: String) -> Bool {
            (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeSymbolicLink
        }
        if isLink(dir.path) { return true }
        guard let all = fm.enumerator(atPath: dir.path) else { return false }
        for case let rel as String in all where isLink(dir.path + "/" + rel) { return true }
        return false
    }

    /// A source file's name in a package: inside it, and never the manifest's (however spelled).
    static func isSourceName(_ name: String) -> Bool {
        CustomScenes.isSafeRelativePath(name) && name.lowercased() != "scene.json"
    }

    func entrySource(_ dir: URL) -> String {
        let m = (try? Data(contentsOf: dir.appendingPathComponent("scene.json"))).flatMap { JSON.parse($0) as? JSONObject } ?? [:]
        let entry = m["entry"] as? String ?? "scene.metal"
        guard Self.isSourceName(entry) else { return "" }
        return (try? String(contentsOf: dir.appendingPathComponent(entry), encoding: .utf8)) ?? ""
    }

    /// Manifest rules beyond the schema (ranges, defaults, engines), then a package folder in
    /// <store>/.staging (inside the store, so the engine side and a sandboxed reader agree).
    func stage(_ manifest: JSONObject, source: String, files: JSONObject?, existingID: String?, copyFrom: URL? = nil) throws -> (URL, String) {
        var m = manifest
        var problems: [String] = []
        let engine = (m["engine"] as? JSONObject)?["id"] as? String ?? ""
        let engines = scenes.engines().map(\.id)
        if !engines.contains(engine) {
            problems.append("engine \"\(engine)\" isn't installed (have: \(engines.joined(separator: ", "))). pull_engine it first if it's pullable.")
        }
        for (i, p) in (m["params"] as? [JSONObject] ?? []).enumerated() {
            let kind = p["kind"] as? String ?? "slider"
            let def = (p["default"] as? NSNumber)?.doubleValue ?? 0
            switch kind {
            case "slider":
                guard let mn = (p["min"] as? NSNumber)?.doubleValue, let mx = (p["max"] as? NSNumber)?.doubleValue else {
                    problems.append("params[\(i)]: a slider needs min and max"); continue
                }
                if mn >= mx { problems.append("params[\(i)]: min must be below max") }
                if def < mn || def > mx { problems.append("params[\(i)]: default \(Schema.fmt(def)) is outside \(Schema.fmt(mn))…\(Schema.fmt(mx))") }
            case "toggle":
                if def != 0 && def != 1 { problems.append("params[\(i)]: a toggle's default is 0 or 1") }
            default:
                let n = (p["options"] as? [Any])?.count ?? 0
                if n < 2 { problems.append("params[\(i)]: a menu needs 2+ options") }
                if def < 0 || def >= Double(max(n, 1)) || def != def.rounded() { problems.append("params[\(i)]: a menu's default is an option index 0…\(max(n - 1, 0))") }
            }
        }
        let keys = (m["params"] as? [JSONObject] ?? []).compactMap { $0["key"] as? String }
        if Set(keys).count != keys.count { problems.append("param keys must be unique") }
        if source.utf8.count > CustomScenes.maxSourceBytes { problems.append("source is over \(CustomScenes.maxSourceBytes / 1024) KB") }
        var extra: [(String, String)] = []
        for (name, v) in files ?? [:] {
            guard let text = v as? String else { problems.append("files.\(name) must be a string"); continue }
            if name.range(of: "^[A-Za-z0-9._-]{1,64}(/[A-Za-z0-9._-]{1,64})?$", options: .regularExpression) == nil || !Self.isSourceName(name) {
                problems.append("files: \"\(name)\" isn't an allowed file name"); continue
            }
            extra.append((name, text))
        }
        let entry = m["entry"] as? String ?? (engine == "shadertoy" ? "scene.glsl" : "scene.metal")
        if !Self.isSourceName(entry) { problems.append("entry \"\(entry)\" must be a source file inside the package") }
        guard problems.isEmpty else {
            throw ToolError("The manifest needs fixing:\n- " + problems.joined(separator: "\n- "), details: ["problems": problems])
        }
        let id: String
        if let e = existingID { id = e } else if let given = m["id"] as? String { id = given } else {
            let slug = (m["name"] as? String ?? "scene").lowercased().unicodeScalars
                .map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? String($0) : "-" }.joined()
                .split(separator: "-").joined(separator: "-")
            id = String((slug.isEmpty ? "scene" : slug).prefix(48)) + "-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        }
        m["id"] = id
        m["format"] = m["format"] ?? 1
        m["entry"] = entry
        let dir = store.appendingPathComponent(".staging", isDirectory: true).appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        if let copyFrom { try fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: copyFrom, to: dir) }
        else { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        // (Checked on the copy: a write through a link would land outside it.)
        if Self.hasLinks(dir) {
            try? fm.removeItem(atPath: dir.path)
            throw ToolError("The scene \(id) has links to other files in its folder, so it can't be edited here. Nothing was changed.")
        }
        try Data(source.utf8).write(to: dir.appendingPathComponent(entry))
        for (name, text) in extra {
            let u = dir.appendingPathComponent(name)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
        }
        // Last, so nothing else in the package can stand in for it.
        try JSON.data(m, pretty: true).write(to: dir.appendingPathComponent("scene.json"))
        return (dir, id)
    }

    func reportResult(_ r: CSReport, source: String, installed: String?) -> ToolResult {
        let lines = source.components(separatedBy: "\n")
        var text = r.ok ? "Compiles." : "Doesn't compile yet: \(r.diagnostics.filter { $0.severity == "error" }.count) error(s)."
        for d in r.diagnostics {
            text += "\n\(d.severity) \(d.file.map { "in \($0) " } ?? "")\(d.line.map { "line \($0)\(d.column.map { ":\($0)" } ?? "")" } ?? ""): \(d.message)"
            if d.file == nil, let l = d.line, l >= 1, l <= lines.count {          // (the entry's own lines)
                for n in max(1, l - 2)...min(lines.count, l + 2) { text += "\n  \(n == l ? ">" : " ")\(String(format: "%4d", n)) | \(lines[n - 1])" }
            }
        }
        for w in r.warnings { text += "\nwarning: \(w)" }
        if !r.inputs.isEmpty {
            text += "\nInputs (connect them with bind_signal; unconnected = default):"
            for (i, inp) in r.inputs.enumerated() {
                text += "\n  ctx.input[\(i)] \(inp.key) — \(inp.label), \(SignalValue.format(inp.lo))…\(SignalValue.format(inp.hi))\(RuleText.unitSuffix(inp.unit)), default \(SignalValue.format(inp.def))"
                    + (inp.suggest.map { ", suggests \($0)" } ?? "")
            }
            text += "\nInputs should move colour, density or motion — never draw the value as a number (burn-in)."
        }
        if let ms = r.gpuMsAt5K { text += String(format: "\nGPU ≈ %.2f ms per frame at 5K.", ms) }
        if let installed { text += "\nInstalled as \(installed). Use it: create_style(effects: [{\"kind\": \"custom\", \"scene\": \"\(installed)\"}])." }
        var o: JSONObject = ["ok": r.ok, "diagnostics": r.diagnostics.map(\.json), "warnings": r.warnings,
                             "inputs": r.inputs.enumerated().map { Self.inputJSON($1, index: $0) }]
        if let ms = r.gpuMsAt5K { o["gpuMsAt5K"] = ms }
        if let installed { o["id"] = installed }
        var res = ToolResult.ok(text, o)
        res.isError = !r.ok
        return res
    }
}
