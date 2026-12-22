//  ToolsFilm.swift — the MCP tools for film scenes (FilmToolkitAPI, Film.swift): drafts, stills,
//  the long loop render and its jobs.

import Foundation

extension Toolbox {
    var filmTools: [Tool] {
        let variants = S.arr(S.str("variant", enum: ["day", "golden", "night", "rain"]), "Lighting/weather variants (default all four).", min: 1, max: 4)
        // render_film_loop also takes "layers": one render per light source, mixed live by the
        // film engine for every time of day and weather (docs/film-layers.md)
        let loopVariants = S.arr(S.str("variant", enum: ["layers", "day", "golden", "night", "rain"]),
                                 "\"layers\" (recommended: one render that DotStudio relights live for any time of day and weather — see read_guide film) and/or fixed variants (default: the draft's variants).",
                                 min: 1, max: 5)
        return [
            Tool(name: "film_status", title: "Film status",
                 description: "START HERE for film scenes (photoreal, ray-traced Blender renders played as seamless video loops). Reports Blender (installed? version — with install steps for the user if it's missing or too old; DotStudio never installs it), whether the film toolkit is installed (the film engine that plays the clips is built in), the GPU, recent film jobs, and the steps. Film scenes are big: stills take about a minute each, a loop hours, and clips are 150–250 MB per variant — tell the user before starting.",
                 input: S.obj([:]), readOnly: true, idempotent: true) { [unowned self] _ in
                let s = self.film.status()
                let jobs = FilmJobs.all(self.store).prefix(10).map { j -> JSONObject in
                    ["id": j.id, "kind": j.kind, "state": FilmJobs.state(self.store, j).0.rawValue]
                }
                let found = s.blenderPath.map { ($0, s.blenderVersion) }
                let advice = FilmPaths.installAdvice(found: found)
                var text = "Blender: \(s.blenderPath.map { "\($0) (\(s.blenderVersion ?? "version unknown"))" } ?? "not installed"). "
                text += "Film toolkit: \(s.toolkitPulled ? "installed v\(s.toolkitVersion ?? "?")" : "not installed"). GPU: \(s.gpu)."
                if let advice { text += "\n" + advice }
                if !s.notes.isEmpty { text += "\n" + s.notes.joined(separator: "\n") }
                text += "\nSteps: list_film_templates → create_film_scene → render_film_stills (approve) → render_film_loop → film_job_status → create_style."
                return .ok(text, ["available": self.film.isAvailable, "blender": s.blenderPath ?? NSNull(), "blenderVersion": s.blenderVersion ?? NSNull(),
                                  "blenderReady": advice == nil, "installAdvice": advice ?? NSNull(), "minimumBlender": FilmPaths.minimumBlender,
                                  "toolkitPulled": s.toolkitPulled, "gpu": s.gpu, "jobs": Array(jobs)])
            },
            Tool(name: "list_film_templates", title: "List film templates",
                 description: "The film scenes to start from (Commute — a train interior with an original penguin dozing in a suit — is the first): their variants (day/golden/night/rain), cameras, loop length, editable params with defaults, and the full starting spec. Film scenes are built by editing a template's spec, not from scratch.",
                 input: S.obj([:]), readOnly: true, idempotent: true) { [unowned self] _ in
                guard self.film.isAvailable else { throw ToolError(UnavailableFilmToolkit.message) }
                let t = self.film.templates()
                return .ok(t.isEmpty ? "No templates (the film toolkit isn't installed: film_status)." : t.map { "- \($0["id"] ?? "?"): \($0["summary"] ?? "")" }.joined(separator: "\n"),
                           ["templates": t])
            },
            Tool(name: "create_film_scene", title: "Create a film scene",
                 description: "Start a film scene draft from a template (list_film_templates), with your edits: params (the template's own, e.g. colours), variants, loop length, and the LOOK — bloom, halation (warm red-orange edge glow, like film stock) and live film grain (added by DotStudio at playback, never baked, so it doesn't loop; the scene package carries it as the default). Or pass a full `spec` in the toolkit's format. Validates; returns the draft id and its spec. Nothing renders yet. Read read_guide(\"film\") first (budgets, CC0-only assets, loop rules, original characters only).",
                 input: S.obj(["template": S.str("Template id (list_film_templates), e.g. \"commute\"."),
                               "spec": ["type": "object", "description": "A full spec instead of a template (toolkit format)."],
                               "name": S.str("Name for the scene.", max: 60),
                               "params": ["type": "object", "description": "Template params to change (merged into spec.params)."],
                               "variants": variants,
                               "loop_seconds": S.num("Loop length; whole-number periods of every motion must fit it (default: the template's).", min: 8, max: 120),
                               "look": FilmLook.schema,
                               "scene_files": ["type": "object", "maxProperties": 12,
                                               "description": "A NEW set instead of a template: the toolkit scene module's files by name — scene.py (ASSETS, VARIANTS, CAMERAS, build(ctx); see read_guide film and the toolkit's own docs), assets.json (CC0 refs only), optional helper .py modules. This is Python that Blender runs on the user's Mac when the draft is rendered. Use with `spec` whose `scene` is \"local\".",
                                               "additionalProperties": ["type": "string", "maxLength": 400_000]]])) { [unowned self] a in
                guard self.film.isAvailable else { throw ToolError(UnavailableFilmToolkit.message) }
                var spec: JSONObject
                if let s = a["spec"] as? JSONObject {
                    if a["template"] != nil { throw ToolError("Pass `template` or `spec`, not both.") }
                    spec = s
                } else if let tid = a["template"] as? String {
                    guard let t = self.film.templates().first(where: { $0["id"] as? String == tid }), let s = t["spec"] as? JSONObject else {
                        throw ToolError("No film template \"\(tid)\". list_film_templates shows them.")
                    }
                    spec = s
                } else { throw ToolError("Pass `template` (list_film_templates) or a full `spec`.") }
                spec = self.editFilmSpec(spec, a)
                let id = "film-" + String(UUID().uuidString.prefix(8)).lowercased()
                if let files = a["scene_files"] as? JSONObject {
                    guard files["scene.py"] is String else { throw ToolError("scene_files needs scene.py.") }
                    let dir = FilmPaths.draftsDir(self.store).appendingPathComponent(id).appendingPathComponent("scene")
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    for (name, v) in files {
                        guard name.range(of: "^[a-z][a-z0-9_]{0,40}\\.(py|json)$", options: .regularExpression) != nil, let text = v as? String else {
                            try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
                            throw ToolError("scene_files: \"\(name)\" isn't allowed (lowercase name.py / name.json, no folders).")
                        }
                        try Data(text.utf8).write(to: dir.appendingPathComponent(name))
                    }
                    spec["scene"] = "local"
                    spec["scene_dir"] = dir.path
                }
                let draftDir = FilmPaths.draftsDir(self.store).appendingPathComponent(id)
                do {
                    let res = try self.saveFilmDraft(spec, id: id, isNew: true)
                    if res.isError { try? FileManager.default.removeItem(at: draftDir) }   // nothing half-made stays
                    return res
                } catch {
                    try? FileManager.default.removeItem(at: draftDir)
                    throw error
                }
            },
            Tool(name: "get_film_scene", title: "Get a film scene draft",
                 description: "A film draft's current spec (to read before editing it), and its jobs.",
                 input: S.obj(["draft": S.str("Draft id.", pattern: "^film-[0-9a-f]{8}$")], required: ["draft"]),
                 readOnly: true, idempotent: true) { [unowned self] a in
                let draft = a["draft"] as! String
                let spec = JSON.parse(try Data(contentsOf: try self.draftSpecURL(draft))) as? JSONObject ?? [:]
                let jobs = FilmJobs.all(self.store).filter { $0.draft == draft }.map { j -> JSONObject in
                    ["id": j.id, "kind": j.kind, "state": FilmJobs.state(self.store, j).0.rawValue]
                }
                return .ok("Film draft \(draft).", ["draft": draft, "spec": spec, "jobs": jobs])
            },
            Tool(name: "update_film_scene", title: "Edit a film scene draft",
                 description: "Edit a film draft after looking at its stills: params, variants, loop length, look (bloom/halation/grain), or `spec_patch` (deep-merged into the spec; null removes a key). Re-validated; render_film_stills again to check.",
                 input: S.obj(["draft": S.str("Draft id.", pattern: "^film-[0-9a-f]{8}$"),
                               "name": S.str("New name.", max: 60),
                               "params": ["type": "object", "description": "Template params to change."],
                               "variants": variants,
                               "loop_seconds": S.num("Loop length.", min: 8, max: 120),
                               "look": FilmLook.schema,
                               "spec_patch": ["type": "object", "description": "Deep-merged into the spec."]],
                              required: ["draft"])) { [unowned self] a in
                guard self.film.isAvailable else { throw ToolError(UnavailableFilmToolkit.message) }
                let draft = a["draft"] as! String
                var spec = JSON.parse(try Data(contentsOf: try self.draftSpecURL(draft))) as? JSONObject ?? [:]
                if let p = a["spec_patch"] as? JSONObject { spec = Self.deepMerge(spec, p) }
                spec = self.editFilmSpec(spec, a)
                return try self.saveFilmDraft(spec, id: draft)
            },
            Tool(name: "render_film_stills", title: "Render film stills",
                 description: "RUNS CODE ON THE USER'S MAC: Blender runs the draft's Python scene module (the toolkit's own, or one an assistant wrote in `scene_files`) with the user's permissions and no sandbox, so it could read, change or delete files or use the network. If the draft has scene_files or a scene_dir, tell the user what the code does and ask before running it. Ray-traced (Cycles) stills of a film draft, one per variant, so the user can approve the base scene BEFORE the long loop render. Runs as a background job; waits up to `wait_seconds` (default 20) and returns the images if done, else the job id for film_job_status.",
                 input: S.obj(["draft": S.str("Draft id from create_film_scene.", pattern: "^film-[0-9a-f]{8}$"), "variants": variants,
                               "width": S.num("Default 1280.", min: 320, max: 3840, integer: true),
                               "height": S.num("Default 800 (16:10, like Mac displays).", min: 180, max: 2160, integer: true),
                               "samples": S.num("Cycles samples (default 64).", min: 1, max: 4096, integer: true),
                               "wait_seconds": S.num("How long to wait for the result (0–45, default 20).", min: 0, max: 45)],
                              required: ["draft"]), destructive: true, openWorld: true) { [unowned self] a in
                guard self.film.isAvailable else { throw ToolError(UnavailableFilmToolkit.message) }
                let draft = a["draft"] as! String
                let spec = try self.draftSpecURL(draft)
                let vs = a["variants"] as? [String] ?? self.draftVariants(spec)
                let job = try FilmJobs.start(store: self.store, kind: "stills", draft: draft, variants: vs) { out in
                    try self.film.stillsCommand(spec: spec, outDir: out, variants: vs,
                                                width: a["width"] as? Int ?? 1280, height: a["height"] as? Int ?? 800,
                                                samples: a["samples"] as? Int ?? 64)
                }
                let wait = min(max((a["wait_seconds"] as? NSNumber)?.doubleValue ?? 20, 0), 45)
                let deadline = Date().addingTimeInterval(wait)
                while FilmJobs.state(self.store, job).0 == .running && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
                return try self.jobStatus(job.id)
            },
            Tool(name: "render_film_loop", title: "Render a film loop",
                 description: "RUNS CODE ON THE USER'S MAC: Blender runs the draft's Python scene module (the toolkit's own, or one an assistant wrote in `scene_files`) with the user's permissions and no sandbox, so it could read, change or delete files or use the network. If the draft has scene_files or a scene_dir, tell the user what the code does and ask before running it. Start the long render: a seamless video loop per variant, or (recommended) \"layers\" — one render per light source that DotStudio relights live for every time of day and weather (Blender headless, nice'd, in the background — it keeps going if this chat ends). Check a layers render first with still_frame (minutes). Returns a job id at once; poll film_job_status (progress, ETA, log tail). When it finishes, the clips are packaged as a film scene and installed; its id goes into create_style {\"kind\": \"custom\", \"scene\": id}. Confirm with the user first: it can take hours and hundreds of MB.",
                 input: S.obj(["draft": S.str("Draft id.", pattern: "^film-[0-9a-f]{8}$"), "variants": loopVariants,
                               "seconds": S.num("Loop length (default: the draft's loop.seconds).", min: 4, max: 120),
                               "fps": ["type": "integer", "enum": [24, 30], "description": "Default: the draft's loop.fps (24 if unset)."],
                               "width": S.num("Default 1920 (16:10; DotStudio scales it to the display). With \"layers\" this is the TILE size: default 1600.", min: 640, max: 7680, integer: true),
                               "height": S.num("Default 1200; 1000 for a layers tile.", min: 360, max: 4320, integer: true),
                               "still_frame": S.num("Layers only: render just this frame — a relightable still in minutes (~1.5 min at 1600×1000) to check the light before the long loop.", min: 1, max: 100_000, integer: true),
                               "quality": S.str("draft, standard (default) or final", enum: ["draft", "standard", "final"])],
                              required: ["draft"]), destructive: true, openWorld: true) { [unowned self] a in
                guard self.film.isAvailable else { throw ToolError(UnavailableFilmToolkit.message) }
                let draft = a["draft"] as! String
                let spec = try self.draftSpecURL(draft)
                let vs = a["variants"] as? [String] ?? self.draftVariants(spec)
                let layered = vs.contains("layers")
                let stillFrame = a["still_frame"] as? Int
                if stillFrame != nil && !layered { throw ToolError("still_frame is for \"layers\" renders: add \"layers\" to variants.") }
                let job = try FilmJobs.start(store: self.store, kind: "loop", draft: draft, variants: vs) { out in
                    try self.film.loopCommand(spec: spec, outDir: out, variants: vs,
                                              seconds: (a["seconds"] as? NSNumber)?.doubleValue ?? self.draftLoopSeconds(spec), fps: a["fps"] as? Int ?? self.draftLoopFps(spec),
                                              width: a["width"] as? Int ?? (layered ? 1600 : 1920), height: a["height"] as? Int ?? (layered ? 1000 : 1200),
                                              quality: a["quality"] as? String ?? "standard", stillFrame: stillFrame)
                }
                return .ok("Started \(job.id) (\(vs.joined(separator: ", "))). It runs in the background; check film_job_status(job: \"\(job.id)\").",
                           ["job": job.id, "state": "running"])
            },
            Tool(name: "film_job_status", title: "Film job status",
                 description: "Progress of a film job: state (running/done/failed/cancelled), fraction, stage, ETA, the log's last lines; stills come back as images when done; a finished loop is installed as a film scene and its id returned. Without `job`, lists recent jobs.",
                 input: S.obj(["job": S.str("Job id.", pattern: "^[a-z0-9-]{1,64}$")]), readOnly: false, idempotent: true) { [unowned self] a in
                guard let id = a["job"] as? String else {
                    let jobs = FilmJobs.all(self.store).map { j -> JSONObject in ["id": j.id, "kind": j.kind, "draft": j.draft, "state": FilmJobs.state(self.store, j).0.rawValue] }
                    return .ok(jobs.isEmpty ? "No film jobs." : jobs.map { "- \($0["id"]!) \($0["kind"]!) \($0["state"]!)" }.joined(separator: "\n"), ["jobs": jobs])
                }
                return try self.jobStatus(id)
            },
            Tool(name: "cancel_film_job", title: "Cancel a film job",
                 description: "Stop a running film render (its whole process group). Partial output is kept in the job folder but nothing is installed.",
                 input: S.obj(["job": S.str("Job id.", pattern: "^[a-z0-9-]{1,64}$")], required: ["job"]), destructive: true, idempotent: true) { [unowned self] a in
                let job = try FilmJobs.load(self.store, a["job"] as! String)
                let (st, _) = FilmJobs.state(self.store, job)
                guard st == .running else { return .ok("\(job.id) isn't running (\(st.rawValue)).", ["job": job.id, "state": st.rawValue]) }
                FilmJobs.cancel(self.store, job)
                return .ok("Cancelled \(job.id).", ["job": job.id, "state": "cancelled"])
            },
        ]
    }

