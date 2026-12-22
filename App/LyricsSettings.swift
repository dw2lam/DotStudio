//  LyricsSettings.swift — Settings › Music's Lyrics section, under Music: where the words show (the
//  screensaver, the same switch as Show music's Lyrics; the lock screen; the desktop), and — while any of
//  those is on — why they are or aren't showing (a checklist per player), the song's timing, the
//  style gallery with its preview, and only the options the style picked uses.

import SwiftUI

extension MusicSpec {
    /// The screensaver shows lyrics.
    var showsLyricsLayout: Bool { show == .lyrics }
}

struct LyricsSettingsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var now = MusicNow.shared
    @ObservedObject private var roster = DisplayRoster.shared
    @ObservedObject private var sample = LyricsSample.shared
    @Environment(\.layout) private var layout
    @Environment(\.consoleSettings) private var console
    @Environment(\.dynamicTypeSize) private var typeSize

    private var music: MusicSpec { model.library.musicSettings }

    var body: some View {
        let music = self.music, spec = music.lyricsSettings
        Section {
            SwitchRow("Lyrics on the screensaver", note: "The words fill the screen while a song plays. The same as Lyrics under Show music.",
                      isOn: Binding(get: { model.library.musicSettings.show == .lyrics }, set: { model.setLyricsOnScreensaver($0) }))
            if LyricsWindows.lockScreenSupported {
                SwitchRow("Lyrics on the lock screen", note: "The words over the lock screen while a song plays.",
                          isOn: binding(\.showsOnLockScreen) { $0.onLockScreen = $1 })
            }
            SwitchRow("Lyrics on the desktop", note: "Behind your windows and icons, while the Mac is unlocked.",
                      isOn: binding(\.showsWhileUnlocked) { $0.whileUnlocked = $1 })
            if spec.showsWhileUnlocked {
                SwitchRow("Float above windows", note: "Over everything you have open instead. Clicks pass through.",
                          isOn: binding(\.floatsOverWindows) { $0.overWindows = $1 ? true : nil })
            }
            if spec.usesWindows {
                Toggle("Keep the screen awake while music plays", isOn: binding(\.keepsAwake) { $0.keepAwake = $1 })
                    .formSwitchSize()
                if LyricsMenuEdits.offersDisplays(spec, connected: roster.displays.map(\.key)) {
                    ForEach(roster.displays) { d in
                        Toggle("Show on \(menuName(d.name))", isOn: display(d.key))
                            .formSwitchSize()
                    }
                }
            }
            if music.needsLyrics {
                checklist(music)
                timing(music)
                options(music)
            }
        } header: {
            SettingsHeader("Lyrics")
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                SettingsNote("Lyrics come from LRCLIB, a free community library, so some songs have none and some are a little off. Only the song's title, artist, album and length are sent, and only while lyrics are on. The sample song is looked up the same way.")
            }
        }
    }

    // MARK: The song

    /// The players on this Mac, each with what it takes for its song's words to show.
    @ViewBuilder
    private func checklist(_ music: MusicSpec) -> some View {
        if now.isMonitoring {
            let installed = now.players.filter(\.isInstalled)
            ForEach(installed.isEmpty ? now.players : installed, id: \.source) { p in
                LyricsChecklist(player: p, now: now, visible: now.isVisible(music), asAlbum: music.showsLyricsLayout)
            }
        }
    }

    @ViewBuilder
    private func timing(_ music: MusicSpec) -> some View {
        // (nothing to time without words on screen)
        if now.isVisible(music), now.lyricsStatus == .word || now.lyricsStatus == .line {
            let reach = now.lyricsTrack?.reach ?? 1
            LyricsSliderRow(title: "Timing", note: "Words behind the music? Drag right to bring them sooner. For this song only.",
                            value: Binding(get: { now.lyricsOffset }, set: { now.setLyricsOffset($0) }),
                            range: -reach...reach, step: reach > 1 ? 0.25 : 0.05, standard: 0,
                            readout: { abs($0) < 0.001 ? "0 s" : String(format: "%@%.2f s", $0 < 0 ? "\u{2212}" : "+", abs($0)) },
                            spoken: { abs($0) < 0.001 ? "On time" : String(format: "%.2f seconds %@", abs($0), $0 < 0 ? "later" : "sooner") })
        }
    }

    // MARK: The look

    @ViewBuilder
    private func options(_ music: MusicSpec) -> some View {
        let spec = music.lyricsSettings, style = spec.stylePreference
        LyricsStyleGallery(selection: binding(\.stylePreference) { $0.style = $1 },
                           pinned: binding(\.pinnedStyles) { $0.pinned = $1.isEmpty ? nil : $1 },
                           spec: spec, behind: behind(music), fillsScreen: fillsScreen(music), song: song(music))
        Toggle("Keep \(style.label) in the menu bar", isOn: binding({ $0.pinnedStyles.contains(style) }) { spec, on in
            var pins = spec.pinnedStyles
            pins[style] = on
            spec.pinned = pins.isEmpty ? nil : pins
        })
        .formSwitchSize()
        // (an Album Art style and Sky are their own background)
        if music.showsLyricsLayout, !style.isItsOwnBackdrop {
            LabeledContent("Behind the lyrics") {
                SettingsPopUp(title: "Behind the lyrics", selection: binding(\.backdropPreference) { $0.backdrop = $1 },
                              options: LyricsSpec.Backdrop.allCases.map { ($0.label, $0) })
            }
        }
        if spec.usesWindowBackdrop {
            let title = Self.windowBackdropTitle(spec)
            // (with one, black and the cover come to the same: LyricsWindowsPolicy.ground)
            let kinds = LyricsSpec.WindowBackdrop.allCases.filter { $0 != .cover || !style.isItsOwnBackdrop }
            LabeledContent(title) {
                SettingsPopUp(title: title,
                              selection: binding({ style.isItsOwnBackdrop && $0.windowBackdropPreference == .cover ? .black : $0.windowBackdropPreference }) {
                                  $0.windowBackdrop = $1 == .none ? nil : $1
                              },
                              options: kinds.map { ($0.label, $0) })
            }
        }
        if style.takesIcons {
            Toggle("Word icons", isOn: binding(\.showsIcons) { $0.icons = $1 })
                .formSwitchSize()
        }
        if style.takesAppearance {
            LabeledContent("Font") {
                SettingsPopUp(title: "Font", selection: binding(\.fontPreference) { $0.font = $1 },
                              options: LyricsFont.allCases.map { ($0.label, $0) })
            }
            Toggle("Match the album cover", isOn: binding(\.matchesCover) { $0.matchCover = $1 })
                .formSwitchSize()
            if !spec.matchesCover {
                LabeledContent("Colours") {
                    // Wraps at large text.
                    FlowLayout(spacing: layout.itemGap, lineSpacing: layout.labelGap) {
                        well("Lyrics", \.text) { $0.text = $1 }
                        well("Highlight", \.highlight) { $0.highlight = $1 }
                        well("Secondary", \.secondary) { $0.secondary = $1 }
                    }
                    .fixedSize(horizontal: typeSize < .xxxLarge, vertical: true)
                }
            }
        }
        LyricsSliderRow(title: "Size", value: binding(\.scale) { $0.size = $1 == 1 ? nil : $1 },
                        range: LyricsSpec.sizes, step: 0.05, standard: 1,
                        readout: { "\(Int(($0 * 100).rounded()))%" }, spoken: { "\(Int(($0 * 100).rounded())) percent" })
    }

    private static func windowBackdropTitle(_ s: LyricsSpec) -> String {
        let desktop = s.showsWhileUnlocked && !s.floatsOverWindows
        return "Behind them on the " + (s.showsOnLockScreen ? desktop ? "lock screen and desktop" : "lock screen" : "desktop")
    }

    /// The preview: the screensaver's lyrics when it shows them, else the windows'.
    private func fillsScreen(_ music: MusicSpec) -> Bool {
        let s = music.lyricsSettings
        return music.showsLyricsLayout || (s.showsWhileUnlocked && !s.floatsOverWindows && s.windowBackdropPreference != .none)
    }
    private func behind(_ music: MusicSpec) -> LyricsSpec.Backdrop {
        let s = music.lyricsSettings
        if s.stylePreference.isItsOwnBackdrop { return .black }
        if music.showsLyricsLayout { return s.backdropPreference }
        return s.usesWindowBackdrop && s.windowBackdropPreference == .cover ? .cover : .black
    }

    /// The song that's on, once it has words (or while they're looked up); else the sample.
    private func song(_ music: MusicSpec) -> LyricsSong {
        guard now.isVisible(music) else { return sample.song }
        if let track = now.lyricsTrack, !track.lines.isEmpty { return LyricsSong(track: track, state: now.state, artwork: now.artwork) }
        return now.lyricsStatus == .searching ? LyricsSong(track: nil, state: now.state, artwork: now.artwork) : sample.song
    }

    @ViewBuilder
    private func well(_ title: String, _ get: KeyPath<LyricsColors, RGBA>, _ set: @escaping (inout LyricsSpec, RGBA) -> Void) -> some View {
        let color = Binding<Color>(get: { Color(music.lyricsSettings.ownColors[keyPath: get]) },
                                   set: { c in
                                       var v = RGBA(c); v.a = 1
                                       model.updateLyrics { set(&$0, v) }
                                   })
        if console {
            ConsoleColorWell(title: title, color: color)
        } else {
            HStack(spacing: layout.labelGap + 2) {
                ColorPicker("\(title) colour", selection: color, supportsOpacity: false)
                    .labelsHidden()
                    .adaptiveControlSize()
                Text(title)
                    .textRole(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }

    private func binding<V>(_ get: @escaping (LyricsSpec) -> V, _ set: @escaping (inout LyricsSpec, V) -> Void) -> Binding<V> {
        Binding(get: { get(model.library.musicSettings.lyricsSettings) },
                set: { v in model.updateLyrics { set(&$0, v) } })
    }

    private func display(_ key: String) -> Binding<Bool> {
        binding({ $0.shows(onDisplay: key) }) { LyricsMenuEdits.show(&$0, $1, display: key) }
    }
}

/// A switch with a line about it.
private struct SwitchRow: View {
    let title: String
    let note: String
    @Binding var isOn: Bool
    init(_ title: String, note: String, isOn: Binding<Bool>) { self.title = title; self.note = note; _isOn = isOn }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(note)
                    .settingsText(.caption)
                    .foregroundStyle(.secondary)
                    .wrapping()
            }
        }
        .formSwitchSize()
    }
}

