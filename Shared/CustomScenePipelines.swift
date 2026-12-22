//  CustomScenePipelines.swift — the Custom Scenes' compiled pipelines, kept per GPU and format for the whole
//  process.

import Foundation
import Metal

enum CustomScenePipelines {
    enum State: Equatable {
        case ready
        case building
        case failed([Diagnostic])
        /// Faulted on the GPU: off until the package changes.
        case disabled(String)
    }
    private enum Slot {
        case ready(MTLRenderPipelineState)
        case building(DispatchGroup)
        case failed([Diagnostic])
    }
    private static let lock = NSLock()
    private static var slots: [String: Slot] = [:]
    private static var disabled: [String: String] = [:]
    private static let queue = DispatchQueue(label: "com.davidlam.DotStudio.customscenes", qos: .userInitiated, attributes: .concurrent)

    private static func key(_ hash: String, _ device: MTLDevice, _ format: MTLPixelFormat,
                            _ fragment: String = CustomSceneCompiler.fragmentFunction) -> String {
        fragment == CustomSceneCompiler.fragmentFunction ? "\(device.registryID)/\(format.rawValue)/\(hash)"
            : "\(device.registryID)/\(format.rawValue)/\(fragment)/\(hash)"
    }

    /// The pipeline for `p`, if built. `wait`: build it on this thread (tools, validate);
    /// otherwise the build starts in the background and this returns nil until it's done.
    /// - fragment / extraFormats: another pipeline of the same source (CustomSceneCompiler.build).
    static func pipeline(_ p: PreparedScene, device: MTLDevice, format: MTLPixelFormat, wait: Bool,
                         fragment: String = CustomSceneCompiler.fragmentFunction,
                         extraFormats: [MTLPixelFormat] = []) -> MTLRenderPipelineState? {
        guard !p.hash.isEmpty, p.source != nil else { return nil }
        let k = key(p.hash, device, format, fragment)
        lock.lock()
        if disabled[p.hash] != nil { lock.unlock(); return nil }
        switch slots[k] {
        case .ready(let pso)?: lock.unlock(); return pso
        case .failed?: lock.unlock(); return nil
        case .building(let g)?:
            lock.unlock()
            guard wait else { return nil }
            g.wait()
            lock.lock(); defer { lock.unlock() }
            if case .ready(let pso)? = slots[k] { return pso }
            return nil
        case nil: break
        }
        let g = DispatchGroup()
        g.enter()
        slots[k] = .building(g)
        lock.unlock()
        let work = {
            let r = CustomSceneCompiler.build(p, device: device, format: format, fragment: fragment, extraFormats: extraFormats)
            lock.lock()
            switch r {
            case .success(let pso): slots[k] = .ready(pso)
            case .failure(let f): slots[k] = .failed(f.diagnostics)
            }
            lock.unlock()
            g.leave()
        }
        if wait { work(); return pipeline(p, device: device, format: format, wait: false, fragment: fragment, extraFormats: extraFormats) }
        queue.async(execute: work)
        return nil
    }

    static func state(_ p: PreparedScene, device: MTLDevice, format: MTLPixelFormat,
                      fragment: String = CustomSceneCompiler.fragmentFunction) -> State {
        if p.source == nil { return .failed(p.diagnostics) }
        lock.lock(); defer { lock.unlock() }
        if let r = disabled[p.hash] { return .disabled(r) }
        switch slots[key(p.hash, device, format, fragment)] {
        case .ready?: return .ready
        case .failed(let d)?: return .failed(d)
        default: return .building
        }
    }

    /// A command buffer that drew `hash` failed on the GPU: the scene is drawn by its stand-in
    /// until its source changes. The app (which can write the store) leaves a note in the package
    /// so a screensaver starting later skips it too.
    static func reportGPUFault(hash: String, packageDir: URL?, reason: String) {
        lock.lock()
        let first = disabled[hash] == nil
        disabled[hash] = reason
        lock.unlock()
        guard first, let dir = packageDir else { return }
        let note = ["hash": hash, "reason": reason, "at": ISO8601DateFormatter().string(from: Date())]
        if let d = try? JSONSerialization.data(withJSONObject: note) {
            try? d.write(to: dir.appendingPathComponent(".gpu-fault.json"), options: .atomic)
        }
    }

    /// Whether a fault note for exactly this source sits in the package.
    static func faultNoted(hash: String, packageDir: URL) -> String? {
        guard let d = try? Data(contentsOf: packageDir.appendingPathComponent(".gpu-fault.json")),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: String], o["hash"] == hash else { return nil }
        return o["reason"] ?? "faulted on the GPU"
    }

    /// The state of `hash` on whichever GPU / format built it (the Inspector's flag): ready if any
    /// build succeeded, failed with its diagnostics if one failed, else building (or never asked).
    static func anyState(_ hash: String) -> State {
        lock.lock(); defer { lock.unlock() }
        if let r = disabled[hash] { return .disabled(r) }
        var failed: [Diagnostic]?
        for (k, v) in slots where k.hasSuffix("/" + hash) {
            switch v {
            case .ready: return .ready
            case .failed(let d): failed = d
            case .building: break
            }
        }
        return failed.map { .failed($0) } ?? .building
    }

    static func markDisabled(hash: String, reason: String) {
        lock.lock(); disabled[hash] = reason; lock.unlock()
    }

    /// Frees every pipeline (the screensaver's teardown).
    static func purge() {
        lock.lock()
        slots = slots.filter { if case .building = $0.value { return true } else { return false } }
        lock.unlock()
    }
}
