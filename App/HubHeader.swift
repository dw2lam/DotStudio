//  HubHeader.swift — Console's header strip in the main window: the wordmark, the keys' faces,
//  the space between them, and the update key.

import SwiftUI

/// Console (the Stitch header strip): a hairline after the traffic lights, the orange light,
/// the name, and the app's real version on a small tag.
struct HubWordmark: View {
    // Just the name (owner, 2026-11-26): no dot, rule or version tag. Drawn in dots, as the
    // website's wordmark (owner, 2026-11-27: "put this logo instead of having regular text"): the
    // same 5 × 7 dot grid per letter (Doto's, as web/src/site/art.tsx Wordmark), letters 6
    // pitches apart; the dots a little fuller than the website's (0.74 of the pitch, not 0.6) so
    // they hold up at this small size. The d's top dot is the signal orange, as on the app icon.
    // Beside it, top right, the app's own version (major.minor) as a small orange accent, as the
    // site's hero has it (owner: "each time there's an update, it propagates the version").
    @ScaledLength(relativeTo: .body) private var height: CGFloat = 18

    private static let rows: [Character: [String]] = [
        "d": ["....#", "....#", ".##.#", "#..##", "#...#", "#..##", ".##.#"],
        "o": [".....", ".....", ".###.", "#...#", "#...#", "#...#", ".###."],
        "t": [".#...", ".#...", "####.", ".#...", ".#...", ".#..#", "..##."],
        "s": [".....", ".....", ".###.", "#....", ".###.", "....#", "####."],
        "u": [".....", ".....", "#...#", "#...#", "#...#", "#..##", ".##.#"],
        "i": ["..#..", ".....", ".##..", "..#..", "..#..", "..#..", ".###."],
        // the version's digits, on the same grid
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": ["####.", "....#", "....#", ".###.", "....#", "....#", "####."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
        ".": [".", ".", ".", ".", ".", ".", "#"],
    ]
    private static let word = Array("dotstudio")
    private static let dot = 0.74
    /// The app's version as the hero shows it: major.minor ("1.7").
    private static let version: String = {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return v.split(separator: ".").prefix(2).joined(separator: ".")
    }()

    /// Dots for `text` at `pitch`, left to right: each glyph its width + 1 pitch apart; the
    /// width in pitches and the dots (the accent dot apart, if `accent` says which).
    private static func layout(_ text: [Character], pitch: Double,
                               accent: ((Int, Int, Int) -> Bool)? = nil) -> (w: Double, dots: Path, lit: Path) {
        var dots = Path(), lit = Path(), x0 = 0
        for (i, ch) in text.enumerated() {
            let g = rows[ch] ?? []
            let gw = g.first?.count ?? 0
            for (y, row) in g.enumerated() {
                for (x, c) in row.enumerated() where c == "#" {
                    let d = dot * pitch
                    let r = CGRect(x: Double(x0 + x) * pitch, y: Double(y) * pitch, width: d, height: d)
                    if accent?(i, x, y) == true { lit.addEllipse(in: r) } else { dots.addEllipse(in: r) }
                }
            }
            x0 += gw + 1
        }
        return (Double(max(x0 - 1, 0)) - 1 + dot, dots, lit)
    }

    var body: some View {
        let pitch = height / (6 + Self.dot)
        let name = Self.layout(Self.word, pitch: pitch) { i, x, y in i == 0 && y == 0 && x == 4 }
        let small = pitch * 0.42
        let ver = Self.layout(Array(Self.version), pitch: small)
        HStack(alignment: .top, spacing: pitch * 1.4) {
            Canvas { ctx, _ in
                ctx.fill(name.dots, with: .color(ConsoleInk.ink))
                ctx.fill(name.lit, with: .color(ConsoleInk.signal))
            }
            .frame(width: name.w * pitch, height: height)
            if !Self.version.isEmpty {
                Canvas { ctx, _ in ctx.fill(ver.dots, with: .color(ConsoleInk.signal)) }
                    .frame(width: ver.w * small, height: (6 + Self.dot) * small)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Self.version.isEmpty ? "DotStudio" : "DotStudio \(Self.version)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// A header key's glyph: 20 pt square, so every key is the same 38 pt square (the keycap's
/// 9 pt padding around it, over a 2 pt skirt; 36 + 4, and 32 + 4, before).
private struct HubIconLabelStyle: LabelStyle {
    @ScaledLength(relativeTo: .body) private var box: CGFloat = 20
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .scaledFont { .scaled(points: 15, $0, weight: .medium) }
            .frame(width: box, height: box)
    }
}

extension View {
    /// A Console header key: a 38 pt square keycap around the item's icon.
    func hubHeaderKey() -> some View {
        labelStyle(HubIconLabelStyle())
            .buttonStyle(.keycap(padding: EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)))
            .padding(.horizontal, Space.xxs / 2)   // the Stitch header's 4 pt between keys
    }
}

/// The flexible space between the wordmark and the keys, so the keys sit flush right with the
/// window's title hidden. macOS 26: a ToolbarSpacer. Before it: a Spacer as a primary-action
/// item (a macOS toolbar turns a bare Spacer into its flexible space), declared first among
/// the primary actions so it always lands between the wordmark and the keys — whether or not
/// that toolbar already puts its own flexible space there (two just share the gap).
struct HubToolbarSpace: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible)
        } else {
            ToolbarItem(placement: .primaryAction) { Spacer() }
        }
    }
}

/// The unified title bar draws its own material behind the header strip — and on macOS 26+ fades
/// it in whenever the pointer enters the title bar (owner, 2026-11-27: "it fills in … can you
/// disable that?"). Console paints the strip the chassis, always, on every macOS: one surface with
/// the window, nothing to fill in on hover.
struct HubToolbarBackground: ViewModifier {
    let console: Bool

    func body(content: Content) -> some View {
        if console {
            content
                .toolbarBackground(ConsoleInk.chassis, for: .windowToolbar)
                .toolbarBackground(.visible, for: .windowToolbar)
        } else {
            content
        }
    }
}

/// Console: "Update to 1.6.9" as an orange key in the header (the stock capsule button is
/// Classic's). Only while an update is downloaded and waiting, like UpdateReadyButton.
struct HubUpdateKey: View {
    @EnvironmentObject var updates: UpdateController

    var body: some View {
        if case .readyToInstall(let v) = updates.state {
            Button { updates.primaryAction() } label: {
                HubKeyLabel(text: "Update to \(v)", symbol: "arrow.down.circle.fill")
                    .padding(.vertical, 2)
            }
            .buttonStyle(.keycap(.signal))
            .help("DotStudio \(v) is downloaded — click to restart and finish updating (or it installs when you quit)")
            .accessibilityLabel("Update to \(v)")
        }
    }
}

extension ToolbarContent {
    /// Console: a toolbar item without the system's shared glass backing (macOS 26), so its
    /// keycaps sit straight on the header strip.
    @ToolbarContentBuilder
    func consoleBareToolbarItem() -> some ToolbarContent {
        if #available(macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
