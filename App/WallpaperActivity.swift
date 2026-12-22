//  WallpaperActivity.swift — how busy the Mac and its user are, for Frame Rate Mode's Dynamic and Reactive.

import CoreGraphics
import Foundation
import IOKit

/// How busy things are, as steps down the frame-rate ladder.
enum ActivityLevel: Int, Comparable, CustomStringConvertible {
    case quiet, moderate, busy
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var description: String { ["quiet", "moderate", "busy"][rawValue] }
}

/// One reading a second: CPU busy fraction across all cores (since the last reading), the
/// busiest GPU's utilisation (IOAccelerator's PerformanceStatistics — no permission needed),
/// and seconds since the last keyboard, mouse or scroll input anywhere in the session.
struct ActivitySampler {
    /// Input within this many seconds counts as "using your Mac" (Reactive).
    static let activeWindow: Double = 3

    private var lastTicks: (busy: UInt64, total: UInt64)?

    /// (cpu: nil on the first reading — it is measured from one to the next.)
    mutating func read() -> (cpu: Double?, gpu: Double, idleSeconds: Double) {
        (cpuBusy(), Self.gpuBusy(), Self.idleSeconds())
    }

    private mutating func cpuBusy() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks
        let user = UInt64(t.0), system = UInt64(t.1), idle = UInt64(t.2), nice = UInt64(t.3)
        let busy = user + system + nice, total = busy + idle
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks else { return nil }
        guard total > last.total else { return 0 }
        return Double(busy &- last.busy) / Double(total - last.total)
    }

    private static func gpuBusy() -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return 0 }
        defer { IOObjectRelease(iterator) }
        var best = 0.0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                                                              kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let pct = (stats["Device Utilization %"] as? NSNumber)?.doubleValue else { continue }
            best = max(best, pct / 100)
        }
        return best
    }

    private static func idleSeconds() -> Double {
        let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
                                    .mouseMoved, .leftMouseDragged]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }
}

/// Turns the once-a-second load readings into a steady level for Dynamic: quick to step down
/// (two readings over a threshold), slow to come back (five readings clearly under it), and
/// stubborn if it keeps bouncing — the wallpaper's own GPU work falls when it steps down, which
/// alone could make it step straight back up and down again. A level it had to return to
/// within 20 s of leaving is held for a minute.
struct LoadGovernor {
    /// Moderate from 30 % CPU or 45 % GPU; busy from 60 % CPU or 75 % GPU.
    static let moderate = (cpu: 0.30, gpu: 0.45)
    static let busy = (cpu: 0.60, gpu: 0.75)
    /// How far under a threshold a reading must be to step back up.
    static let margin = 0.10

    private(set) var level: ActivityLevel = .quiet
    private var cpu = 0.0, gpu = 0.0, primed = false
    private var over = 0, under = 0
    private var lastEased: Date?
    private var holdUntil = Date.distantPast

    mutating func feed(cpu c: Double, gpu g: Double, now: Date) -> ActivityLevel {
        // smoothed, so a one-second spike (an app launching) doesn't count
        if primed { cpu += (c - cpu) * 0.5; gpu += (g - gpu) * 0.5 } else { cpu = c; gpu = g; primed = true }
        let up = Self.target(cpu, gpu, slack: 0), down = Self.target(cpu, gpu, slack: Self.margin)
        if up > level {
            under = 0; over += 1
            if over >= 2 {
                if let e = lastEased, now.timeIntervalSince(e) < 20 { holdUntil = now.addingTimeInterval(60) }
                level = up; over = 0
            }
        } else if down < level {
            over = 0; under += 1
            if under >= 5, now >= holdUntil { level = down; under = 0; lastEased = now }
        } else {
            over = 0; under = 0
        }
        return level
    }

    /// After a while without readings: the level stays until new ones say otherwise, the old ones
    /// no longer count.
    mutating func resume() { primed = false; over = 0; under = 0 }

    /// The level these readings call for; `slack` lowers the thresholds (stepping back up has
    /// to clear them by that much).
    static func target(_ cpu: Double, _ gpu: Double, slack: Double) -> ActivityLevel {
        if cpu >= busy.cpu - slack || gpu >= busy.gpu - slack { return .busy }
        if cpu >= moderate.cpu - slack || gpu >= moderate.gpu - slack { return .moderate }
        return .quiet
    }
}
