//  DotStudioApp.swift — entry point for the playground app.

import SwiftUI
import Sparkle

@main
struct DotStudioApp: App {
    static let mainWindowID = "main"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel
    /// The live wallpaper (it outlives the main window).
    @StateObject private var wallpaper = WallpaperController.shared
    /// Dock app vs. menu-bar item, and the menu-bar item's visibility (AppPresence.swift).
    @StateObject private var presence = AppPresence.shared

    /// Sparkle auto-updates from GitHub Releases (app-side only — the saver never links Sparkle).
    @StateObject private var updates = UpdateController()

    init() {
        if ProcessInfo.processInfo.environment["DOTSTUDIO_DIAG"] != nil {
            // Headless storage check: prints what the app can do with its library folder, then exits.
            let store = SharedStore(role: .app)
            let fm = FileManager.default
            var out = "baseDir: \(store.baseDir.path)\n"
            out += "exists: \(fm.fileExists(atPath: store.baseDir.path)) writable: \(fm.isWritableFile(atPath: store.baseDir.path))\n"
            out += "library exists: \(fm.fileExists(atPath: store.libraryURL.path))\n"
            do {
                let probe = store.baseDir.appendingPathComponent(".probe")
                try Data("x".utf8).write(to: probe, options: .atomic)
                try fm.removeItem(at: probe)
                out += "probe write: OK\n"
            } catch { out += "probe write FAILED: \(error)\n" }
            FileHandle.standardOutput.write(Data(out.utf8))
            exit(0)
        }
        // Crash reporting first: a crash anywhere after this is recorded (CrashReporter.swift).
        CrashReporter.shared.start()
        #if DEBUG
        DebugCrash.runIfRequested()   // DOTSTUDIO_DEBUG_CRASH: the crash reporter's self-test
        CrashSelfTest.runIfRequested()
        KnobProbe.runIfRequested()      // DOTSTUDIO_KNOB_PROBE: a dial turns under the mouse in a reorderable List
        #endif
        if let dir = ProcessInfo.processInfo.environment["DOTSTUDIO_SHOTS"] {
            Shots.run(outDir: dir)   // renders the gallery and exits
        }
        if let dir = ProcessInfo.processInfo.environment["DOTSTUDIO_UI_SHOTS"] {
            UIShots.run(outDir: dir)  // renders the app's screens offscreen and exits
        }
        PerfProbe.runIfRequested()    // DOTSTUDIO_PERF_PROBE: headless cost measurements, then exits
        SignalKeychain.runSelfTestIfRequested()   // DOTSTUDIO_KEYCHAIN_SELFTEST: one test item, then exits
        ClickProbe.runIfRequested()   // DOTSTUDIO_CLICK_PROBE: the gallery's click paths, headless, then exits
        SetupCoach.runSelfTestIfRequested()   // DOTSTUDIO_COACH_SELFTEST: the coach overlay's click-through checks, then exits
        ConsoleMenuSelfTest.runIfRequested()  // DOTSTUDIO_MENU_SELFTEST: Retro's dropdown — rows, keys, mouse, VoiceOver — then exits
        WhatsNew.runSelfTestIfRequested()     // DOTSTUDIO_WHATSNEW_SELFTEST: changelog parser + the once-only rule, then exits
        RemoteSelfTest.runIfRequested()       // DOTSTUDIO_REMOTE_SELFTEST: every op against a real model, headless, then exits
        if ProcessInfo.processInfo.environment["DOTSTUDIO_MIGRATE_ONLY"] != nil {
            // Headless migration check (pair with DOTSTUDIO_STORE_DIR): migrates library.json
            // the way a launch does, saves it, prints a summary, exits.
            AppModel.migrateOnly()
        }
        // dotstudio-mcp writes library.json itself only while the app isn't running, under this
        // lock; the app holds it from loading the library until its AI bridge is open, so the
        // two never interleave (Shared/AI/AIBridge.swift). Never blocks a launch for long: when a
        // slow edit (a big video being copied in) still has it, AppModel's first save changes the
        // file, and that edit is then refused instead of written over it (SharedStore.save).
        let storeLock = StoreLock.acquire(store: SharedStore.appBaseDir, timeout: 5)
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        WallpaperController.shared.attach(model: model)   // restored in applicationDidFinishLaunching
        DisplaySetupCenter.shared.attach(model: model)    // display setups (DisplaysSettingsModel.swift)
        MusicLifecycle.shared.attach(model: model)        // started in applicationDidFinishLaunching
        LyricsWindows.shared.attach(store: model.store, library: model.$library)   // started there too
        LyricsWindows.shared.wallpaperShowsLyrics = { WallpaperController.shared.lyricsDisplays }
        WallpaperController.shared.onLyricsDisplays = { LyricsWindows.shared.wallpaperChanged() }
        WeatherService.shared.attach(model: model)        // started in applicationDidFinishLaunching
        SignalService.shared.attach(model: model)         // Signals + When rules (App/Signals); started there too
        AppPresence.shared.attach(model: model)
        RemoteHost.shared.attach(model: model)             // started in applicationDidFinishLaunching
        SetupGuidePanel.shared.attach(model: model)        // Help ▸ Set Up Screensaver… (SetupGuidePanel.swift)
        LoginNudge.shared.attach(model: model)             // started in applicationDidFinishLaunching
        LyricsNudge.shared.attach(model: model)            // (as is this)
        AIBridgeHost.shared.start(model: model)            // AI assistants' changes (AIBridgeHost.swift)
        // No socket (it couldn't be opened, e.g. a very long home folder path): dotstudio-mcp would
        // take the app for closed and edit the files under it, so the lock stays held until quit.
        if FileManager.default.fileExists(atPath: AIStore.socketURL(model.store.baseDir).path) { storeLock?.release() }
        // After an app update, silently refresh the installed .saver so the
        // screensaver actually gets the new code (takes effect next start).
        Installer.reinstallIfOutdated()
    }

