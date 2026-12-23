//  Shots.swift — headless gallery renderer. Triggered by the DOTSTUDIO_SHOTS env
//  var (an output directory): renders every screensaver to a PNG and exits. DOTSTUDIO_UI_SHOTS
//  does the same for the app's own screens (UIShots; the list is in ShotsCatalogue.swift).

import AppKit

enum Shots {
    static func run(outDir: String) {
        let store = SharedStore(role: .app)
        let lib = store.load() ?? DefaultPresets.makeLibrary()
        guard let renderer = MetalRenderer(pixelFormat: .bgra8Unorm, store: store) else { exit(1) }
        if let la = lib.locationLat, let lo = lib.locationLon { renderer.location = (la, lo) }
        else { renderer.location = (37.77, -122.42) }   // demo marker (San Francisco)
        let fm = FileManager.default
        try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        for preset in lib.presets {
            autoreleasepool {   // no event loop drains the pool here (see UIShots' render)
                guard let cg = renderer.renderThumbnail(preset: preset, source: lib.source,
                                                        width: 1600, height: 1000, time: 1.6) else { return }
                let rep = NSBitmapImageRep(cgImage: cg)
                guard let data = rep.representation(using: .png, properties: [:]) else { return }
                let name = preset.name.replacingOccurrences(of: " ", with: "-")
                let url = URL(fileURLWithPath: outDir).appendingPathComponent("\(name).png")
                try? data.write(to: url)
                FileHandle.standardOutput.write(Data("rendered \(preset.name)\n".utf8))
            }
        }
        exit(0)
    }
}

// MARK: - UI shots

import SwiftUI

/// Headless renders of every screen of the app, as a MATRIX for layout review:
/// window sizes × text sizes × (normal | stress data) × (light | dark).
///
/// Run with DOTSTUDIO_UI_SHOTS=<outdir>, ALWAYS paired with DOTSTUDIO_STORE_DIR=<fresh temp
/// dir> so the real library is never touched. Nothing is ever shown on screen: each render
/// is an NSHostingView in a borderless window parked far off-screen, never ordered in.
/// Metal views can't draw here, so previews use cached stills (DemoHooks.stillPreviews)
/// and Liquid Glass may show its material fallback — judge layout, not glass.
///
/// Files: <screen>@<W>x<H>[-<text>][-stress][-dark].png, plus manifest.tsv and index.html.
///   W×H    main-window screens: the window's CONTENT size (880x600 is the minimum).
///          Sheets, popovers, Settings, the menu: their natural size.
///   text   xl · xxxl · ax1 (none = the default size, .large). Only text set with
///          `.textRole` / `Font.scaled` / `@ScaledLength` responds — see Layout.swift.
///   stress very long style names, an 8+ style playlist, long effect stacks, long search
///          text and file names (the empty-library and zero-result screens render in both).
///   music  every screen starts "watching, nothing playing"; the music screens (names with
///          "music" or "nowplaying") play a fixture — DOTSTUDIO_MUSIC_FAKE=<dir>/playing.json from
///          tools/music-fixtures/make.sh, else a built-in sample track (MusicDemo.swift).
///
/// Narrowing (all optional; lists are comma-separated):
///   DOTSTUDIO_UI_ONLY=library,dest-       screens whose name contains any of these
///   DOTSTUDIO_UI_SIZES=880x600,1440x900   window sizes for main-window screens
///   DOTSTUDIO_UI_TEXT=default,ax1         default xl xxxl ax1 (also xs s m xxl ax2 ax3 ax4 ax5)
///   DOTSTUDIO_UI_STRESS=1 | both          stress data only | normal + stress (default: normal)
///   DOTSTUDIO_UI_APPEARANCE=light|dark|both   default: light, plus dark at 1440x900 (or the
///                                         natural size) with default text
///   DOTSTUDIO_APPEARANCE=console          the Console look (issue #6); default Classic — a
///                                         render never reads the saved Settings choice
///   DOTSTUDIO_UI_SETTLE=0.6               seconds each render settles before capture
///   DOTSTUDIO_UI_SCALE=3                  pixels per point of the PNGs (default: the display's)
///   DOTSTUDIO_UI_CHROME=1                 main-window screens in a titled window, captured with
///                                         its title bar and toolbar (New, MCP, Settings…)
///   DOTSTUDIO_UI_LIST=1                   print the screen names and exit
enum UIShots {
    static let windowSizes: [CGSize] = [CGSize(width: 880, height: 600), CGSize(width: 1100, height: 720),
                                        CGSize(width: 1440, height: 900), CGSize(width: 1920, height: 1200),
                                        CGSize(width: 2560, height: 1440)]
    /// The size that also renders in dark by default.
    static let referenceSize = CGSize(width: 1440, height: 900)

