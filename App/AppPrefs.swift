//  AppPrefs.swift — the app's own switches, kept outside the shared library.

import Foundation

// MARK: - App-level preferences

/// App-level switches that aren't part of the shared library (the saver never reads them).
/// UserDefaults normally. Under DOTSTUDIO_STORE_DIR (tests, UI shots, dev builds) they live in
/// `<store>/app-prefs.json` instead, so a dev instance never reads or writes the user's real
/// defaults; `ephemeral()` keeps them in memory only (UI shots).
final class AppPrefs {
    static let shared = AppPrefs()

    private var fileURL: URL?
    private var values: [String: Bool] = [:]
    private var inMemory = false

    private init() {
        if let dir = ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] {
            let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("app-prefs.json")
            fileURL = url
            values = (try? JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: url))) ?? [:]
        }
    }

    /// Never persist again (offscreen renders flip switches per render).
    func ephemeral() { inMemory = true }

    func bool(_ key: String, default fallback: Bool) -> Bool {
        if fileURL != nil || inMemory { return values[key] ?? fallback }
        return UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    func set(_ value: Bool, _ key: String) {
        if fileURL != nil || inMemory {
            values[key] = value
            guard !inMemory, let fileURL else { return }
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? enc.encode(values).write(to: fileURL, options: .atomic)
        } else {
            UserDefaults.standard.set(value, forKey: key)
        }
    }
}
