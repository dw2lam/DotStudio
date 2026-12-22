//  OffscreenCapture.swift — whether this run draws screens for UIShots (Shots.swift).

import Foundation

/// True while UIShots renders screens offscreen (DOTSTUDIO_UI_SHOTS).
enum OffscreenCapture {
    static let isActive = ProcessInfo.processInfo.environment["DOTSTUDIO_UI_SHOTS"] != nil
}
