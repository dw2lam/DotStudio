//  MusicMiniatures.swift — small pictures of the screen with music on it, to pick from: Full Screen's
//  layouts, and the tile and the backdrops the lyrics styles share.

import SwiftUI

/// Full Screen's layouts as labelled miniatures of the screen — Album (art left, type right),
/// Stage (art centred, type below), Cover (the art fills it, type bottom-left) — drawn over the backdrop picked for them, so the pair reads as the screen you'll get. Equal columns
/// across the value column; the selected one gets an accent ring and a semibold label.
/// Also on the onboarding's music step.
struct MusicLayoutChoice: View {
    @Binding var selection: MusicSpec.FullLayout
    let backdrop: MusicSpec.Backdrop
    @Environment(\.layout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: layout.controlGap) {
            ForEach(MusicSpec.FullLayout.arrangements) { option in
                cell(option)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layout")
    }

    private func cell(_ option: MusicSpec.FullLayout) -> some View {
        MusicChoiceTile(title: option.label, help: Self.help(option), isOn: option == selection) {
            selection = option
        } picture: {
            MusicLayoutMiniature(layout: option, backdrop: option == .cover ? .cover : .init(backdrop))
        }
    }

    private static func help(_ option: MusicSpec.FullLayout) -> String {
        switch option {
        case .album: return "Album — the cover on the left, the song in big type beside it"
        case .stage: return "Stage — the cover in the middle, the song centred under it"
        case .cover: return "Cover — the cover fills the screen, the song at the bottom left"
        case .lyrics: return "Lyrics — the words, lit as they’re sung"
        }
    }
}

/// One picture to pick: a 16:10 miniature with its name under it, an accent ring and a semibold
/// name on the one picked (Full Screen's layouts, the lyrics styles).
struct MusicChoiceTile<Picture: View>: View {
    @Environment(\.layout) private var layout
    let title: String
    let help: String
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder var picture: () -> Picture

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
        Button(action: action) {
            VStack(spacing: layout.labelGap) {
                picture()
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.12)))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: Radius.concentric(Radius.s, inset: -3), style: .continuous)
                        .strokeBorder(isOn ? Color.accentColor : .clear, lineWidth: 2))
                // The semibold copy (hidden) sizes every label, so picking one never re-wraps it.
                ZStack {
                    Text(title).textRole(.calloutEmphasis).hidden()
                    Text(title).textRole(isOn ? .calloutEmphasis : .callout)
                        .foregroundStyle(isOn ? .primary : .secondary)
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityHint(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What's behind a miniature's music: a stand-in cover's living art, the screensaver blurred and
/// dimmed, black, or the cover itself with the shader's scrim under the type.
struct MusicMiniatureBackdrop: View {
    enum Kind {
        case livingArt, veil, black, cover
        init(_ b: MusicSpec.Backdrop) { self = b == .albumArt ? .livingArt : .veil }
        init(_ b: LyricsSpec.Backdrop) {
            switch b {
            case .black: self = .black
            case .cover: self = .cover
            case .albumArt: self = .livingArt
            case .screensaver: self = .veil
            }
        }
    }
    let kind: Kind

    /// A stand-in cover: warm, with a bright corner, like most album art.
    static let art = LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.36),
                                             Color(red: 0.78, green: 0.27, blue: 0.48),
                                             Color(red: 0.32, green: 0.18, blue: 0.52)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Living art: the cover's colours as soft fields.
    private static let livingArt = LinearGradient(colors: [Color(red: 0.55, green: 0.24, blue: 0.40),
                                                           Color(red: 0.26, green: 0.14, blue: 0.36),
                                                           Color(red: 0.62, green: 0.34, blue: 0.24)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing)
    /// The screensaver, blurred and dimmed: cool and quiet.
    private static let veil = LinearGradient(colors: [Color(red: 0.20, green: 0.27, blue: 0.33),
                                                      Color(red: 0.10, green: 0.12, blue: 0.16)],
                                             startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            switch kind {
            case .black:
                Color.black
            case .cover:
                ZStack {
                    Self.art
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                }
            case .livingArt:
                ZStack {
                    Self.livingArt
                    Circle().fill(Color(red: 0.95, green: 0.55, blue: 0.35).opacity(0.45))
                        .frame(width: h * 0.9).blur(radius: h * 0.18).offset(x: w * 0.45, y: -h * 0.2)
                }
            case .veil:
                ZStack {
                    Self.veil
                    // A hint of the style behind, softly blurred.
                    Circle().fill(Color(red: 0.55, green: 0.70, blue: 0.80).opacity(0.25))
                        .frame(width: h * 0.7).blur(radius: h * 0.16).offset(x: -w * 0.1, y: h * 0.35)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A schematic of one Full Screen layout: the backdrop, the artwork and three lines of type
/// (title, artist, progress), in the proportions MusicOverlayLayer uses — or Lyrics' three lines
/// of words, one lit (LyricsNudge).
struct MusicLayoutMiniature: View {
    let layout: MusicSpec.FullLayout
    let backdrop: MusicMiniatureBackdrop.Kind

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                MusicMiniatureBackdrop(kind: backdrop)
                switch layout {
                case .album:
                    let s = h * 0.5
                    artTile(s).offset(x: w * 0.14, y: (h - s) / 2)
                    lines(width: w * 0.36, scale: h).offset(x: w * 0.14 + s + w * 0.07, y: h * 0.36)
                case .stage:
                    let s = h * 0.42
                    artTile(s).offset(x: (w - s) / 2, y: h * 0.12)
                    lines(width: w * 0.36, scale: h, centred: true).offset(x: w * 0.32, y: h * 0.12 + s + h * 0.07)
                case .cover:
                    lines(width: w * 0.4, scale: h).offset(x: w * 0.08, y: h * 0.58)
                case .lyrics:
                    verse(h).frame(width: w, height: h)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func artTile(_ s: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: s * 0.08, style: .continuous)
            .fill(MusicMiniatureBackdrop.art)
            .frame(width: s, height: s)
            .shadow(color: .black.opacity(0.35), radius: s * 0.08, y: s * 0.04)
    }

    /// Three lines of words, each word a bar: sung, being sung (lit, as tall as it's read), to come.
    private func verse(_ h: CGFloat) -> some View {
        let lines: [[CGFloat]] = [[0.26, 0.14, 0.34], [0.18, 0.40, 0.22], [0.30, 0.12, 0.24]]
        return VStack(spacing: h * 0.10) {
            ForEach(lines.indices, id: \.self) { l in
                HStack(spacing: h * 0.06) {
                    ForEach(lines[l].indices, id: \.self) { w in
                        let lit = l == 1 && w == 1, sung = l == 0 || (l == 1 && w == 0)
                        Capsule()
                            .fill(lit ? Color(LyricsColors.standard.highlight) : .white.opacity(sung ? 0.92 : 0.32))
                            .frame(width: h * lines[l][w], height: h * 0.105)
                            .scaleEffect(lit ? 1.18 : 1)
                    }
                }
            }
        }
    }

    /// Title, artist and a progress bar, as white bars.
    private func lines(width: CGFloat, scale h: CGFloat, centred: Bool = false) -> some View {
        VStack(alignment: centred ? .center : .leading, spacing: h * 0.045) {
            Capsule().fill(.white.opacity(0.95)).frame(width: width * 0.8, height: h * 0.07)
            Capsule().fill(.white.opacity(0.7)).frame(width: width * 0.55, height: h * 0.045)
            Capsule().fill(.white.opacity(0.45)).frame(width: width, height: h * 0.02)
                .padding(.top, h * 0.03)
        }
        .frame(width: width, alignment: centred ? .center : .leading)
    }
}
