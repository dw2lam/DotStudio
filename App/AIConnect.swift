//  AIConnect.swift — connecting AI assistants to DotStudio's MCP server (dotstudio-mcp, inside
//  this app): the state and actions Settings ▸ AI (AISettingsSection) and the library window's
//  MCP toolbar button share, so both show the same status and act the same way.

import AppKit
import SwiftUI

final class AIConnect: ObservableObject {
    static let shared = AIConnect()

    /// What the user lets the AI do (<store>/ai-settings.json).
    @Published private(set) var settings = AISettings()
    @Published private(set) var installedInDesktop = false
    /// `claude mcp add` wrote this helper into Claude Code's config (~/.claude.json, any scope).
    @Published private(set) var installedInClaudeCode = false
    var anyAssistantConnected: Bool { installedInDesktop || installedInClaudeCode }
    @Published private(set) var desktopStatus: String?
    @Published private(set) var desktopFailed = false
    /// Which copy button just copied ("code", "json", "config"), for its "Copied" title.
    @Published private(set) var copied: String?

    /// The helper every client launches.
    static var helperPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/dotstudio-mcp").path
    }

    /// The helper is in this copy of the app.
    var helperFound: Bool { FileManager.default.isExecutableFile(atPath: Self.helperPath) }

    /// Clients store the helper's path: it must survive the app being moved (not run from the
    /// disk image, Downloads or a translocated copy).
    var pathIsStable: Bool {
        if let pinned { return pinned.stable }
        let p = Bundle.main.bundlePath
        return p.hasPrefix("/Applications/") || p.hasPrefix(SharedStore.realHome.path + "/Applications/")
    }

    static var claudeCodeCommand: String { ClaudeDesktopConfig.claudeCodeCommand(command: helperPath) }

    // The how-to, shared by the MCP popover and Settings ▸ AI.
    static let restartHint = "Quit and reopen Claude Desktop. Claude Code picks DotStudio up in a new session. In Cursor, VS Code and other apps, paste the JSON into their MCP settings."
    static let examplePrompt = "Make me a calm ocean screensaver with a clock, and show me a preview."
    static let libraryHint = "New styles appear in your Library, ready to play. When the AI changes your screensaver or wallpaper, a small notice shows what it did, with Undo."
    static var configJSON: String { ClaudeDesktopConfig.snippet(command: helperPath) }
    /// The same JSON on one line, for showing in a small space (Copy still copies `configJSON`).
    static var configJSONCompact: String {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(configJSON.utf8)),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return configJSON }
        return String(decoding: data, as: UTF8.self)
    }

    // Blender: optional, recommended. With it the AI can make photoreal film scenes like Commute
    // (dotstudio-mcp's film tools, FilmPaths in MCP/Film.swift); DotStudio never installs it.
    static let blenderMinimum = "5.1"
    static let blenderDownload = URL(string: "https://www.blender.org/download/")!
    static let blenderHint = "Free, about 1 GB. With Blender, the AI can also make photoreal film scenes like Commute, rendered on your Mac. Everything else works without it."

    // The recommended setup and what to ask, shared by the MCP popover and Settings ▸ AI.
    static let assistantHint = "Claude Desktop or Claude Code is what DotStudio is tested with. Cursor, VS Code, Codex and other MCP apps work too."
    static let weatherHint = "Lets scenes follow your real weather: rain, snow, storms, fog. Uses your approximate location."
    /// What an assistant can do, with roughly how long each takes.
    static let abilities: [(title: String, detail: String)] = [
        ("A screensaver or wallpaper", "From DotStudio's scenes and looks. Seconds, with a preview."),
        ("A brand-new scene", "Written as a GPU shader and checked for speed and battery. About a minute."),
        ("A photoreal film scene", "Built in Blender. Stills take minutes; the moving loop renders in the background, often overnight. Needs Blender."),
        ("Your settings", "Which style plays where, per display, the schedule, weather and more."),
    ]
    static let examples = [
        "Make me a calm ocean screensaver with a clock, and show me a preview.",
        "Put something warm on my second display at night.",
        "Make a photoreal film scene of a rainy café window. Show me stills first.",
    ]

    /// Blender's version if installed (Applications or ~/Applications), from its Info.plist —
    /// never launches it. Same places dotstudio-mcp looks (FilmPaths.blenderApps).
    @Published private(set) var blenderVersion: String?
    @Published private(set) var blenderFound = false

    var blenderReady: Bool { blenderFound && Self.versionAtLeast(blenderVersion, Self.blenderMinimum) }

    var blenderStatus: String {
        if !blenderFound { return "Blender not installed" }
        if !blenderReady { return "Blender \(blenderVersion ?? "") found; film scenes need \(Self.blenderMinimum) or newer" }
        return "Blender \(blenderVersion ?? "") ready for film scenes"
    }

    func refreshBlender() {
        let apps = ["/Applications/Blender.app", SharedStore.realHome.path + "/Applications/Blender.app"]
        for app in apps where FileManager.default.isExecutableFile(atPath: app + "/Contents/MacOS/Blender") {
            blenderFound = true
            blenderVersion = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleShortVersionString"] as? String
            return
        }
        blenderFound = false
        blenderVersion = nil
    }

    func getBlender() { NSWorkspace.shared.open(Self.blenderDownload) }

    static func versionAtLeast(_ v: String?, _ min: String) -> Bool {
        guard let v else { return false }
        let a = v.split(separator: ".").compactMap { Int($0) }, b = min.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    /// Offscreen renders (UIShots) pin what the popover shows — connected apps, the app's
    /// location, Blender's version — instead of reading this Mac. nil = the real state.
    struct Pinned {
        var desktop = false
        var code = false
        var stable = true
        var blender: String? = AIConnect.blenderMinimum
    }
    var pinned: Pinned? {
        didSet {
            desktopStatus = nil
            desktopFailed = false
            copied = nil
            if let pinned {
                installedInDesktop = pinned.desktop
                installedInClaudeCode = pinned.code
                blenderFound = pinned.blender != nil
                blenderVersion = pinned.blender
            }
        }
    }

    /// Re-read the settings and whether Claude Desktop lists this helper (on appear).
    func refresh(store: URL) {
        settings = AISettings.load(store: store)
        if pinned != nil { return }
        installedInDesktop = ClaudeDesktopConfig.installedCommand() == Self.helperPath
        let codeConfig = SharedStore.realHome.appendingPathComponent(".claude.json")
        installedInClaudeCode = (try? String(contentsOf: codeConfig, encoding: .utf8))?.contains(Self.helperPath) ?? false
        refreshBlender()
    }

    func setAllowPlaybackChanges(_ on: Bool, store: URL) {
        settings.allowPlaybackChanges = on
        settings.save(store: store)
    }

    func allowPlaybackBinding(store: URL) -> Binding<Bool> {
        Binding(get: { self.settings.allowPlaybackChanges }, set: { self.setAllowPlaybackChanges($0, store: store) })
    }

    /// "Let AI add live data signals" (Signals; the AI never sees their keys either way).
    func allowSignalsBinding(store: URL) -> Binding<Bool> {
        Binding(get: { self.settings.allowSignals }, set: { self.settings.allowSignals = $0; self.settings.save(store: store) })
    }

    func addToDesktop() {
        switch ClaudeDesktopConfig.install(command: Self.helperPath) {
        case .success(.unchanged):
            desktopFailed = false
            desktopStatus = "Already added. Restart Claude Desktop if it doesn't list DotStudio."
        case .success(.added(let backup)):
            desktopFailed = false
            desktopStatus = "Added. Quit and reopen Claude Desktop to connect."
                + (backup != nil ? " Your previous settings were backed up next to the file." : "")
        case .failure(let f):
            desktopFailed = true
            desktopStatus = f.description
        }
        installedInDesktop = ClaudeDesktopConfig.installedCommand() == Self.helperPath
    }

    func revealDesktopConfig() {
        let url = ClaudeDesktopConfig.defaultURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func copy(_ s: String, _ tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copied = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if self?.copied == tag { self?.copied = nil } }
    }

    func openGuidesFolder(store: URL) {
        let dir = AIStore.guidesDir(store)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
