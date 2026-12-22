//  SetupGuide.swift — the guided screensaver setup's state: what's set up on this Mac (read
//  live, ~1 s, only while a guide is on screen) and the "Open at login" choice.
//
//  Views: SetupGuideCard.swift (the setup card: the panel and Settings › Screensaver),
//  SetupGuideWalkthrough.swift (the drawn System Settings and the onboarding walkthrough) and
//  SetupGuideChecklist.swift (the live checklist, the panel's layout). Parsers:
//  SetupGuideStore.swift. The floating guide panel (Help ▸ Set Up Screensaver…, the Screensaver
//  card, Settings › General): SetupGuidePanel.swift. The login item and its one-time nudge:
//  LoginItem.swift.
//
//  Read-only toward the system: it reads the wallpaper store, the screensaver and power prefs
//  and the login-item status. The only things it changes are DotStudio's own login item (when
//  the user continues with "Open at login" ticked) and the installed .saver (Install).

import SwiftUI

// MARK: - What's set up

/// One reading of everything the checklist shows.
struct SetupSnapshot: Equatable {
    enum Choice: Equatable {
        /// The wallpaper store couldn't be read.
        case unknown
        /// DotStudio is the screensaver on `on` of `of` connected displays.
        case chosen(on: Int, of: Int)
    }

    enum Login: Equatable {
        case enabled
        case off
        /// Registered, but the user has to allow it in System Settings › General › Login Items.
        case requiresApproval
    }

    var installed: Bool
    var choice: Choice
    /// Lock Screen › "Start Screen Saver when inactive", in seconds; 0 = Never; nil = never set
    /// (macOS's default, `SetupSnapshot.defaultIdle`).
    var idleSeconds: Int?
    /// Display-off timers per power source (nil: couldn't read pmset).
    var displaySleep: DisplaySleepTimers?
    var login: Login

    /// macOS starts the screensaver after 20 minutes until the user picks another time.
    static let defaultIdle = 1200

    var isChosen: Bool { if case .chosen(let on, _) = choice { return on > 0 } else { return false } }

    /// The same three states the rest of the app shows (Installer.Status).
    var status: Installer.Status {
        guard installed else { return .notInstalled }
        if case .unknown = choice { return .ready }   // can't tell: don't nag
        return isChosen ? .ready : .notChosen
    }

    var effectiveIdle: Int { idleSeconds ?? Self.defaultIdle }
    var startsWhenInactive: Bool { effectiveIdle > 0 }

    /// Power sources whose display turns off before (or as) the screensaver would start.
    var displaySleepConflicts: [(source: String, minutes: Int)] {
        guard startsWhenInactive, let t = displaySleep else { return [] }
        var out: [(String, Int)] = []
        if let b = t.battery, b > 0, b * 60 <= effectiveIdle { out.append(("battery", b)) }
        if let a = t.ac, a > 0, a * 60 <= effectiveIdle { out.append(("power adapter", a)) }
        return out
    }
}

/// Reads a SetupSnapshot from the system. Safe off the main thread; read-only.
enum SetupProbe {
    static func read() -> SetupSnapshot {
        SetupSnapshot(installed: Installer.isInstalled,
                      choice: Installer.screensaverChoice(),
                      idleSeconds: idleSeconds(),
                      displaySleep: displaySleep(),
                      login: LoginItem.status())
    }

