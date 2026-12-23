//  RemoteStamp.swift — a short name for how a style's still looks: another when the style (or, for a
//  Look, the picture it filters) changes, the same from one launch to the next, so NotchTune can keep
//  the stills it has. The time, the weather and the song don't count.

import CryptoKit
import Foundation

struct RemoteStamps {
    private struct Entry {
        var preset: Preset
        var source: SourceSpec
        var files: [String]
        var stamp: String
    }
    private var known: [UUID: Entry] = [:]
    private let store: URL
    /// A new version may draw a style differently.
    private let build: String

    init(store: URL, build: String) {
        self.store = store
        self.build = build
    }

    /// Worked out once per version of a style.
    mutating func stamp(_ preset: Preset, source: SourceSpec) -> String {
        let files = preset.customSceneIDs.map { CustomScenes.revisionKey(id: $0, store: store) }
        if let e = known[preset.id], e.preset == preset, e.source == source, e.files == files { return e.stamp }
        let stamp = Self.make(preset, source: source, files: files, build: build)
        known[preset.id] = Entry(preset: preset, source: source, files: files, stamp: stamp)
        return stamp
    }

    /// Styles that are gone needn't be remembered.
    mutating func keep(_ ids: Set<UUID>) {
        if known.count > ids.count { known = known.filter { ids.contains($0.key) } }
    }

    static func make(_ preset: Preset, source: SourceSpec, files: [String], build: String) -> String {
        struct Content: Encodable {
            var preset: Preset
            var source: SourceSpec?
            var files: [String]
            var build: String
        }
        var p = preset
        // The name only matters where it picks the photo (Thumbnailer.thumbTime).
        if p.isScene || source.kind != .collection { p.name = "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let content = Content(preset: p, source: p.isScene ? nil : source, files: files, build: build)
        guard let data = try? encoder.encode(content) else { return "" }
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
