//  Console.swift — the "Console" appearance (issue #6, experimental): DotStudio as a small,
//  precise instrument. Since 2026-11-26 it follows the owner's own Google Stitch redesign: a
//  warm off-white / graphite body, keys with travel (a slim 2 pt skirt the face sinks into),
//  recessed wells, one orange signal, and three bundled SIL OFL faces (App/Fonts, registered
//  through ATSApplicationFontsPath): Wix Madefor Display for titles, Instrument Sans for text,
//  Source Code Pro for legends and readouts.
//
//  What it is made of:
//    • Appearance  — Settings › General › Appearance: Classic (default) / Console. Read with
//                    @Environment(\.console); ContentView publishes it.
//    • ConsoleInk  — the colour tokens: chassis (warm grey; graphite in Dark Mode), panel,
//                    hairline, ink, legend, one signal orange, and four knob colours.
//    • Legends     — tiny mono caps (`TextRole.legend`) and readouts (`TextRole.readout`).
//    • ConsoleLED  — a small status light (colour + its legend, never colour alone).
//    • ConsoleKnob — a real control (ConsoleKnob.swift): a rotary knob that acts as a slider
//                    (drag up/down, scroll, arrow keys, ⌥ for fine steps, double-click or ⌫ to
//                    reset, click the readout to type a value), with a detent at its default.
//    • ConsoleTouch — what's being turned right now, for the preview's coloured tag.
//
//  Guardrails (issue #6): every knob changes the output; legends only where they help; Dynamic
//  Type through TextRole; VoiceOver sees knobs as adjustable sliders; Reduce Motion respected.

import SwiftUI
import AppKit

// MARK: - Appearance

enum Appearance: String, CaseIterable, Identifiable {
    case classic, console
    var id: String { rawValue }
    var title: String { self == .classic ? "Classic" : "Middle-Aged Engineering" }  // "Retro" until 2026-11-28 (owner: the site's joke, in the app too)
    static let key = "appearance"
    /// The theme until someone picks one: Retro since the 2026-11 redesign (owner: "switch to
    /// the new theme by default"). A saved choice — Classic included — is always kept.
    static let defaultChoice: Appearance = .console
    /// DEV / offscreen renders: DOTSTUDIO_APPEARANCE=console|classic wins over the saved choice
    /// (UIShots never writes the user's own preference).
    static let forced: Appearance? = ProcessInfo.processInfo.environment["DOTSTUDIO_APPEARANCE"].flatMap(Appearance.init)
}

