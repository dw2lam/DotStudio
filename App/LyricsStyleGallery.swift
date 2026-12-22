//  LyricsStyleGallery.swift — Settings › Music's lyrics styles: the one picked, playing, over a tile
//  for every style.

import SwiftUI

/// The style picked, playing the song that's on with the owner's settings, between the arrows that
/// step through them all; and under it a tile per style with its pin.
struct LyricsStyleGallery: View {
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

extension [LyricsStyle] {
    /// Whether a style is among those kept in the menu-bar menu (which keeps the gallery's order).
    subscript(style: LyricsStyle) -> Bool {
        get { contains(style) }
        set { self = LyricsStyle.allCases.filter { $0 == style ? newValue : contains($0) } }
    }
}
