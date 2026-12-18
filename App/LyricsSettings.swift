//  LyricsSettings.swift — Settings › Music's rows for Full Screen's Lyrics layout, right under
//  the layout tiles: the style gallery (a tile per style, and a preview playing the demo verse),
//  what's behind the words, then only the options the style picked uses (word icons, font,
//  colours), the size, and — while a song plays — what's known about its lyrics and its timing.

import SwiftUI

struct LyricsSettingsRows: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var now: MusicNow
    @Environment(\.layout) private var layout
    @Environment(\.consoleSettings) private var console

    private var spec: LyricsSpec { model.library.musicSettings.lyricsSettings }

    var body: some View {
        let spec = self.spec, style = spec.stylePreference
        LyricsStyleGallery(selection: binding(\.stylePreference) { $0.style = $1 }, spec: spec, palette: palette)
        LabeledContent("Behind the lyrics") {
            SettingsPopUp(title: "Behind the lyrics", selection: binding(\.backdropPreference) { $0.backdrop = $1 },
                          options: LyricsSpec.Backdrop.allCases.map { ($0.label, $0) })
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
                    .fixedSize(horizontal: typeFits, vertical: true)
                }
            }
        }
        LyricsSliderRow(title: "Size", value: binding(\.scale) { $0.size = $1 == 1 ? nil : $1 },
                        range: LyricsSpec.sizes, step: 0.05, standard: 1,
                        readout: { "\(Int(($0 * 100).rounded()))%" }, spoken: { "\(Int(($0 * 100).rounded())) percent" })
        if now.isVisible(model.library.musicSettings), let status = now.lyricsStatus {
            LyricsStatusRow(status: status) { now.retryLyrics() }
            // (nothing to time without words on screen)
            if status == .word || status == .line {
                LyricsSliderRow(title: "Timing", note: "Words behind the music? Drag right to bring them sooner. For this song only.",
                                value: Binding(get: { now.lyricsOffset }, set: { now.setLyricsOffset($0) }),
                                range: -1...1, step: 0.05, standard: 0,
                                readout: { abs($0) < 0.001 ? "0 s" : String(format: "%@%.2f s", $0 < 0 ? "\u{2212}" : "+", abs($0)) },
                                spoken: { abs($0) < 0.001 ? "On time" : String(format: "%.2f seconds %@", abs($0), $0 < 0 ? "later" : "sooner") })
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private var typeFits: Bool { typeSize < .xxxLarge }

    /// The cover the preview matches: the song's while one shows, else the demo's.
    private var palette: [RGBA] {
        if now.isVisible(model.library.musicSettings), let p = now.state.palette, !p.isEmpty { return p }
        return LyricsDemo.palette
    }

    @ViewBuilder
    private func well(_ title: String, _ get: KeyPath<LyricsColors, RGBA>, _ set: @escaping (inout LyricsSpec, RGBA) -> Void) -> some View {
        let color = Binding<Color>(get: { Color(spec.ownColors[keyPath: get]) },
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

    private func binding<V>(_ get: KeyPath<LyricsSpec, V>, _ set: @escaping (inout LyricsSpec, V) -> Void) -> Binding<V> {
        Binding(get: { model.library.musicSettings.lyricsSettings[keyPath: get] },
                set: { v in model.updateLyrics { set(&$0, v) } })
    }
}

// MARK: - Style gallery

/// A tile per style, and under them the one picked, playing the demo verse with the owner's settings.
private struct LyricsStyleGallery: View {
    @Binding var selection: LyricsStyle
    let spec: LyricsSpec
    let palette: [RGBA]
    @ObservedObject private var stills = LyricsStills.shared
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
            // Last, so it's beside the options under it that change it.
            preview
                .padding(.top, Space.xxs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.xxs)
        .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics style")
        .onAppear { stills.load() }
    }

    private var columns: [GridItem] {
        let n = typeSize.isAccessibilitySize ? 2 : typeSize >= .xxxLarge ? 3 : 4
        return Array(repeating: GridItem(.flexible(minimum: 60), spacing: Space.s, alignment: .top), count: n)
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
        let look = LyricsLook(style: selection, colors: spec.colors(palette: palette), font: spec.fontPreference,
                              typeScale: spec.scale, icons: spec.showsIcons)
        return ZStack {
            MusicMiniatureBackdrop(kind: .init(spec.backdropPreference))
            LyricsPreviewView(look: look, still: reduceMotion || DemoHooks.livePreviewsPaused)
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
    }
}

// MARK: - Rows

/// What's known about the playing song's lyrics, with Try Again where another look may help.
private struct LyricsStatusRow: View {
    @Environment(\.layout) private var layout
    let status: LyricsStatus
    let retry: () -> Void

    var body: some View {
        ReflowStack(rowAlignment: .center, columnAlignment: .leading, spacing: layout.itemGap) {
            VStack(alignment: .leading, spacing: layout.labelGap) {
                Text("Lyrics for this song")
                Text(status.line)
                    .settingsText(.caption)
                    .foregroundStyle(.secondary)
                    .wrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if status == .missing || status == .offline {
                Button(scaled: "Try Again", action: retry)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension LyricsStatus {
    /// In words, for the owner.
    var line: String {
        switch self {
        case .searching: return "Looking for lyrics\u{2026}"
        case .word: return "Timed word by word"
        case .line: return "Timed line by line, words estimated"
        case .instrumental: return "Instrumental, so it shows as Album"
        case .missing: return "No lyrics found for this song, so it shows as Album"
        case .offline: return "Offline, so it shows as Album"
        }
    }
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