/// Light or dark for the app's own windows (Settings › General › Mode), in either appearance.
/// Auto follows macOS. Never applied in a headless run (renders set their own).
enum ColorMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .auto: "Auto"; case .light: "Light"; case .dark: "Dark" } }
    static let key = "colorMode"
    static var saved: ColorMode {
        UserDefaults.standard.string(forKey: key).flatMap(ColorMode.init) ?? .auto
    }
    @MainActor static func apply(_ mode: ColorMode = saved) {
        guard !Appearance.isHeadlessRun, DemoHooks.appearance == nil else { return }
        switch mode {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

private struct ConsoleKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The Console appearance is on (Settings › General › Appearance).
    var console: Bool {
        get { self[ConsoleKey.self] }
        set { self[ConsoleKey.self] = newValue }
    }
}

// MARK: - Colour

/// Console's colour tokens. Each adapts to Light / Dark (a graphite chassis).
enum ConsoleInk {
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? dark : light
        })
    }
    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    // The Stitch palette (2026-11-26, the owner's Google Stitch redesign): a warm off-white /
    // graphite body, surfaces stepped by depth, one orange signal, a blue for "playing behind
    // your windows", green and amber for status. Names follow depth, not use.

    /// The body (window background): #EAEAE5 / #131316.
    static let chassis = dynamic(rgb(0xEAEAE5), rgb(0x131316))
    /// A raised panel on it (the deck around each screen, tiles, the inspector): #F3F3EE / #1B1B1E.
    static let panel = dynamic(rgb(0xF3F3EE), rgb(0x1B1B1E))
    /// A recessed well (search field, a screen's surround, sliders' tracks): #FFFFFF / #0E0E11.
    static let well = dynamic(rgb(0xFFFFFF), rgb(0x0E0E11))
    /// A key's face: #D8D8D1 / #2A2A2D.
    static let keyFace = dynamic(rgb(0xD8D8D1), rgb(0x2A2A2D))
    /// A key's skirt (the 2 pt side you see under its face until it's pressed).
    static let keySkirt = dynamic(rgb(0xB8B8B0), rgb(0x070709))
    /// The middle surface (sidebar, inset groups): #E2E2DC / #1F1F22.
    static let surface = dynamic(rgb(0xE2E2DC), rgb(0x1F1F22))
    /// The highest surface (a hovered row, a tag's fill): #CECEC6 / #353438.
    static let surfaceHigh = dynamic(rgb(0xCECEC6), rgb(0x353438))
    /// Hairline edges (outline-variant): #C8C8C0 / #353438.
    static let hairline = dynamic(rgb(0xC8C8C0), rgb(0x353438))
    /// A stronger edge (outline): #7A7A7E / #78767A.
    static let outline = dynamic(rgb(0x7A7A7E), rgb(0x78767A))
    /// Main text: #141416 / #E4E1E6.
    static let ink = dynamic(rgb(0x141416), rgb(0xE4E1E6))
    /// Legends: tiny printed labels (on-surface-variant): #525257 / #ACAAAE.
    static let legend = dynamic(rgb(0x525257), rgb(0xACAAAE))
    /// The one signal colour: live / active / selected. #FF7300 in both.
    static let signal = dynamic(rgb(0xFF7300), rgb(0xFF7300))
    /// The signal's skirt (an orange key's side): #B34B00 / #8C3D00.
    static let signalSkirt = dynamic(rgb(0xCC5A00), rgb(0xA34800))
    /// Text ON a signal (orange) key: near-black, like the design (#1F0B00).
    static let onSignal = Color(nsColor: rgb(0x1F0B00))
    /// The signal colour as TEXT or a thin edge on the light body: dark enough for WCAG AA
    /// (#B34B00 ≈ 4.6:1 on #EAEAE5) — the bright signal is for fills and lights.
    static let signalInk = dynamic(rgb(0xB34B00), rgb(0xFFB780))
    /// The wallpaper's blue (its channel light, the Play key): #0088E8 / #0095F8.
    static let blue = dynamic(rgb(0x0088E8), rgb(0x0095F8))
    /// The blue key's skirt.
    static let blueSkirt = dynamic(rgb(0x1670C4), rgb(0x0B5A9C))
    /// Blue as text/edge on the body: #005FA1 / #9FCAFF.
    static let blueInk = dynamic(rgb(0x005FA1), rgb(0x9FCAFF))
    /// Status green (a range that's on, a source that's fine): #00D26A.
    static let green = Color(nsColor: rgb(0x00D26A))
    /// Status amber (live weather, a warning): #FFB800.
    static let amber = Color(nsColor: rgb(0xFFB800))

    // More signals, each with one job (2026-11-26, "a variety of vibrant colours… green for
    // the toggles"): green = ON (switches, what's playing), yellow = a Look / live weather,
    // pink = a pack tag / day & night. Orange stays the primary action and the screensaver;
    // blue the wallpaper and a chosen segment. Each has a key face, a skirt, the ink printed
    // on its face and an ink for text on the body (≥ 4.5:1 on the light chassis).

    /// A switch that's on, a green key: #00BD5F on the light body (a step deeper, so the
    /// near-black thumb and the fill both hold an edge on off-white), #00D26A on graphite.
    static let greenKey = dynamic(rgb(0x00BD5F), rgb(0x00D26A))
    static let greenSkirt = dynamic(rgb(0x00994D), rgb(0x007A3C))
    /// Text on a green key / a green switch's thumb: near-black green (≈ 8:1 on the fill).
    static let onGreen = Color(nsColor: rgb(0x00170A))
    /// Green as text/edge on the body: #00753A (≈ 4.8:1) / #5CF0A0.
    static let greenInk = dynamic(rgb(0x00753A), rgb(0x5CF0A0))
    /// A yellow key (Looks, live weather): #FFC400.
    static let yellow = Color(nsColor: rgb(0xFFC400))
    static let yellowSkirt = dynamic(rgb(0xC79A00), rgb(0x9C7800))
    static let onYellow = Color(nsColor: rgb(0x1F1700))
    /// A pink key (a pack tag: Clocks, Nature…): #FF4D94.
    static let pink = Color(nsColor: rgb(0xFF4D94))
    static let pinkSkirt = dynamic(rgb(0xD13A78), rgb(0xA82A5E))
    static let onPink = Color(nsColor: rgb(0x2A0014))
    /// Pink as text on the body: #C2185B (≈ 4.8:1) / #FF8FBF.
    static let pinkInk = dynamic(rgb(0xC2185B), rgb(0xFF8FBF))

    /// The four knob caps, in order (a style's dials cycle through them): the Stitch palette's
    /// own colours — the wallpaper blue, status green, a white cap, the signal orange.
    static let knobs: [Color] = [
        dynamic(rgb(0x0088E8), rgb(0x0095F8)),     // blue
        dynamic(rgb(0x00BD5F), rgb(0x00D26A)),     // green
        dynamic(rgb(0xFBFBF7), rgb(0xE4E1E6)),     // white
        dynamic(rgb(0xFF7300), rgb(0xFF7300)),     // orange
    ]
    /// The knobs' machined aluminium: the spun face's light, mid and dark, and the body's side.
    /// A touch darker on the graphite chassis, as anodised metal reads under a dim light.
    static let metalLight = dynamic(rgb(0xF4F4F2), rgb(0xD9D9D6))
    static let metalMid = dynamic(rgb(0xD2D3D1), rgb(0xA9AAA8))
    static let metalDark = dynamic(rgb(0xA9AAA8), rgb(0x7E7F7E))
    static let metalSide = dynamic(rgb(0x8E8F8D), rgb(0x4A4B4A))
    /// Each cap's pointer line: white on the blue cap, the near-black of text on a signal key
    /// on the brighter ones.
    static let knobPointers: [Color] = [
        Color.white.opacity(0.95),
        Color(nsColor: rgb(0x00170A, 0.82)),
        Color(nsColor: rgb(0x141416, 0.8)),
        Color(nsColor: rgb(0x1F0B00, 0.85)),
    ]
    /// The default's dot printed beside each knob: the cap's colour, except the white cap's,
    /// which prints in ink (a white dot would vanish on the light panel).
    static let knobMarks: [Color] = [knobs[0], knobs[1], ink, knobs[3]]

    /// The white knob's rim. On the light panel a near-white cap has no edge of its own, so it
    /// gets a printed grey one (≥ 3:1 against the panel and the strip's well); on the graphite
    /// chassis it already stands out and keeps the other caps' faint dark rim.
    static let whiteKnobRim = dynamic(rgb(0x78756E), rgb(0x000000, 0.18))
    /// A knob's printed scale: the tick dots the value hasn't reached, and those it has.
    static let knobTick = dynamic(rgb(0x7A7A7E, 0.45), rgb(0x78767A, 0.55))
    static let knobTickLit = dynamic(rgb(0x525257), rgb(0xACAAAE))
}

