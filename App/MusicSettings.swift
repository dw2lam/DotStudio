//  MusicSettings.swift — Settings › Music's Music section: the players and what they may do, the
//  song, Show music and its options. (Where it goes: MusicSlots.swift.)

import SwiftUI

struct MusicSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var now = MusicNow.shared
    @ObservedObject private var presence = AppPresence.shared
    @ObservedObject private var notch = MenuHold.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth

    private var spec: MusicSpec { model.library.musicSettings }

    var body: some View {
        let spec = self.spec
        let showsTrack = now.isVisible(spec)
        Section {
            if now.isMonitoring {
                // The song itself is on the row below while it shows; the player rows say only
                // what each player is doing.
                MusicPlayerRow(status: now.spotify, now: now, showsTrack: !showsTrack)
                MusicPlayerRow(status: now.music, now: now, showsTrack: !showsTrack)
            } else {
                Text("DotStudio isn't watching Spotify or Apple Music right now — choose Compact, Full Screen or Lyrics below.")
                    .settingsText(.caption)
                    .foregroundStyle(.secondary)
                    .wrapping()
            }
            if showsTrack {
                MusicSettingsNowPlaying(now: now)
            }
            // "Show music", then only the options of the mode picked.
            VisualSettingRow(title: "Show music", detail: showMusicDetail(spec), demo: .music(spec.displayMode, position: spec.corner, lyrics: spec.show == .lyrics)) {
                ScaledSegmentedPicker(title: "Show music", selection: Binding(get: { model.library.musicSettings.show },
                                                                              set: { model.setMusicShow($0) }),
                                      options: MusicSpec.Show.allCases.map { ($0.label, $0) },
                                      fills: typeSize >= .xxxLarge, alignment: .leading)
                    .fixedSize(horizontal: typeSize < .xxxLarge, vertical: true)
            }
            if spec.displayMode == .corner {
                LabeledContent("Position") {
                    SettingsPopUp(title: "Position", selection: binding(\.corner) { $0.cardCorner = $1 },
                                  options: MusicSpec.Corner.allCases.map { ($0.label, $0) })
                }
                SettingsValueRow("Size", valueWidth: segmentWidth) {
                    ScaledSegmentedPicker(title: "Size", selection: binding(\.cardSizePreference) { $0.cardSize = $1 },
                                          options: MusicSpec.CardSize.allCases.map { ($0.label, $0) }, fills: true)
                }
            }
            if spec.show == .fullScreen {
                // The layout as small pictures of the screen (they show the backdrop picked
                // below); Cover is the artwork itself, so "Behind the music" leaves with it.
                SettingsValueRow("Layout", valueWidth: segmentWidth) {
                    MusicLayoutChoice(selection: binding(\.layout) { $0.fullLayout = $1 }, backdrop: spec.backdrop)
                }
                if spec.layout.usesBackdrop {
                    SettingsValueRow("Behind the music", valueWidth: segmentWidth) {
                        ScaledSegmentedPicker(title: "Behind the music", selection: binding(\.backdrop) { $0.fullBackdrop = $1 },
                                              options: MusicSpec.Backdrop.allCases.map { ($0.label, $0) }, fills: true)
                    }
                }
            }
            if spec.displayMode != .off {
                // Reads off (and is off — MusicSpec.drawsOnWallpaper) only with Show music off,
                // where it's hidden; the stored choice comes back with music.
                Toggle("Also on the live wallpaper", isOn: binding(\.drawsOnWallpaper) { $0.cardOnWallpaper = $1 })
                    .formSwitchSize()
                LabeledContent("Keep a paused song for") {
                    SettingsPopUp(title: "Keep a paused song for", selection: binding(\.linger) { $0.lingerMinutes = $1 },
                                  options: lingerOptions(spec.linger).map { (Self.lingerLabel($0), $0) })
                }
            }
            if spec.needsMonitoring {       // (the lyrics windows follow it too)
                SettingsValueRow("Source", valueWidth: segmentWidth) {
                    ScaledSegmentedPicker(title: "Source", selection: binding(\.sourcePreference) { $0.source = $1 },
                                          options: MusicSpec.SourcePreference.allCases.map { ($0.label, $0) }, fills: true)
                }
            }
            // The same switch as General's: the screensaver only knows what's playing while
            // DotStudio runs.
            Toggle("Keep running in the menu bar", isOn: $presence.menuBarMode)
                .formSwitchSize()
        } header: {
            SettingsHeader("Music")
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                SettingsNote("While a song plays in Spotify or Apple Music, the screensaver shows it over whatever style is playing — as a compact card (in a corner, an edge’s middle or the centre), or full screen: over the album's living art or your screensaver, softly blurred, or on the cover itself — or the song's lyrics. When the music stops, the screensaver is all that's left.")
                // What closing the window does (AppPresence.windowClosed), as General says.
                SettingsNote(closingNote)
                SettingsNote("Song details come from the players on this Mac. When a player doesn't hand over the cover, DotStudio looks it up in Spotify's or Apple's public catalog. Only the song's ID, or its artist and album (its title when there's no album), is sent.")
            }
        }
        .onAppear { now.refreshAutomation() }
    }

    private var closingNote: String {
        if notch.isHeld, notch.isAway || !presence.menuBarMode {
            return "DotStudio has to be running to know what's playing — while NotchTune is connected, closing its window keeps it running."
        }
        return presence.menuBarMode
            ? "DotStudio has to be running to know what's playing — closing its window keeps it in the menu bar."
            : "DotStudio has to be running to know what's playing. With Keep running in the menu bar off, closing its window quits DotStudio — unless a live wallpaper is playing — and the screensaver stops showing what's playing."
    }

    private func showMusicDetail(_ spec: MusicSpec) -> String {
        switch spec.show {
        case .off: return "The screensaver never shows what's playing."
        case .corner: return "A compact card with the song — in a corner, the middle of an edge, or the centre."
        case .fullScreen: return "The song and its cover fill the screen while it plays."
        case .lyrics: return "The song's words fill the screen, lit as they're sung. Pick a style under Lyrics."
        }
    }

    /// A binding to one music setting: reads the resolved value, writes the stored field.
    private func binding<V>(_ get: KeyPath<MusicSpec, V>, _ set: @escaping (inout MusicSpec, V) -> Void) -> Binding<V> {
        Binding(get: { model.library.musicSettings[keyPath: get] },
                set: { v in
                    var m = model.library.musicSettings
                    set(&m, v)
                    guard m != model.library.music else { return }
                    model.library.music = m
                    model.save()
                })
    }

    private func lingerOptions(_ current: Double) -> [Double] {
        var opts: [Double] = [1, 5, 15]
        if !opts.contains(current) { opts.append(current); opts.sort() }
        return opts
    }

    static func lingerLabel(_ m: Double) -> String {
        if m < 1 { return "\(Int((m * 60).rounded())) seconds" }
        let n = Int(m.rounded())
        return n == 1 ? "1 minute" : "\(n) minutes"
    }
}

