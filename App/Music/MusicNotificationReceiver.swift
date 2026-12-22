//  MusicNotificationReceiver.swift — hears the players' distributed notifications for MusicMonitor.

import Foundation

/// Target for the selector-based distributed observer API (the only one that honours
/// `.deliverImmediately`). Delivered on the main thread, where it was registered.
final class MusicNotificationReceiver: NSObject {
    private let handler: (String, [AnyHashable: Any]?) -> Void
    init(_ handler: @escaping (String, [AnyHashable: Any]?) -> Void) { self.handler = handler }

    @objc func received(_ note: Notification) {
        if Thread.isMainThread {
            handler(note.name.rawValue, note.userInfo)
        } else {
            let name = note.name.rawValue, info = note.userInfo
            DispatchQueue.main.async { self.handler(name, info) }
        }
    }
}
