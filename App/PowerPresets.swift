//  PowerPresets.swift — Power Saving's one-click setups, and the headers of its two power sources.

import SwiftUI

/// One-click Power Saving setups. Each sets the frame rate, quality and every situation below;
/// changing any of them by hand makes it Custom (no preset ringed).
enum PowerPreset: String, CaseIterable, Identifiable {
    case quality, balanced, saver
    var id: String { rawValue }

    var title: String {
        switch self {
        case .quality: return "Best Quality"
        case .balanced: return "Balanced"
        case .saver: return "Battery Saver"
        }
    }
    var symbol: String {
        switch self {
        case .quality: return "sparkles"
        case .balanced: return "circle.lefthalf.filled"
        case .saver: return "leaf.fill"
        }
    }
    var tint: Color {
        switch self {
        case .quality: return .purple
        case .balanced: return .blue
        case .saver: return .green
        }
    }
    /// Its square's colour in Console (the design: orange, blue, green).
    var consoleTint: Color {
        switch self {
        case .quality: return ConsoleInk.signal
        case .balanced: return ConsoleInk.blue
        case .saver: return ConsoleInk.green
        }
    }
    var summary: String {
        switch self {
        case .quality: return "120 fps at full resolution, always; 60 on battery."
        case .balanced: return "Up to 120 fps, easing off while your Mac is busy; 30 on battery."
        case .saver: return "Up to 60 fps, easing off while you work; pauses on battery."
        }
    }

    private var fps: Int { self == .saver ? 60 : 120 }
    private var mode: WallpaperSettings.FPSMode { self == .quality ? .forced : self == .balanced ? .dynamic : .reactive }
    private var batteryFPS: Int { self == .quality ? 60 : self == .balanced ? 30 : 15 }
    private var batteryMode: WallpaperSettings.FPSMode { self == .quality ? .forced : .dynamic }
    private var quality: WallpaperSettings.Quality { self == .quality ? .full : self == .balanced ? .balanced : .efficient }
    private var screensaverScale: Double? { self == .saver ? 0.5 : nil }
    private var battery: WallpaperSettings.BatteryMode { self == .quality ? .full : self == .balanced ? .efficient : .still }
    private var pluggedIn: WallpaperSettings.OtherAppMode { self == .saver ? .efficient : .keepPlaying }
    private var onBattery: WallpaperSettings.OtherAppMode { self == .saver ? .pause : .keepPlaying }

    static func matching(_ w: WallpaperSettings, _ lib: Library) -> PowerPreset? {
        allCases.first { p in
            (lib.frameRate ?? 120) == p.fps && w.fpsModePluggedIn == p.mode && w.fpsFloorPluggedIn == nil
                && w.batteryTopFPS == p.batteryFPS && w.fpsModeOnBattery == p.batteryMode && w.fpsFloorOnBattery == nil
                && w.quality == p.quality && lib.renderScale == p.screensaverScale
                && w.batteryMode == p.battery && w.otherAppPluggedIn == p.pluggedIn && w.otherAppOnBattery == p.onBattery
        }
    }

    @MainActor func apply(wallpaper: WallpaperController, model: AppModel) {
        model.library.frameRate = fps
        model.library.renderScale = screensaverScale
        model.save()
        wallpaper.update {
            $0.quality = quality
            $0.frameRate = fps > 30 ? .smooth : .balanced
            $0.fpsModePluggedIn = mode
            $0.fpsFloorPluggedIn = nil
            $0.batteryMode = battery
            $0.batteryFPS = batteryFPS
            $0.fpsModeOnBattery = batteryMode
            $0.fpsFloorOnBattery = nil
            $0.otherAppPluggedIn = pluggedIn
            $0.otherAppOnBattery = onBattery
        }
    }