    /// The edits create/update_film_scene share: name, params, variants, loop length, look.
    func editFilmSpec(_ spec: JSONObject, _ a: JSONObject) -> JSONObject {
        var s = spec
        if let n = a["name"] as? String { s["name"] = n }
        if let p = a["params"] as? JSONObject { s["params"] = Self.deepMerge(s["params"] as? JSONObject ?? [:], p) }
        if let v = a["variants"] as? [String] {
            s["variants"] = v
            if let cur = s["variant"] as? String, !v.contains(cur) { s["variant"] = v[0] }
        }
        if let secs = (a["loop_seconds"] as? NSNumber)?.doubleValue {
            var loop = s["loop"] as? JSONObject ?? ["fps": 24]
            loop["seconds"] = secs
            s["loop"] = loop
        }
        s["look"] = FilmLook.merged(s["look"], a["look"])
        return s
    }

    func saveFilmDraft(_ spec: JSONObject, id: String, isNew: Bool = false) throws -> ToolResult {
        let r = film.validate(spec: spec)
        guard r.ok else { return reportResult(r, source: JSON.string(spec, pretty: true), installed: nil) }
        let dir = FilmPaths.draftsDir(store).appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSON.data(spec, pretty: true).write(to: dir.appendingPathComponent("spec.json"), options: .atomic)
        let look = spec["look"] as? JSONObject ?? [:]
        let lookText = ["bloom", "halation", "grain"].map { "\($0) \(Schema.fmt((look[$0] as? NSNumber)?.doubleValue ?? 0))" }.joined(separator: ", ")
        return .ok("\(isNew ? "Saved" : "Updated") film draft \(id) (\(spec["scene"] as? String ?? "custom"), look: \(lookText)). Next: render_film_stills(draft: \"\(id)\") and show the stills to the user before animating.",
                   ["draft": id, "spec": spec, "warnings": r.warnings])
    }