    var body: some Scene {
        WindowGroup(id: DotStudioApp.mainWindowID) {
            ContentView()
                .environmentObject(model)
                .environmentObject(updates)
        }
        .windowStyle(.titleBar)
        // A double-clicked .dotstudiopreset goes to AppDelegate.application(_:open:), which
        // imports it and brings THE main window forward — not a new window per document.
        .handlesExternalEvents(matching: [])
        .opensAtLaunch(!MenuHold.inBackground)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Look") { model.addPreset() }
                    .keyboardShortcut("n")
                Menu("New Scene") {
                    ForEach(EffectKind.allCases.filter { $0.isScene && !$0.isRetired }, id: \.self) { kind in
                        Button(kind.displayName) { model.addScene(kind) }
                    }
                }
                Button("Add Built-in Styles") { model.addDemoPack() }
                Divider()
                Button("Import Style…") { model.importPresetsViaPanel() }
                    .keyboardShortcut("o")
                Button("Export Style…") { model.exportSelected() }
                    .keyboardShortcut("e")
                    .disabled(model.selectedID == nil)
                Divider()
                Button("Save Image…") { model.exportSelectedAsImage() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.selectedID == nil)
                Button("Set as Desktop Picture (Still)") { model.setSelectedAsWallpaper() }
                    .disabled(model.selectedID == nil)
            }
            CommandMenu("Style") {
                Button("Edit") { if let id = model.selectedID { model.edit(id) } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.selectedID == nil || model.editingID != nil)
                Button("Back to Library") { model.closeEditor() }
                    .disabled(model.editingID == nil)
                Divider()
                Button("Set as Screensaver") { if let id = model.selectedID { model.playAsScreensaver(id) } }
                    .disabled(model.selectedID == nil)
                Button("Preview Full Screen") {
                    if let id = model.editingID ?? model.selectedID, let p = model.preset(id) {
                        ScreensaverPreviewController.shared.present(
                            preset: p, source: model.library.source, store: model.store)
                    }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.selectedID == nil && model.editingID == nil)
                Divider()
                Button("Duplicate") { model.duplicateSelected() }
                    .keyboardShortcut("d")
                    .disabled(model.selectedID == nil)
            }
            CommandGroup(before: .help) {
                Button("Welcome to DotStudio…") { model.showOnboarding = true }
                Button("Set Up Screensaver…") { SetupGuidePanel.shared.show(model: model) }
                Divider()
                Button("Report a Problem…") { CrashReportPanel.shared.reportProblem() }
            }
            SettingsCommand()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.primaryAction() }
                    .disabled(!updates.canCheck)
            }
        }



        // Whenever menu-bar mode is on, a live wallpaper plays or lyrics windows are on (MenuBarMenu.swift).
        MenuBarExtra(isInserted: Binding(get: { presence.showsMenuBarItem }, set: { _ in })) {
            DotStudioMenu()
                .environmentObject(model)
                .environmentObject(updates)
        } label: {
            DotStudioMenuLabel()
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Settings is a page of the main window (so it works in full screen), not a window.
///
/// It also hands AppPresence SwiftUI's openWindow as the app's menus are built, which is at every launch:
/// a window can be opened though none has been and the menu bar item is away (NotchTune has its
/// controls). (It takes a command that's really there: SwiftUI never looks inside EmptyCommands.)
private struct SettingsCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = AppPresence.shared.register(openMainWindow: { openWindow(id: DotStudioApp.mainWindowID) }, fromMenus: true)
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { AppPresence.shared.showSettings() }
                .keyboardShortcut(",")
        }
    }
}