    /// The plugged-in limit (Library.frameRate — the screensaver's too), and the wallpaper's
    /// old setting in step with it (so a build without the shared rate keeps about the same).
    @MainActor static func setFrameRate(_ v: Int, wallpaper: WallpaperController, model: AppModel) {
        model.library.frameRate = v
        model.save()
        wallpaper.update { $0.frameRate = v > 30 ? .smooth : .balanced }
    }
}

/// The presets as three big cards; the matching one is ringed, none when it's Custom.
struct PowerPresetPicker: View {
    let current: PowerPreset?
    let choose: (PowerPreset) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.consoleSettings) private var console
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hovered: PowerPreset?

    var body: some View {
        if console { consoleBody } else { classicBody }
    }

    /// Console: three big keys (icon square, title, the one-line summary) side by side — a
    /// column at accessibility text sizes — the chosen one sunk with an orange edge; the plain
    /// sentence under them.
    private var consoleBody: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.s))
        return VStack(alignment: .leading, spacing: Space.s) {
            layout {
                ForEach(PowerPreset.allCases) { p in
                    Button { choose(p) } label: {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(alignment: .top) {
                                ConsoleIconSquare(symbol: p.symbol, fill: p.consoleTint)
                                Spacer(minLength: 0)
                                if current == p { ConsoleLED(on: true) }
                            }
                            Text(p.title).textRole(.consoleTitle).foregroundStyle(ConsoleInk.ink)
                            Text(p.summary).textRole(.consoleBodySmall).foregroundStyle(ConsoleInk.legend)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(Space.s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .buttonStyle(ConsoleCardStyle(face: ConsoleInk.surface, selected: current == p))
                    .accessibilityAddTraits(current == p ? [.isButton, .isSelected] : .isButton)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(current == nil ? "Custom — you've changed settings below. Pick a preset to start over."
                                : "Sets everything below. Change anything to make it your own.")
                .textRole(.consoleBodySmall).foregroundStyle(ConsoleInk.legend)
                .contentTransition(.opacity)
        }
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: current)
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                ForEach(PowerPreset.allCases) { p in
                    Button { choose(p) } label: {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Image(systemName: p.symbol)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(p.tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Text(p.title).textRole(.bodyEmphasis)
                            Text(p.summary).textRole(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(Space.m)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                            .fill(current == p ? p.tint.opacity(0.12) : Color.primary.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                            .strokeBorder(current == p ? p.tint : Color.primary.opacity(hovered == p ? 0.2 : 0.08),
                                          lineWidth: current == p ? 2.5 : 1))
                        .scaleEffect(hovered == p && current != p ? 1.015 : 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? p : (hovered == p ? nil : hovered) }
                    .accessibilityAddTraits(current == p ? [.isButton, .isSelected] : .isButton)
                }
            }
            Text(current == nil ? "Custom — you've changed settings below. Pick a preset to start over."
                                : "Sets everything below. Change anything to make it your own.")
                .textRole(.callout).foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .padding(.vertical, Space.xs)
        .animation(Motion.pick(Motion.smooth, reduceMotion: reduceMotion), value: current)
        .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: hovered)
    }
}

/// Which power source a section is about: its symbol and colour, so the two read apart.
enum PowerSource {
    case pluggedIn, battery
    var title: String { self == .pluggedIn ? "When Plugged In" : "On Battery" }
    var symbol: String { self == .pluggedIn ? "powerplug.fill" : "battery.75percent" }
    var tint: Color { self == .pluggedIn ? .green : .orange }
    /// Console: status green plugged in, amber on battery.
    var consoleTint: Color { self == .pluggedIn ? ConsoleInk.green : ConsoleInk.amber }
}

/// A power source's section header: its symbol on a tile in its colour, the name, and a line
/// saying what it's set to now ("40–120 fps · Dynamic").
struct PowerSourceHeader: View {
    let source: PowerSource
    let summary: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: source.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(source.tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(source.title).textRole(.headline).foregroundStyle(.primary)
                Text(summary).textRole(.callout).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion), value: summary)
            }
        }
        .padding(.vertical, Space.xxs)
        .accessibilityElement(children: .combine)
    }
}
