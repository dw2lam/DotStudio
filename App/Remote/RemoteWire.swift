//  RemoteWire.swift — what DotStudio and the app showing its controls say to each other
//  (docs/remote.md): one JSON object a line, both ways. Keys and ops this version doesn't know are
//  ignored, so either side can be newer. No AppKit: tools/remote-selftest.

import Foundation

enum RemoteWire {
    /// Info.plist's DotStudioRemote (project.yml) says the same number: it's how the other app
    /// knows that this DotStudio can be connected to.
    static let version = 1
    static let infoKey = "DotStudioRemote"
    /// The longest line either side sends.
    static let maxLine = 1 << 20

    static func socketURL(_ store: URL) -> URL { store.appendingPathComponent(".remote.sock") }

    /// One line, its newline included.
    static func line<T: Encodable>(_ event: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard var data = try? encoder.encode(event) else { return nil }
        data.append(10)
        return data
    }
}

// MARK: - To DotStudio

enum RemoteOp: String {
    case hello, holdMenu, refresh, stills
    case playScreensaver, setWallpaper, followScreensaver, pauseWallpaper, stopWallpaper
    case lyrics, lyricsDisplay
    case answer, open, update, quit
}

/// One line from the other app. A key that's missing or isn't what it should be is nil.
struct RemoteRequest: Codable, Equatable {
    var op: String
    // hello
    var `protocol`: Int?
    var client: String?
    var version: String?
    var holdsMenu: Bool?
    /// holdMenu, followScreensaver, pauseWallpaper, lyricsDisplay
    var on: Bool?
    /// stills
    var styles: [String]?
    /// playScreensaver, setWallpaper: a style's id. lyrics: a lyrics style's.
    var style: String?
    // lyrics
    var onScreensaver: Bool?
    var onLockScreen: Bool?
    var onDesktop: Bool?
    var overWindows: Bool?
    var keepsAwake: Bool?
    var size: Double?
    /// lyricsDisplay: a display's key
    var display: String?
    // answer
    var notice: String?
    var button: String?
    /// open
    var page: String?

    var known: RemoteOp? { RemoteOp(rawValue: op) }
    var styleID: UUID? { style.flatMap(UUID.init) }

    init(_ op: RemoteOp) { self.op = op.rawValue }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        op = try c.decode(String.self, forKey: .op)
        `protocol` = read(.protocol)
        client = read(.client)
        version = read(.version)
        holdsMenu = read(.holdsMenu)
        on = read(.on)
        styles = read(.styles)
        style = read(.style)
        onScreensaver = read(.onScreensaver)
        onLockScreen = read(.onLockScreen)
        onDesktop = read(.onDesktop)
        overWindows = read(.overWindows)
        keepsAwake = read(.keepsAwake)
        size = read(.size)
        display = read(.display)
        notice = read(.notice)
        button = read(.button)
        page = read(.page)
    }

    /// nil: not a request (garbage, or an object with no op).
    static func read(_ line: Data) -> RemoteRequest? { try? JSONDecoder().decode(RemoteRequest.self, from: line) }
}

// MARK: - From DotStudio

struct RemoteWelcome: Codable, Equatable {
    var event = "welcome"
    var `protocol` = RemoteWire.version
    var version: String
}

struct RemoteStill: Codable, Equatable {
    var event = "still"
    var style: String
    var stamp: String
    /// base64; nil: it couldn't be drawn.
    var jpeg: String?
}

struct RemoteFailure: Codable, Equatable {
    var event = "failed"
    var op: String
    /// A sentence for the user.
    var message: String
}

/// Everything the controls show, whole: sent on connecting and after every change to any of it.
struct RemoteState: Codable, Equatable {
    struct Style: Codable, Equatable {
        var id: UUID
        var name: String
        /// "scene" or "look"
        var kind: String
        var stamp: String
    }
    /// One display and what plays there.
    struct DisplayStyle: Codable, Equatable {
        var name: String
        var style: UUID
    }
    struct Screensaver: Codable, Equatable {
        var now: UUID?
        var lineup: [UUID] = []
        var night: UUID?
        var displays: [DisplayStyle]?
    }
    struct Wallpaper: Codable, Equatable {
        var isOn = false
        var style: UUID?
        var follows = false
        var isPaused = false
        var status: String?
        var displays: [DisplayStyle]?
    }
    struct LyricsStyleItem: Codable, Equatable {
        var id: String
        var name: String
        var family: String
        var isPinned: Bool
    }
    struct LyricsDisplay: Codable, Equatable {
        var key: String
        var name: String
        var isOn: Bool
    }
    struct Lyrics: Codable, Equatable {
        var style = ""
        var styles: [LyricsStyleItem] = []
        var onScreensaver = false
        var onLockScreen = false
        var canLockScreen = false
        var onDesktop = false
        var overWindows = false
        var keepsAwake = false
        var size = 1.0
        var minSize = 1.0
        var maxSize = 1.0
        var step = 0.1
        var displays: [LyricsDisplay]?
    }
    struct Button: Codable, Equatable {
        var id: String
        var title: String
    }
    struct Notice: Codable, Equatable {
        var id: String
        var text: String
        var detail: String?
        var buttons: [Button] = []
    }
    struct Update: Codable, Equatable {
        var canCheck = false
        var isReady = false
    }

    var event = "state"
    /// "ready", "notInstalled" or "notChosen"
    var setup = "ready"
    var styles: [Style] = []
    var screensaver = Screensaver()
    var wallpaper = Wallpaper()
    var lyrics = Lyrics()
    var notices: [Notice] = []
    var update = Update()
}