    static let textSizes: [(tag: String, size: DynamicTypeSize)] = [
        ("xs", .xSmall), ("s", .small), ("m", .medium), ("default", .large), ("xl", .xLarge),
        ("xxl", .xxLarge), ("xxxl", .xxxLarge), ("ax1", .accessibility1), ("ax2", .accessibility2),
        ("ax3", .accessibility3), ("ax4", .accessibility4), ("ax5", .accessibility5),
    ]
    static let defaultTextTags = ["default", "xl", "xxxl", "ax1"]

    private static let env = ProcessInfo.processInfo.environment

    static func run(outDir: String) {
        // Renders rewrite the library and wallpaper settings; never let them reach the real ones.
        let store = ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] ?? ""
        guard !store.isEmpty,
              URL(fileURLWithPath: store).standardizedFileURL.resolvingSymlinksInPath().path
                != SharedStore.sharedDir.standardizedFileURL.resolvingSymlinksInPath().path else {
            FileHandle.standardError.write(Data("ui shots: set DOTSTUDIO_STORE_DIR to a throwaway folder (never the real library)\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        AppPrefs.shared.ephemeral()   // renders flip menu-bar mode; never persist it
        let out = URL(fileURLWithPath: outDir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let model = AppModel()
        model.storeAlert = nil
        let updates = UpdateController()   // never starts Sparkle under UI shots
        // Real wallpaper settings (for the menu and Settings), but never started: with no
        // display hosts, `update` only records the choice. The gallery's wallpaper state
        // runs on an in-memory slot, so "Set as Wallpaper" can never open a desktop window.
        WallpaperController.shared.attach(model: model)
        DisplaySetupCenter.shared.attach(model: model)
        WallpaperSlot.shared.connect(.memory(initial: nil))
        DemoHooks.stillPreviews = true

        var normal = model.library
        guard !normal.presets.isEmpty else {
            FileHandle.standardError.write(Data("ui shots: the library is empty\n".utf8)); exit(1)
        }
        if normal.locationLat == nil { normal.locationLat = 37.77; normal.locationLon = -122.42 }

        let screens = catalogue()
        if env["DOTSTUDIO_UI_LIST"] != nil {
            FileHandle.standardOutput.write(Data((screens.map(\.name).joined(separator: "\n") + "\n").utf8))
            exit(0)
        }
        let only = list("DOTSTUDIO_UI_ONLY")
        let chosen = screens.filter { s in only.isEmpty || only.contains { s.name.contains($0) } }
        let sizes = list("DOTSTUDIO_UI_SIZES").compactMap(parseSize)
        let windowSizes = sizes.isEmpty ? Self.windowSizes : sizes
        let textTags = list("DOTSTUDIO_UI_TEXT").isEmpty ? defaultTextTags : list("DOTSTUDIO_UI_TEXT")
        let texts = textTags.compactMap { tag in textSizes.first { $0.tag == tag } }
        let stressModes: [Bool] = {
            switch env["DOTSTUDIO_UI_STRESS"] {
            case "both": return [false, true]
            case "1", "true", "yes", "only": return [true]
            default: return [false]
            }
        }()
        let settle = env["DOTSTUDIO_UI_SETTLE"].flatMap(Double.init) ?? 0.6

        let shooter = Shooter(model: model, updates: updates, settle: settle)
        var manifest: [Shot] = []
        let started = Date()

        for stress in stressModes {
            let stage = Stage(model: model, library: stress ? stressLibrary(from: normal) : normal, stress: stress)
            for screen in chosen {
                let frames: [CGSize?] = screen.frame.isWindow ? windowSizes.map { Optional($0) } : [nil]
                for windowSize in frames {
                    for text in texts {
                        let isReference = text.size == .large && (windowSize == nil || windowSize == referenceSize)
                        for dark in appearances(reference: isReference) {
                            stage.reset()
                            screen.prepare(stage)
                            guard let size = shooter.size(for: screen, windowSize: windowSize,
                                                          typeSize: text.size, view: screen.view(stage)) else { continue }
                            var file = "\(screen.name)@\(Int(size.width))x\(Int(size.height))"
                            if text.size != .large { file += "-\(text.tag)" }
                            if stress { file += "-stress" }
                            if dark { file += "-dark" }
                            file += ".png"
                            // Build the view after prepare() so it sees this render's state.
                            if shooter.render(screen.view(stage), size: size, typeSize: text.size, dark: dark,
                                              chrome: screen.frame.isWindow && env["DOTSTUDIO_UI_CHROME"] == "1",
                                              transparent: isLayer(screen.name),
                                              to: out.appendingPathComponent(file)) {
                                manifest.append(Shot(file: file, screen: screen.name, size: size, text: text.tag,
                                                     stress: stress, dark: dark))
                                FileHandle.standardOutput.write(Data("shot \(file)\n".utf8))
                            }
                        }
                    }
                }
            }
        }
        writeManifest(manifest, to: out)
        let secs = Int(Date().timeIntervalSince(started))
        FileHandle.standardOutput.write(Data("ui shots done: \(manifest.count) files in \(secs)s → \(out.path)\n".utf8))
        exit(0)
    }

    /// Says it's the key window (never ordered in, so it never takes the keyboard).
    private final class KeyLookingWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    // MARK: Stage

    /// The cast of styles each screen uses, picked once per data set, and the reset that
    /// puts the model back to a known state before every render.
    final class Stage {
        let model: AppModel
        let library: Library
        let stress: Bool

        let hero: UUID          // what plays (single lineup)
        let firstScene: UUID    // first tile of the grid
        let playlist: [UUID]    // a rotation: 4 styles, or 9 under stress (more than the card shows)
        let night: UUID
        let wallpaper: UUID
        let scene: UUID         // opened in the editor
        let look: UUID          // opened in the editor
        let searchText: String
        let noMatchText: String

        init(model: AppModel, library: Library, stress: Bool) {
            self.model = model
            self.library = library
            self.stress = stress
            let all = library.presets
            let scenes = all.filter(\.isScene)
            let looks = all.filter { !$0.isScene }
            func named(_ n: String) -> UUID? { all.first { $0.name == n }?.id }
            let first = all[0].id

            let hero = library.activeID ?? first
            self.hero = hero
            firstScene = scenes.first?.id ?? first
            let others = (scenes + looks).map(\.id).filter { $0 != hero }
            playlist = [hero] + others.prefix(stress ? 8 : 3)
            night = (stress ? named(UIShots.longNames[1]) : nil)
                ?? scenes.first { $0.id != hero }?.id ?? first
            wallpaper = (stress ? named(UIShots.longNames[2]) : nil)
                ?? scenes.dropFirst(2).first?.id ?? first
            scene = (stress ? named(UIShots.longNames[1]) : nil)
                ?? scenes.max { $0.effects.count < $1.effects.count }?.id ?? first
            look = (stress ? named(UIShots.stackName) : nil)
                ?? looks.max { $0.effects.count < $1.effects.count }?.id ?? first
            let heroName = all.first { $0.id == hero }?.name ?? ""
            searchText = stress ? "golden hour over the pacific extended director's cut"
                                : String(heroName.lowercased().split(separator: " ").first ?? "a")
            noMatchText = stress ? "a deliberately long search that matches nothing at all — no name, effect, pack or tag"
                                 : "zxqv"
        }

        func name(_ id: UUID) -> String { model.preset(id)?.name ?? "" }

        func reset() {
            model.library = library
            model.editingID = nil
            model.selectedID = hero
            model.showOnboarding = false
            DemoHooks.filter = nil
            DemoHooks.search = nil
            DemoHooks.hoverName = nil
            DemoHooks.expandAllEffects = false
            SyncMorphHook.progress = nil
            setup(.ready)
            DisplayRoster.shared.setDemo(false)
            DisplaySetupCenter.shared.resetForDemo()
            WallpaperSlot.shared.clearPins()
            WallpaperSlot.shared.stop()
            WallpaperController.shared.update { $0.enabled = false; $0.followsScreensaver = false; $0.displayStyles = [:] }
            MusicDemo.apply(.idle)   // watching, nothing playing (music screens set their own)
            MainActor.assumeIsolated { MusicNow.demoLyrics = nil }
            if WallpaperController.shared.userPaused { WallpaperController.shared.togglePause() }
            AppPresence.shared.menuBarMode = true   // the default (prefs are in-memory here)
            MenuHold.shared.setDemo()                // NotchTune isn't here
            if !WeatherService.shared.enabled { WeatherService.shared.enabled = true }
            AIConnect.shared.pinned = nil            // (the MCP popover screens pin their own)
            LoginItem.demoStatus = .off             // never SMAppService here (LoginItem.swift)
            LoginNudge.shared.setDemo(nil)
            LyricsNudge.shared.setDemo(false)
            SignalService.shared.setDemo(values: [:], rule: nil, statuses: [:])   // no When rule playing
            lineup([hero])
        }

        func lineup(_ ids: [UUID], night: UUID? = nil) {
            model.applyLineup(ScreensaverLineup(playlist: ids, night: night))
        }

        func setup(_ status: Installer.Status) {
            DemoHooks.setupOverride = status
            model.refreshSetupStatus()
        }

        func edit(_ id: UUID) {
            DemoHooks.expandAllEffects = true
            model.selectedID = id
            model.editingID = id
        }

        /// The Bounce style set to show a logo of `kind` (the text and the image under stress are
        /// long); its id.
        func bounce(_ kind: BounceLogoKind) -> UUID? {
            guard let i = model.library.presets.firstIndex(where: { $0.effects.first?.kind == .bounce }) else { return nil }
            var e = model.library.presets[i].effects[0]
            e.logoKind = kind == .builtIn ? nil : kind
            e.logoText = kind == .text ? (stress ? "Supercalifragilistic Studios International" : "David") : nil
            e.logoFile = nil
            if kind == .image {
                let name = "uishots-logo-badge.png"
                let url = model.store.mediaURL(name)
                if !FileManager.default.fileExists(atPath: url.path) { UIShots.writeTestLogo(to: url) }
                e.logoFile = name
            }
            model.library.presets[i].effects[0] = e
            return model.library.presets[i].id
        }

        /// The StandBy pack's built-in style `name`, added to the library if it isn't there; its id.
        func builtIn(_ name: String) -> UUID? {
            if let p = model.library.presets.first(where: { $0.name == name }) { return p.id }
            guard let p = SceneCatalog.standbyPresets.first(where: { $0.name == name }) else { return nil }
            model.library.presets.append(p)
            return p.id
        }

        func emptyLibrary() {
            model.library.presets = []
            model.selectedID = nil
        }

        func source(_ kind: String) -> SourceSpec {
            var s = library.source
            switch kind {
            case "photo":
                s.kind = .image
                s.mediaFilename = stress ? "Screenshot 2026-11-09 at 09.41.27 — Golden Hour over the Pacific, final FINAL v3 (edited).png" : nil
            case "video":
                s.kind = .video
                s.mediaFilename = stress ? "Drone footage of the coastline at dusk, 4K HDR, color graded, take 17.mov" : nil
            case "gradient":
                s.kind = .gradient
            default:
                s = .builtInPhotos
                if stress { s.mediaFilenames = (1...24).map { String(format: "IMG_%04d.HEIC", $0) } }
            }
            return s
        }
    }

    /// A made-up logo (a star in a ring, transparent around it) for the Bounce screens.
    static func writeTestLogo(to url: URL) {
        let W = 400, H = 400
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(CGColor(srgbRed: 0.10, green: 0.20, blue: 0.55, alpha: 1))
        c.fillEllipse(in: CGRect(x: 60, y: 60, width: 280, height: 280))
        c.setFillColor(CGColor(srgbRed: 1.0, green: 0.62, blue: 0.10, alpha: 1))
        c.move(to: CGPoint(x: 200, y: 320))
        for i in 1..<10 {
            let a = Double(i) * .pi / 5 + .pi / 2, r = i % 2 == 0 ? 120.0 : 50.0
            c.addLine(to: CGPoint(x: 200 + r * cos(a), y: 200 + r * sin(a)))
        }
        c.closePath(); c.fillPath()
        guard let cg = c.makeImage(),
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    // MARK: Stress data

    static let longNames = [
        "Golden Hour over the Pacific — extended director's cut edition",
        "Midnight Aurora Borealis Above the Frozen Lake (4K Remaster)",
        "Supercalifragilisticexpialidocious_UnbrokenStyleNameWithoutAnySpaces_2026",
        "Ünïcödé Ştyłe · 日本語のスタイル名 · mixed scripts and diacritics",
    ]
    static let stackName = "Every Effect at Once — a Look with far too many layers to read in one go"

    /// The normal library with long names (the playing style, the first scenes, the first
    /// Look), a Look stacking the longest-named effects, and layers on a renamed scene.
    private static func stressLibrary(from normal: Library) -> Library {
        var lib = normal
        var targets: [Int] = []
        if let a = lib.presets.firstIndex(where: { $0.id == lib.activeID }) { targets.append(a) }
        for (i, p) in lib.presets.enumerated() where p.isScene && !targets.contains(i) && targets.count < 3 {
            targets.append(i)
        }
        if let l = lib.presets.firstIndex(where: { !$0.isScene }) { targets.append(l) }
        for (n, i) in targets.enumerated() where n < longNames.count { lib.presets[i].name = longNames[n] }

        let longest = EffectKind.allCases.filter { !$0.isScene && !$0.isRetired }
            .sorted { $0.displayName.count > $1.displayName.count }
        if targets.count > 1 {   // the editor's stress scene: a scene with layers on top
            lib.presets[targets[1]].effects += longest.prefix(3).map { EffectInstance($0) }
        }
        var stack = Preset(name: stackName)
        stack.effects = longest.prefix(8).map { EffectInstance($0) }
        lib.presets.append(stack)
        return lib
    }

    // MARK: Rendering

    private final class Shooter {
        let model: AppModel
        let updates: UpdateController
        let settle: Double

        init(model: AppModel, updates: UpdateController, settle: Double) {
            self.model = model
            self.updates = updates
            self.settle = settle
        }

        private static let console = Appearance.effective(saved: .classic) == .console

        private func root(_ view: AnyView, width: CGFloat, height: CGFloat?, typeSize: DynamicTypeSize,
                          transparent: Bool = false) -> some View {
            view
                .frame(width: width, height: height)
                .adaptiveLayout()
                .environment(\.dynamicTypeSize, typeSize)
                // Classic unless DOTSTUDIO_APPEARANCE says otherwise: a render never reads the
                // owner's saved choice (Appearance.effective — the same rule ContentView uses).
                .environment(\.console, Self.console)
                .background(Self.console && !transparent ? ConsoleInk.chassis : .clear)
                .environmentObject(model)
                .environmentObject(updates)
        }

        /// The render size: the window's content size, a fixed sheet size, or the natural
        /// height of the view at its width.
        func size(for screen: Screen, windowSize: CGSize?, typeSize: DynamicTypeSize, view: AnyView) -> CGSize? {
            switch screen.frame {
            case .window: return windowSize
            case .fixed(let s): return s
            case .fit(let width, let minHeight):
                // Its own pool: the probe's view graph goes as soon as it has been measured.
                return autoreleasepool {
                    let probe = NSHostingView(rootView: root(view, width: width, height: nil, typeSize: typeSize)
                        .fixedSize(horizontal: false, vertical: true))
                    let h = probe.fittingSize.height
                    return CGSize(width: width, height: min(max(h.rounded(.up), minHeight), 4000))
                }
            }
        }

        /// One render per autorelease pool, its window closed and its hosting view detached
        /// before the pool drains. This loop runs from App.init, outside NSApplication's event
        /// loop (which is what normally drains autoreleased objects): without this, renders'
        /// windows, hosting views and SwiftUI graphs piled up until AttributeGraph aborted in
        /// grow_region after ~580 renders.
        /// - chrome: a titled window whose toolbar the view fills (its `.toolbar` items, as the
        ///   main window shows them), captured title bar and all (DOTSTUDIO_UI_CHROME=1).
        func render(_ view: AnyView, size: CGSize, typeSize: DynamicTypeSize, dark: Bool, chrome: Bool = false,
                    transparent: Bool = false, to url: URL) -> Bool {
            autoreleasepool {
                let host = NSHostingView(rootView: root(view, width: size.width, height: size.height, typeSize: typeSize,
                                                        transparent: transparent))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let style: NSWindow.StyleMask = chrome ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
                                                       : [.borderless]
                // (a part for the theme films draws as in the front window: AppKit's controls
                // show their accent only in a key window)
                let win = (transparent ? KeyLookingWindow.self : NSWindow.self)
                    .init(contentRect: CGRect(origin: CGPoint(x: -30000, y: -30000), size: size),
                          styleMask: style, backing: .buffered, defer: false)
                win.isReleasedWhenClosed = false
                win.appearance = host.appearance
                if transparent { win.isOpaque = false; win.backgroundColor = .clear }
                if chrome {
                    host.sceneBridgingOptions = [.toolbars, .title]
                    win.toolbarStyle = .unified
                }
                win.contentView = host
                host.frame = CGRect(origin: .zero, size: size)
                defer {
                    win.contentView = nil
                    win.close()   // never ordered in; closing drops it from NSApp.windows
                }
                let passes = 3
                for _ in 0..<passes {
                    host.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(settle / Double(passes)))
                }
                // (with chrome: the window's frame view — the title bar and toolbar over the content)
                let target: NSView = chrome ? (host.superview ?? host) : host
                target.layoutSubtreeIfNeeded()
                guard var rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return false }
                // DOTSTUDIO_UI_SCALE: a bitmap at that many pixels per point instead of the
                // display's (the same colour space), e.g. 3 for the theme films' close-ups
                if let s = UIShots.env["DOTSTUDIO_UI_SCALE"].flatMap(Double.init), s > 0,
                   let big = NSBitmapImageRep(bitmapDataPlanes: nil,
                                              pixelsWide: Int((target.bounds.width * s).rounded()),
                                              pixelsHigh: Int((target.bounds.height * s).rounded()),
                                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                              colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)?
                       .retagging(with: rep.colorSpace) {
                    big.size = target.bounds.size
                    rep = big
                }
                target.cacheDisplay(in: target.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else { return false }
                return (try? png.write(to: url)) != nil
            }
        }
    }

    // MARK: Options + manifest

    private struct Shot {
        let file: String
        let screen: String
        let size: CGSize
        let text: String
        let stress: Bool
        let dark: Bool
    }

    private static func list(_ key: String) -> [String] {
        (env[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func parseSize(_ s: String) -> CGSize? {
        let p = s.lowercased().split(separator: "x").compactMap { Double($0) }
        return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil
    }

    private static func appearances(reference: Bool) -> [Bool] {
        switch env["DOTSTUDIO_UI_APPEARANCE"] {
        case "dark": return [true]
        case "light": return [false]
        case "both": return [false, true]
        default: return reference ? [false, true] : [false]
        }
    }

    /// manifest.tsv (one row per file) and index.html (every file, grouped by screen).
    private static func writeManifest(_ shots: [Shot], to dir: URL) {
        var tsv = "file\tscreen\twidth\theight\ttext\tstress\tappearance\n"
        for s in shots {
            tsv += "\(s.file)\t\(s.screen)\t\(Int(s.size.width))\t\(Int(s.size.height))\t\(s.text)\t\(s.stress ? 1 : 0)\t\(s.dark ? "dark" : "light")\n"
        }
        try? tsv.write(to: dir.appendingPathComponent("manifest.tsv"), atomically: true, encoding: .utf8)

        var html = """
        <!doctype html><meta charset="utf-8"><title>DotStudio UI shots</title>
        <style>body{font:13px -apple-system,system-ui;margin:24px;background:#f4f4f6;color:#222}
        h2{margin:32px 0 8px;font-size:16px}.row{display:flex;flex-wrap:wrap;gap:16px;align-items:flex-start}
        figure{margin:0;max-width:480px}img{max-width:480px;width:100%;border:1px solid #0002;border-radius:6px;background:#fff}
        figcaption{font-size:11px;color:#666;margin-top:4px;word-break:break-all}</style>
        <h1>DotStudio UI shots</h1><p>\(shots.count) renders</p>
        """
        var seen: [String] = []
        for s in shots where !seen.contains(s.screen) { seen.append(s.screen) }
        for screen in seen {
            html += "<h2 id=\"\(screen)\">\(screen)</h2><div class=\"row\">"
            for s in shots where s.screen == screen {
                html += "<figure><a href=\"\(s.file)\"><img loading=\"lazy\" src=\"\(s.file)\"></a><figcaption>\(s.file)</figcaption></figure>"
            }
            html += "</div>"
        }
        try? html.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }
}
