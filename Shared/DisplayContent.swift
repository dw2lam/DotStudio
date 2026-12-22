//  DisplayContent.swift — what one surface (screensaver or wallpaper) shows on one display: a
//  style, a solid colour, a picture or nothing. See DisplaySetup.swift.

import Foundation

/// The two things DotStudio draws on a display.
enum DisplaySurface: String, Codable, CaseIterable {
    case screensaver
    case wallpaper
}

/// What one surface (screensaver or wallpaper) shows on one display.
///
/// JSON (library.json and dotstudio-mcp's display.<key>.screensaver / .wallpaper, the same):
///   {"style": "<style id>"}   a style            {"style": null}  the default (what the others play)
///   {"color": "#112233"}      a solid colour (sRGB, lower-case on the way out)
///   {"image": "<file>", "fill": "fill"|"fit"|"stretch"}     a file in <store>/media/
///   {"builtIn": "<photo>", "fill": …}                        a built-in photo ("01-calahonda-cliff.jpg")
///   "off"                                                    nothing (screensaver: black; wallpaper: none)
/// Anything else doesn't decode (DisplayOverrides then ignores the field).
enum DisplayContent: Equatable, Hashable {
    /// A style; nil = the default (the lineup / the wallpaper's shared pick).
    case style(UUID?)
    /// A solid colour, "#rrggbb".
    case color(String)
    /// A still picture.
    case image(DisplayImage)
    /// Nothing.
    case off

    /// 1.7.1 can say it on that surface: a style; off only for the wallpaper (wallpaperOn).
    func isLegacy(on surface: DisplaySurface) -> Bool {
        switch self {
        case .style: return true
        case .off: return surface == .wallpaper
        case .color, .image: return false
        }
    }

    /// The style it names, if any.
    var styleID: UUID? { if case .style(let id) = self { return id }; return nil }

    /// "#RRGGBB" / "#rrggbb" → "#rrggbb"; nil for anything else.
    static func normalizedHex(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.count == 7, t.first == "#", t.dropFirst().allSatisfy({ $0.isHexDigit }) else { return nil }
        return t
    }

    /// A colour's components, 0…1 sRGB (nil when it isn't a colour).
    var rgb: (r: Double, g: Double, b: Double)? {
        guard case .color(let hex) = self, let h = Self.normalizedHex(hex), let v = UInt32(h.dropFirst(), radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

/// A still picture on one display: a file the user picked (copied into <store>/media/, which the
/// sandboxed saver can read) or one of the built-in photos (their file names, as the saver
/// bundles them: CollectionSource.builtInPhotoURLs).
struct DisplayImage: Equatable, Hashable {
    /// The file's name in media/, or the built-in photo's file name.
    var file: String
    var builtIn: Bool = false
    /// How it fills the display (the span's fill / fit / stretch).
    var fill: SpanGroup.Fill = .fill

    init(file: String, builtIn: Bool = false, fill: SpanGroup.Fill = .fill) {
        self.file = file
        self.builtIn = builtIn
        self.fill = fill
    }

    /// A bare file name (no folders, not hidden): never reaches outside media/.
    static func isSafeName(_ f: String) -> Bool {
        !f.isEmpty && f.count <= 255 && !f.contains("/") && !f.contains("\\") && !f.hasPrefix(".") && !f.contains("\0")
    }

    /// The built-in photos' names (empty where the bundle can't be found).
    static func builtInNames() -> [String] { CollectionSource.builtInPhotoURLs().map(\.lastPathComponent) }

    /// A built-in photo named by its file name or its stem ("01-calahonda-cliff"), as stored.
    static func builtInName(_ s: String, among names: [String] = builtInNames()) -> String? {
        names.first { $0 == s } ?? names.first { ($0 as NSString).deletingPathExtension == s }
    }

    /// Where to read it: <store>/media/<file>, or the bundled photo. nil = a built-in photo this
    /// build doesn't carry (or an unsafe name). A missing media file still answers (the caller
    /// checks; never pruned).
    func url(mediaDir: URL) -> URL? {
        guard Self.isSafeName(file) else { return nil }
        if builtIn { return CollectionSource.builtInPhotoURLs().first { $0.lastPathComponent == file } }
        return mediaDir.appendingPathComponent(file)
    }

    func url(in store: SharedStore) -> URL? { url(mediaDir: store.mediaDir) }
}

extension DisplayContent: Codable {
    private enum Keys: String, CodingKey { case style, color, image, builtIn, fill }

    init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            guard s == "off" else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown content \(s)"))
            }
            self = .off
            return
        }
        let c = try decoder.container(keyedBy: Keys.self)
        if c.contains(.style) {
            if (try? c.decodeNil(forKey: .style)) == true { self = .style(nil); return }
            self = .style(try c.decode(UUID.self, forKey: .style))
            return
        }
        if c.contains(.color) {
            guard let hex = Self.normalizedHex(try c.decode(String.self, forKey: .color)) else {
                throw DecodingError.dataCorruptedError(forKey: .color, in: c, debugDescription: "not #rrggbb")
            }
            self = .color(hex)
            return
        }
        let fill = (try? c.decode(String.self, forKey: .fill)).flatMap(SpanGroup.Fill.init(rawValue:)) ?? .fill
        for (key, builtIn) in [(Keys.image, false), (Keys.builtIn, true)] where c.contains(key) {
            let f = try c.decode(String.self, forKey: key)
            guard DisplayImage.isSafeName(f) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not a file name")
            }
            self = .image(DisplayImage(file: f, builtIn: builtIn, fill: fill))
            return
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown content"))
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .off:
            var c = encoder.singleValueContainer()
            try c.encode("off")
        case .style(let id):
            var c = encoder.container(keyedBy: Keys.self)
            if let id { try c.encode(id, forKey: .style) } else { try c.encodeNil(forKey: .style) }
        case .color(let hex):
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(Self.normalizedHex(hex) ?? hex, forKey: .color)
        case .image(let i):
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(i.file, forKey: i.builtIn ? .builtIn : .image)
            try c.encode(i.fill.rawValue, forKey: .fill)
        }
    }
}
