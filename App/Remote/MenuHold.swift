//  MenuHold.swift — NotchTune standing in for the menu bar item: whether it does now, whether it's
//  about to (so the item doesn't flash at every login), and the setting. AppPresence decides with it
//  (MenuHoldPolicy); RemoteHost says who's connected.

import AppKit
import Combine

final class MenuHold: ObservableObject {
    static let shared = MenuHold()

    static let hidesKey = "hideMenuBarIconForNotchTune"
    /// It had the controls when DotStudio last ran, and didn't give them back.
    static let heldLastKey = "notchTuneHadTheMenu"
    /// `open DotStudio.app --args --in-background`: start as at login, with no window.
    static let inBackground = CommandLine.arguments.contains("--in-background")

    /// Settings › General › "Hide the menu bar icon while NotchTune is connected". On by default.
    @Published var hides: Bool {
        didSet {
            guard hides != oldValue else { return }
            AppPrefs.shared.set(hides, Self.hidesKey)
            onChange()
        }
    }
    /// NotchTune is connected.
    @Published private(set) var isConnected = false
    /// …and shows the controls, so the menu bar item isn't needed.
    @Published private(set) var isHeld = false
    /// The item is away for it now (what Settings says about the menu bar follows).
    var isAway: Bool { isHeld && hides }
    private(set) var isExpected = false
    /// NotchTune is on this Mac.
    @Published private(set) var isInstalled = false

    /// AppPresence looks at the item again.
    var onChange: () -> Void = {}

    private var waitWork: DispatchWorkItem?
    private var letGoWork: DispatchWorkItem?
    private var launchObserver: NSObjectProtocol?

    private init() {
        hides = AppPrefs.shared.bool(Self.hidesKey, default: true)
    }

    // MARK: Connected (RemoteHost)

    func connected(_ connected: Bool, holds: Bool) {
        if connected { letGoWork?.cancel(); letGoWork = nil }
        if connected != isConnected { isConnected = connected }
        guard holds != isHeld else { return }
        isHeld = holds
        if holds {
            stopWaiting()
            AppPrefs.shared.set(true, Self.heldLastKey)
        } else if connected {
            forget()   // still here, and it gave them back
        }
        onChange()
    }

    /// It hung up. If it's still running a moment later it was turned off there, rather than quit,
    /// restarted or crashed: the next launch doesn't wait for it.
    func disconnected(pid: pid_t) {
        letGoWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isConnected, kill(pid, 0) == 0 else { return }
            self.forget()
        }
        letGoWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func forget() { AppPrefs.shared.set(false, Self.heldLastKey) }

    // MARK: At launch

    /// App.init: whether to keep the item back from the start. What kind of launch this is isn't
    /// known yet (decideLaunch), so it's the longer of the two answers.
    func prepareLaunch() {
        isExpected = wait(login: true) != nil
    }

    /// AppPresence has decided the launch: wait for NotchTune, or don't. (It looks at the item again
    /// as the launch ends.)
    func decideLaunch(login: Bool) {
        guard isExpected, !isHeld else { return }
        guard let seconds = wait(login: login) else { stopWaiting(); return }
        giveUp(after: seconds)
        guard Self.notchTuneRunning == nil else { return }
        // Opened at login too, after DotStudio: then it has the usual few seconds from there.
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let id = app?.bundleIdentifier, RemoteCaller.notchTuneIDs.contains(id) else { return }
            self?.giveUp(after: MenuHoldPolicy.connects)
        }
    }

    private func wait(login: Bool) -> TimeInterval? {
        let heldLast = AppPrefs.shared.bool(Self.heldLastKey, default: false)
        guard heldLast else { return nil }      // (most launches: nothing is looked up)
        return MenuHoldPolicy.wait(heldLast: heldLast, hides: hides, running: Self.notchTuneRunning != nil,
                                   installed: Self.notchTuneURL != nil, login: login)
    }

    private func giveUp(after seconds: TimeInterval) {
        waitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stopWaiting()
            self?.onChange()
        }
        waitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func stopWaiting() {
        isExpected = false
        waitWork?.cancel()
        waitWork = nil
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
    }

    // MARK: NotchTune on this Mac

    /// Settings is on screen: is it (still) installed?
    func refreshInstalled() {
        guard !OffscreenCapture.isActive else { return }
        let now = Self.notchTuneURL != nil
        if now != isInstalled { isInstalled = now }
    }

    private static var notchTuneURL: URL? {
        RemoteCaller.notchTuneIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    private static var notchTuneRunning: NSRunningApplication? {
        RemoteCaller.notchTuneIDs.lazy.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }.first
    }

    // MARK: Shots

    func setDemo(installed: Bool = false, connected: Bool = false, holds: Bool = false) {
        isInstalled = installed
        isConnected = connected
        isHeld = holds
    }
}