// MARK: - Type

/// The bundled faces, by PostScript name (App/Fonts). Retro's type follows Teenage
/// Engineering's manner (their site sets a custom Univers in thin and light weights, labels in
/// lowercase): Hanken Grotesk — a free (OFL) neo-grotesque close to Univers — light for titles,
/// regular for text, medium for keys and labels, never heavy; mono only for numbers and code.
enum ConsoleFace {
    static let display = "HankenGrotesk-Light"
    static let displayMedium = "HankenGrotesk-Regular"
    static let text = "HankenGrotesk-Regular"
    static let textMedium = "HankenGrotesk-Medium"
    static let textSemibold = "HankenGrotesk-Medium"
    static let label = "HankenGrotesk-Medium"
    static let mono = "SourceCodePro-Medium"
    static let monoSemibold = "SourceCodePro-SemiBold"
    static let monoBold = "SourceCodePro-Bold"
}

extension TextRole {
    // The Stitch type scale (sizes at the default text size; all scale with it).
    /// A screen's big title ("Commute" on the Screensaver deck; the editor's style name): 18 pt display.
    static let consoleHeadline = TextRole(style: .title3, points: 18, face: ConsoleFace.display)
    /// A name on a tile, a sidebar row, a card's title: 14 pt Instrument Sans semibold.
    static let consoleTitle = TextRole(style: .body, points: 14, face: ConsoleFace.textSemibold)
    /// Body text: 13 pt Instrument Sans.
    static let consoleBody = TextRole(style: .body, points: 13, face: ConsoleFace.text)
    /// Small body (a deck's one-line "what it is", hints): 12 pt.
    static let consoleBodySmall = TextRole(style: .callout, points: 12, face: ConsoleFace.text)
    /// A key's legend: 12 pt mono caps, tracked (11 pt before 2026-11-26 — the owner found the
    /// keys a touch small).
    static let consoleKey = TextRole(style: .caption, points: 13, tracking: 0.1, face: ConsoleFace.label, lowercase: true)
    /// A small key's legend (Customize, Preview, the hover bar's keys — HubKeyLabel): 11.5 pt
    /// mono caps, a step over the printed legends so a key reads as something to press.
    static let consoleKeySmall = TextRole(style: .caption, points: 12.5, tracking: 0.1, face: ConsoleFace.label, lowercase: true)
    /// A row's value ("1 style", "Same on all"): 13 pt text face, tabular digits (mono before
    /// 2026-11-26; Retro now keeps mono for code only).
    static let consoleValue = TextRole(style: .caption, points: 13, monospacedDigits: true, face: ConsoleFace.text)
    /// A deck's name ("Screensaver", "Wallpaper"): 22 pt display — the tile's own title.
    static let consoleTileTitle = TextRole(style: .title2, points: 22, face: ConsoleFace.display)
    /// What a deck plays now ("Liquid Chrome"): 15 pt Instrument Sans medium, a step under the title.
    static let consoleNowPlaying = TextRole(style: .body, points: 15, face: ConsoleFace.textMedium)

