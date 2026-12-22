//  HubParts.swift — the Console gallery's small parts, shared by its tiles (StyleTile.swift) and
//  decks (DestinationCards.swift): measures, a key's label, tags and a style's name row.

import SwiftUI

// MARK: - Console hub parts

/// Console (the Stitch main hub): the gallery's measures that Layout.swift has no token for —
/// the design's 6 pt panels and 4 pt wells and keys.
enum HubMetrics {
    /// A deck, a tile, the hover bar.
    static let panelRadius: CGFloat = 6
    /// A picture's well, a key, the search well.
    static let wellRadius: CGFloat = 4
    /// A small key's padding (Customize, Preview, the hover bar's keys): 7 × 10 around an
    /// 11.5 pt legend — about 29 pt of face over a 2 pt skirt (6 × 10 over 4 pt, and 4 × 8, before).
    static let smallKey = EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
    /// An icon-only small key ("…").
    static let squareKey = EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8)
    /// The keycap's skirt (Console.swift): the room it takes under every key's face.
    static let keySkirt: CGFloat = ConsoleKeycapStyle.skirt
}

/// Console: what a small key prints — an optional glyph and a mono-caps legend (the keycap
/// sets the ink).
struct HubKeyLabel: View {
    let text: String
    var symbol: String? = nil
    var trailingSymbol: String? = nil

    var body: some View {
        HStack(spacing: Space.xxs) {
            if let symbol { glyph(symbol) }
            Text(text).textRole(.consoleKeySmall)
            if let trailingSymbol { glyph(trailingSymbol) }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name).scaledFont { .scaled(points: 10.5, $0, weight: .bold) }
    }
}

/// Console: a small printed tag on a picture — where a style plays. Orange for the
/// screensaver, blue for the wallpaper, a grey key-face tag for a place it waits (the
/// playlist, the night, a When rule not on screen).
struct HubTag: View {
    enum Tone { case signal, blue, plain }
    let text: String
    var symbol: String? = nil
    var tone: Tone = .plain
    /// When its row is too narrow for the words, it shows only its symbol (the words in the
    /// tooltip and to VoiceOver) instead of keeping its own width. Pure SwiftUI text and
    /// shapes, so choosing by fit is safe here (no AppKit control inside).
    var truncates = false

    var body: some View {
        if truncates, let symbol {
            ViewThatFits(in: .horizontal) {
                tag(words: true).fixedSize()
                tag(words: false).fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(text)
            }
            .help(text)
        } else {
            tag(words: true).fixedSize()
        }
    }

    private func tag(words: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        return HStack(spacing: words ? 3 : 0) {
            if let symbol {
                Image(systemName: symbol).scaledFont { .scaled(points: 8.5, $0, weight: .bold) }
            }
            // (without the words: a zero-width copy keeps the tag the height of a worded one)
            Text(text).textRole(.legend).lineLimit(1)
                .frame(width: words ? nil : 0)
                .opacity(words ? 1 : 0)
        }
        .foregroundStyle(tone == .plain ? ConsoleInk.ink : ConsoleInk.onSignal)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(shape.fill(tone == .signal ? ConsoleInk.signal : tone == .blue ? ConsoleInk.blue : ConsoleInk.keyFace))
        .overlay(shape.strokeBorder(tone == .plain ? ConsoleInk.hairline : .clear, lineWidth: 1))
    }
}

/// Console: the tags on a pad's picture — what TileBadgeCluster says in Classic, on the same
/// conditions. A filled tag means it's on screen there now; a grey one says where it waits.
struct HubTileTags: View {
    let badges: TileBadges
    let rotates: Bool

