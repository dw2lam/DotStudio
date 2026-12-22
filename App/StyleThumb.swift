//  StyleThumb.swift — a style's still, and what it depends on besides the style (StillContext).

import SwiftUI

/// A style's cached thumbnail (black until it renders). Never observes the model: what the
/// still depends on — the thumbnailer, the source, the music settings — comes in as one
/// value (StillContext) through the environment, so a selection or an edit elsewhere doesn't
/// re-render it; its own still landing does (the Thumbnailer's per-style signal), and so
/// does a change of source or music settings.
struct StyleThumb: View {
    @Environment(\.stillContext) private var context
    let preset: Preset
    /// Music presented on the still as the screensaver shows it while a song plays (the
    /// Screensaver card's hero when it can't be live); off = the plain thumbnail.
    var showsMusic = false

    var body: some View {
        let _ = Perf.body("StyleThumb")
        if let context {
            TileThumb(thumbnailer: context.thumbnailer, preset: preset, source: context.source,
                      music: context.music, showsMusic: showsMusic)
        } else {
            // A root that doesn't provide one (a sheet or popover rendered on its own).
            ModelStillContext { TileThumb(thumbnailer: $0.thumbnailer, preset: preset, source: $0.source,
                                          music: $0.music, showsMusic: showsMusic) }
        }
    }
}

/// What a still depends on besides its style. Equatable, so the environment only
/// re-renders the stills when one of these changes.
struct StillContext: Equatable {
    let thumbnailer: Thumbnailer
    let source: SourceSpec
    let music: MusicSpec

    init(_ model: AppModel) {
        thumbnailer = model.thumbnailer
        source = model.library.source
        music = model.library.musicSettings
    }

    static func == (a: StillContext, b: StillContext) -> Bool {
        a.thumbnailer === b.thumbnailer && a.source == b.source && a.music == b.music
    }
}

private struct StillContextKey: EnvironmentKey {
    static let defaultValue: StillContext? = nil
}

extension EnvironmentValues {
    /// Set once at the root (ContentView, and roots of their own such as the playlist popover).
    var stillContext: StillContext? {
        get { self[StillContextKey.self] }
        set { self[StillContextKey.self] = newValue }
    }
}

extension View {
    /// Hands the stills below `model`'s StillContext (call where the model is observed anyway).
    func stillContext(_ model: AppModel) -> some View {
        environment(\.stillContext, StillContext(model))
    }
}

/// The fallback for StyleThumb without a StillContext: reads the model (observing it).
private struct ModelStillContext<Content: View>: View {
    @EnvironmentObject var model: AppModel
    @ViewBuilder let content: (StillContext) -> Content

    var body: some View { content(StillContext(model)) }
}