    /// Tiny printed legends: 10 pt mono caps, tracked 0.8.
    static let legend = TextRole(style: .caption2, points: 11.5, tracking: 0.1, face: ConsoleFace.label, lowercase: true)
    /// A pad's number ("07").
    static let padNumber = TextRole(style: .caption, points: 10.5, monospacedDigits: true, face: ConsoleFace.monoSemibold)
    /// Numeric readouts (slider values, fps).
    static let readout = TextRole(style: .callout, points: 12.5, monospacedDigits: true, face: ConsoleFace.text)
    /// A big numeric readout ("40–120" fps): 24 pt display.
    static let readoutLarge = TextRole(style: .title2, points: 24, face: ConsoleFace.displayMedium)
    /// A pad's name: Instrument Sans semibold, as the design (not mono caps).
    static let padName = TextRole(style: .body, points: 14, face: ConsoleFace.textSemibold)
}

// MARK: - Surfaces

extension View {
    /// A Console panel (a deck, a tile, the inspector): panel colour, a hairline edge, 8 pt
    /// corners, no glass and no big shadow.
    func consolePanel(cornerRadius: CGFloat = 8) -> some View {
        background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(ConsoleInk.panel))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(ConsoleInk.hairline, lineWidth: 1))
    }

    /// A recessed well (search field, slider track, a screen's surround): the well colour with
    /// an inner shadow from the top and a 1 pt light lip under it, a hairline edge.
    func consoleWell(cornerRadius: CGFloat = 4, focused: Bool = false) -> some View {
        modifier(ConsoleWell(cornerRadius: cornerRadius, focused: focused))
    }
}

private struct ConsoleWell: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat
    let focused: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = scheme == .dark
        content
            .background(shape.fill(ConsoleInk.well
                .shadow(.inner(color: .black.opacity(dark ? 0.8 : 0.16), radius: dark ? 3.5 : 2.5, y: dark ? 3 : 2))))
            .overlay(shape.strokeBorder(focused ? ConsoleInk.signal : ConsoleInk.hairline, lineWidth: 1))
            // the lip: a hair of light under the well's bottom edge
            .background(shape.offset(y: 1).fill(Color.white.opacity(dark ? 0.06 : 0.8)))
    }
}