    var body: some View {
        if !badges.isEmpty {
            let ssOn = badges.screensaverDisplay.map { " \u{00B7} \($0)" } ?? ""
            let wpOn = badges.wallpaperDisplay.map { " \u{00B7} \($0)" } ?? ""
            FlowLayout(spacing: Space.xxs, lineSpacing: Space.xxs) {
                if let rule = badges.rule, badges.showsRule {
                    HubTag(text: "When" + (badges.playingNow ? ssOn : ""), symbol: rule.symbol,
                           tone: badges.playingNow ? .signal : .plain)
                        .help(badges.playingNow ? "Playing now for the When rule \u{201C}\(rule.name)\u{201D}"
                                                : "Plays for the When rule \u{201C}\(rule.name)\u{201D}")
                        .accessibilityLabel(badges.playingNow ? "Playing for When rule \(rule.name)" : "When rule \(rule.name)")
                } else if badges.onScreensaver && badges.showsLineup {
                    if rotates {
                        // On screen now: the lineup's pick, or a display's own style.
                        let now = badges.playingNow || badges.pinnedScreensaver
                        HubTag(text: now ? "Screensaver" + ssOn : "Playlist", tone: now ? .signal : .plain)
                            .help(badges.playingNow ? "In the screensaver playlist — on screen now" : "In the screensaver playlist")
                    } else {
                        HubTag(text: "Screensaver" + ssOn, tone: .signal)
                            .help("Plays as your screensaver\(badges.screensaverDisplay.map { " on \($0)" } ?? "")")
                    }
                } else if badges.pinnedScreensaver {
                    HubTag(text: "Screensaver" + ssOn, tone: .signal)
                        .help("Plays as the screensaver\(badges.screensaverDisplay.map { " on \($0)" } ?? " on some displays")")
                }
                if badges.night && badges.showsLineup {
                    // Filled while it's the one on screen (at night).
                    HubTag(text: "Night", symbol: "moon.fill",
                           tone: badges.playingNow && !badges.onScreensaver ? .signal : .plain)
                        .help(badges.playingNow ? "Plays at night — on screen now" : "Plays at night")
                }
                if (badges.wallpaper && !badges.sharedWallpaperOffScreen) || badges.pinnedWallpaper {
                    HubTag(text: "Wallpaper" + wpOn, tone: .blue)
                        .help("Playing as your wallpaper\(badges.wallpaperDisplay.map { " on \($0)" } ?? "")")
                }
            }
            .transition(.opacity)
        }
    }
}

/// Console: a pad's name and, on the right, what makes it live — WEATHER (amber), LIVE SKY
/// (blue), DAY/NIGHT (grey), as printed words. On a pad too narrow for the words and the
/// whole name, the words become glyphs in the same colours (their meaning stays in the
/// tooltip and for VoiceOver).
struct HubNameRow: View {
    @Environment(\.colorScheme) private var scheme
    let name: String
    let traits: LiveTraits

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(words: true, nameFixed: true)
            row(words: false, nameFixed: false)
        }
    }

    private func row(words: Bool, nameFixed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Group {
                if nameFixed {
                    Text(name).lineLimit(1).fixedSize()
                } else {
                    Text(name).truncating(name)
                }
            }
            .textRole(.padName)
            .foregroundStyle(ConsoleInk.ink)
            Spacer(minLength: 0)
            if traits.weather || traits.sky || traits.dayNight {
                HStack(alignment: .firstTextBaseline, spacing: Space.xxs + 2) {
                    if traits.weather { weather(words) }
                    if traits.sky { sky(words) }
                    if traits.dayNight { dayNight(words) }
                }
                .fixedSize()
            }
        }
    }

    private var dark: Bool { scheme == .dark }

    /// Amber is a light: printed on the graphite, a filled tag on the light body (amber text
    /// on off-white can't be read).
    @ViewBuilder private func weather(_ words: Bool) -> some View {
        Group {
            if words {
                Text("Weather").textRole(.legend)
                    .foregroundStyle(dark ? ConsoleInk.amber : ConsoleInk.onSignal)
                    .padding(.horizontal, dark ? 0 : 3)
                    .background(RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(dark ? Color.clear : ConsoleInk.amber))
            } else {
                Image(systemName: "cloud.sun.fill")
                    .scaledFont { .scaled(points: 10.5, $0, weight: .semibold) }
                    .foregroundStyle(dark ? ConsoleInk.amber : Self.amberInk)
            }
        }
        .help("Live weather — shows your real weather (rain, clouds, fog) as it changes")
        .accessibilityLabel("Live weather")
    }

    /// The amber glyph on the light body: darkened to read (≈ 4.5:1 on the panel).
    private static let amberInk = Color(nsColor: NSColor(srgbRed: 0.55, green: 0.38, blue: 0, alpha: 1))

    @ViewBuilder private func sky(_ words: Bool) -> some View {
        let ink = dark ? ConsoleInk.blue : ConsoleInk.blueInk
        Group {
            if words {
                Text("Live sky").textRole(.legend).foregroundStyle(ink)
            } else {
                Image(systemName: "sun.horizon.fill")
                    .scaledFont { .scaled(points: 10.5, $0, weight: .semibold) }
                    .foregroundStyle(ink)
            }
        }
        .help("Live sky — its light follows the real sun: sunrise, day, sunset and night")
        .accessibilityLabel("Live sky")
    }

    @ViewBuilder private func dayNight(_ words: Bool) -> some View {
        Group {
            if words {
                Text("Day/Night").textRole(.legend)
            } else {
                Image(systemName: "circle.lefthalf.filled")
                    .scaledFont { .scaled(points: 10.5, $0, weight: .semibold) }
            }
        }
        .foregroundStyle(ConsoleInk.pinkInk)   // each live trait its own ink: weather amber, sky blue, day & night pink
        .help("Day & night — a day version and a night version, switching at sunrise and sunset")
        .accessibilityLabel("Day and night")
    }
}
