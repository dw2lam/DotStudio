//  Shots.swift — headless gallery renderer. Triggered by the DOTSTUDIO_SHOTS env
//  var (an output directory): renders every screensaver to a PNG and exits.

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
///          tools/music-fixtures/make.sh, else a built-in sample track (MusicDemo, MusicUI.swift).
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

    // MARK: Screens

    /// Settings › Music with Lyrics on, and the song's lyrics in one state.
    private enum LyricsShot: String, CaseIterable {
        case words, colours, phone, cover, searching, windows, checks, off

        func apply(_ model: AppModel) {
            MusicDemo.apply(self == .off ? .off : self == .checks ? .denied : .playing)
            let (style, status): (LyricsStyle, LyricsStatus?) = switch self {
            case .words: (.drift, .word)
            case .colours: (.stack, .line)
            case .phone: (.thread, .missing)
            case .cover: (.roam, .word)
            case .searching: (.web, .searching)
            case .windows: (.lens, .word)
            case .checks: (.terminal, .offline)
            case .off: (.drift, nil)
            }
            model.updateMusic { m in
                switch self {
                case .windows, .off: m.setDisplay(.off)
                default: m.setDisplay(.fullScreen); m.fullLayout = .lyrics
                }
            }
            model.updateLyrics { l in
                l.style = style
                switch self {
                case .words, .cover, .searching, .checks, .off: break
                case .colours:
                    l.backdrop = .albumArt; l.matchCover = false; l.size = 1.2
                    l.highlight = RGBA(0.45, 0.85, 1)
                case .phone: l.backdrop = .screensaver
                case .windows:
                    l.onLockScreen = true; l.whileUnlocked = true; l.windowBackdrop = .cover
                    l.pinned = [.lens, .constellation, .thread]
                    l.hiddenDisplays = [DisplayRoster.demoDisplay.key]
                }
            }
            if self == .windows { DisplayRoster.shared.setDemo(true) }
            MainActor.assumeIsolated {
                guard var d = MusicNow.shared.demo else { return }
                d.state.lyricsStatus = status
                if self == .colours { d.state.lyricsOffset = 0.25 }
                if self == .cover { d.artwork = LyricsDemo.artwork; d.state.palette = LyricsDemo.palette }
                // The song's own words (the verse's, later in the song and called by its name).
                let has = status == .word || status == .line
                MusicNow.demoLyrics = has ? LyricsTrack(lines: LyricsDemo.track.lines, timing: status == .line ? .line : .word, source: "LRCLIB") : nil
                MusicNow.shared.setDemo(d)
            }
        }
    }

    private struct Screen {
        enum Frame {
            /// A main-window screen: renders at every window size.
            case window
            /// A sheet or popover with its own fixed size.
            case fixed(CGSize)
            /// Natural height at a fixed width (Settings, menus, small editors).
            case fit(width: CGFloat, minHeight: CGFloat = 120)

            var isWindow: Bool { if case .window = self { return true } else { return false } }
        }

        let name: String
        let frame: Frame
        var prepare: (Stage) -> Void = { _ in }
        let view: (Stage) -> AnyView
    }

    /// Every screen, in review order. Names are stable: area teams narrow runs with
    /// DOTSTUDIO_UI_ONLY=<prefix> (library, dest-, editor-, add-, source-, playlist-,
    /// onboarding-, settings, menu-).
    private static func catalogue() -> [Screen] {
        let main: (Stage) -> AnyView = { _ in AnyView(ContentView()) }
        var s: [Screen] = []

        // Library (gallery)
        s.append(Screen(name: "library", frame: .window, view: main))
        s.append(Screen(name: "library-filtered", frame: .window,
                        prepare: { DemoHooks.filter = richestTag($0.model) }, view: main))
        s.append(Screen(name: "library-search", frame: .window,
                        prepare: { DemoHooks.search = $0.searchText }, view: main))
        s.append(Screen(name: "library-noresults", frame: .window,
                        prepare: { DemoHooks.search = $0.noMatchText }, view: main))
        s.append(Screen(name: "library-empty", frame: .window,
                        prepare: { $0.emptyLibrary() }, view: main))
        s.append(Screen(name: "library-empty-filtered", frame: .window,
                        prepare: { $0.emptyLibrary(); DemoHooks.filter = .scenes }, view: main))
        // Hover bar + every badge kind, on the first tile of the grid.
        s.append(Screen(name: "library-hover", frame: .window, prepare: { st in
            let first = st.firstScene
            st.lineup([first] + st.playlist.filter { $0 != first }.prefix(2), night: st.night)
            WallpaperSlot.shared.set(first)
            DemoHooks.hoverName = st.name(first)
        }, view: main))
        // A When rule playing (the card: "When: Snow day"): the first tile, which it plays, says
        // "When"; the second, the screensaver's own style, says nothing while the rule outranks it
        s.append(Screen(name: "library-when", frame: .window, prepare: { st in
            let scenes = st.model.library.presets.filter(\.isScene).map(\.id)
            st.lineup([scenes.count > 1 ? scenes[1] : st.hero])
            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.firstScene, active: true)
        }, view: main))
        // …a rule with two styles over a playlist: the one on screen says "When", the other only
        // shows the rule's symbol; the playlist's badges wait
        s.append(Screen(name: "library-when-two", frame: .window, prepare: { st in
            let scenes = st.model.library.presets.filter(\.isScene).map(\.id)
            st.lineup(st.playlist)
            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.firstScene, active: true)
            st.model.library.rules?[0].play = Array(scenes.prefix(2))
        }, view: main))

        // Destination cards (top of the gallery) in each state
        s.append(Screen(name: "dest-single", frame: .window, view: main))
        s.append(Screen(name: "dest-playlist", frame: .window,
                        prepare: { $0.lineup($0.playlist) }, view: main))
        s.append(Screen(name: "dest-night", frame: .window,
                        prepare: { $0.lineup([$0.hero], night: $0.night) }, view: main))
        s.append(Screen(name: "dest-notinstalled", frame: .window,
                        prepare: { $0.setup(.notInstalled) }, view: main))
        s.append(Screen(name: "dest-notchosen", frame: .window,
                        prepare: { $0.setup(.notChosen) }, view: main))
        s.append(Screen(name: "dest-wallpaper", frame: .window,
                        prepare: { WallpaperSlot.shared.set($0.wallpaper) }, view: main))
        // The Wallpaper card's transport (Play / Pause / Off) in each state, with the
        // thumbnails' glow (DestinationGlow): paused = the wallpaper's dim glow beside the
        // screensaver's full one; off = no glow on the wallpaper. (dest-notchosen: none on the
        // screensaver either; dest-sync-on: both lit.)
        // The README's gallery: a screensaver playlist, and Golden Hour as the live wallpaper.
        s.append(Screen(name: "dest-hero", frame: .window, prepare: { st in
            st.lineup(st.playlist)
            WallpaperSlot.shared.set(st.model.library.presets.first { $0.name == "Golden Hour" }?.id ?? st.wallpaper)
        }, view: main))
        s.append(Screen(name: "dest-wallpaper-paused", frame: .window, prepare: { st in
            WallpaperSlot.shared.set(st.wallpaper)
            WallpaperController.shared.togglePause()
        }, view: main))
        s.append(Screen(name: "dest-wallpaper-off", frame: .window, view: main))
        s.append(Screen(name: "dest-full", frame: .window, prepare: { st in
            st.lineup(st.playlist, night: st.night)
            WallpaperSlot.shared.set(st.wallpaper)
            st.setup(.notChosen)
        }, view: main))
        // Music on the Screensaver card (the card on the hero, the now-playing line) and the
        // Wallpaper card matching the screensaver. Every music screen is fixture-driven
        // (MusicDemo): DOTSTUDIO_MUSIC_FAKE=<tools/music-fixtures/make.sh dir>/playing.json,
        // else a built-in sample track without artwork.
        s.append(Screen(name: "dest-music", frame: .window, prepare: { st in
            MusicDemo.apply(.playing)
            WallpaperSlot.shared.set(st.wallpaper)
        }, view: main))
        s.append(Screen(name: "dest-music-denied", frame: .window,
                        prepare: { _ in MusicDemo.apply(.denied) }, view: main))
        // Show music: Full Screen with a song showing: the hero shows it over the Album Art
        // backdrop, as the saver does; the row's menu reads Full Screen.
        // Compact music at the middle positions (added 2026-11-27): the hero's own overlay.
        for (pos, tag) in [(MusicSpec.Corner.center, "center"), (.topCenter, "top-center"), (.bottomCenter, "bottom-center")] {
            s.append(Screen(name: "dest-music-compact-\(tag)", frame: .window, prepare: { st in
                MusicDemo.apply(.playing)
                var m = st.model.library.musicSettings; m.setDisplay(.corner); m.cardCorner = pos
                st.model.library.music = m
            }, view: main))
        }
        s.append(Screen(name: "dest-music-full", frame: .window, prepare: { st in
            MusicDemo.apply(.playing)
            var m = st.model.library.musicSettings; m.setDisplay(.fullScreen)
            st.model.library.music = m
        }, view: main))
        // The Screensaver card's "Show what's playing" menu, laid out as a column (menus can't
        // render offscreen): Full Screen with its Layout / Behind the Music sections, and Corner
        // with its Corner / Size sections.
        for (mode, tag) in [(MusicSpec.Display.fullScreen, "full"), (.corner, "corner")] {
            s.append(Screen(name: "dest-music-menu-\(tag)", frame: .fit(width: 240), prepare: { st in
                var m = st.model.library.musicSettings; m.setDisplay(mode)
                if mode == .fullScreen { m.fullLayout = .stage }
                st.model.library.music = m
            }, view: { st in AnyView(MenuPreview { NativeMenuItems(MusicDisplayMenu.entries(st.model)) }) }))
        }
        // The Wallpaper card synced while the screensaver rotates a playlist.
        s.append(Screen(name: "dest-wallpaper-synced", frame: .window, prepare: { st in
            st.lineup(st.playlist, night: st.night)
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true }
            WallpaperSlot.shared.set(st.model.nowPlayingID ?? st.hero)
            MusicDemo.apply(.playing)
        }, view: main))
        // The Wallpaper card while matching shows what follow mode would: the screensaver's
        // style right now (WallpaperController.currentPreset), not a style of its own.
        s.append(Screen(name: "dest-wallpaper-match", frame: .window, prepare: { st in
            st.lineup(st.playlist)
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true }
            WallpaperSlot.shared.set(st.model.nowPlayingID ?? st.hero)
        }, view: main))

        // The SYNC key (dual-zone climate panel): split, the morph frozen at 25 / 50 / 75 %
        // (SyncMorphHook — the wallpaper playing a style of its own, the screensaver a
        // rotating playlist), and merged (synced). The cards' playlist and night keys show.
        let syncSetup: (Stage) -> Void = { st in
            st.lineup(st.playlist, night: st.night)
            WallpaperController.shared.update { $0.presetID = st.wallpaper }
            WallpaperSlot.shared.set(st.wallpaper)
        }
        s.append(Screen(name: "dest-sync-off", frame: .window, prepare: syncSetup, view: main))
        for pct in [25, 50, 75] {
            s.append(Screen(name: "dest-sync-\(pct)", frame: .window, prepare: { st in
                syncSetup(st)
                SyncMorphHook.progress = CGFloat(pct) / 100
            }, view: main))
        }
        s.append(Screen(name: "dest-sync-on", frame: .window, prepare: { st in
            st.lineup(st.playlist, night: st.night)
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true; $0.presetID = st.wallpaper }
            WallpaperSlot.shared.set(st.model.nowPlayingID ?? st.hero)
        }, view: main))

        // Several displays (DisplayStyles.swift): a made-up second display, "LG HDR 4K", beside
        // the real one(s) — only the menus and cards see it. Same on all; the LG with a
        // screensaver and a wallpaper style of its own; synced (the LG's wallpaper follows its
        // screensaver style); the Displays menu; the tile's per-display submenus; the badges
        // on a hovered tile; and the menu-bar lines.
        let lg = DisplayRoster.demoDisplay
        s.append(Screen(name: "dest-displays-same", frame: .window, prepare: { st in
            DisplayRoster.shared.setDemo(true)
            WallpaperSlot.shared.set(st.wallpaper)
        }, view: main))
        s.append(Screen(name: "dest-displays", frame: .window, prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.night, on: lg)
            WallpaperSlot.shared.set(st.wallpaper)
            WallpaperSlot.shared.set(st.scene, on: lg)
        }, view: main))
        s.append(Screen(name: "dest-displays-synced", frame: .window, prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.lineup(st.playlist)
            st.model.setScreensaverStyle(st.night, on: lg)
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true }
            WallpaperSlot.shared.set(st.model.nowPlayingID ?? st.hero)
        }, view: main))
        s.append(Screen(name: "dest-displays-menu", frame: .fit(width: 320), prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.night, on: lg)
        }, view: { st in
            AnyView(MenuPreview {
                NativeMenuItems(DisplayStylesMenu.entries(st.model, displays: DisplayRoster.shared.displays,
                                                          pins: st.model.library.displayStyles ?? [:], set: { _, _ in }, clearAll: {}))
            })
        }))
        s.append(Screen(name: "tile-menu-displays", frame: .fit(width: 320), prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.firstScene, on: lg)
            WallpaperSlot.shared.set(st.wallpaper)
        }, view: { st in
            let id = st.firstScene
            let p = st.model.preset(id) ?? Preset(name: "?")
            return AnyView(MenuPreview {
                TileMenu(model: st.model, preset: p, lineup: st.model.screensaverLineup, confirmDelete: .constant(false))
                Divider()
                Text("Set as Screensaver on \u{25B8}").textRole(.calloutEmphasis)
                ChoiceColumn(choices: DisplayChoices.screensaver(id, model: st.model, displays: DisplayRoster.shared.displays))
                Text("Set as Wallpaper on \u{25B8}").textRole(.calloutEmphasis)
                ChoiceColumn(choices: DisplayChoices.wallpaper(id, model: st.model, slot: WallpaperSlot.shared,
                                                               displays: DisplayRoster.shared.displays))
            })
        }))
        s.append(Screen(name: "library-displays-hover", frame: .window, prepare: { st in
            DisplayRoster.shared.setDemo(true)
            let first = st.firstScene
            st.model.setScreensaverStyle(first, on: lg)
            WallpaperSlot.shared.set(st.wallpaper)
            WallpaperSlot.shared.set(first, on: lg)
            DemoHooks.hoverName = st.name(first)
        }, view: main))
        s.append(Screen(name: "menu-displays", frame: .fit(width: 320), prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.night, on: lg)
            WallpaperController.shared.update {
                $0.enabled = true; $0.presetID = st.wallpaper
                $0.displayStyles = [lg.key: DisplayPin(presetID: st.scene, name: lg.name)]
            }
        }, view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))

        // One display connected that still has a style of its own (an unplugged external, a
        // closed lid): the Displays keys, the hero, the badges and the menu all say what it
        // plays — its own screensaver style and its own wallpaper style.
        let alone: (Stage) -> Void = { st in
            DisplayRoster.shared.setDemoSingle()
            guard let d = DisplayRoster.shared.displays.first else { return }
            st.model.setScreensaverStyle(st.night, on: d)
            WallpaperSlot.shared.setShared(st.wallpaper)
            WallpaperSlot.shared.set(st.scene, on: d)
        }
        s.append(Screen(name: "dest-display-alone", frame: .window, prepare: alone, view: main))
        s.append(Screen(name: "menu-display-alone", frame: .fit(width: 320), prepare: { st in
            alone(st)
            guard let d = DisplayRoster.shared.displays.first else { return }
            WallpaperController.shared.update {
                $0.enabled = true; $0.presetID = st.wallpaper
                $0.displayStyles = [d.key: DisplayPin(presetID: st.scene, name: d.name)]
            }
        }, view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        s.append(Screen(name: "tile-menu-display-alone", frame: .fit(width: 320), prepare: alone, view: { st in
            let id = st.firstScene
            let p = st.model.preset(id) ?? Preset(name: "?")
            return AnyView(MenuPreview {
                TileMenu(model: st.model, preset: p, lineup: st.model.screensaverLineup, confirmDelete: .constant(false))
                Divider()
                Text("Set as Screensaver on \u{25B8}").textRole(.calloutEmphasis)
                ChoiceColumn(choices: DisplayChoices.screensaver(id, model: st.model, displays: DisplayRoster.shared.displays))
            })
        }))

        // Settings › Displays (issues #7, #5 and #9; DisplaysSettingsView.swift, DisplayMap.swift,
        // SpanArrangeEditor.swift): the map and the selected display's panel. One display (the
        // first real one: the panel and the Span teaser); two (+ a made-up LG); three (+ a
        // made-up DELL whose size is estimated: setDemoThree). A remembered projector (not
        // connected, never shown on the map) with settings of its own and a second saved setup
        // (Setups lists it). Tags: none (nothing set,
        // the LG selected), colour (the LG's screensaver a colour), off (the DELL: both Off),
        // span-image (the first two spanned, the DELL's screensaver a built-in photo, the DELL
        // selected), span-member (the same desk, the LG selected: the Span section; the lines
        // shown once, as an edit does — windows built, never ordered in), span-covers (a
        // wallpaper-only span: the member keeps its own Screensaver row), multi (LG + DELL
        // ⇧-selected: Span These Displays), more (More open on the LG with settings of its own),
        // setup-swiped (the Meeting room setup's row swiped open: Delete showing).
        // Normal sheet (900×700, tall to see everything)
        // and the smallest (760×540). Then the teardown probe, the new-display card, "Switched
        // to …", "Not set on …" and the menu-bar items.
        let lgD = DisplayRoster.demoDisplay, dell = DisplayRoster.demoDisplay2
        let displaysBase: (Int) -> (Stage) -> Void = { n in { st in
            switch n {
            case 1: DisplayRoster.shared.setDemoSingle()
            case 3: DisplayRoster.shared.setDemoThree()
            default: DisplayRoster.shared.setDemo(true)
            }
            DisplaySetupCenter.shared.sync(reason: "shots")
            WallpaperController.shared.update { $0.enabled = true; $0.presetID = st.wallpaper }
            st.model.library.updateOwnSettings("DEMO-PROJECTOR", name: "Epson Projector") {
                $0.frameRateLimit = 30; $0.lockPicture = false
            }
            if var list = st.model.library.knownDisplays, let i = list.firstIndex(where: { $0.key == "DEMO-PROJECTOR" }) {
                list[i].seen = Date().timeIntervalSince1970 - 86400
                st.model.library.knownDisplays = list
            }
            if !(st.model.library.displaySetups ?? []).contains(where: { $0.displays == ["DEMO-PROJECTOR"] }) {
                var office = DisplaySetup(name: "Meeting room", displays: ["DEMO-PROJECTOR"],
                                          names: ["DEMO-PROJECTOR": "Epson Projector"], mode: .custom)
                office.seen = Date().timeIntervalSince1970 - 86400
                st.model.library.displaySetups = (st.model.library.displaySetups ?? []) + [office]
            }
            st.model.settingsPane = .displays
        } }
        let displaysPrep: (Int, String) -> (Stage) -> Void = { n, tag in { st in
            displaysBase(n)(st)
            let c = DisplaySetupCenter.shared
            let first = DisplayRoster.shared.displays.first?.key ?? ""
            let photo = DisplayImage.builtInNames().first ?? "01-calahonda-cliff.jpg"
            switch tag {
            case "colour":
                c.setOverride(lgD.key) { $0.screensaver = .color("#1d3557") }
                c.select(lgD.key)
            case "off":
                c.setOverride(dell.key) { $0.screensaver = .off; $0.wallpaper = .off }
                c.select(dell.key)
            case "span-image", "span-member", "span-covers":
                // The first two spanned (a bezel, a style), the DELL beside them showing a photo.
                if let id = c.createSpan([first, lgD.key]) {
                    c.updateSpan(id) { $0.bezelMM = 8; $0.style = st.scene; if tag == "span-covers" { $0.covers = .wallpaper } }
                    if tag == "span-member", let g = c.current?.spans.first(where: { $0.id == id }) { c.showArrangement(g) }
                }
                c.setOverride(dell.key) { $0.screensaver = .image(DisplayImage(file: photo, builtIn: true, fill: .fit)) }
                if tag == "span-covers" { c.setOverride(lgD.key) { $0.screensaver = .style(st.night) } }
                c.select(tag == "span-image" ? dell.key : lgD.key)
            case "multi":
                c.select(lgD.key)
                c.toggleMulti(dell.key)
            case "setup-swiped":
                // A saved setup's row swiped open: its red Delete showing.
                c.select(lgD.key)
                c.revealedLeading = false
                c.revealedSetup = st.model.library.displaySetups?.first { $0.displays == ["DEMO-PROJECTOR"] }?.id
            case "more":
                c.setOverride(lgD.key) { $0.frameRateLimit = 30; $0.music = .off; $0.wallpaper = .style(st.scene) }
                c.select(lgD.key)
                c.moreOpen = true
            default:
                c.select(n == 1 ? first : lgD.key)
            }
            FileHandle.standardOutput.write(Data(("displays-\(n)-\(tag): \(c.current.map { st.model.library.play(of: $0).rawValue } ?? "-"), "
                + "alignment windows \(c.alignmentWindowCount) \(c.alignmentSummary)\n").utf8))
        } }
        let displayShots: [(Int, String)] = [(1, "none"), (2, "none"), (3, "none"), (3, "colour"), (3, "off"), (3, "span-image"),
                                             (3, "span-member"), (3, "span-covers"), (3, "multi"), (3, "more"), (3, "setup-swiped")]
        for (n, tag) in displayShots {
            s.append(Screen(name: "displays-\(n)-\(tag)", frame: .fit(width: 900, minHeight: 700), prepare: displaysPrep(n, tag),
                            view: { _ in AnyView(SettingsView().frame(width: 900, height: 700)) }))
            s.append(Screen(name: "displays-\(n)-\(tag)-tall", frame: .fit(width: 900, minHeight: 700), prepare: displaysPrep(n, tag),
                            view: { _ in AnyView(SettingsView().frame(width: 900, height: 1250)) }))
            s.append(Screen(name: "displays-\(n)-\(tag)-small", frame: .fit(width: 760, minHeight: 540), prepare: displaysPrep(n, tag),
                            view: { _ in AnyView(SettingsView().frame(width: 760, height: 540)) }))
        }
        // Issue #9's stuck grid: the alignment lines come down on every way out of arranging —
        // the pane disappearing, Settings closed / another pane, the app in the background, a
        // window losing key, and on their own `linger` seconds after the last edit — and the
        // map's selection resets. Prints "teardown probe: PASS" (or what failed); the PNG is a
        // plain label. Windows are built, never ordered in.
        s.append(Screen(name: "displays-teardown", frame: .fixed(CGSize(width: 360, height: 120)), prepare: { st in
            displaysBase(3)(st)
            let c = DisplaySetupCenter.shared
            var fails: [String] = []
            guard let first = DisplayRoster.shared.displays.first?.key, let id = c.createSpan([first, lgD.key]) else {
                FileHandle.standardOutput.write(Data("teardown probe: FAIL (no span)\n".utf8)); return
            }
            func flash() -> Bool {
                guard let g = c.current?.spans.first(where: { $0.id == id }) else { return false }
                c.showArrangement(g)
                return c.alignmentWindowCount > 0
            }
            func expectDown(_ what: String) {
                if c.alignmentWindowCount != 0 || c.arranging != nil { fails.append(what) }
            }
            if !flash() { fails.append("lines never shown") }
            c.paneDisappeared(); expectDown("pane disappeared")
            _ = flash(); st.model.settingsPane = .general; expectDown("another pane")
            st.model.settingsPane = .displays
            _ = flash(); st.model.settingsPane = nil; expectDown("Settings closed")
            st.model.settingsPane = .displays
            _ = flash(); NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp); expectDown("app in the background")
            let other = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            _ = flash(); NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other); expectDown("a window lost key")
            _ = flash(); NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: other); expectDown("a window closed")
            _ = flash()
            RunLoop.main.run(until: Date().addingTimeInterval(DisplaySetupCenter.linger + 0.5))
            expectDown("faded after the last edit")
            // A drag held still past `linger`: the lines stay with the live preview, and leaving
            // (the app in the background) takes the WALLPAPER's preview down too.
            if let g = c.current?.spans.first(where: { $0.id == id }) {
                var moved = g; moved.bezelMM += 3
                c.previewArrangement(moved)
                RunLoop.main.run(until: Date().addingTimeInterval(DisplaySetupCenter.linger + 0.5))
                if c.arranging == nil || c.alignmentWindowCount == 0 { fails.append("lines faded mid-drag") }
                if WallpaperController.shared.editingSpan != moved { fails.append("drag preview not up") }
                NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
                expectDown("held drag, app in the background")
                if WallpaperController.shared.editingSpan != nil { fails.append("wallpaper kept the drag preview") }
            }
            c.select(lgD.key); c.toggleMulti(dell.key); c.moreOpen = true
            st.model.settingsPane = nil
            if c.selected != nil || !c.multi.isEmpty || c.moreOpen { fails.append("selection kept after Settings closed") }
            st.model.settingsPane = .displays
            FileHandle.standardOutput.write(Data(("teardown probe: " + (fails.isEmpty ? "PASS" : "FAIL " + fails.joined(separator: ", "))
                + " (live alignment windows now \(c.alignmentWindowCount))\n").utf8))
        }, view: { _ in AnyView(Text("Alignment teardown probe — see the log").padding().frame(width: 360, height: 120)) }))

        let newDisplay: (Stage) -> Void = { st in
            DisplayRoster.shared.setDemoThree()
            DisplaySetupCenter.shared.sync(reason: "shots")
            st.model.library.updateDisplayPrefs { $0.pending[dell.key] = dell.name }
            DisplaySetupCenter.shared.setDemo(chosen: [lgD.key: true, dell.key: false])
        }
        s.append(Screen(name: "displays-new-card", frame: .window, prepare: newDisplay, view: main))
        s.append(Screen(name: "displays-new-menu", frame: .fit(width: 380), prepare: newDisplay,
                        view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        // Identify Displays: what each display shows (its windows are built here, never ordered in:
        // OffscreenCapture) — one per real screen; the PNG is the badge itself.
        s.append(Screen(name: "displays-identify", frame: .fixed(CGSize(width: 360, height: 260)), prepare: { _ in
            DisplaySetupCenter.shared.identify(seconds: 0.5)
            FileHandle.standardOutput.write(Data("identify windows: \(DisplaySetupCenter.shared.identifyCount) for \(NSScreen.screens.count) screen(s)\n".utf8))
        }, view: { _ in AnyView(IdentifyBadge(number: 2, name: "LG HDR 4K").frame(width: 360, height: 260)) }))
        s.append(Screen(name: "displays-switched", frame: .window, prepare: { st in
            DisplayRoster.shared.setDemoThree()
            DisplaySetupCenter.shared.setDemo(switchNote: "Switched to Home desk")
        }, view: main))
        s.append(Screen(name: "displays-notset", frame: .window, prepare: { st in
            DisplayRoster.shared.setDemoThree()
            DisplaySetupCenter.shared.sync(reason: "shots")
            DisplaySetupCenter.shared.setDemo(chosen: [lgD.key: true, dell.key: false])
        }, view: main))

        // Editor (preview + destination bar + inspector with every effect expanded)
        s.append(Screen(name: "editor-scene", frame: .window, prepare: { st in
            st.lineup([st.scene])
            WallpaperSlot.shared.set(st.scene)
            st.edit(st.scene)
        }, view: main))
        // A film scene's editor: only the settings its package can really use (Time of day)
        s.append(Screen(name: "editor-film-field", frame: .window, prepare: { st in
            if let p = st.model.library.presets.first(where: { $0.name == "Field" }) { st.edit(p.id) }
        }, view: main))
        // Golden Hour's editor with Follow the Sun on (live sky): the website's live-sky band
        s.append(Screen(name: "editor-golden-hour-live", frame: .window, prepare: { st in
            guard let i = st.model.library.presets.firstIndex(where: { $0.name == "Golden Hour" }),
                  !st.model.library.presets[i].effects.isEmpty else { return }
            st.model.library.presets[i].effects[0].params["live"] = 1
            st.edit(st.model.library.presets[i].id)
        }, view: main))
        // The Themes strip: Lava Lamp in Blue, and in Multicolour (SceneThemes.swift)
        for theme in ["blue", "multicolour"] {
            s.append(Screen(name: "editor-theme-\(theme)", frame: .window, prepare: { st in
                guard let i = st.model.library.presets.firstIndex(where: { $0.name == "Lava Lamp" }),
                      var fx = st.model.library.presets[i].effects.first,
                      let t = SceneThemes.themes(for: fx).first(where: { $0.id == theme }) else { return }
                SceneThemes.apply(t, to: &fx)
                st.model.library.presets[i].effects[0] = fx
                st.edit(st.model.library.presets[i].id)
            }, view: main))
        }
        s.append(Screen(name: "editor-look", frame: .window, prepare: { st in
            st.lineup([st.hero], night: st.stress ? st.look : nil)
            st.edit(st.look)
        }, view: main))

        // Bounce: the editor with each kind of logo (text: a long name; image: a test badge
        // written into the throwaway store's media folder), and the Logo section on its own.
        for kind in BounceLogoKind.allCases {
            s.append(Screen(name: "editor-bounce-\(kind.rawValue)", frame: .window, prepare: { st in
                guard let id = st.bounce(kind) else { return }
                st.lineup([id])
                st.edit(id)
            }, view: main))
            s.append(Screen(name: "bounce-logo-\(kind.rawValue)", frame: .fit(width: 320), prepare: { st in
                _ = st.bounce(kind)
            }, view: { st in
                AnyView(BounceLogoShot(model: st.model, id: st.library.presets.first { $0.name == "Bounce" }?.id))
            }))
        }

        // The StandBy pack's clocks, each open in the editor (added from the catalog when the
        // library doesn't have it)
        for name in SceneCatalog.standbyPresets.map(\.name) {
            s.append(Screen(name: "editor-clock-\(name.lowercased())", frame: .window, prepare: { st in
                guard let id = st.builtIn(name) else { return }
                st.lineup([id])
                WallpaperSlot.shared.set(id)
                st.edit(id)
            }, view: main))
        }

        // Popover contents
        s.append(Screen(name: "add-effect", frame: .fixed(CGSize(width: 430, height: 500)), view: { st in
            AnyView(AddEffectPicker(source: st.model.library.source, thumbnailer: st.model.thumbnailer,
                                    include: { !$0.isScene }) { _ in })
        }))
        s.append(Screen(name: "add-scene", frame: .fixed(CGSize(width: 430, height: 500)), view: { st in
            AnyView(AddEffectPicker(source: st.model.library.source, thumbnailer: st.model.thumbnailer,
                                    include: { $0.isScene }, prompt: "Search scenes") { _ in })
        }))
        // The MCP popover (Console: one 400 pt column; Classic: 340 pt), its state pinned
        // (AIConnect.Pinned) so it never depends on this Mac: in Applications, nothing
        // connected, Blender ready, weather on — then added to Claude Desktop (and Claude
        // Code), not in Applications, extras needing action, and the other-apps JSON.
        let mcpWidth: CGFloat = Appearance.effective(saved: .classic) == .console ? 400 : 340
        let mcpStates: [(tag: String, pin: AIConnect.Pinned, weather: Bool, client: MCPPopover.Client)] = [
            ("", AIConnect.Pinned(), true, .code),
            ("-added", AIConnect.Pinned(desktop: true, code: true), true, .code),
            ("-move", AIConnect.Pinned(stable: false), true, .code),
            ("-extras", AIConnect.Pinned(blender: nil), false, .code),
            ("-otherapps", AIConnect.Pinned(desktop: true), true, .other),
        ]
        for state in mcpStates {
            s.append(Screen(name: "mcp-popover\(state.tag)", frame: .fit(width: mcpWidth), prepare: { _ in
                AIConnect.shared.pinned = state.pin
                WeatherService.shared.enabled = state.weather
            }, view: { _ in   // (a popover draws its own material)
                AnyView(MCPPopover(client: state.client).background(Color(nsColor: .windowBackgroundColor))) }))
        }
        s.append(Screen(name: "playlist-editor", frame: .fixed(CGSize(width: 420, height: 460)),
                        prepare: { $0.lineup($0.playlist) }, view: { _ in AnyView(PlaylistEditor()) }))
        // The Source popover's content (Console: on the popover's panel colour, LibraryView)
        let sourceConsole = Appearance.effective(saved: .classic) == .console
        for kind in ["slideshow", "photo", "video", "gradient"] {
            s.append(Screen(name: "source-\(kind)", frame: .fit(width: 320), view: { st in
                let editor = SourceEditor(source: .constant(st.source(kind)), model: st.model).padding(Space.m)
                return sourceConsole ? AnyView(editor.background(ConsoleInk.panel)) : AnyView(editor)
            }))
        }

        // The Adjust key (AdjustKey.swift): a scene's editor with a grade set (the key lit, beside
        // Add Effect), and the popover's sliders untouched and set.
        let adjust: (Stage, UUID) -> Void = { st, id in
            let b = st.model.presetBinding(id)
            for (k, v) in [("brightness", 18.0), ("contrast", 25), ("shadows", 40), ("warmth", 30), ("exposure", 0.33)] {
                if let spec = EffectKind.adjust.params.first(where: { $0.key == k }) { b.wrappedValue.setAdjust(spec, v) }
            }
        }
        let adjusted: (Stage) -> Void = { adjust($0, $0.look) }
        // (a popover draws its own material: Classic gets the window's background here; Console paints its panel)
        let adjustPanel: (Stage) -> AnyView = { st in
            AnyView(AdjustPanel(preset: st.model.presetBinding(st.look)).background(Color(nsColor: .windowBackgroundColor)))
        }
        s.append(Screen(name: "editor-adjust", frame: .window, prepare: { st in adjust(st, st.scene); st.edit(st.scene) }, view: main))
        s.append(Screen(name: "adjust-panel", frame: .fit(width: 360), prepare: { st in
            st.model.presetBinding(st.look).wrappedValue.resetAdjust()
        }, view: { st in adjustPanel(st) }))
        s.append(Screen(name: "adjust-panel-set", frame: .fit(width: 360), prepare: adjusted, view: { st in adjustPanel(st) }))

        // Onboarding sheet, one per step (and per setup state on "Turn It On")
        let sheet = OnboardingView.size
        s.append(Screen(name: "onboarding-1-welcome", frame: .fixed(sheet), view: { _ in
            AnyView(OnboardingView(initialStep: .welcome, livePreview: false))
        }))
        s.append(Screen(name: "onboarding-2-pick", frame: .fixed(sheet), view: { _ in
            AnyView(OnboardingView(initialStep: .pick, livePreview: false))
        }))
        s.append(Screen(name: "onboarding-2-create", frame: .fixed(sheet), view: { _ in
            AnyView(OnboardingView(initialStep: .pick, pickMode: .create, livePreview: false))
        }))
        // "Turn It On" = the guided setup: pinned checklist states (SetupDemo), the
        // walkthrough held on a step (the third, mid-scroll, unless the screen says otherwise)
        for (state, tag, step) in [(SetupDemo.notInstalled, "not-installed", 0), (.notChosen, "not-chosen", 2),
                                   (.chosen, "ready", 3), (.notChosen, "step1", 0), (.notChosen, "step2", 1),
                                   (.notChosen, "step3", 2), (.notChosen, "step4", 3)] {
            s.append(Screen(name: "onboarding-3-enable-\(tag)", frame: .fixed(sheet), view: { _ in
                AnyView(OnboardingView(initialStep: .enable, livePreview: false, statusOverride: state.snapshot.status,
                                       guide: state.guide, walkthroughStep: step))
            }))
        }
        s.append(Screen(name: "onboarding-3-enable-still", frame: .fixed(sheet), view: { _ in
            AnyView(OnboardingView(initialStep: .enable, livePreview: false, statusOverride: .notChosen,
                                   guide: SetupDemo.notChosen.guide, stillWalkthrough: true))
        }))
        // "Show What's Playing": watching with nothing playing (Corner, the default); a song
        // playing before macOS has asked (the player row's Allow…); Automation refused; Full
        // Screen (its layouts); Show music Off (not watching: no player rows)
        for (scenario, tag) in [(MusicDemo.Scenario.idle, ""), (.ask, "-ask"), (.denied, "-denied"),
                                (.playing, "-full"), (.off, "-off")] {
            s.append(Screen(name: "onboarding-4-music\(tag)", frame: .fixed(sheet), prepare: { st in
                MusicDemo.apply(scenario)
                var m = MusicSpec()
                if scenario == .off { m.setDisplay(.off) }
                if tag == "-full" { m.setDisplay(.fullScreen) }
                if scenario == .off || tag == "-full" { st.model.library.music = m }
            }, view: { _ in
                AnyView(OnboardingView(initialStep: .music, livePreview: false))
            }))
        }
        s.append(Screen(name: "onboarding-4-music-lyrics", frame: .fixed(sheet), prepare: { LyricsShot.words.apply($0.model) },
                        view: { _ in AnyView(OnboardingView(initialStep: .music, livePreview: false)) }))
        s.append(Screen(name: "onboarding-5-done", frame: .fixed(sheet), view: { _ in
            AnyView(OnboardingView(initialStep: .done, livePreview: false, statusOverride: .ready))
        }))
        s.append(Screen(name: "onboarding-5-done-skipped", frame: .fixed(sheet), view: { _ in
            AnyView(OnboardingView(initialStep: .done, livePreview: false, statusOverride: .notInstalled))
        }))

        // The guided setup on its own (SetupGuidePanelView — the floating panel's content, which
        // can be dragged to any size): rendered like a window so it shows at 880x600 and
        // 1440x900 (picture beside the steps). The setup card on each of its five steps, its
        // Reduce Motion picture, and the checklist in each state that matters.
        for step in 0..<SetupSteps.count {
            s.append(Screen(name: "setup-step\(step + 1)", frame: .window, view: { _ in
                AnyView(SetupGuidePanelView(guide: SetupDemo.notChosen.guide, frozenStep: step))
            }))
        }
        s.append(Screen(name: "setup-still", frame: .window, view: { _ in
            AnyView(SetupGuidePanelView(guide: SetupDemo.notChosen.guide, forceStill: true))
        }))
        for (state, tag) in [(SetupDemo.notInstalled, "notinstalled"), (.chosen, "chosen"), (.partial, "partial"),
                             (.idleNever, "idle-never"), (.sleepWarning, "sleep-warning"),
                             (.loginApproval, "login-approval"), (.unknownChoice, "unknown")] {
            s.append(Screen(name: "setup-\(tag)", frame: .window, view: { _ in
                AnyView(SetupGuidePanelView(guide: state.guide))
            }))
        }
        // Music display on: the permission line before macOS asks, and after it was refused
        for (scenario, tag) in [(MusicDemo.Scenario.ask, "ask"), (.denied, "denied")] {
            s.append(Screen(name: "setup-music-\(tag)", frame: .window, prepare: { _ in MusicDemo.apply(scenario) },
                            view: { _ in AnyView(SetupGuidePanelView(guide: SetupDemo.chosen.guide)) }))
        }
        // The floating panel at the size it opens at: not chosen (step 1), mid-way (step 3),
        // not installed, all set, and on 1 of 2 displays
        s.append(Screen(name: "setup-panel", frame: .fixed(SetupGuidePanel.size), view: { _ in
            AnyView(SetupGuidePanelView(guide: SetupDemo.notChosen.guide, frozenStep: 0))
        }))
        for (state, tag, step) in [(SetupDemo.notChosen, "step3", 2 as Int?), (.notInstalled, "notinstalled", nil),
                                   (.chosen, "ready", nil), (.partial, "partial", nil)] {
            s.append(Screen(name: "setup-panel-\(tag)", frame: .fixed(SetupGuidePanel.size), view: { _ in
                AnyView(SetupGuidePanelView(guide: state.guide, frozenStep: step))
            }))
        }
        // Settings › Screensaver's setup section: the same card, in each status
        for (status, tag) in [(Installer.Status.notChosen, "notchosen"), (.notInstalled, "notinstalled"), (.ready, "ready")] {
            s.append(Screen(name: "setup-settings-card-\(tag)", frame: .fit(width: 820, minHeight: 300),
                            prepare: { $0.setup(status) },
                            view: { _ in AnyView(SettingsSectionPreview { SetupSettingsSection() }) }))
        }
        // The setup coach (SetupCoach.swift): the overlay's ring and callout over a stand-in for
        // System Settings, and the guide panel's coach card in each state (pinned; nothing reads
        // System Settings here)
        for scene in CoachOverlayPreview.Scene.allCases {
            s.append(Screen(name: "coach-overlay-\(scene.rawValue)", frame: .fixed(CoachOverlayPreview.size), view: { _ in
                AnyView(CoachOverlayPreview(scene: scene))
            }))
        }
        // Move to Applications (MoveToApplications.swift): the offer, the replace question, a failure
        for (tag, phase) in [("ask", MoveToApplications.Phase.ask),
                             ("replace", .replace(existing: "1.4.4 (245)", ours: "1.4.5 (260)")),
                             ("failed", .failed("DotStudio doesn't have permission to write to the Applications folder. In Finder, drag DotStudio into Applications (you may be asked for an administrator password), then open it from there."))] {
            s.append(Screen(name: "move-to-applications-\(tag)", frame: .fit(width: 440, minHeight: 120), view: { _ in
                AnyView(MainActor.assumeIsolated { MoveToApplicationsView(mover: MoveToApplications(demo: phase)) }
                    .background(Color(nsColor: .windowBackgroundColor)))
            }))
        }
        for demo in CoachDemo.allCases {
            s.append(Screen(name: "setup-coach-\(demo.rawValue)", frame: .fixed(SetupGuidePanel.size), view: { _ in
                AnyView(SetupGuidePanelView(guide: demo.guide.guide, coach: demo.coach))
            }))
        }
        // The one-time "start at login" suggestion: on the Wallpaper card after turning it on,
        // on the Screensaver card after turning music on, and in Settings › General
        s.append(Screen(name: "setup-nudge-wallpaper", frame: .window, prepare: { st in
            WallpaperSlot.shared.set(st.wallpaper)
            LoginNudge.shared.setDemo(.wallpaper)
        }, view: main))
        s.append(Screen(name: "setup-nudge-music", frame: .window,
                        prepare: { _ in LoginNudge.shared.setDemo(.music) }, view: main))
        s.append(Screen(name: "lyrics-nudge", frame: .window, prepare: { _ in
            MusicDemo.apply(.playing)
            LyricsNudge.shared.setDemo(true)
        }, view: main))
        s.append(Screen(name: "setup-nudge-settings", frame: .fit(width: 640, minHeight: 160),
                        prepare: { _ in LoginNudge.shared.setDemo(.wallpaper) },
                        view: { _ in AnyView(SettingsSectionPreview { GeneralSettingsSection() }) }))
        // The Screensaver card's setup strip with its "Show Me How" link into the guide
        s.append(Screen(name: "setup-card-notchosen", frame: .window,
                        prepare: { $0.setup(.notChosen) }, view: main))
        s.append(Screen(name: "setup-settings-approval", frame: .fit(width: 640, minHeight: 160),
                        prepare: { _ in LoginItem.demoStatus = .requiresApproval },
                        view: { _ in AnyView(SettingsSectionPreview { GeneralSettingsSection() }) }))

        // Settings: every section (General, Screensaver, Live Wallpaper, Transitions, Performance, Updates)
        // Settings is a sheet on the main window (sheets don't render offscreen): each pane at a typical size
        for pane in SettingsPane.allCases {
            s.append(Screen(name: "settings-pane-\(pane.rawValue)", frame: .fit(width: 860, minHeight: pane == .power ? 2700 : 640),
                            prepare: { st in
                                WallpaperController.shared.update { $0.presetID = st.wallpaper }
                                st.model.settingsPane = pane
                            }, view: { _ in AnyView(SettingsView().frame(width: 860, height: pane == .power ? 2700 : 640)) }))
        }
        // …and at the smallest the sheet gets (an 880×600 window: 760×540, ContentView)
        for pane in [SettingsPane.screensaver, .wallpaper, .music, .general] {
            s.append(Screen(name: "settings-small-\(pane.rawValue)", frame: .fit(width: 760, minHeight: 540),
                            prepare: { st in
                                WallpaperController.shared.update { $0.presetID = st.wallpaper }
                                st.model.settingsPane = pane
                            }, view: { _ in AnyView(SettingsView().frame(width: 760, height: 540)) }))
        }
        // Release notes (Changelog.swift): the What's New sheet for one update and for several
        // skipped ones; Settings › Updates in full (Release Notes, the newest marked installed),
        // and opened from "See All Updates" (scrolled to the notes)
        let notes = Changelog.bundled.releases
        let pinVersion: (Stage) -> Void = { _ in AppVersion.override = notes.first?.version }
        for (tag, count) in [("single", 1), ("multi", 3)] {
            s.append(Screen(name: "whatsnew-\(tag)", frame: .fixed(CGSize(width: WhatsNewSheet.width, height: 640)),
                            prepare: pinVersion, view: { _ in
                AnyView(WhatsNewSheet(releases: Array(notes.prefix(count)), earlier: count == 1 ? notes.dropFirst().first : nil, onContinue: {}, onSeeAll: {}))
            }))
        }
        // The whole of one update's notes with the release before it (taller than the sheet ever is)
        s.append(Screen(name: "whatsnew-earlier", frame: .fixed(CGSize(width: WhatsNewSheet.width, height: 1700)), prepare: pinVersion, view: { _ in
            AnyView(WhatsNewSheet(releases: Array(notes.prefix(1)), earlier: notes.dropFirst().first, fullHeight: 1700,
                                  onContinue: {}, onSeeAll: {}))
        }))
        s.append(Screen(name: "settings-pane-updates-notes", frame: .fit(width: 860, minHeight: 1500),
                        prepare: { st in pinVersion(st); st.model.settingsPane = .updates },
                        view: { _ in AnyView(SettingsView().frame(width: 860, height: 1500)) }))
        s.append(Screen(name: "settings-pane-updates-seeall", frame: .fit(width: 860, minHeight: 640),
                        prepare: { st in
                            pinVersion(st)
                            st.model.settingsPane = .updates
                            WhatsNew.Center.shared.scrollToReleaseNotes = true
                        },
                        view: { _ in AnyView(SettingsView().frame(width: 860, height: 640)) }))
        // Settings › General on its own, in both menu-bar modes (the footer changes with it)
        s.append(Screen(name: "settings-general", frame: .fit(width: 640, minHeight: 160),
                        view: { _ in AnyView(SettingsSectionPreview { GeneralSettingsSection() }) }))
        s.append(Screen(name: "settings-general-off", frame: .fit(width: 640, minHeight: 160),
                        prepare: { _ in AppPresence.shared.menuBarMode = false },
                        view: { _ in AnyView(SettingsSectionPreview { GeneralSettingsSection() }) }))
        // Settings › Music: nothing playing, playing (controls), permission needed (all Corner,
        // the default), Show music Off (not watching), and Full Screen (its own options)
        for (scenario, tag) in [(MusicDemo.Scenario.idle, ""), (.playing, "-playing"), (.denied, "-denied"),
                                (.off, "-off"), (.playing, "-full")] {
            s.append(Screen(name: "settings-music\(tag)", frame: .fit(width: 640, minHeight: 300), prepare: { st in
                MusicDemo.apply(scenario)
                var m = MusicSpec()
                if scenario == .off { m.setDisplay(.off) }
                if tag == "-full" { m.setDisplay(.fullScreen) }
                if scenario == .off || tag == "-full" { st.model.library.music = m }
            }, view: { _ in AnyView(SettingsSectionPreview { MusicSettingsSlot() }) }))
        }
        // …and Full Screen's Lyrics: a word-timed song over black, the owner's own colours over the
        // album art with the timing moved, a phone style (no font or colours) whose song has none
        for look in LyricsShot.allCases {
            s.append(Screen(name: "settings-lyrics-\(look.rawValue)", frame: .fit(width: 640, minHeight: 300),
                            prepare: { look.apply($0.model) },
                            view: { _ in AnyView(SettingsSectionPreview { MusicSettingsSlot() }) }))
        }
        s.append(Screen(name: "settings-lyrics-small", frame: .fit(width: 760, minHeight: 1700), prepare: { st in
            LyricsShot.colours.apply(st.model)
            st.model.settingsPane = .music
        }, view: { _ in AnyView(SettingsView().frame(width: 760, height: 1700)) }))
        // Settings › Music as the website's music band shows each picture: Corner at Large, and
        // Full Screen in each layout (Album Art behind) — capture only
        let siteMusic: [(String, (inout MusicSpec) -> Void)] = [
            ("corner-large", { $0.setDisplay(.corner); $0.cardSize = .large }),
            ("small-center", { $0.setDisplay(.corner); $0.cardCorner = .center }),
            ("small-top-center", { $0.setDisplay(.corner); $0.cardCorner = .topCenter }),
            ("small-bottom-center", { $0.setDisplay(.corner); $0.cardCorner = .bottomCenter }),
            ("full-album", { $0.setDisplay(.fullScreen); $0.fullLayout = .album }),
            ("full-stage", { $0.setDisplay(.fullScreen); $0.fullLayout = .stage }),
            ("full-cover", { $0.setDisplay(.fullScreen); $0.fullLayout = .cover }),
        ]
        for (tag, set) in siteMusic {
            s.append(Screen(name: "settings-music-site-\(tag)", frame: .fit(width: 640, minHeight: 300), prepare: { st in
                MusicDemo.apply(.playing)
                var m = MusicSpec(); set(&m)
                st.model.library.music = m
            }, view: { _ in AnyView(SettingsSectionPreview { MusicSettingsSlot() }) }))
        }
        // …with menu-bar mode off: closing the window quits, and the note says so
        s.append(Screen(name: "settings-music-menubar-off", frame: .fit(width: 640, minHeight: 300), prepare: { _ in
            MusicDemo.apply(.playing)
            AppPresence.shared.menuBarMode = false
        }, view: { _ in AnyView(SettingsSectionPreview { MusicSettingsSlot() }) }))
        // Settings › Live Wallpaper matching the screensaver (no style picker)
        s.append(Screen(name: "settings-wallpaper-match", frame: .fit(width: 640, minHeight: 300), prepare: { _ in
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true }
        }, view: { _ in AnyView(SettingsSectionPreview { WallpaperSettingsSection() }) }))
        // The animated desktops beside the wallpaper's power settings, each across one loop
        s.append(Screen(name: "settings-wallpaper-demos", frame: .fit(width: 1480, minHeight: 300), prepare: { _ in },
                        view: { _ in AnyView(WallpaperDemoSheet()) }))
        // Settings › Weather › Location: automatic (the IP lookup's city), set by the user, and
        // with Live weather off (the row stays: the sun and Universe use it); then the Change…
        // popover with search results (a fixture: nothing is fetched), before typing, and none found
        s.append(Screen(name: "settings-weather-location-auto", frame: .fit(width: 640, minHeight: 200), prepare: { st in
            st.model.library.setAutomaticLocation()
            st.model.library.autoPlace = NamedPlace(name: "San Francisco, California", lat: 37.77, lon: -122.42)
            st.model.library.locationLat = 37.77; st.model.library.locationLon = -122.42
        }, view: { _ in AnyView(SettingsSectionPreview { WeatherSettingsSection() }) }))
        s.append(Screen(name: "settings-weather-location-manual", frame: .fit(width: 640, minHeight: 200), prepare: { st in
            st.model.library.setManualLocation(LocationDemo.toronto.place)
        }, view: { _ in AnyView(SettingsSectionPreview { WeatherSettingsSection() }) }))
        s.append(Screen(name: "settings-weather-location-off", frame: .fit(width: 640, minHeight: 160), prepare: { st in
            WeatherService.shared.enabled = false
            st.model.library.setManualLocation(LocationDemo.toronto.place)
        }, view: { _ in AnyView(SettingsSectionPreview { WeatherSettingsSection() }) }))
        s.append(Screen(name: "settings-location-search", frame: .fit(width: 560, minHeight: 200), view: { _ in
            AnyView(LocationDemo.picker(query: "Toronto", state: .results(LocationDemo.results), current: LocationDemo.toronto.place))
        }))
        // …moved down two results with the arrow keys (Return would pick Toronto, Kansas)
        s.append(Screen(name: "settings-location-search-keys", frame: .fit(width: 560, minHeight: 200), view: { _ in
            AnyView(LocationDemo.picker(query: "Toronto", state: .results(LocationDemo.results),
                                        current: LocationDemo.toronto.place, highlighted: 2))
        }))
        s.append(Screen(name: "settings-location-search-empty", frame: .fit(width: 560, minHeight: 160), view: { _ in
            AnyView(LocationDemo.picker(query: "", state: .idle, current: nil))
        }))
        s.append(Screen(name: "settings-location-search-nomatch", frame: .fit(width: 560, minHeight: 160), view: { _ in
            AnyView(LocationDemo.picker(query: "Zxqvbn", state: .noMatch, current: LocationDemo.toronto.place))
        }))

        // Settings › Signals: none of the user's yet; then four (an AI one, a file, a key that
        // needs re-entry, a failing one) and the editor sheet with a test's outline
        s.append(Screen(name: "settings-signals-empty", frame: .fit(width: 640, minHeight: 160),
                        prepare: { st in SignalsDemo.apply(st.model, signals: false, hero: st.hero, other: st.night) },
                        view: { _ in AnyView(SettingsSectionPreview { SignalsSettingsSection() }) }))
        s.append(Screen(name: "settings-signals", frame: .fit(width: 640, minHeight: 300),
                        prepare: { st in SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night) },
                        view: { _ in AnyView(SettingsSectionPreview { SignalsSettingsSection() }) }))
        s.append(Screen(name: "settings-signals-editor", frame: .fixed(CGSize(width: 520, height: 760)),
                        prepare: { st in
                            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night)
                            SignalEditorSheet.demoResult = SignalsDemo.testResult
                        },
                        view: { st in AnyView(SignalEditorSheet(original: st.model.library.signals![0], isNew: false)) }))
        s.append(Screen(name: "settings-signals-editor-key", frame: .fixed(CGSize(width: 520, height: 760)),
                        prepare: { st in SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night) },
                        view: { st in AnyView(SignalEditorSheet(original: st.model.library.signals![2], isNew: false)) }))
        // A Custom Scene's live inputs in the Inspector: Air quality connected (42 AQI), a
        // Temperature input not connected (its default, dimmed)
        s.append(Screen(name: "editor-inputs", frame: .fit(width: 340, minHeight: 200),
                        prepare: { st in
                            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night)
                            InputsDemo.apply(st.model)
                        },
                        view: { st in AnyView(InputsShot(model: st.model)) }))
        // The Screensaver card with When rules, one playing ("When: Snow day"), and the rules popover
        s.append(Screen(name: "dest-when", frame: .window,
                        prepare: { st in SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night, active: true) },
                        view: main))
        s.append(Screen(name: "dest-when-editor", frame: .fixed(CGSize(width: 440, height: 420)),
                        prepare: { st in SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night, active: true) },
                        view: { _ in AnyView(WhenRulesEditor().background(Color(nsColor: .windowBackgroundColor))) }))   // (a popover brings its own)
        s.append(Screen(name: "dest-when-sentence", frame: .fit(width: 440, minHeight: 120),
                        prepare: { st in SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.night, active: true) },
                        view: { st in AnyView(RuleSentenceEditor(draft: .constant(RuleDraft(st.model.library.rules![1], in: st.model.library)),
                                                                 onDone: {}).padding(16)
                                .background(Appearance.effective(saved: .classic) == .console ? ConsoleInk.panel
                                                                                               : Color(nsColor: .windowBackgroundColor))) }))

        // The DotStudio menu-bar menu, laid out as a plain column (menus can't render offscreen):
        // wallpaper off, playing, paused, a rotating screensaver playlist, and not set up
        s.append(Screen(name: "menu-off", frame: .fit(width: 320), view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        s.append(Screen(name: "menu-on", frame: .fit(width: 320), prepare: { st in
            WallpaperController.shared.update { $0.enabled = true; $0.presetID = st.wallpaper }
        }, view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        s.append(Screen(name: "menu-paused", frame: .fit(width: 320), prepare: { st in
            WallpaperController.shared.update { $0.enabled = true; $0.presetID = st.wallpaper }
            WallpaperController.shared.togglePause()
        }, view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        s.append(Screen(name: "menu-playlist", frame: .fit(width: 320),
                        prepare: { $0.lineup($0.playlist, night: $0.night) },
                        view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        // The screensaver isn't set up: the line says so and leads to the setup strip
        s.append(Screen(name: "menu-setup", frame: .fit(width: 320),
                        prepare: { $0.setup(.notChosen) },
                        view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        // Music at the top of the menu: playing, and with the player's permission refused
        s.append(Screen(name: "menu-music", frame: .fit(width: 320),
                        prepare: { _ in MusicDemo.apply(.playing) },
                        view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        s.append(Screen(name: "menu-music-denied", frame: .fit(width: 320),
                        prepare: { _ in MusicDemo.apply(.denied) },
                        view: { _ in AnyView(MenuPreview { DotStudioMenu() }) }))
        // After a crash: the report window (and in safe mode), and Help ▸ Report a Problem…
        s.append(Screen(name: "crash-report", frame: .fixed(CrashReportPanel.size), view: { _ in
            AnyView(CrashReportView(report: CrashReport.sample(safeMode: false)).background(.windowBackground))
        }))
        s.append(Screen(name: "crash-report-safemode", frame: .fixed(CrashReportPanel.size), view: { _ in
            AnyView(CrashReportView(report: CrashReport.sample(safeMode: true)).background(.windowBackground))
        }))
        s.append(Screen(name: "report-problem", frame: .fixed(CrashReportPanel.size), view: { _ in
            AnyView(CrashReportView(report: CrashReport.sample(safeMode: false, crash: false)).background(.windowBackground))
        }))
        // The one-time "still running" popover (menu-bar mode off, wallpaper playing)
        s.append(Screen(name: "menu-notice", frame: .fit(width: 288, minHeight: 80), view: { _ in
            AnyView(MenuBarStayNotice(line: LyricsWindowsPolicy.stayLine(wallpaper: true, lyrics: false) ?? "", quit: {}, keepRunning: {}, turnOnMenuBarMode: {})
                .background(.regularMaterial))
        }))
        s += themeLayerScreens()
        s += dropdownScreens()
        return s
    }

    /// Retro's dropdowns (ConsoleMenu.swift) as they open — each built from the same items its
    /// control shows, a row highlighted as under the pointer, submenus open beside their row.
    /// Menus never draw offscreen, so this is the panel itself (DOTSTUDIO_UI_ONLY=dropdown-).
    private static func dropdownScreens() -> [Screen] {
        var s: [Screen] = []
        /// The row of `entries` whose title starts with `prefix`.
        func row(_ entries: [MenuEntry], _ prefix: String) -> Int? {
            ConsoleMenuState.flatten(entries).firstIndex { $0.entry?.title.hasPrefix(prefix) == true }
        }
        func shot(_ name: String, width: CGFloat = 360, prepare: @escaping (Stage) -> Void = { _ in },
                  minWidth: CGFloat = 0, highlight: String? = nil, submenu: String? = nil, submenuHighlight: String? = nil,
                  _ entries: @escaping (Stage) -> [MenuEntry]) {
            s.append(Screen(name: "dropdown-\(name)", frame: .fit(width: width), prepare: prepare, view: { st in
                let e = entries(st)
                let sub = submenu.flatMap { row(e, $0) }
                var subEntries: [MenuEntry] = []
                if let sub, case .submenu(let items)? = ConsoleMenuState.flatten(e)[sub].entry?.kind { subEntries = items }
                return AnyView(ConsoleMenuPreview(entries: e, minWidth: minWidth, highlight: highlight.flatMap { row(e, $0) },
                                                  submenu: sub, submenuHighlight: submenuHighlight.flatMap { row(subEntries, $0) }))
            }))
        }
        let deckKey: CGFloat = 300   // about a deck key's width at 1280 × 800
        let lg = DisplayRoster.demoDisplay

        // The Screensaver deck
        shot("playlist", prepare: { $0.lineup($0.playlist) }, minWidth: deckKey, highlight: "Shuffle") { st in
            DeckMenus.playlist(st.model, lineup: st.model.screensaverLineup) {}
        }
        shot("playlist-single", minWidth: deckKey, highlight: "Edit") { st in
            DeckMenus.playlist(st.model, lineup: st.model.screensaverLineup) {}
        }
        shot("night", prepare: { $0.lineup([$0.hero], night: $0.night) }, minWidth: deckKey) { st in
            DeckMenus.night(st.model, current: st.model.screensaverLineup.night)
        }
        shot("when", prepare: { st in
            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.firstScene)
        }, minWidth: deckKey, highlight: "Edit") { st in
            WhenKey.entries(st.model) {}
        }
        for (mode, tag) in [(MusicSpec.Display.fullScreen, "full"), (.corner, "corner")] {
            shot("music-\(tag)", prepare: { st in
                var m = st.model.library.musicSettings; m.setDisplay(mode)
                if mode == .fullScreen { m.fullLayout = .stage }
                st.model.library.music = m
            }, minWidth: deckKey, highlight: mode == .corner ? "Compact" : "Full") { st in MusicDisplayMenu.entries(st.model) }
        }
        shot("music-lyrics", width: 620, prepare: { LyricsShot.words.apply($0.model) }, minWidth: deckKey,
             submenu: "Lyrics Style", submenuHighlight: "Terminal") { st in MusicDisplayMenu.entries(st.model) }
        shot("displays", width: 760, prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.night, on: lg)
        }, minWidth: deckKey, submenu: "LG", submenuHighlight: "Same as Other") { st in
            DeckMenus.screensaverDisplays(st.model, displays: DisplayRoster.shared.displays)
        }

        // The Wallpaper deck
        shot("wallpaper-music", prepare: { st in
            WallpaperSlot.shared.set(st.wallpaper)
            st.model.updateMusic { $0.setDisplay(.corner); $0.cardOnWallpaper = true }
        }, minWidth: deckKey, highlight: "Compact") { st in WallpaperMusicMenu.entries(st.model) }
        shot("wallpaper-style", prepare: { WallpaperSlot.shared.set($0.wallpaper) }, minWidth: deckKey, highlight: "Same as") { st in
            DeckMenus.wallpaperStyle(st.model, synced: false, current: WallpaperSlot.shared.styleID, sync: {}, pick: { _ in })
        }
        shot("wallpaper-displays-synced", prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.night, on: lg)
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true }
            WallpaperSlot.shared.set(st.model.nowPlayingID ?? st.hero)
        }, minWidth: deckKey) { st in
            DeckMenus.wallpaperDisplays(st.model, slot: WallpaperSlot.shared, displays: DisplayRoster.shared.displays, synced: true)
        }

        // The header's New key, the hover bar's "…" / "Set as…"
        shot("new", width: 560, submenu: "New Scene", submenuHighlight: "") { st in LibraryMenus.new(st.model) }
        shot("tile-more", width: 600, prepare: { st in
            DisplayRoster.shared.setDemo(true)
            st.model.setScreensaverStyle(st.firstScene, on: lg)
            WallpaperSlot.shared.set(st.wallpaper)
        }, submenu: "Set as Screensaver on", submenuHighlight: "LG") { st in
            let p = st.model.preset(st.firstScene) ?? Preset(name: "?")
            return TileMenus.more(st.model, preset: p, badges: TileBadges(onScreensaver: false), lineup: st.model.screensaverLineup,
                                  wallpaper: WallpaperSlot.shared, roster: DisplayRoster.shared,
                                  includeDestinations: true, includeStyle: true)
        }

        // The editor: its ••• key, the wallpaper key under the preview, a layer's •••, a pop-up key
        shot("editor-more", highlight: "Delete") { st in
            EditorMenus.more(st.model, id: st.scene, wallpaper: WallpaperSlot.shared) {}
        }
        shot("editor-wallpaper", prepare: { st in
            WallpaperController.shared.update { $0.enabled = true; $0.followsScreensaver = true }
            WallpaperSlot.shared.set(st.hero)
        }, highlight: "Same as") { st in
            EditorMenus.wallpaper(id: st.scene, wallpaper: WallpaperSlot.shared, controller: WallpaperController.shared,
                                  synced: true, isOurs: false)
        }
        shot("effect", highlight: "Duplicate") { _ in EffectRow.menu(isDefault: true, reset: {}, duplicate: {}, remove: {}) }
        shot("popup-frame-rate", minWidth: 176, highlight: "60") { _ in
            MenuEntry.choices([("Auto", 0)] + WallpaperBudget.ladder.map { Int($0) }.reversed().map { ("\($0) fps", $0) },
                              selection: .constant(30))
        }
        shot("signal", prepare: { st in
            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.firstScene)
        }, minWidth: 176) { st in
            SignalPickerMenu(title: "Level", selection: .constant(""), signals: st.model.library.signals ?? [],
                             suggest: BuiltInSignals.all.first?.id).entries(current: "Not connected")
        }

        // The When rules editor's pop-ups (inside its popover), and a Settings pop-up
        shot("rule-signal", prepare: { st in
            SignalsDemo.apply(st.model, signals: true, hero: st.hero, other: st.firstScene)
        }) { st in RuleMenus.signals(st.model.library) { _ in } }
        shot("rule-time", highlight: "by day") { _ in RuleMenus.timeOfDay { _ in } }
        shot("settings-corner", minWidth: 120) { st in
            MenuEntry.choices(MusicSpec.Corner.allCases.map { ($0.label, $0) },
                              selection: .constant(st.model.library.musicSettings.corner))
        }
        return s
    }

    // MARK: Theme layers

    /// The real parts of the app, each on its own transparent PNG, for Settings › Theme's films
    /// (tools/film/scenes/theme-reel: Blender stacks them in depth). Run once per theme
    /// (DOTSTUDIO_APPEARANCE=console or not) with DOTSTUDIO_UI_ONLY=theme-layer-,
    /// DOTSTUDIO_UI_SIZES=1280x800, DOTSTUDIO_UI_CHROME=1 and DOTSTUDIO_UI_APPEARANCE=both.
    /// The window is opaque (the stack's base); every other part has nothing around it.
    private static func themeLayerScreens() -> [Screen] {
        let playing: (Stage) -> Void = { st in
            if DemoHooks.demoDisplay { DisplayRoster.shared.setDemo(true) }
            st.lineup(st.playlist)
            WallpaperSlot.shared.set(st.model.library.presets.first { $0.name == "Golden Hour" }?.id ?? st.wallpaper)
        }
        return [
            Screen(name: "theme-layer-window", frame: .window, prepare: playing, view: { _ in AnyView(ContentView()) }),
            Screen(name: "theme-layer-deck", frame: .fit(width: 1040), prepare: playing,
                   view: { st in AnyView(LayerDeck(model: st.model).padding(24)) }),
            Screen(name: "theme-layer-tiles", frame: .fit(width: 1040), prepare: { st in playing(st); st.model.selectedID = nil },
                   view: { st in AnyView(LayerTiles(model: st.model).padding(24)) }),
            Screen(name: "theme-layer-inspector", frame: .fit(width: 400), prepare: { $0.edit($0.scene) },
                   view: { st in AnyView(LayerInspector(model: st.model, id: st.scene).padding(24)) }),
            Screen(name: "theme-layer-keys", frame: .fit(width: 600), view: { _ in AnyView(LayerKeys().padding(24)) }),
        ]
    }

    static func isLayer(_ name: String) -> Bool { name.hasPrefix("theme-layer-") && name != "theme-layer-window" }

    /// Says it's the key window (never ordered in, so it never takes the keyboard).
    private final class KeyLookingWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    /// The tag chip with the most styles, so the filtered gallery has something to show.
    private static func richestTag(_ model: AppModel) -> GalleryFilter {
        let count: (StyleTag) -> Int = { t in model.library.presets.filter { StyleTag.tags(for: $0).contains(t) }.count }
        return StyleTag.allCases.max { count($0) < count($1) }.map(GalleryFilter.tag) ?? .scenes
    }

    // MARK: Stage

    /// The cast of styles each screen uses, picked once per data set, and the reset that
    /// puts the model back to a known state before every render.
    private final class Stage {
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
            if !WeatherService.shared.enabled { WeatherService.shared.enabled = true }
            AIConnect.shared.pinned = nil            // (the MCP popover screens pin their own)
            LoginItem.demoStatus = .off             // never SMAppService here (SetupGuide.swift)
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

/// The guided setup's checklist states for UI shots (SetupGuide.swift): pinned snapshots,
/// never read from this Mac.
enum SetupDemo {
    case notInstalled, notChosen, chosen, partial, idleNever, sleepWarning, loginApproval, unknownChoice

    var snapshot: SetupSnapshot {
        var s = SetupSnapshot(installed: true, choice: .chosen(on: 1, of: 1), idleSeconds: 300,
                              displaySleep: DisplaySleepTimers(battery: 10, ac: 10), login: .off)
        switch self {
        case .notInstalled: s.installed = false; s.choice = .chosen(on: 0, of: 1)
        case .notChosen: s.choice = .chosen(on: 0, of: 1)
        case .chosen: s.login = .enabled
        case .partial: s.choice = .chosen(on: 1, of: 2)
        case .idleNever: s.idleSeconds = 0
        case .sleepWarning: s.displaySleep = DisplaySleepTimers(battery: 2, ac: 10)
        case .loginApproval: s.login = .requiresApproval
        case .unknownChoice: s.choice = .unknown; s.idleSeconds = nil
        }
        return s
    }

    /// A pinned guide (never polls, never commits). Shots run on the main thread.
    var guide: SetupGuideModel {
        let s = snapshot
        return MainActor.assumeIsolated { SetupGuideModel(demo: s, wantsLogin: true) }
    }
}

/// The setup coach's panel states for UI shots: a pinned SetupCoach (never starts, never asks
/// for Accessibility, never reads System Settings) with the checklist state that goes with it.
enum CoachDemo: String, CaseIterable {
    case offer, waiting, closed, elsewhere, step2, otherDisplay = "step2-other-display", step3, step4, done = "step4-done",
         degraded, blocked = "blocked-by-guide", accessibilityOff = "accessibility-off", manual, finished, finishedAttention = "finished-attention"

    var guide: SetupDemo {
        switch self {
        case .otherDisplay: return .partial
        case .finished: return .chosen
        case .finishedAttention: return .idleNever
        default: return .notChosen
        }
    }

    var coach: SetupCoach {
        let r = CGRect(x: 0, y: 0, width: 100, height: 24)
        let d: CoachDecision
        var mode = SetupCoach.Mode.coaching
        var override: CoachStep?
        var degraded = false
        var ring = true
        var blocked = false, axOff = false
        switch self {
        case .offer: mode = .off; d = CoachDecision(step: .openWallpaper, situation: .settingsClosed)
        case .waiting: mode = .waitingForPermission; d = CoachDecision(step: .openWallpaper, situation: .settingsClosed)
        case .closed: d = CoachDecision(step: .openWallpaper, situation: .settingsClosed); ring = false
        case .elsewhere: d = CoachDecision(step: .openWallpaper, situation: .elsewhere, target: r, callout: "Click Wallpaper")
        case .step2: d = CoachDecision(step: .openChooser, target: r, callout: "Click Screen Saver\u{2026}")
        case .otherDisplay: d = CoachDecision(step: .openChooser, situation: .otherDisplay, target: r, callout: "Click Screen Saver\u{2026}")
        case .step3: d = CoachDecision(step: .scrollToTile, target: r, kind: .area, callout: "Scroll down to Other")
        case .step4: d = CoachDecision(step: .chooseTile, target: r, callout: "Click DotStudio")
        case .done: d = CoachDecision(step: .clickDone, target: r, callout: "Click Done")
        case .degraded: d = CoachDecision(step: .chooseTile); degraded = true; ring = false
        case .blocked: d = CoachDecision(step: .openChooser, target: r, callout: "Click Screen Saver\u{2026}"); degraded = true; ring = false; blocked = true
        case .accessibilityOff: d = CoachDecision(step: .scrollToTile); degraded = true; ring = false; axOff = true
        case .manual: d = CoachDecision(step: .openChooser, target: r, callout: "Click Screen Saver\u{2026}"); override = .scrollToTile; ring = false
        case .finished, .finishedAttention: d = CoachDecision(step: .finished); ring = false
        }
        return MainActor.assumeIsolated {
            SetupCoach(demoMode: mode, decision: d, override: override, degraded: degraded, ringShown: ring,
                       blockedByGuide: blocked, accessibilityOff: axOff)
        }
    }
}

/// The DotStudio menu-bar menu's items laid out as a plain column, standing in for the real
/// menu (menus can't be drawn offscreen). Shows what each item says — submenus as pull-down
/// buttons — at the current text size, not the system menu's own metrics.
private struct MenuPreview<Items: View>: View {
    @ViewBuilder var items: () -> Items

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            items()
        }
        .textRole(.body)
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .padding(Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
    }
}

/// A per-display submenu's items as a column, checked like the menu (DisplayChoices).
private struct ChoiceColumn: View {
    let choices: [DisplayChoice]

    var body: some View {
        ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
            Label(c.title, systemImage: c.checked ? "checkmark" : "circle.dotted")
                .symbolRenderingMode(.hierarchical)
                .padding(.leading, Space.s)
        }
    }
}

/// One Settings section in the Form Settings uses (settingsForm: Classic's grouped Form, or
/// Console's ruled sections on the pane's panel colour), at the Settings window's width.
private struct SettingsSectionPreview<Content: View>: View {
    @Environment(\.console) private var console
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form { content() }
            .settingsForm()
            .scrollDisabled(true)
            .background(console ? ConsoleInk.panel : .clear)
    }
}

/// The location picker for the UI shots: Open-Meteo-shaped results, never fetched.
enum LocationDemo {
    static let results: [PlaceResult] = [
        PlaceResult(id: "6167865", name: "Toronto", admin1: "Ontario", country: "Canada", lat: 43.70011, lon: -79.4163),
        PlaceResult(id: "4672059", name: "Toronto", admin1: "Ohio", country: "United States", lat: 40.46423, lon: -80.60091),
        PlaceResult(id: "4413258", name: "Toronto", admin1: "Kansas", country: "United States", lat: 37.79892, lon: -95.94861),
        PlaceResult(id: "5175081", name: "Toronto", admin1: "South Dakota", country: "United States", lat: 44.57191, lon: -96.64199),
        PlaceResult(id: "2146268", name: "Toronto", admin1: "New South Wales", country: "Australia", lat: -33.01427, lon: 151.59336),
    ]
    static var toronto: PlaceResult { results[0] }

    static func picker(query: String, state: PlaceSearchModel.State, current: NamedPlace?, highlighted: Int = 0) -> some View {
        LocationPicker(current: current, search: PlaceSearchModel(demoQuery: query, state: state),
                       highlighted: highlighted, pick: { _ in }, automatic: {})
            .background(Color(nsColor: .windowBackgroundColor))   // (a popover brings its own)
            .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))   // its edge, to judge its width
            .padding(Space.m)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
    }
}

