//  LoginItem.swift — opening DotStudio at login: the login item itself, and the one-time
//  suggestion to turn it on when the live wallpaper or music would otherwise stop at a restart.

import SwiftUI
import Combine
import ServiceManagement

// MARK: - Login item

/// DotStudio's own login item (SMAppService.mainApp). Status reads are pinned in UI shots;
/// register / unregister never run there.
enum LoginItem {
    /// UI shots: the status every reader sees.
    static var demoStatus: SetupSnapshot.Login?
    /// The answer to "Open at login" (guide, Settings, the nudge, an assistant): true = no, false = yes.
    static let declinedKey = "setupGuide.loginDeclined"

    private static var isRenderingShots: Bool { OffscreenCapture.isActive }

    static func status() -> SetupSnapshot.Login {
        if let demoStatus { return demoStatus }
        if isRenderingShots { return .off }
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .off
        }
    }

    /// Posted (on the main queue) after `set`, from wherever it was changed — Settings, the
    /// guide, the nudge, an assistant over MCP — so every reader re-reads the status.
    static let didChange = Notification.Name("com.davidlam.DotStudio.LoginItem.didChange")

    /// Registers or unregisters, and remembers the answer. Returns an error message on failure.
    @discardableResult
    static func set(_ on: Bool) -> String? {
        if !on { AppPrefs.shared.set(true, declinedKey) }
        defer { DispatchQueue.main.async { NotificationCenter.default.post(name: didChange, object: nil) } }
        do {
            if !isRenderingShots, demoStatus == nil {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            }
            if on { AppPrefs.shared.set(false, declinedKey) }   // a yes that failed is asked again
            return nil
        } catch {
            return "Couldn't change the login item: \(error.localizedDescription)"
        }
    }

    static func openLoginItemsSettings() {
        guard !isRenderingShots else { return }
        SMAppService.openSystemSettingsLoginItems()
    }

    /// "Open at login" was answered before. From then on an item that's off was turned off by the
    /// user, here or in System Settings: the guide doesn't pre-tick it again.
    static var wasAnswered: Bool {
        AppPrefs.shared.bool(declinedKey, default: true) == AppPrefs.shared.bool(declinedKey, default: false)
    }
}

// MARK: - Login nudge

/// Turning on the live wallpaper or the music display while DotStudio doesn't open at login:
/// once, an inline suggestion to start it at login (both stop after a restart otherwise).
@MainActor
final class LoginNudge: ObservableObject {
    static let shared = LoginNudge()
    enum Kind: Equatable { case wallpaper, music }

    @Published private(set) var pending: Kind?
    static let answeredKey = "loginNudgeAnswered"

    private weak var model: AppModel?
    private var subs: Set<AnyCancellable> = []
    private var wallpaperOn = false
    private var musicOn = false

    func attach(model: AppModel) { self.model = model }

    /// After launch-time restores, so restoring a wallpaper never counts as turning it on.
    func start() {
        guard !OffscreenCapture.isActive, subs.isEmpty, let model else { return }
        wallpaperOn = WallpaperController.shared.isActive
        musicOn = model.library.musicSettings.displayMode != .off
        let changes = WallpaperController.shared.objectWillChange.map { _ in () }
            .merge(with: model.objectWillChange.map { _ in () })
        changes
            .receive(on: DispatchQueue.main)   // objectWillChange fires before the change
            .sink { [weak self] in MainActor.assumeIsolated { self?.evaluate() } }
            .store(in: &subs)
        // Music is on by default (Corner), so it's never "turned on": suggest it instead the
        // first time a song is actually playing for the screensaver / wallpaper to show.
        MusicMonitor.shared.$state
            .map { $0.hasTrack && ($0.isPlaying ?? false) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] playing in MainActor.assumeIsolated { if playing { self?.songShown() } } }
            .store(in: &subs)
    }

    /// Once ever: the first song shown while music is on and DotStudio doesn't open at login.
    static let songSeenKey = "loginNudgeMusicSongSeen"

    private func songShown() {
        guard let model, model.library.musicSettings.displayMode != .off,
              !AppPrefs.shared.bool(Self.songSeenKey, default: false) else { return }
        AppPrefs.shared.set(true, Self.songSeenKey)
        guard pending == nil, !AppPrefs.shared.bool(Self.answeredKey, default: false),
              LoginItem.status() == .off else { return }
        pending = .music
    }

    /// UI shots (main thread): show the suggestion for `kind`.
    nonisolated func setDemo(_ kind: Kind?) {
        MainActor.assumeIsolated { pending = kind }
    }

    private func evaluate() {
        guard let model else { return }
        let wp = WallpaperController.shared.isActive
        let music = model.library.musicSettings.displayMode != .off
        defer { wallpaperOn = wp; musicOn = music }
        if !wp && pending == .wallpaper { pending = nil }
        if !music && pending == .music { pending = nil }
        let turnedOn: Kind? = wp && !wallpaperOn ? .wallpaper : music && !musicOn ? .music : nil
        guard let turnedOn, pending == nil,
              !AppPrefs.shared.bool(Self.answeredKey, default: false),
              LoginItem.status() == .off else { return }
        pending = turnedOn
    }

    func turnOn() {
        AppPrefs.shared.set(true, Self.answeredKey)
        LoginItem.set(true)
        pending = nil
    }

    func notNow() {
        AppPrefs.shared.set(true, Self.answeredKey)
        pending = nil
    }
}

