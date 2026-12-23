//  MenuHoldPolicy.swift — when the menu bar item is away because NotchTune has its controls, and what
//  that means for staying open (AppPresence, MenuHold). Pure: tools/remote-selftest.

import Foundation

struct MenuHoldPolicy: Equatable {
    /// Settings › General › Keep running in the menu bar.
    var menuBarMode = true
    /// A live wallpaper plays or lyrics windows are on, so DotStudio stays open without a window.
    var plays = false
    /// Started with `--in-background`, and no window has been opened since.
    var background = false
    /// NotchTune is connected and has the controls.
    var held = false
    /// It had them last time and is likely to be back within seconds of this launch.
    var expected = false
    /// Settings › General › Hide the menu bar icon while NotchTune is connected.
    var hides = true
    /// The main window can be opened without the item (its label also hands over SwiftUI's
    /// openWindow), so the item isn't needed for that.
    var canOpenWindows = true
    /// The item is out for a moment, to open a window that nothing else could.
    var lent = false

    /// The item is away for NotchTune.
    var isAway: Bool { hides && (held || expected) && canOpenWindows && !lent }

    var showsItem: Bool { lent || ((menuBarMode || plays || background) && !isAway) }

    /// DotStudio stays open with no window: something still shows its controls, or will.
    var staysOpen: Bool { menuBarMode || plays || background || held }

    // MARK: Launching

    /// Seconds for NotchTune to connect once it runs, and for it to be opened at login.
    static let connects = 5.0, opens = 15.0

    /// How long a launch keeps the item back; nil: it shows at once.
    /// - heldLast: NotchTune had the controls when DotStudio last ran.
    /// - login: opened at login (both may be, in either order) or by NotchTune itself.
    static func wait(heldLast: Bool, hides: Bool, running: Bool, installed: Bool, login: Bool) -> TimeInterval? {
        guard heldLast, hides else { return nil }
        if running { return connects }
        return login && installed ? opens : nil
    }
}
