//  MusicLookup.swift — what looking up covers (MusicArtwork.swift) and lyrics (MusicLyrics.swift) share.

import Foundation

/// Sliding-window limiter that hands out reservations: `reserve()` returns how long to wait
/// before the request may go out and books that slot immediately (so concurrent callers
/// never overshoot). A cancelled waiter simply wastes its slot — conservative by design.
struct MusicRateLimiter {
    let limit: Int
    let window: TimeInterval
    private(set) var slots: [Date] = []

    init(limit: Int, per window: TimeInterval) { self.limit = max(1, limit); self.window = window }

    mutating func reserve(now: Date = Date()) -> TimeInterval {
        slots.removeAll { now.timeIntervalSince($0) >= window }
        let at: Date
        if slots.count < limit {
            at = max(now, slots.last ?? now)
        } else {
            // The slot frees when the request `limit` places back leaves the window.
            at = max(now, slots[slots.count - limit].addingTimeInterval(window))
        }
        slots.append(at)
        return at.timeIntervalSince(now)
    }
}
