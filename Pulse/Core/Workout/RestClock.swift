import Foundation

/// Shared rest-countdown math + mm:ss formatting for every surface that renders
/// a rest ring (in-app `RestView`, the Live Activity, the watch). Pure
/// Foundation, compiled into the app, PulseWidgets, and PulseWatch targets so
/// the ring fraction and label can't drift between processes (BAK-234 — it was
/// previously implemented separately in `WorkoutActivityAttributes`,
/// `WorkoutSyncSnapshot`, `RestView`, and `WatchRestView`).
enum RestClock {
    /// remaining / total, clamped to 0...1 — drives the rest rings.
    static func fraction(endsAt: Date?, total: TimeInterval, now: Date = Date()) -> Double {
        guard let endsAt, total > 0 else { return 0 }
        return min(max(endsAt.timeIntervalSince(now) / total, 0), 1)
    }

    /// Seconds remaining from `now`, clamped at 0.
    static func remaining(endsAt: Date?, now: Date = Date()) -> TimeInterval {
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// "m:ss" countdown label (90 → "1:30", 0 → "0:00").
    static func timeString(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