// MARK: - Keys

/// A Console keycap (the Stitch key, refined 2026-11-26): a face on a slim 2 pt skirt that the
/// face sinks into when pressed (80 ms, ease-out), a hairline edge, a faint top light, a short
/// contact shadow — and on a coloured key a soft, wide glow in its own colour (a lit key, not
/// a drop shadow). A haptic tick on press.
///  • `.plain`  — the grey key (icon keys, filter keys, Customize).
///  • `.signal` — the orange key (Preview, Done, the primary action, ALL).
///  • `.blue`   — the wallpaper's blue (Play while the wallpaper plays, a chosen segment).
///  • `.green` / `.yellow` / `.pink` — a filter key's own colour while it's chosen (Playing,
///    Looks, a pack tag); green is also ON.
/// `latched` draws a key that's held down (a selected segment): its face rests 1 pt down in
/// its skirt (a press takes it 1.5 pt). Only the face moves: the skirt's base — the key's
/// footprint — and the layout size are the same in every state, so a latched key's bottom
/// edge lines up with its neighbours'.
struct ConsoleKeycapStyle: ButtonStyle {
    enum Tint { case plain, signal, blue, green, yellow, pink }
    /// The skirt: how much of the key's side shows under its face (4 pt before 2026-11-26 —
    /// the owner found the keys too thick). The faces' padding grew by what the skirt gave
    /// up, so a key's footprint is as tall as before.
    static let skirt: CGFloat = 2
    /// A press sinks the face this far into its skirt; a latched key rests at `latchedTravel`.
    static let travel: CGFloat = 1.5
    static let latchedTravel: CGFloat = 1
    /// A group of keys in a well (segments, transport): room around the keys inside the well
    /// and between them (2 pt each before 2026-11-26 — the owner wanted the box roomier).
    /// The bottom inset is smaller: the keys' skirts already sit there.
    static let wellInset: CGFloat = 4
    static let wellBottomInset: CGFloat = 3
    static let wellSpacing: CGFloat = 3
    var tint: Tint = .plain
    var latched = false
    var cornerRadius: CGFloat = 4
    /// Inner padding; nil = the label sets its own size (icon keys use a fixed frame).
    var padding: EdgeInsets? = ConsoleKeycapStyle.standardPadding
    /// A standard key's padding: 9 × 14 around its legend (8 × 14 over a 4 pt skirt, 6 × 12
    /// before that), so a one-line key's face is about 32 pt tall, plus its skirt.
    static let standardPadding = EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14)

    func makeBody(configuration: Configuration) -> some View {
        ConsoleKeycapBody(configuration: configuration, tint: tint, latched: latched,
                       cornerRadius: cornerRadius, padding: padding)
    }
}

extension ConsoleKeycapStyle.Tint {
    /// The key's face.
    var face: Color {
        switch self {
        case .plain: ConsoleInk.keyFace
        case .signal: ConsoleInk.signal
        case .blue: ConsoleInk.blue
        case .green: ConsoleInk.greenKey
        case .yellow: ConsoleInk.yellow
        case .pink: ConsoleInk.pink
        }
    }
    /// Its side, under the face.
    var skirt: Color {
        switch self {
        case .plain: ConsoleInk.keySkirt
        case .signal: ConsoleInk.signalSkirt
        case .blue: ConsoleInk.blueSkirt
        case .green: ConsoleInk.greenSkirt
        case .yellow: ConsoleInk.yellowSkirt
        case .pink: ConsoleInk.pinkSkirt
        }
    }
    /// What prints on the face: dark ink on the bright keys, white on blue.
    var ink: Color {
        switch self {
        case .plain: ConsoleInk.ink
        case .signal: ConsoleInk.onSignal
        case .blue: .white
        case .green: ConsoleInk.onGreen
        case .yellow: ConsoleInk.onYellow
        case .pink: ConsoleInk.onPink
        }
    }
    var isPlain: Bool { self == .plain }
}