    func draftSpec(_ url: URL) -> JSONObject { (try? Data(contentsOf: url)).flatMap { JSON.parse($0) as? JSONObject } ?? [:] }
    func draftVariants(_ url: URL) -> [String] { draftSpec(url)["variants"] as? [String] ?? ["day", "golden", "night", "rain"] }
    func draftLoopFps(_ url: URL) -> Int {
        let f = ((draftSpec(url)["loop"] as? JSONObject)?["fps"] as? NSNumber)?.intValue
        return f == 30 ? 30 : 24
    }
    func draftLoopSeconds(_ url: URL) -> Double { ((draftSpec(url)["loop"] as? JSONObject)?["seconds"] as? NSNumber)?.doubleValue ?? 48 }

    static func deepMerge(_ base: JSONObject, _ patch: JSONObject) -> JSONObject {
        var out = base
        for (k, v) in patch {
            if v is NSNull { out[k] = nil }
            else if let pv = v as? JSONObject, let bv = out[k] as? JSONObject { out[k] = deepMerge(bv, pv) }
            else { out[k] = v }
        }
        return out
    }

    func draftSpecURL(_ draft: String) throws -> URL {
        let u = FilmPaths.draftsDir(store).appendingPathComponent(draft).appendingPathComponent("spec.json")
        guard FileManager.default.fileExists(atPath: u.path) else { throw ToolError("No film draft \(draft). create_film_scene makes one.") }
        return u
    }