/// One player's line: its icon and name, what it's doing, and whether DotStudio may control
/// it — with the fix-it when it may not. The permission moves under the status when the row
/// runs out of room (large text, a long song name).
struct MusicPlayerRow: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    let status: MusicPlayerStatus
    @ObservedObject var now: MusicNow
    /// Name the song in the status — off while Settings shows it on its own row.
    var showsTrack = true

    var body: some View {
        ReflowStack(rowAlignment: .center, columnAlignment: .trailing, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: layout.iconGap) {
                MusicAppIcon(source: status.source)
                VStack(alignment: .leading, spacing: layout.labelGap) {
                    Text(status.source.displayName)
                        .settingsText(.bodyEmphasis)
                    Text(detail)
                        .settingsText(.caption)
                        .foregroundStyle(.secondary)
                        .truncating(detail, lines: 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            permission
        }
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        if !status.isInstalled { return "Not installed" }
        if !status.isRunning { return "Not open" }
        let isShown = showsTrack && now.source == status.source && now.state.hasTrack
        if status.isPlaying {
            return isShown ? "Playing \u{201C}\(now.title)\u{201D}" + (now.artist.isEmpty ? "" : " \u{2014} \(now.artist)") : "Playing"
        }
        if status.hasTrack {
            return isShown ? "Paused \u{00B7} \u{201C}\(now.title)\u{201D}" : "Paused"
        }
        return "Open \u{00B7} nothing playing"
    }

    @ViewBuilder private var permission: some View {
        if status.isRunning {
            switch status.automation {
            case .allowed:
                Group {
                    if console {
                        ConsoleLED(on: true, color: ConsoleInk.green, label: "Allowed").fixedSize()
                    } else {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .textRole(.caption)
                            .foregroundStyle(.green)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .help("DotStudio can read exact progress and artwork, and play or pause \(status.source.displayName).")
            case .denied:
                HStack(spacing: layout.controlGap) {
                    if console {
                        ConsoleLED(on: true, color: ConsoleInk.amber, label: "Needs permission").fixedSize()
                    } else {
                        Label("Needs permission", systemImage: "exclamationmark.triangle.fill")
                            .textRole(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Button(scaled: "Allow\u{2026}") { now.allowControl(status.source) }
                        .help("Opens System Settings › Privacy & Security › Automation — turn on \(status.source.automationName) under DotStudio.")
                }
            case .notDetermined:
                Button(scaled: "Allow\u{2026}") { now.allowControl(status.source) }
                    .help("Lets DotStudio read exact progress and artwork, and play or pause \(status.source.displayName). macOS asks once.")
            case .unknown:
                EmptyView()
            }
        }
    }
}

/// What's playing, with its cover and the controls — in Settings while a song shows.
private struct MusicSettingsNowPlaying: View {
    @Environment(\.layout) private var layout
    @ObservedObject var now: MusicNow
    @ScaledLength(relativeTo: .body) private var art: CGFloat = 40

    var body: some View {
        ReflowStack(rowAlignment: .center, columnAlignment: .trailing, spacing: layout.itemGap) {
            HStack(alignment: .center, spacing: layout.iconGap) {
                MusicArtThumb(image: now.artwork, side: art)
                VStack(alignment: .leading, spacing: layout.labelGap) {
                    Text(now.title)
                        .settingsText(.bodyEmphasis)
                        .truncating(now.title)
                    let sub = [now.artist, now.isPlaying ? now.sourceName : "Paused"].filter { !$0.isEmpty }
                        .joined(separator: " \u{00B7} ")
                    Text(sub)
                        .settingsText(.caption)
                        .foregroundStyle(.secondary)
                        .truncating(sub)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MusicTransport(now: now, glass: false)
                .adaptiveControlSize(.regular)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now playing")
    }
}

/// A player's own app icon (read from disk; the app is never launched), or a note glyph.
struct MusicAppIcon: View {
    let source: MusicSource
    @ScaledLength(relativeTo: .body) private var side: CGFloat = 24

    var body: some View {
        Group {
            if let img = Self.icon(source) {
                Image(nsImage: img).resizable().interpolation(.high)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.6))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private static var cache: [MusicSource: NSImage] = [:]

    static func icon(_ source: MusicSource) -> NSImage? {
        if let hit = cache[source] { return hit }
        guard let id = source.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        cache[source] = img
        return img
    }
}