/// The keys' light and shade, shared by every key-like part (ConsoleKeycapStyle,
/// consoleKeyFace, the Settings cards, the switches' thumbs) so they read as one family.
enum ConsoleKeyLight {
    /// The face's wash, top to bottom: a faint light falling off to a hair of shade.
    static func wash(_ tint: ConsoleKeycapStyle.Tint, dark: Bool) -> LinearGradient {
        let top = tint.isPlain ? (dark ? 0.035 : 0.3) : 0.08
        let bottom = tint.isPlain ? (dark ? 0.08 : 0.025) : 0.03
        return LinearGradient(colors: [.white.opacity(top), .black.opacity(bottom)], startPoint: .top, endPoint: .bottom)
    }
    /// The lit top edge (gone while the key is down), drawn at `highlightWidth`.
    static func highlight(_ tint: ConsoleKeycapStyle.Tint, dark: Bool, down: Bool) -> LinearGradient {
        let o = down ? 0 : (tint.isPlain ? (dark ? 0.09 : 0.55) : 0.28)
        return LinearGradient(colors: [.white.opacity(o), .clear], startPoint: .top, endPoint: .center)
    }
    static let highlightWidth: CGFloat = 0.75
    /// A grey key's edge: a 0.5 pt line (1 pt hairline before 2026-11-26); orange and 1 pt
    /// under the pointer. Coloured keys carry their edge in their skirt.
    static let edgeWidth: CGFloat = 0.5
    static let hoverEdgeWidth: CGFloat = 1
    static func edge(hovering: Bool, dark: Bool) -> Color {
        hovering ? ConsoleInk.signal.opacity(0.85) : ConsoleInk.outline.opacity(dark ? 0.45 : 0.35)
    }
    /// A press's shade inside the face.
    static func pressShade(dark: Bool, down: Bool) -> Color { .black.opacity(down ? (dark ? 0.4 : 0.12) : 0) }

    /// The shadow under the skirt. A grey key: a short contact shadow (a 6 pt drop before
    /// 2026-11-26). A coloured key — or a grey one under the pointer — a soft glow in its
    /// colour: wide (12 pt), low (0.2; 0.3 on graphite, where a light should read as lit),
    /// a little brighter under the pointer, mostly gone while pressed.
    struct Shade { let color: Color; let radius: CGFloat; let y: CGFloat }
    static func shade(_ tint: ConsoleKeycapStyle.Tint, dark: Bool, down: Bool, hovering: Bool) -> Shade {
        if tint.isPlain {
            if hovering && !down {
                return Shade(color: ConsoleInk.signal.opacity(dark ? 0.2 : 0.14), radius: 8, y: 1)
            }
            return Shade(color: .black.opacity(down ? 0 : (dark ? 0.32 : 0.07)), radius: down ? 0 : 1.5, y: 1)
        }
        // Softer again (owner, 2026-11-26: "even softer — the green switch is right, the blue
        // isn't"): wide and faint like the switch's light, blue a step fainter still (a
        // saturated blue reads louder than green at the same opacity).
        let k: Double = tint == .blue ? 0.7 : 1
        let o = (down ? (dark ? 0.08 : 0.05) : (dark ? 0.2 : 0.13) + (hovering ? 0.05 : 0)) * k
        return Shade(color: tint.face.opacity(o), radius: down ? 6 : 14, y: down ? 0.5 : 1)
    }
}

private struct ConsoleKeycapBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: ConsoleKeycapStyle.Tint
    let latched: Bool
    let cornerRadius: CGFloat
    let padding: EdgeInsets?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let face = ConsoleKeyFaceModifier(tint: tint, pressed: configuration.isPressed, latched: latched,
                                          hovering: hovering, cornerRadius: cornerRadius)
        let hot = hovering && enabled
        let ink: Color = tint.isPlain ? (hot ? ConsoleInk.signalInk : ConsoleInk.ink) : tint.ink

        configuration.label
            .foregroundStyle(ink)
            .padding(padding ?? EdgeInsets())
            .modifier(face)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: face.sink)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hot)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            }
    }
}

