//  AIBridgeSettings.swift — the app's end of dotstudio-mcp's get_settings / update_settings /
//  app_action (the catalog and validation: Shared/AI/AppSettings.swift).
//
//  Reads come from the live objects (AppModel, WallpaperController, AppPresence, WeatherService,
//  UpdateController, the login item and the setup checks). Changes go through the same calls the
//  Settings window's controls make, so it updates at once; each patch shows a notice with Undo.
//  Settings that change what plays honour “Let AI change what plays”, as set_screensaver does.

import AppKit
import ApplicationServices

extension AIBridgeHost {
    // MARK: Read

    func settingsState(_ model: AppModel) -> AppSettings.State {
        let wall = WallpaperController.shared.settings
        let wallJSON = (try? JSONEncoder().encode(wall)).flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) } ?? [:]
        var prefs: [String: Bool] = [AppPresence.menuBarModeKey: AppPresence.shared.menuBarMode,
                                     MenuHold.hidesKey: MenuHold.shared.hides,
                                     WeatherService.enabledKey: WeatherService.shared.enabled]
        if let u = UpdateController.current {
            prefs["SUEnableAutomaticChecks"] = u.automaticallyChecks
            prefs["SUAutomaticallyUpdate"] = u.automaticallyInstalls
        }
        var state = AppSettings.State(library: model.library, wallpaper: wallJSON, prefs: prefs,
                                      ai: AISettings.load(store: model.store.baseDir), store: model.store.baseDir)
        state.displays = DisplayRoster.shared.displays.map { DisplayEntry(key: $0.key, name: $0.name, builtIn: $0.isBuiltIn) }
        return state
    }

    /// Every setting's value, plus what only the running app can read.
    func settingsNow(_ model: AppModel) -> [String: JSONValue] {
        var o = AppSettings.read(settingsState(model))
        // The Settings toggle shows the wallpaper as on only while it has something to play.
        o["wallpaper.on"] = .bool(WallpaperController.shared.isActive)
        o["wallpaper.sameAsScreensaver"] = .bool(WallpaperController.shared.isActive && WallpaperController.shared.followsScreensaver)
        let login = LoginItem.status()
        o["general.openAtLogin"] = .bool(login != .off)
        o["system.loginItemApproval"] = .string(login == .enabled ? "enabled" : login == .requiresApproval ? "requiresApproval" : "off")
        o["system.screensaverInstalled"] = .bool(Installer.isInstalled)
        switch Installer.screensaverChoice() {
        case .unknown: o["system.screensaverChosen"] = .string("unknown (macOS's wallpaper store couldn't be read)")
        case .chosen(let on, let of): o["system.screensaverChosen"] = .string(on == 0 ? "not chosen" : "on \(on) of \(of) display\(of == 1 ? "" : "s")")
        }
        let idle = SetupProbe.idleSeconds() ?? SetupSnapshot.defaultIdle
        o["system.startScreenSaverAfter"] = .number(Double(idle) / 60)
        if let t = SetupProbe.displaySleep() {
            var d: [String: JSONValue] = [:]
            if let b = t.battery { d["battery"] = .integer(Int64(b)) }
            if let a = t.ac { d["powerAdapter"] = .integer(Int64(a)) }
            o["system.displayOffMinutes"] = .object(d)
        }
        o["system.accessibilityForGuideMe"] = .bool(SetupCoach.allowed())
        let w = WeatherService.shared
        if let r = w.reading {
            o["weather.now"] = .string(([r.place.map { "\($0) area" }, r.summary] as [String?]).compactMap { $0 }.joined(separator: " · "))
        } else {
            o["weather.now"] = .string(w.enabled ? "no reading yet" : "off")
        }
        if let u = UpdateController.current {
            o["updates.version"] = .string(u.currentVersion)
            o["updates.status"] = .string(Self.updateStatus(u.state))
        }
        return o
    }

    static func updateStatus(_ s: UpdateController.State) -> String {
        switch s {
        case .idle, .upToDate: return "up to date"
        case .checking: return "checking"
        case .available(let v): return "\(v) is available"
        case .downloading(let v): return "downloading \(v)"
        case .readyToInstall(let v): return "\(v) is ready to install (Restart to Update, or it installs on quit)"
        case .failed(let why): return "couldn't check: \(why)"
        }
    }

    // MARK: Change

    func updateSettings(_ req: BridgeRequest, _ model: AppModel, who: String) -> BridgeResponse {
        let changes: [AppSettings.Change]
        switch AppSettings.validate(req.settings ?? [:], library: model.library) {
        case .success(let c): changes = c
        case .failure(let e): return .fail(e.message)
        }
        let ai = AISettings.load(store: model.store.baseDir)
        let gated = AppSettings.gatedKeys(changes)
        if !gated.isEmpty, !ai.allowPlaybackChanges {
            return .fail(Self.playbackOff + " (Refused: \(gated.joined(separator: ", ")) change what plays; the other settings can be sent on their own.)")
        }
        let before = SettingsSnapshot(library: model.library)
        var problems: [String] = []

        // Library settings: the shared edit on a copy, then the touched fields, saved once —
        // what the Settings bindings and the Inspector's Source do.
        let libraryChanges = changes.filter { $0.def.store == .library }
        if !libraryChanges.isEmpty {
            var state = settingsState(model)
            do {
                try AppSettings.apply(libraryChanges, to: &state) { try model.store.importMedia(from: $0) }
            } catch let e as SettingsError {
                return .fail(e.message)
            } catch {
                return .fail("Couldn't copy the file into DotStudio's library: \(error.localizedDescription). Nothing was changed.")
            }
            model.library.rotation = state.library.rotation
            model.library.renderScale = state.library.renderScale
            model.library.frameRate = state.library.frameRate
            model.library.music = state.library.music
            model.library.source = state.library.source
            // Settings › Displays (displays.*, display.<key>.<field>): the setups, the pins that
            // mirror them, the new-display choice — and the wallpaper's pins, before the library
            // lands (the setup sync must see both already in step).
            if libraryChanges.contains(where: { $0.def.group == "display" || $0.def.group == "displays" }) {
                var pins: [String: DisplayPin] = [:]
                if let raw = state.wallpaper["displayStyles"], let d = try? JSONEncoder().encode(raw) {
                    pins = (try? JSONDecoder().decode([String: DisplayPin].self, from: d)) ?? [:]
                }
                if pins != WallpaperController.shared.settings.displayStyles {
                    WallpaperController.shared.update { $0.displayStyles = pins }
                }
                model.library.displaySetups = state.library.displaySetups
                model.library.knownDisplays = state.library.knownDisplays
                model.library.displayStyles = state.library.displayStyles
                model.library.displayPrefs = state.library.displayPrefs
            }
            model.save()
            // The location through the app's own call: it also stops or restarts the IP lookup.
            if let loc = libraryChanges.first(where: { $0.def.key == "weather.location" }) {
                model.setLocation(AppSettings.place(loc.value))
            }
        }

        let w = WallpaperController.shared
        for c in changes where c.def.store != .library {
            let v = c.value
            switch c.def.key {
            case "general.menuBarMode": AppPresence.shared.menuBarMode = v.boolValue ?? true
            case "general.hideIconForNotchTune": MenuHold.shared.hides = v.boolValue ?? true
            case "general.openAtLogin":
                if let err = LoginItem.set(v.boolValue ?? false) { problems.append(err) }
            case "weather.live": WeatherService.shared.enabled = v.boolValue ?? true
            case "wallpaper.on": w.setEnabled(v.boolValue ?? false)
            case "wallpaper.sameAsScreensaver": w.setFollowsScreensaver(v.boolValue ?? false)
            case "wallpaper.style":
                guard let id = v.stringValue.flatMap(UUID.init) else { continue }
                if w.isActive { w.use(id) } else { w.update { $0.presetID = id } }
            case "wallpaper.frameRate": w.update { $0.frameRate = v.stringValue == "smooth" ? .smooth : .balanced }
            case "wallpaper.quality": w.update { $0.quality = WallpaperSettings.Quality(rawValue: v.stringValue ?? "") ?? .balanced }
            case "wallpaper.onBattery": w.update { $0.batteryMode = WallpaperSettings.BatteryMode(rawValue: v.stringValue ?? "") ?? .efficient }
            case "wallpaper.otherAppPluggedIn":
                w.update { $0.otherAppPluggedIn = WallpaperSettings.OtherAppMode(rawValue: v.stringValue ?? "") ?? .keepPlaying }
            case "wallpaper.otherAppOnBattery":
                w.update { $0.otherAppOnBattery = WallpaperSettings.OtherAppMode(rawValue: v.stringValue ?? "") ?? .keepPlaying }
            case "wallpaper.fpsModePluggedIn":
                w.update { $0.fpsModePluggedIn = WallpaperSettings.FPSMode(rawValue: v.stringValue ?? "") ?? .forced }
            case "wallpaper.fpsModeOnBattery":
                w.update { $0.fpsModeOnBattery = WallpaperSettings.FPSMode(rawValue: v.stringValue ?? "") ?? .forced }
            case "wallpaper.batteryFrameRate": w.update { $0.batteryFPS = v.stringValue.flatMap { Int($0) } }
            case "wallpaper.lowestFrameRatePluggedIn": w.update { $0.fpsFloorPluggedIn = v.stringValue.flatMap { Int($0) } }
            case "wallpaper.lowestFrameRateOnBattery": w.update { $0.fpsFloorOnBattery = v.stringValue.flatMap { Int($0) } }
            case "wallpaper.lockScreenPicture": w.setLockScreen(v.boolValue ?? false)
            case "updates.checkAutomatically", "updates.installAutomatically":
                guard let u = UpdateController.current else { problems.append("the updater isn't ready yet"); continue }
                if c.def.key == "updates.checkAutomatically" { u.automaticallyChecks = v.boolValue ?? true }
                else { u.automaticallyInstalls = v.boolValue ?? true }
            default:
                problems.append("\(c.def.key) isn't handled by this DotStudio")
            }
        }

        let now = settingsNow(model)
        var changed: [String: JSONValue] = [:]
        for c in changes { changed[c.def.key] = now[c.def.key] ?? c.value }
        let what = changes.map { AppSettings.describe($0, library: model.library) }.joined(separator: "; ")
        if ai.showNotices {
            AINoticePanel.shared.show("\(who) changed \(what)", undo: undoing(before, model))
        }
        var msg = "Changed \(what)."
        if !problems.isEmpty { msg += " But: " + problems.joined(separator: "; ") + "." }
        return BridgeResponse(ok: true, appVersion: appVersion, message: msg, settings: changed)
    }

    /// Everything update_settings can change, as it is now.
    private struct SettingsSnapshot {
        let library: Library
        let wallpaper = WallpaperController.shared.settings
        let menuBar = AppPresence.shared.menuBarMode
        let hidesIcon = MenuHold.shared.hides
        let weather = WeatherService.shared.enabled
        let login = LoginItem.status() != .off
        let checks = UpdateController.current?.automaticallyChecks
        let installs = UpdateController.current?.automaticallyInstalls
        var place: NamedPlace? { library.usesManualLocation ? library.manualPlace : nil }
    }

    /// Undo of the change made since `before`: only what it changed goes back, and only where the
    /// user hasn't changed it again since (JSONValue.undo).
    private func undoing(_ before: SettingsSnapshot, _ model: AppModel) -> () -> Void {
        let after = SettingsSnapshot(library: model.library)
        return { [weak model] in
            guard let model else { return }
            let now = SettingsSnapshot(library: model.library)
            // The wallpaper first: its displays' pins and the library's setups go back together
            // (the setup sync must see both in step, as in updateSettings).
            let w = WallpaperController.shared
            let wall = JSONValue.undo(before.wallpaper, after.wallpaper, now: now.wallpaper)
            if !wall.enabled, w.settings.enabled { w.stop() }
            w.update { var s = wall; s.enabled = $0.enabled; s.savedDesktopPictures = $0.savedDesktopPictures; $0 = s }

            func back<T: Codable & Equatable>(_ field: WritableKeyPath<Library, T>, _ lib: inout Library) {
                lib[keyPath: field] = JSONValue.undo(before.library[keyPath: field], after.library[keyPath: field],
                                                     now: now.library[keyPath: field])
            }
            var lib = model.library
            back(\.rotation, &lib)
            back(\.renderScale, &lib)
            back(\.frameRate, &lib)
            back(\.music, &lib)
            back(\.source, &lib)
            back(\.displaySetups, &lib)
            back(\.knownDisplays, &lib)
            back(\.displayPrefs, &lib)
            let pins = JSONValue.undo(before.library.displayStyles ?? [:], after.library.displayStyles ?? [:],
                                      now: now.library.displayStyles ?? [:])
            lib.displayStyles = pins.isEmpty ? nil : pins
            if lib != model.library {
                model.library = lib
                model.save()
            }
            if before.place != after.place, now.place == after.place { model.setLocation(before.place) }

            if wall.enabled, !w.settings.enabled { w.setEnabled(true) }
            if now.menuBar == after.menuBar, now.menuBar != before.menuBar { AppPresence.shared.menuBarMode = before.menuBar }
            if now.hidesIcon == after.hidesIcon, now.hidesIcon != before.hidesIcon { MenuHold.shared.hides = before.hidesIcon }
            if now.weather == after.weather, now.weather != before.weather { WeatherService.shared.enabled = before.weather }
            if now.login == after.login, now.login != before.login { LoginItem.set(before.login) }
            if let u = UpdateController.current {
                if let c = before.checks, now.checks == after.checks, now.checks != c { u.automaticallyChecks = c }
                if let i = before.installs, now.installs == after.installs, now.installs != i { u.automaticallyInstalls = i }
            }
        }
    }

    // MARK: Actions

    func appAction(_ action: String, _ model: AppModel) -> BridgeResponse {
        func done(_ msg: String) -> BridgeResponse { BridgeResponse(ok: true, appVersion: appVersion, message: msg) }
        switch action {
        case "install_screensaver":
            model.installScreensaver()
            guard Installer.isInstalled else { return .fail("DotStudio couldn't install its screensaver (the app shows why).") }
            return done(model.setupStatus == .ready ? "Installed DotStudio's screensaver; it's the chosen screensaver."
                        : "Installed DotStudio's screensaver. System Settings ▸ \(SetupOS.page) is open: the user \(SetupOS.hasScreenSaverPage ? "" : "clicks Screen Saver… and ")picks DotStudio.")
        case "open_screensaver_settings":
            Installer.openScreenSaverSettings()
            return done("Opened System Settings ▸ \(SetupOS.page): the user \(SetupOS.hasScreenSaverPage ? "" : "clicks Screen Saver… and ")picks DotStudio.")
        case "show_setup_guide":
            MainActor.assumeIsolated { SetupGuidePanel.shared.show(model: model) }
            return done("Opened the setup guide. It checks each step live; Guide Me points at the next click.")
        case "guide_me":
            MainActor.assumeIsolated {
                SetupGuidePanel.shared.show(model: model)
                SetupCoach.shared.guideMe()
            }
            return done(SetupCoach.allowed()
                        ? "Opened the setup guide and started Guide Me: it rings the next control to click in System Settings."
                        : "Opened the setup guide and started Guide Me: macOS asks the user to allow it first (on macOS 27.3+, to control System Settings until tomorrow; before that, Accessibility).")
        case "open_lock_screen_settings":
            SystemSettingsLink.openLockScreen()
            return done("Opened System Settings ▸ Lock Screen.")
        case "open_login_items_settings":
            LoginItem.openLoginItemsSettings()
            return done("Opened System Settings ▸ General ▸ Login Items.")
        case "check_for_updates":
            guard let u = UpdateController.current else { return .fail("The updater isn't ready yet.") }
            if case .readyToInstall(let v) = u.state {
                return done("DotStudio \(v) is already downloaded: it installs when DotStudio quits, or the user clicks Restart to Update in Settings ▸ Updates.")
            }
            guard u.canCheck else { return .fail("This copy of DotStudio can't check for updates right now (a development build, or a check is already running).") }
            u.primaryAction()
            return done("Checking for updates; Sparkle shows what it finds.")
        case "open_settings":
            AppPresence.shared.showSettings()
            return done("Opened DotStudio's Settings.")
        case "open_main_window":
            AppPresence.shared.showMainWindow()
            return done("Opened DotStudio's main window.")
        case "show_welcome":
            AppPresence.shared.showMainWindow()
            model.showOnboarding = true
            return done("Showing the welcome tour.")
        default:
            return .fail("unknown action \(action)")
        }
    }
}
