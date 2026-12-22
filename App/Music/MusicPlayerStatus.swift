//  MusicPlayerStatus.swift — one player's state, for the app's UI.

import Foundation

/// One player as the UI shows it ("Spotify · Playing", "Allow DotStudio to control Music").
struct MusicPlayerStatus: Equatable {
    var source: MusicSource
    var isInstalled = false
    var isRunning = false
    var isPlaying = false
    var hasTrack = false
    var automation: MusicAutomationStatus = .unknown

    /// Controls can be sent (an undetermined permission is asked for on the first click).
    var canControl: Bool { isRunning && automation != .denied }
    /// Show the "Allow DotStudio to read <player>" fix-it.
    var needsAutomationFix: Bool { isRunning && automation == .denied }
}