/// Signals and When rules for the UI shots: definitions in the library, values and statuses in
/// SignalService's demo state (it never fetches here).
enum SignalsDemo {
    static let air = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000001")!
    static let office = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000002")!
    static let pollen = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000003")!
    static let tide = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000004")!
    static let snowRule = UUID(uuidString: "5A1E0000-0000-4000-8000-0000000000A1")!

    static var testResult: SignalFetchResult {
        SignalFetchResult(value: SignalValue(v: 42, at: Date().timeIntervalSince1970), status: 200, ms: 184, bytes: 3_412,
                          outline: [SignalOutlineItem(pointer: "/data/aqi", value: .number(42)),
                                    SignalOutlineItem(pointer: "/data/city/name", value: .string("Toronto")),
                                    SignalOutlineItem(pointer: "/data/iaqi/pm25/v", value: .number(11.5)),
                                    SignalOutlineItem(pointer: "/status", value: .string("ok"))])
    }

    static func apply(_ model: AppModel, signals: Bool, hero: UUID, other: UUID, active: Bool = false) {
        SignalEditorSheet.demoResult = nil
        let t = Date().timeIntervalSince1970
        guard signals else {
            model.library.signals = nil
            model.library.rules = nil
            SignalService.shared.setDemo(values: [:], rule: nil, statuses: [:])
            return
        }
        var a = Signal(id: air, name: "Air quality")
        a.url = "https://api.waqi.info/feed/here/"; a.pointer = "/data/aqi"; a.unit = "AQI"; a.range = [0, 300]; a.createdBy = "ai"
        var o = Signal(id: office, name: "Office temperature", kind: .file)
        o.file = "office.json"; o.pointer = "/temp"; o.unit = "°C"
        var p = Signal(id: pollen, name: "Pollen")
        p.url = "https://api.pollen.example/v2/now"; p.pointer = "/index"; p.auth = SignalAuth(placement: .header, name: "X-API-Key")
        var d = Signal(id: tide, name: "Tide height")
        d.url = "https://tides.example.org/station/9414290.json"; d.pointer = "/height"; d.unit = "m"
        model.library.signals = [a, o, p, d]
        let rules = [
            PlayRule(id: snowRule, name: "Snow day", when: RuleCondition(all: [RuleClause(signal: "weather.condition", op: .in, values: [.string("snow"), .string("sleet")])]), play: [other]),
            PlayRule(name: "Bad air", when: RuleCondition(all: [RuleClause(signal: air.uuidString, op: .gt, value: .number(150))], timeOfDay: "night"), play: [hero]),
            PlayRule(name: "Low battery", enabled: false, when: RuleCondition(all: [RuleClause(signal: "power.battery", op: .lt, value: .number(20))]), play: [hero]),
            PlayRule(name: "High tide", when: RuleCondition(all: [RuleClause(signal: tide.uuidString, op: .gt, value: .number(2))]), play: [other]),
            PlayRule(name: "Pollen", when: RuleCondition(all: [RuleClause(signal: pollen.uuidString, op: .gt, value: .number(6))]), play: [other]),
        ]
        model.library.rules = rules
        let values: [String: SignalValue] = [
            air.uuidString: SignalValue(v: 42, at: t - 180, stale: 2700),
            office.uuidString: SignalValue(v: 23.5, at: t - 600, stale: 10 * 365 * 86400),
            tide.uuidString: SignalValue(v: 1.4, at: t - 3 * 3600, error: "HTTP 503", stale: 2700),
            "weather.condition": SignalValue(s: "snow", at: t - 300, stale: 10800),
        ]
        var st: [UUID: SignalService.Status] = [:]
        st[pollen] = SignalService.Status(lastAttempt: Date(), error: "Key needs re-entry", key: .needsReentry)
        st[tide] = SignalService.Status(lastAttempt: Date(), error: "HTTP 503")
        SignalService.shared.setDemo(values: values, rule: active ? snowRule : nil, statuses: st)
        model.objectWillChange.send()
    }
}

