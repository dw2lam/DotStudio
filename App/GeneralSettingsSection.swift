//  GeneralSettingsSection.swift — Settings › General: how the app runs, and its menu bar icon.

import SwiftUI

/// How DotStudio runs: in the menu bar when its window is closed (menu-bar mode, on by
/// default — AppPresence), and whether it opens at login (quietly in the menu bar in
/// menu-bar mode, else with its window — the footer says which). Also the way back into the
/// guided setup ("Run Setup Again"), and the one-time "start at login" suggestion when the
/// wallpaper or music display was just turned on (LoginItem.swift).
struct GeneralSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var presence = AppPresence.shared
    @ObservedObject private var nudge = LoginNudge.shared
    @ObservedObject private var notch = MenuHold.shared
    /// Read through LoginItem (pinned in UI shots; never SMAppService there).
    @State private var loginStatus = LoginItem.status()
    @State private var loginError: String?
    @AppStorage(MenuBarIcon.key) private var menuBarIcon: MenuBarIcon = .standard
    @AppStorage(Appearance.key) private var appearance: Appearance = Appearance.defaultChoice
    @Environment(\.consoleSettings) private var console
    @AppStorage(ColorMode.key) private var colorMode: ColorMode = .auto

    private var opensAtLogin: Bool { loginStatus != .off }
    /// A warning's colour: orange; Console's signal ink (readable on its light body).
    private var warning: Color { console ? ConsoleInk.signalInk : .orange }

    var body: some View {
        Section {
            if nudge.pending != nil { LoginNudgeBanner(topPadding: 0) }
            Toggle("Keep running in the menu bar", isOn: $presence.menuBarMode)
                .formSwitchSize()
            MenuBarIconChoice(selection: $menuBarIcon)
            notchTune
            // Issue #6: an experiment, tried for real before anything is kept.
            // Shows what is drawn (Appearance.effective: DOTSTUDIO_APPEARANCE, or Classic in a
            // headless run), so a render never shows a choice the window doesn't wear.
            let shownAppearance = Binding(get: { Appearance.effective(saved: appearance) }, set: { appearance = $0 })
            let mode = Binding(get: { colorMode }, set: { colorMode = $0; ColorMode.apply($0) })
            // Theme: a picture of the window in each theme, with its name. Mode: plain choice.
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Theme")
                ThemePictureChoices(selection: shownAppearance)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            if console {
                LabeledContent("Mode") {
                    ConsoleSegments(title: "Mode", selection: mode,
                                    options: ColorMode.allCases.map { ($0.title, $0) })
                }
            } else {
                Picker("Mode", selection: mode) {
                    ForEach(ColorMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Toggle("Open DotStudio at login", isOn: Binding(get: { opensAtLogin }, set: setOpenAtLogin))
                .formSwitchSize()
            if loginStatus == .requiresApproval {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text("Allow DotStudio in System Settings › General › Login Items.")
                        .settingsText(.caption).foregroundStyle(warning).wrapping()
                    Spacer(minLength: 0)
                    Button(scaled: "Open Login Items\u{2026}") { LoginItem.openLoginItemsSettings() }
                        .buttonStyle(.link)
                }
            } else if let loginError {
                Text(loginError).settingsText(.caption).foregroundStyle(warning).wrapping()
            }
            LabeledContent("Screensaver setup") {
                Button(scaled: "Run Setup Again\u{2026}") { SetupGuidePanel.shared.show(model: model) }
                    .help("The step-by-step guide: install, choose DotStudio in System Settings, and check the settings that keep it working")
            }
        } header: {
            SettingsHeader("General")
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                SettingsNote(closingNote)
                if opensAtLogin { SettingsNote(loginNote) }
            }
        }
        .onAppear {
            loginStatus = LoginItem.status()
            notch.refreshInstalled()
        }
        // The real status, not a copy from when Settings opened: the nudge's Turn On, the guide
        // or an assistant (MCP, general.openAtLogin) may have changed it; System Settings ›
        // Login Items too (approved, or switched off), seen when DotStudio is active again.
        .onChange(of: nudge.pending) { loginStatus = LoginItem.status() }
        .onReceive(NotificationCenter.default.publisher(for: LoginItem.didChange)) { _ in
            loginStatus = LoginItem.status()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = LoginItem.status()
            notch.refreshInstalled()
        }
    }

    /// NotchTune can show the menu bar menu's controls in the notch (App/Remote). Only with NotchTune
    /// here; the switch only while there's an icon to hide for it.
    @ViewBuilder private var notchTune: some View {
        if notch.isInstalled || notch.isConnected {
            LabeledContent("NotchTune") {
                Text(notch.isConnected ? "Connected" : "Connect it in NotchTune's Settings")
                    .foregroundStyle(.secondary)
            }
        }
        if notch.isHeld {
            Toggle("Hide the menu bar icon while NotchTune is connected", isOn: $notch.hides)
                .formSwitchSize()
        }
    }

    /// What closing the window does (AppPresence.windowClosed).
    private var closingNote: String {
        switch (presence.menuBarMode, notch.isHeld) {
        case (true, _) where notch.isAway:
            return "Closing the window takes DotStudio out of the Dock; it keeps running, so your live wallpaper keeps playing. Open or quit it from NotchTune."
        case (true, _):
            return "Closing the window takes DotStudio out of the Dock; it keeps running in the menu bar, so your live wallpaper keeps playing. Open or quit it from there."
        case (false, true):
            return "While NotchTune is connected, closing the window keeps DotStudio running. Open or quit it from NotchTune."
        case (false, false):
            return "Closing the window quits DotStudio — unless a live wallpaper is playing or lyrics are set to show outside the screensaver; then it stays in the menu bar until you turn them off."
        }
    }

    /// What a login launch does (AppPresence.decideLaunch).
    private var loginNote: String {
        let quietly = notch.isAway ? "quietly" : "quietly in the menu bar"
        return presence.menuBarMode
            ? "At login it starts \(quietly), without opening its window."
            : "At login it opens its window — or, if your live wallpaper or lyrics were on, starts \(quietly) and keeps them going."
    }

    private func setOpenAtLogin(_ on: Bool) {
        loginError = LoginItem.set(on)
        loginStatus = LoginItem.status()
    }
}

