//  SaverScreens.swift — the connected displays, worked out once for every view in the host process.

import AppKit

/// The connected displays as the saver sees them — each one's key (DisplayIdentity) and the
/// span solver's view of it (SpanDisplay) — worked out once per screen configuration and shared
/// by every view in the host process. Each view reloads once a second; without this each asked
/// CoreGraphics (UUIDs, physical sizes, rotation, mirroring) about every screen several times
/// over. Dropped when AppKit says the screens changed (didChangeScreenParametersNotification),
/// and re-checked against a cheap signature of NSScreen's list (number, frame, scale) every call,
/// so a change that lands before the notification is never missed. Main thread only (the saver's).
enum SaverScreens {
    struct Snapshot {
        /// Each connected display's key, by display number.
        let keys: [CGDirectDisplayID: String]
        /// Every connected display's key (DisplayIdentity.connectedKeys()).
        let connected: [String]
        /// The displays, as the span solver wants them (SpanDisplay.current()).
        let displays: [SpanDisplay]
    }

    private struct Signature: Equatable {
        let id: CGDirectDisplayID?
        let frame: CGRect
        let scale: CGFloat
    }

    private static var cached: (signature: [Signature], snapshot: Snapshot)?
    private static var observer: NSObjectProtocol?
    /// Snapshots built (tools: the cache holds across reloads).
    private(set) static var builds = 0

#if DOTSTUDIO_PERF
    /// tools/perf: a made-up desk (several displays on one real screen).
    static var perfOverride: Snapshot?
#endif

    static func current() -> Snapshot {
#if DOTSTUDIO_PERF
        if let o = perfOverride { return o }
#endif
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil) { _ in
                    SaverScreens.invalidate()
                }
        }
        let screens = NSScreen.screens
        let signature = screens.map { Signature(id: DisplayIdentity.displayID($0), frame: $0.frame, scale: $0.backingScaleFactor) }
        if let c = cached, c.signature == signature { return c.snapshot }
        let keys = DisplayIdentity.keys(screens)
        let snapshot = Snapshot(keys: keys, connected: Array(keys.values), displays: SpanDisplay.current(screens))
        cached = (signature, snapshot)
        builds += 1
        return snapshot
    }

    /// A connected display's key (DisplayIdentity.key).
    static func key(_ id: CGDirectDisplayID) -> String? {
        current().keys[id] ?? DisplayIdentity.uuid(id)
    }

    static func snapshot(keys: [CGDirectDisplayID: String], displays: [SpanDisplay]) -> Snapshot {
        Snapshot(keys: keys, connected: displays.map(\.key), displays: displays)
    }

    static func invalidate() { cached = nil }
}