/// The Bounce effect's row, expanded, editing the library's Bounce style (UI shots).
private struct BounceLogoShot: View {
    @ObservedObject var model: AppModel
    let id: UUID?
    @State private var open = true

    var body: some View {
        if let id, let i = model.library.presets.firstIndex(where: { $0.id == id }) {
            EffectRow(effect: $model.library.presets[i].effects[0], isExpanded: $open, isFirst: true,
                      onDuplicate: {}, onRemove: {}, model: model)
                .padding(Space.m)
                .background(.regularMaterial)    // the inspector's ground (dark shots read on it)
        }
    }
}

/// UI shots: the Haze example package (metal engine examples) installed into the throwaway store
/// with a second input, and a style using it whose Air quality input follows SignalsDemo's
/// "Air quality" signal.
enum InputsDemo {
    static let style = UUID(uuidString: "5A1E0000-0000-4000-8000-0000000000B1")!

    static func apply(_ model: AppModel) {
        let store = CustomScenes.defaultStore
        guard let engine = CustomScenes.resolveEngine(.init(id: "metal", version: ">=1.1"), store: store) else { return }
        let src = engine.url.appendingPathComponent("examples/haze", isDirectory: true)
        guard var m = CustomScenes.readManifest(packageAt: src).0 else { return }
        m.inputs = (m.inputs ?? []) + [CustomSceneManifest.Input(key: "temp", label: "Temperature", range: [-10, 40], defaultValue: 15,
                                                                  unit: "°C", suggest: "weather.tempC")]
        let dst = CustomScenes.storePackageDir(id: m.id, store: store)
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        try? fm.copyItem(at: src.appendingPathComponent("scene.metal"), to: dst.appendingPathComponent("scene.metal"))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(m).write(to: dst.appendingPathComponent("scene.json"))
        CustomScenes.clearCaches(id: m.id)
        var p = Preset.customScene(m)
        p.id = style
        p.effects[0].inputs = ["aqi": InputBinding(signal: SignalsDemo.air.uuidString)]
        model.library.presets.removeAll { $0.id == style }
        model.library.presets.append(p)
        model.objectWillChange.send()
    }
}