    func jobStatus(_ id: String) throws -> ToolResult {
        var job = try FilmJobs.load(store, id)
        let jd = FilmJobs.dir(store, id)
        let (st, code) = FilmJobs.state(store, job)
        let prog = FilmJobs.progress(store, job)
        var o: JSONObject = ["job": id, "kind": job.kind, "draft": job.draft, "state": st.rawValue, "progress": prog,
                             "logTail": FilmJobs.logTail(store, job)]
        if let code { o["exitCode"] = code }
        var text = "\(id): \(st.rawValue)"
        if let f = (prog["fraction"] as? NSNumber)?.doubleValue { text += String(format: ", %.0f%%", f * 100) }
        if let s = prog["stage"] as? String { text += " — \(s)" }
        if let eta = (prog["eta_s"] as? NSNumber)?.doubleValue, st == .running { text += String(format: ", about %.0f min left", max(eta / 60, 0.1)) }
        var images: [Data] = []
        if st == .done, job.kind == "stills" {
            for v in job.variants {
                if let d = try? Data(contentsOf: jd.appendingPathComponent("out/\(v).png")) { images.append(d) }
            }
            text += ". \(images.count) still(s): \(job.variants.joined(separator: ", ")). Show them to the user; when the base scene is approved, render_film_loop."
        }
        if st == .done, job.kind == "loop" {
            if job.installedScene == nil, job.packageError == nil {
                do {
                    let spec = JSON.parse(try Data(contentsOf: try draftSpecURL(job.draft))) as? JSONObject ?? [:]
                    let pkg = store.appendingPathComponent(".staging/\(UUID().uuidString)")
                    let hex = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
                    defer { try? FileManager.default.removeItem(at: pkg) }
                    try film.package(loopOutput: jd.appendingPathComponent("out"), spec: spec, sceneID: "\(job.draft)-\(hex)", into: pkg)
                    job.installedScene = try scenes.install(packageAt: pkg)
                } catch let e as ToolError { job.packageError = e.message } catch { job.packageError = "\(error)" }
                FilmJobs.save(store, job)
            }
            if let s = job.installedScene {
                o["scene"] = s
                text += ". Installed film scene \(s): create_style(effects: [{\"kind\": \"custom\", \"scene\": \"\(s)\"}])."
            } else if let e = job.packageError {
                o["packageError"] = e
                text += ". Rendered, but packaging failed: \(e)"
            }
        }
        if st == .failed { text += ". Log tail:\n" + FilmJobs.logTail(store, job, lines: 12) }
        return ToolResult(text: text + (st == .failed || text.hasSuffix(".") ? "" : "."), structured: o, images: images, isError: false)
    }
}