private extension Scene {
    /// Off: SwiftUI doesn't open this scene's window at launch (macOS 15; earlier, AppPresence puts it away).
    func opensAtLaunch(_ on: Bool) -> some Scene {
        if #available(macOS 15, *) {
            return defaultLaunchBehavior(on ? .automatic : .suppressed)
        } else {
            return self
        }
    }
}

/// App-level hooks SwiftUI doesn't expose. Window / Dock / menu-bar behaviour lives in
/// AppPresence; the live wallpaper must outlive the main window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        ColorMode.apply()   // Settings › General › Mode (Auto follows macOS)
        // Safe mode (two quick crashes in a row): no live wallpaper or lyrics windows until "Start Normally".
        if CrashReporter.shared.safeMode {
            NotificationCenter.default.addObserver(forName: CrashReporter.safeModeChanged, object: nil,
                                                   queue: .main) { _ in
                WallpaperController.shared.restore()
                LyricsWindows.shared.start()
            }
        } else {
            WallpaperController.shared.restore()
            LyricsWindows.shared.start()          // lyrics over the desktop / the lock screen (LyricsWindows.swift)
        }
        // The last session crashed: offer the report once the launch has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { CrashReportPanel.shared.presentPendingIfNeeded() }
        // Watch Spotify / Music while the library's music options (or a Now Playing style)
        // need it; re-applied on every library change (MusicLifecycle.swift).
        MusicLifecycle.shared.start()
        WeatherService.shared.start()             // live weather for the sea scenes (App/Weather)
        SignalService.shared.start()              // live signals + the When rules' decision (App/Signals)
        AppPresence.shared.didFinishLaunching()   // login launch → menu bar; else a regular Dock app
        RemoteHost.shared.start()                 // NotchTune can show the controls (App/Remote)
        // "Start at login?" once, when the wallpaper or music display is turned on (after the
        // restore above, so restoring never counts as turning on).
        LoginNudge.shared.start()
        LyricsNudge.shared.start()
        // The installed saver's pipelines, precompiled for this saver build / macOS / GPU (a few
        // seconds of background work after an update; otherwise a quick check). Delayed so it
        // never competes with the launch itself.
        Installer.refreshPipelineArchive(delay: 8)
        if DemoHooks.isActive { DemoHooks.applyAtLaunch() }
        // Opened from the disk image / Downloads (or translocated): offer, once, to move into
        // /Applications — updates and the login item need it there (MoveToApplications.swift).
        MoveToApplications.shared.offerIfNeeded()
    }

    /// AppPresence decides (menu-bar mode → menu bar; off → quit, unless a wallpaper plays or lyrics are on).
    /// AppKit's own rule counts the wallpaper's desktop windows and the status item's window
    /// as open windows, so it can't be relied on to fire.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A Dock click or a second launch: the main window, in front, with a Dock icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        !AppPresence.shared.reopen()
    }

    /// A double-clicked .dotstudiopreset (or any URL handed to the app): import, then show it.
    func application(_ application: NSApplication, open urls: [URL]) {
        AppPresence.shared.open(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Breadcrumbs.note("quit")
        AIBridgeHost.shared.stop()     // dotstudio-mcp edits the files from now on
        RemoteHost.shared.stop()
        LyricsWindows.shared.stop()
        MusicLifecycle.shared.stop()   // clears music.json: the saver shows no stale track
        WallpaperController.shared.shutdown()
    }
}
