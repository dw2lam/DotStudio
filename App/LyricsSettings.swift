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

private extension [LyricsStyle] {
    /// Whether a style is among those kept in the menu-bar menu (which keeps the gallery's order).
    subscript(style: LyricsStyle) -> Bool {
        get { contains(style) }
        set { self = LyricsStyle.allCases.filter { $0 == style ? newValue : contains($0) } }
    }
}

// MARK: - Style gallery

/// The style picked, playing the song that's on with the owner's settings, between the arrows that
/// step through them all; and under it a tile per style with its pin.
private struct LyricsStyleGallery: View {
    @Binding var selection: LyricsStyle
    @Binding var pinned: [LyricsStyle]
    let spec: LyricsSpec
    let behind: LyricsSpec.Backdrop
    /// Drawn as the whole screen (else as it sits on a desktop).
    let fillsScreen: Bool
    let song: LyricsSong
    @State private var hovered: LyricsStyle?
    @ObservedObject private var stills = LyricsStills.shared
    @ObservedObject private var sample = LyricsSample.shared
    @Environment(\.layout) private var layout
    @Environment(\.consoleSettings) private var console
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLength(relativeTo: .body) private var previewWidth: CGFloat = 400

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Style")
                Text("\(selection.label): \(selection.detail)")
                    .settingsText(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // First, so a style picked below plays in sight.
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: layout.controlGap) {
                    step(-1)
                    preview
                    step(1)
                }
                Text(caption)
                    .settingsText(.caption)
                    .foregroundStyle(.secondary)
                    .wrapping()
            }
            .padding(.vertical, Space.xxs)
            ForEach(LyricsStyle.Family.allCases, id: \.self) { family in
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(family.rawValue)
                        .settingsText(console ? .eyebrow : .callout)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Space.s) {
                        ForEach(LyricsStyle.allCases.filter { $0.family == family }) { tile($0) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.xxs)
        .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics style")
        .onAppear { sample.load(); stills.load(sample.song) }
        .onChange(of: sample.song) { stills.load(sample.song) }
    }

    private var columns: [GridItem] {
        let n = typeSize.isAccessibilitySize ? 2 : typeSize >= .xxxLarge ? 3 : 4
        return Array(repeating: GridItem(.flexible(minimum: 60), spacing: Space.s, alignment: .top), count: n)
    }

    private var caption: String {
        if song == .verse { return "A sample verse. Play a song that has lyrics to see its own words here." }
        if song.isVerse {
            return "\u{201C}\(song.state.title ?? "")\u{201D} by \(song.state.artist ?? ""), as a sample. Play a song that has lyrics to see its own words here."
        }
        let title = song.state.title ?? ""
        return song.track == nil ? "Looking for the words of \u{201C}\(title)\u{201D}\u{2026}"
            : "\u{201C}\(title)\u{201D}, \(song.state.isPlaying == true ? "as it plays" : "paused")"
    }

    /// The arrow to the style before or after, through every family.
    private func step(_ by: Int) -> some View {
        let to = selection.stepped(by)
        return Button { selection = to } label: {
            Image(systemName: by < 0 ? "chevron.left" : "chevron.right")
                .scaledFont { .scaled(points: 13, $0, weight: .semibold) }
        }
        .help("\(by < 0 ? "Previous" : "Next"): \(to.label)")
        .accessibilityLabel("\(by < 0 ? "Previous" : "Next") style, \(to.label)")
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
        let look = LyricsLook(style: selection, colors: spec.colors(palette: song.state.palette ?? []), font: spec.fontPreference,
                              typeScale: spec.scale, icons: spec.showsIcons, overDesktop: !fillsScreen,
                              paintsBackdrop: selection.blursArtwork && behind == .albumArt)
        return ZStack {
            if behind == .cover, let art = song.artwork {
                Color.black
                    .overlay { Image(decorative: art, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
                    .overlay(Color.black.opacity(LyricsGround.darkening(art)))
                    .clipped()
            } else {
                MusicMiniatureBackdrop(kind: .init(behind))
            }
            LyricsPreviewView(look: look, song: song, still: reduceMotion || DemoHooks.livePreviewsPaused)
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.12)))
        .frame(maxWidth: previewWidth)
        .accessibilityElement()
        .accessibilityLabel("Preview of \(selection.label)")
    }

    private func tile(_ style: LyricsStyle) -> some View {
        MusicChoiceTile(title: style.label, help: "\(style.label) \u{2014} \(style.detail)", isOn: style == selection) {
            selection = style
        } picture: {
            ZStack {
                Color.black
                if let image = stills.images[style] {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                }
            }
        }
        .overlay(alignment: .topTrailing) { pinKey(style) }
        .onHover { hovered = $0 ? style : hovered == style ? nil : hovered }
    }

    /// A tile's pin: there while the style is pinned, or under the pointer.
    @ViewBuilder
    private func pinKey(_ style: LyricsStyle) -> some View {
        let isPinned = pinned.contains(style)
        Button { $pinned[style].wrappedValue.toggle() } label: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .scaledFont { .scaled(points: 10, $0, weight: .semibold) }
                .foregroundStyle(.white)
                .padding(5)
                .background(Circle().fill(.black.opacity(0.65)))
                .overlay(Circle().strokeBorder(.white.opacity(0.25)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(7)
        .opacity(isPinned || hovered == style ? 1 : 0)
        .help(isPinned ? "Take \(style.label) out of the menu bar" : "Keep \(style.label) in the menu bar")
        .accessibilityLabel("Keep \(style.label) in the menu bar")
        .accessibilityAddTraits(isPinned ? .isSelected : [])
    }
}

// MARK: - Rows

/// Why one player's song does, or doesn't, have its words on screen: is it open, can DotStudio
/// read it, what's playing, and what was found — as far as it gets, with the fix beside the line
/// that needs one.
private struct LyricsChecklist: View {
    @Environment(\.layout) private var layout
    @Environment(\.console) private var console
    @ScaledLength(relativeTo: .caption) private var markWidth: CGFloat = 14
    let player: MusicPlayerStatus
    @ObservedObject var now: MusicNow
    /// The song shows at all (playing, or paused within the linger).
    let visible: Bool
    /// Full Screen's Lyrics layout is on: a song without words shows as Album there.
    let asAlbum: Bool

    private enum Mark { case yes, no, waiting, warning }
    private struct Step: Identifiable {
        let id: Int
        let mark: Mark
        let text: String
        var fix: (title: String, help: String, run: () -> Void)?
    }

    var body: some View {
        HStack(alignment: .top, spacing: layout.iconGap) {
            MusicAppIcon(source: player.source)
            VStack(alignment: .leading, spacing: layout.labelGap + 2) {
                Text(player.source.displayName)
                    .settingsText(.bodyEmphasis)
                ForEach(steps) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics from \(player.source.displayName)")
    }

    private func row(_ step: Step) -> some View {
        ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                mark(step.mark)
                    .scaledFont { .scaled(.caption, $0, weight: .semibold) }
                    .frame(width: markWidth)
                    .accessibilityHidden(true)
                Text(step.text)
                    .settingsText(.callout)
                    .foregroundStyle(step.mark == .yes ? .primary : .secondary)
                    .wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let fix = step.fix {
                Button(scaled: fix.title, action: fix.run)
                    .help(fix.help)
                    .fixedSize()
            }
        }
    }

    private func mark(_ m: Mark) -> some View {
        let (symbol, color): (String, Color) = switch m {
        case .yes: ("checkmark", console ? ConsoleInk.green : .green)
        case .no: ("xmark", .secondary)
        case .waiting: ("ellipsis", .secondary)
        case .warning: ("exclamationmark.triangle.fill", console ? ConsoleInk.amber : .orange)
        }
        return Image(systemName: symbol).foregroundStyle(color)
    }

    /// Up to the first thing that's missing: what comes after it can't be known yet.
    private var steps: [Step] {
        let name = player.source.displayName
        guard player.isInstalled else { return [Step(id: 0, mark: .no, text: "Not installed")] }
        guard player.isRunning else { return [Step(id: 0, mark: .no, text: "Not open. Open \(name) and play a song.")] }
        var out = [Step(id: 0, mark: .yes, text: "Open")]
        switch player.automation {
        case .allowed: out.append(Step(id: 1, mark: .yes, text: "DotStudio can read it"))
        case .unknown: out.append(Step(id: 1, mark: .waiting, text: "Checking whether DotStudio can read it"))
        case .denied:
            out.append(Step(id: 1, mark: .warning, text: "macOS is blocking it, so the words may drift",
                            fix: ("Allow\u{2026}", "Opens System Settings › Privacy & Security › Automation — turn on \(player.source.automationName) under DotStudio.",
                                  { now.allowControl(player.source) })))
        case .notDetermined:
            out.append(Step(id: 1, mark: .warning, text: "macOS hasn't asked you yet whether DotStudio can read it",
                            fix: ("Ask Now", "macOS asks whether DotStudio may control \(name). Click OK.", { now.allowControl(player.source) })))
        }
        guard player.hasTrack || player.isPlaying else { return out + [Step(id: 2, mark: .no, text: "Nothing playing")] }
        guard now.source == player.source, now.state.hasTrack else {
            let other = now.source.map { ", but DotStudio is following \($0.displayName) (Source, above)" } ?? ""
            return out + [Step(id: 2, mark: .no, text: (player.isPlaying ? "Playing" : "Paused") + other)]
        }
        let song = "\u{201C}\(now.title)\u{201D}" + (now.artist.isEmpty ? "" : " \u{2014} \(now.artist)")
        guard visible else { return out + [Step(id: 2, mark: .no, text: "Paused a while ago: \(song)")] }
        out.append(Step(id: 2, mark: .yes, text: (player.isPlaying ? "Playing " : "Paused: ") + song))
        let again = ("Try Again", "Look this song up once more.", { now.retryLyrics() })
        switch now.lyricsStatus {
        case nil: out.append(Step(id: 3, mark: .waiting, text: "Lyrics not looked up yet"))
        case .searching: out.append(Step(id: 3, mark: .waiting, text: "Looking for lyrics\u{2026}"))
        case .word, .line:
            if now.lyricsTrack?.otherLength == true {
                out.append(Step(id: 3, mark: .warning, text: "Playing at another length than its lyrics were timed for. If they're off, move Timing below."))
            } else {
                out.append(Step(id: 3, mark: .yes, text: now.lyricsStatus == .word ? "Timed word by word" : "Timed line by line, words estimated"))
            }
        case .instrumental: out.append(Step(id: 3, mark: .no, text: "Instrumental" + album))
        case .missing: out.append(Step(id: 3, mark: .no, text: "No lyrics found for this song" + album, fix: again))
        case .offline: out.append(Step(id: 3, mark: .no, text: "Offline" + album, fix: again))
        }
        return out
    }

    private var album: String { asAlbum ? ", so it shows as Album" : "" }
}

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