// MARK: - Rows

/// A slider with its value and a Reset, in the current appearance; `note` under it.
private struct LyricsSliderRow: View {
    @Environment(\.layout) private var layout
    @Environment(\.consoleSettings) private var console
    @ScaledLength(relativeTo: .body) private var segmentWidth: CGFloat = SettingsMetrics.segmentWidth
    @ScaledLength(relativeTo: .caption) private var valueWidth: CGFloat = 44
    let title: String
    var note: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let standard: Double
    let readout: (Double) -> String
    let spoken: (Double) -> String

    private var isStandard: Bool { abs(value - standard) < step / 2 }

    var body: some View {
        // Snapped here: a stepped stock slider draws a tick for every step.
        let snapped = Binding<Double>(get: { value }, set: { v in
            let n = min(max((v / step).rounded() * step, range.lowerBound), range.upperBound)
            let clean = (n * 100).rounded() / 100
            if clean != value { value = clean }
        })
        VStack(alignment: .leading, spacing: layout.labelGap) {
            SettingsValueRow(title, valueWidth: segmentWidth) {
                HStack(spacing: layout.controlGap) {
                    if console {
                        ConsoleSlider(title: title, value: snapped, range: range, step: step, detents: [standard], readout: readout)
                    } else {
                        Slider(value: snapped, in: range)
                            .labelsHidden()
                            .accessibilityLabel(title)
                            .accessibilityValue(spoken(value))
                        Text(readout(value))
                            .textRole(.value)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: valueWidth, alignment: .trailing)
                    }
                    Button(scaled: "Reset") { value = standard }
                        .disabled(isStandard)
                        .fixedSize()
                        .accessibilityLabel("Reset \(title.lowercased())")
                }
            }
            if let note {
                Text(note)
                    .settingsText(.caption)
                    .foregroundStyle(.secondary)
                    .wrapping()
            }
        }
    }
}