/// The nudge, inline: in the card (or Settings section) where the user just turned it on.
struct LoginNudgeBanner: View {
    @ObservedObject private var nudge = LoginNudge.shared
    @Environment(\.layout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.console) private var console
    /// Only for this kind; nil: either.
    var kind: LoginNudge.Kind?
    /// Space above it when it shows (the card's banner slot has none of its own).
    var topPadding: CGFloat?

    var body: some View {
        Group {
            if let pending = nudge.pending, kind == nil || kind == pending {
                content(pending)
                    .padding(.top, topPadding ?? layout.itemGap)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: nudge.pending)
    }

    @ViewBuilder
    private func content(_ pending: LoginNudge.Kind) -> some View {
        if console {
            consoleContent(pending)
        } else {
            classicContent(pending)
        }
    }

    private func sentence(_ pending: LoginNudge.Kind) -> String {
        let what = pending == .wallpaper ? "your live wallpaper keeps playing" : "music keeps showing on your screensaver"
        return "Start DotStudio at login so \(what) after a restart."
    }

    /// Console: a module on the surface with an orange edge — the power glyph on an orange
    /// square, the sentence, then NOT NOW (a grey key) and TURN ON (the orange key).
    private func consoleContent(_ pending: LoginNudge.Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: Space.s) {
                ConsoleIconSquare(symbol: "power", fill: ConsoleInk.signal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open at login").textRole(.legend).foregroundStyle(ConsoleInk.signalInk)
                        .accessibilityHidden(true)
                    Text(sentence(pending))
                        .textRole(.consoleBodySmall)
                        .foregroundStyle(ConsoleInk.ink)
                        .wrapping()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.xs) {
                Button { nudge.notNow() } label: { Text("Not Now").textRole(.consoleKey) }
                    .buttonStyle(.keycap(padding: HubMetrics.smallKey))
                Button { nudge.turnOn() } label: { Text("Turn On").textRole(.consoleKey) }
                    .buttonStyle(.keycap(.signal, padding: HubMetrics.smallKey))
                    .accessibilityHint("Opens DotStudio quietly in the menu bar when you log in")
            }
            .fixedSize()
        }
        .padding(Space.s)
        .background(shape.fill(ConsoleInk.surface))
        .overlay(shape.strokeBorder(ConsoleInk.signal.opacity(0.7), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestion: start DotStudio at login")
    }

    private func classicContent(_ pending: LoginNudge.Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        return ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: layout.itemGap) {
                Image(systemName: "power.circle.fill")
                    .scaledFont { .scaled(points: 20, $0) }
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(sentence(pending))
                    .textRole(.callout)
                    .wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: layout.controlGap) {
                Button { nudge.notNow() } label: { Text("Not Now").textRole(.body) }
                    .buttonStyle(.link)
                Button { nudge.turnOn() } label: { Text("Turn On").textRole(.body) }
                    .glassButton(.prominent)
                    .adaptiveControlSize()
                    .accessibilityHint("Opens DotStudio quietly in the menu bar when you log in")
            }
            .fixedSize()
        }
        .padding(layout.itemGap)
        .background(shape.fill(Color.accentColor.opacity(0.10)))
        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.22)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestion: start DotStudio at login")
    }
}