/// The menu bar icon as a row of big icon buttons (it fills in while a live wallpaper plays).
private struct MenuBarIconChoice: View {
    @Binding var selection: MenuBarIcon
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.consoleSettings) private var console
    @State private var hovered: MenuBarIcon?
    @ScaledLength(relativeTo: .body) private var keySide: CGFloat = 38

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Menu bar icon")
                Text("\(selection.name) — it fills in while a live wallpaper plays.")
                    .settingsText(.callout).foregroundStyle(.secondary)
            }
            if console { consoleKeys } else { classicKeys }
        }
        .padding(.vertical, console ? 0 : Space.xs)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: selection)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: hovered)
    }

    /// Console: a row of square keys; the chosen icon's key is orange. They wrap at large text.
    private var consoleKeys: some View {
        FlowLayout(spacing: Space.xs, lineSpacing: Space.xs, alignment: .leading) {
            ForEach(MenuBarIcon.allCases) { i in
                Button { selection = i } label: {
                    Image(systemName: i.symbol(live: false))
                        .font(.system(size: keySide * 0.44))
                        .frame(width: keySide, height: keySide)
                }
                .buttonStyle(.keycap(i == selection ? .signal : .plain, padding: EdgeInsets()))
                .help(i.name)
                .accessibilityLabel(i.name)
                .accessibilityAddTraits(i == selection ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private var classicKeys: some View {
            HStack(spacing: Space.xs) {
                ForEach(MenuBarIcon.allCases) { i in
                    Button { selection = i } label: {
                        Image(systemName: i.symbol(live: false))
                            .font(.system(size: 18))
                            .frame(width: 44, height: 44)
                            .background(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                                .fill(i == selection ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                                .strokeBorder(i == selection ? Color.accentColor : Color.primary.opacity(hovered == i ? 0.15 : 0),
                                              lineWidth: i == selection ? 2 : 1))
                            .scaleEffect(hovered == i && i != selection ? 1.05 : 1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                    .help(i.name)
                    .accessibilityLabel(i.name)
                    .accessibilityAddTraits(i == selection ? [.isButton, .isSelected] : .isButton)
                }
            }
    }
}