/// The Custom Scene effect row with its inputs, expanded (UI shots).
private struct InputsShot: View {
    @ObservedObject var model: AppModel
    @State private var open = true

    var body: some View {
        if let i = model.library.presets.firstIndex(where: { $0.id == InputsDemo.style }) {
            EffectRow(effect: $model.library.presets[i].effects[0], isExpanded: $open, isFirst: true,
                      onDuplicate: {}, onRemove: {}, model: model)
                .padding(Space.m)
                .background(.regularMaterial)
        }
    }
}

// MARK: - Theme layers (the parts)

/// The Screensaver and Wallpaper deck, as the gallery's top shows it.
private struct LayerDeck: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var slot = WallpaperSlot.shared

    var body: some View {
        DestinationRow(state: GalleryState(model: model, wallpaperID: slot.styleID))
    }
}

/// A row of the gallery's style tiles (Golden Hour, Meadow, Commute) in a box of the page's colour.
private struct LayerTiles: View {
    @ObservedObject var model: AppModel
    @Environment(\.console) private var console
    @ObservedObject private var slot = WallpaperSlot.shared

    var body: some View {
        let state = GalleryState(model: model, wallpaperID: slot.styleID)
        let scenes = model.library.presets.filter(\.isScene)
        let named = ["Golden Hour", "Meadow", "Commute"].compactMap { n in scenes.first { $0.name == n } }
        let shape = RoundedRectangle(cornerRadius: console ? 6 : 14, style: .continuous)
        HStack(alignment: .top, spacing: 20) {
            ForEach(named.count == 3 ? named : Array(scenes.prefix(3))) { p in
                StyleTile(model: model, preset: p, badges: state.badges(for: p.id), lineup: state.lineup)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(Space.m)
        .background(console ? AnyShapeStyle(ConsoleInk.panel) : AnyShapeStyle(Color(nsColor: .windowBackgroundColor)), in: shape)
        .overlay(shape.strokeBorder(console ? ConsoleInk.hairline : Color.primary.opacity(0.1), lineWidth: 1))
    }
}

/// The editor's inspector: a style's first effect, open, on the inspector's panel.
private struct LayerInspector: View {
    @ObservedObject var model: AppModel
    let id: UUID
    @Environment(\.console) private var console
    @State private var open = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: console ? 6 : 12, style: .continuous)
        if let i = model.library.presets.firstIndex(where: { $0.id == id }), !model.library.presets[i].effects.isEmpty {
            EffectRow(effect: $model.library.presets[i].effects[0], isExpanded: $open, isFirst: true,
                      onDuplicate: {}, onRemove: {}, model: model)
                .padding(Space.m)
                .background(console ? AnyShapeStyle(ConsoleInk.panel) : AnyShapeStyle(Color(nsColor: .windowBackgroundColor)),
                            in: shape)
                .overlay(shape.strokeBorder(console ? ConsoleInk.hairline : Color.primary.opacity(0.1), lineWidth: 1))
        }
    }
}

