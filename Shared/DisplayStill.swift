//  DisplayStill.swift — a display's colour or picture in place of a style (Settings › Displays).

import Foundation

/// What a display plays when its screensaver or wallpaper is a solid colour or a still picture
/// (DisplayContent.color / .image, Shared/DisplaySetup.swift) instead of a style: a style with
/// no effects over a source — a gradient whose two colours are the same (no drift), or the
/// picture as an `.image` source in its fill / fit / stretch. Fixed ids, so a renderer handed
/// the same again never sees a new style. Nothing in either changes over time: the hosts draw
/// one frame and stop (the saver's hold, WallpaperPacing's `.still`).
enum DisplayStill {
    static let colorPreset: Preset = {
        var p = Preset(name: "Colour", effects: [])
        p.id = UUID(uuidString: "D15C0100-0000-4000-8000-000000000001")!
        return p
    }()
    static let imagePreset: Preset = {
        var p = Preset(name: "Picture", effects: [])
        p.id = UUID(uuidString: "D15C0100-0000-4000-8000-000000000002")!
        return p
    }()

    /// A built-in photo in a source's mediaFilename: "@builtin/<file>" — a "/" no media file
    /// name can hold (DisplayImage.isSafeName), so it never names a file in media/.
    static let builtInPrefix = "@builtin/"

    static func isStill(_ p: Preset) -> Bool { p.id == colorPreset.id || p.id == imagePreset.id }

    /// The style and source for a colour or a picture; nil for a style or off. A picture that
    /// can't be found (a media file deleted, a built-in this build doesn't carry) plays black.
    static func play(_ c: DisplayContent, store: SharedStore) -> (preset: Preset, source: SourceSpec)? {
        switch c {
        case .style, .off:
            return nil
        case .color:
            let rgb = c.rgb ?? (r: 0, g: 0, b: 0)
            return (colorPreset, color(RGBA(rgb.r, rgb.g, rgb.b)))
        case .image(let img):
            guard let url = img.url(in: store), FileManager.default.fileExists(atPath: url.path) else {
                return (colorPreset, color(.black))
            }
            var s = SourceSpec()
            s.kind = .image
            s.mediaFilename = img.builtIn ? builtInPrefix + img.file : img.file
            switch img.fill {
            case .fill: s.fillMode = 1
            case .fit: s.fillMode = 0
            case .stretch: s.fillMode = 2
            }
            return (imagePreset, s)
        }
    }

    /// A solid colour: the gradient pass with both ends the same, no drift.
    static func color(_ c: RGBA) -> SourceSpec {
        var s = SourceSpec()
        s.kind = .gradient
        s.colorA = c
        s.colorB = c
        s.gradientDrift = 0
        return s
    }

    /// Where a source's media file is: <store>/media/<name>, or a built-in photo (the saver's own
    /// bundle, the app's embedded saver, a tool's Photos/ — CollectionSource.builtInPhotoURLs).
    static func mediaURL(_ name: String, store: SharedStore) -> URL {
        if name.hasPrefix(builtInPrefix) {
            let file = String(name.dropFirst(builtInPrefix.count))
            if let u = CollectionSource.builtInPhotoURLs().first(where: { $0.lastPathComponent == file }) { return u }
        }
        return store.mediaURL(name)
    }
}