    /// `defaults -currentHost read com.apple.screensaver idleTime`, without a process.
    static func idleSeconds() -> Int? {
        let app = "com.apple.screensaver" as CFString
        CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let v = CFPreferencesCopyValue("idleTime" as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return (v as? NSNumber)?.intValue
    }

    private static let pmsetLock = NSLock()
    private static var pmsetCache: (at: Date, value: DisplaySleepTimers?)?

    /// `pmset -g custom` (read-only), at most every 5 s — it changes only in System Settings.
    static func displaySleep() -> DisplaySleepTimers? {
        pmsetLock.lock(); defer { pmsetLock.unlock() }
        if let c = pmsetCache, Date().timeIntervalSince(c.at) < 5 { return c.value }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "custom"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        var value: DisplaySleepTimers?
        if (try? p.run()) != nil {
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let t = DisplaySleepTimers.parse(pmsetCustom: String(decoding: data, as: UTF8.self))
            value = t.ac == nil && t.battery == nil && t.ups == nil ? nil : t
        }
        pmsetCache = (Date(), value)
        return value
    }
}

// MARK: - System Settings links

enum SystemSettingsLink {
    /// Lock Screen: "Start Screen Saver when inactive" and the display-off timers (macOS 13+).
    static func openLockScreen() {
        guard !OffscreenCapture.isActive,
              let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - The guide's state

/// What every on-screen guide shows: the latest snapshot (polled ~1 s while one is visible)
/// and the "Open at login" choice, committed when the user continues.
@MainActor
final class SetupGuideModel: ObservableObject {
    static let shared = SetupGuideModel()

    @Published private(set) var snapshot: SetupSnapshot
    /// "Open DotStudio at login" in the guide — ticked until it's been answered once, then as the
    /// login item is; applied by `commit()`.
    @Published var wantsLogin: Bool { didSet { if wantsLogin != oldValue { loginTouched = true } } }
    @Published private(set) var loginError: String?
    /// Pinned (UI shots): never polls, never commits.
    let isDemo: Bool

    private var loginTouched = false
    private var watchers = 0
    private var poll: Task<Void, Never>?
    /// Told when the installed / chosen state changes, so the gallery's card catches up.
    var onStatusChange: ((Installer.Status) -> Void)?

    init(demo: SetupSnapshot? = nil, wantsLogin: Bool? = nil) {
        isDemo = demo != nil
        let s = demo ?? SetupSnapshot(installed: Installer.isInstalled, choice: .unknown, idleSeconds: nil,
                                      displaySleep: nil, login: LoginItem.status())
        snapshot = s
        self.wantsLogin = wantsLogin ?? (s.login != .off || !LoginItem.wasAnswered)
    }

    /// A guide appeared: poll while at least one is on screen.
    func begin() {
        guard !isDemo, !OffscreenCapture.isActive else { return }
        watchers += 1
        guard poll == nil else { return }
        followLogin()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                let s = await Task.detached(priority: .utility) { SetupProbe.read() }.value
                guard let self, !Task.isCancelled else { return }
                self.apply(s)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func end() {
        guard !isDemo, watchers > 0 else { return }
        watchers -= 1
        if watchers == 0 { poll?.cancel(); poll = nil }
    }

    /// Re-read now (after Install), without waiting for the next tick.
    func refresh() {
        guard !isDemo, !OffscreenCapture.isActive else { return }
        Task { [weak self] in
            let s = await Task.detached(priority: .userInitiated) { SetupProbe.read() }.value
            self?.apply(s)
        }
    }

    private func apply(_ s: SetupSnapshot) {
        let oldStatus = snapshot.status
        if s != snapshot { snapshot = s }
        followLogin()
        if s.status != oldStatus { onStatusChange?(s.status) }
        // Allowed in System Settings meanwhile: nothing left to apply.
        if s.login == .enabled { loginError = nil }
    }

    /// Until the user moves it, the switch follows the login item as it is now, so closing the
    /// guide never undoes a change made in Settings or System Settings.
    private func followLogin() {
        guard !loginTouched else { return }
        let on = snapshot.login != .off || !LoginItem.wasAnswered
        guard wantsLogin != on else { return }
        wantsLogin = on
        loginTouched = false   // not the user's own choice
    }

    /// The user continued: apply "Open at login". Registers when ticked and not yet on;
    /// unregisters only when the user unticked it here.
    func commit() {
        guard !isDemo else { return }
        let on = snapshot.login != .off
        if wantsLogin && !on {
            loginError = LoginItem.set(true)
        } else if !wantsLogin && on && loginTouched {
            loginError = LoginItem.set(false)
        } else if !wantsLogin && loginTouched {
            AppPrefs.shared.set(true, LoginItem.declinedKey)
        }
        loginTouched = false
        refresh()
    }

    /// Opens Wallpaper settings; the floating guide (when it's the one asking) moves beside it.
    func openSystemSettings() {
        guard !OffscreenCapture.isActive else { return }
        Installer.openScreenSaverSettings()
    }
}

extension SetupGuideModel {
    /// The "Open at login" switch against changes made elsewhere (part of DOTSTUDIO_COACH_SELFTEST):
    /// a pinned login status and in-memory preferences, so nothing is registered or saved.
    static func loginChecks(_ check: (Bool, String) -> Void) {
        AppPrefs.shared.ephemeral()
        defer { LoginItem.demoStatus = nil }
        func expect(_ ok: Bool, _ what: String) { check(ok, "login: " + what) }
        func saidYes() -> Bool { !AppPrefs.shared.bool(LoginItem.declinedKey, default: true) }
        let guide = SetupGuideModel(demo: nil)
        /// The login item is now `s`, and an open guide reads it.
        func now(_ s: SetupSnapshot.Login) {
            LoginItem.demoStatus = s
            var next = guide.snapshot
            next.login = s
            guide.apply(next)
        }
        now(.off)
        expect(guide.wantsLogin, "never answered → ticked")
        guide.commit(); now(.enabled)
        expect(guide.wantsLogin && saidYes(), "closing the guide turns it on")

        LoginItem.set(false); LoginItem.demoStatus = .off   // in Settings, with the guide closed
        guide.begin(); now(.off)
        expect(!guide.wantsLogin, "turned off in Settings → unticked in the next guide")
        guide.commit(); guide.end()
        expect(!saidYes(), "…and closing that guide leaves it off")

        LoginItem.set(true); now(.enabled)
        expect(guide.wantsLogin, "turned on in Settings while the guide is open → ticked")
        now(.off)   // System Settings › Login Items: DotStudio isn't told
        expect(!guide.wantsLogin, "removed in System Settings → unticked")
        expect(!SetupGuideModel(demo: nil).wantsLogin, "…also after a relaunch")

        guide.wantsLogin = true; now(.off)
        expect(guide.wantsLogin, "ticked by the user → stays ticked")
        AppPrefs.shared.set(true, LoginItem.declinedKey)
        guide.commit()
        expect(saidYes(), "…and closing the guide turns it on")
        now(.enabled)
        guide.wantsLogin = false; now(.enabled)
        expect(!guide.wantsLogin, "unticked by the user → stays unticked")
        guide.commit()
        expect(!saidYes(), "…and closing the guide turns it off")
    }
}
