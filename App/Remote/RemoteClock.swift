//  RemoteClock.swift — what plays also changes by the clock alone: a rotation moves on, night falls.
//  Nothing announces that (the saver and the wallpaper work it out themselves), so while NotchTune is
//  connected the remote wakes once, at the next such moment.

import Foundation

enum RemoteClock {
    /// When what the screensaver plays may next change by itself; nil: it won't.
    static func nextChange(in lib: Library, now: Date, live: SignalState?) -> Date? {
        let rule = lib.activeRule(live: live, now: now)
        let changesAtNight = rule == nil && lib.schedule?.enabled == true
        let pool = rule?.styles.count ?? Playback.pool(in: lib, night: changesAtNight && Playback.isNight(lib, at: now)).count
        var next: [Date] = []
        if pool > 1, let left = Playback.secondsUntilNextSlot(in: lib, now: now, live: live) {
            next.append(now.addingTimeInterval(left))
        }
        if changesAtNight, let sun = nextSun(lib, after: now) { next.append(sun) }
        return next.min()
    }

    /// The next nightfall or daybreak (to the second), within a day; nil: none (a polar summer or winter).
    static func nextSun(_ lib: Library, after now: Date) -> Date? {
        let night = Playback.isNight(lib, at: now)
        let step: TimeInterval = 15 * 60
        guard let i = (1...96).first(where: { Playback.isNight(lib, at: now + Double($0) * step) != night }) else { return nil }
        var before = now + Double(i - 1) * step, after = now + Double(i) * step
        while after.timeIntervalSince(before) > 1 {
            let middle = before + after.timeIntervalSince(before) / 2
            if Playback.isNight(lib, at: middle) == night { before = middle } else { after = middle }
        }
        return after
    }
}
