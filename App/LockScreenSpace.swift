//  LockScreenSpace.swift — where the lyrics' lock-screen windows live (LyricsWindows.swift).

import AppKit

/// A window-server space above the lock screen. loginwindow covers every normal window, whatever
/// its level, because its own sits in a space with a higher absolute level; SkyLight lets a space
/// be made above it (as the system does for notifications on the lock screen). Private API, looked
/// up by name: anything missing and the feature is simply off. The space goes with the last
/// reference to it.
final class LockScreenSpace {
    private struct API {
        // Connection and level are Int32, a space is 64-bit, errors are CGError.
        let connection: @convention(c) () -> Int32
        let create: @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
        let destroy: @convention(c) (Int32, UInt64) -> Int32
        let setLevel: @convention(c) (Int32, UInt64, Int32) -> Int32
        let show: @convention(c) (Int32, CFArray) -> Int32
        let hide: @convention(c) (Int32, CFArray) -> Int32
        let addWindows: @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

        static let loaded: API? = {
            guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
            func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: type) } }
            guard let connection = find("SLSMainConnectionID", (@convention(c) () -> Int32).self),
                  let create = find("SLSSpaceCreate", (@convention(c) (Int32, Int32, CFDictionary?) -> UInt64).self),
                  let destroy = find("SLSSpaceDestroy", (@convention(c) (Int32, UInt64) -> Int32).self),
                  let setLevel = find("SLSSpaceSetAbsoluteLevel", (@convention(c) (Int32, UInt64, Int32) -> Int32).self),
                  let show = find("SLSShowSpaces", (@convention(c) (Int32, CFArray) -> Int32).self),
                  let hide = find("SLSHideSpaces", (@convention(c) (Int32, CFArray) -> Int32).self),
                  let addWindows = find("SLSSpaceAddWindowsAndRemoveFromSpaces",
                                        (@convention(c) (Int32, UInt64, CFArray, Int32) -> Int32).self)
            else { return nil }
            return API(connection: connection, create: create, destroy: destroy, setLevel: setLevel,
                       show: show, hide: hide, addWindows: addWindows)
        }()
    }

    /// The lock screen's own space is at 300; notifications on it at 400.
    private static let level: Int32 = 400
    /// macOS refused to make one: not tried again this run.
    private static var refused = false
    static var supported: Bool { API.loaded != nil && !refused }

    private let api: API
    private let connection: Int32
    private let id: UInt64

    init?() {
        guard let api = API.loaded, !Self.refused else { return nil }
        self.api = api
        connection = api.connection()
        id = api.create(connection, 1, nil)
        guard id != 0 else { Self.refused = true; return nil }
        guard api.setLevel(connection, id, Self.level) == 0 else {
            Self.refused = true
            _ = api.destroy(connection, id)
            return nil
        }
        _ = api.show(connection, [NSNumber(value: id)] as CFArray)
    }

    /// Move an ordered-in window here, out of the desktop's Spaces (7: every kind of them).
    func take(_ w: NSWindow) {
        guard w.windowNumber > 0 else { return }
        _ = api.addWindows(connection, id, [NSNumber(value: w.windowNumber)] as CFArray, 7)
    }

    deinit {
        _ = api.hide(connection, [NSNumber(value: id)] as CFArray)
        _ = api.destroy(connection, id)
    }
}