/// A row of each theme's keys: Retro's orange and blue keycaps, a switch and segments; Classic's
/// Preview button, a slider and a segmented control (an NSSwitch would draw unlit offscreen).
private struct LayerKeys: View {
    @Environment(\.console) private var console
    @State private var on = true
    @State private var mode = "auto"
    @State private var classicMode = 0
    @State private var level = 0.62

    var body: some View {
        if console {
            HStack(spacing: 12) {
                Button {} label: {
                    Label("preview", systemImage: "play.fill").labelStyle(.titleAndIcon)
                        .textRole(.consoleKey).lineLimit(1).fixedSize()
                }
                .buttonStyle(.keycap(.signal))
                Button {} label: {
                    Label("wallpaper", systemImage: "desktopcomputer").labelStyle(.titleAndIcon)
                        .textRole(.consoleKey).lineLimit(1).fixedSize()
                }
                .buttonStyle(.keycap(.blue))
                ConsoleSwitch(isOn: $on)
                ConsoleSegments(title: "Mode", selection: $mode, options: [("auto", "auto"), ("light", "light"), ("dark", "dark")])
            }
            .padding(14)
            .background(ConsoleInk.panel, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ConsoleInk.hairline, lineWidth: 1))
        } else {
            HStack(spacing: 14) {
                Button {} label: { Label("Preview", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Slider(value: $level).frame(width: 120)
                Picker("Mode", selection: $classicMode) {
                    Text("Auto").tag(0); Text("Light").tag(1); Text("Dark").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .environment(\.controlActiveState, .key)
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }
}