extension ButtonStyle where Self == ConsoleKeycapStyle {
    /// A grey Console key.
    static var keycap: ConsoleKeycapStyle { ConsoleKeycapStyle() }
    /// A Console key: tint, latched, corner radius, padding.
    static func keycap(_ tint: ConsoleKeycapStyle.Tint = .plain, latched: Bool = false, cornerRadius: CGFloat = 4,
                           padding: EdgeInsets? = ConsoleKeycapStyle.standardPadding) -> ConsoleKeycapStyle {
        ConsoleKeycapStyle(tint: tint, latched: latched, cornerRadius: cornerRadius, padding: padding)
    }
    /// A square icon key: no padding, its label sets the size (the editor's header keys).
    static var iconKeycap: ConsoleKeycapStyle { ConsoleKeycapStyle(padding: EdgeInsets()) }
}

// MARK: - Small parts

/// A small tag: mono caps on a high surface with a hairline (the "SCENE" beside a name, the
/// header's status readout).
struct ConsoleTag: View {
    let text: String
    /// A filled tag (orange "SCREENSAVER" on a tile); nil = the plain grey tag.
    var fill: Color? = nil
    var body: some View {
        Text(text).textRole(.legend)
            .foregroundStyle(fill == nil ? ConsoleInk.legend : ConsoleInk.onSignal)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(fill ?? ConsoleInk.keyFace))
            .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(fill == nil ? ConsoleInk.hairline : .clear))
    }
}

// MARK: - LED

/// A small status light with its legend: lit (colour + a soft halo) or dark. The legend always
/// says what it is, so colour is never the only signal. Without a legend the LED is decoration
/// on a control that states its own state (a filter key's selected trait), so VoiceOver skips
/// it rather than prefixing that control's name with "On"/"Off".
struct ConsoleLED: View {
    let on: Bool
    var color: Color = ConsoleInk.signal
    var label: String? = nil
    /// The dot grows with the legend beside it (Dynamic Type).
    @ScaledLength(relativeTo: .caption2) private var dot: CGFloat = 6
    @ScaledLength(relativeTo: .caption2) private var gap: CGFloat = 4

    var body: some View {
        HStack(spacing: gap) {
            Circle()
                .fill(on ? color : ConsoleInk.hairline)
                .overlay(Circle().strokeBorder(ConsoleInk.hairline, lineWidth: 0.5))
                .frame(width: dot, height: dot)
                // The glow is a flat radial fill behind the dot, not a shadow: a blur is an
                // offscreen pass per lit LED on every frame the gallery scrolls.
                .background {
                    if on {
                        Circle()
                            .fill(RadialGradient(colors: [color.opacity(0.55), color.opacity(0)], center: .center,
                                                 startRadius: dot * 0.3, endRadius: dot))
                            .frame(width: dot * 2, height: dot * 2)
                            .allowsHitTesting(false)
                    }
                }
            if let label {
                Text(label).textRole(.legend).foregroundStyle(on ? ConsoleInk.ink : ConsoleInk.legend)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.map { "\($0), \(on ? "on" : "off")" } ?? "")
        .accessibilityHidden(label == nil)
    }
}

// MARK: - What's being turned

/// The knob being turned right now (its legend, colour and readout), so the editor's preview
/// can show a coloured tag of what's changing. Cleared a moment after the hand lets go.
final class ConsoleTouch: ObservableObject {
    static let shared = ConsoleTouch()
    struct Touch: Equatable { let label: String; let value: String; let colorIndex: Int }
    @Published private(set) var current: Touch?
    private var clear: DispatchWorkItem?

    /// DEV / offscreen renders: DOTSTUDIO_DEMO_TOUCH="Label|Value|colourIndex" holds a touch.
    private init() {
        if let d = ProcessInfo.processInfo.environment["DOTSTUDIO_DEMO_TOUCH"] {
            let p = d.split(separator: "|").map(String.init)
            if p.count == 3, let i = Int(p[2]) { current = Touch(label: p[0], value: p[1], colorIndex: i) }
        }
    }

    func touch(_ t: Touch) {
        clear?.cancel()
        if current != t { current = t }
    }

    func release() {
        clear?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.current = nil }
        clear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }
}
