import Foundation

/// FIFO buffer for watch → phone `WorkoutCommand`s captured while the phone is
/// unreachable (BAK-238) — standalone set logging: taps on the wrist are kept
/// and replayed in order once connectivity returns, instead of being dropped.
/// Pure value type with no WatchConnectivity import so it compiles on both
/// platforms and is unit-testable from `PulseTests` (the watch has no test
/// bundle). The phone stays authoritative: replayed commands go through the
/// same `WorkoutCommandApplier` phase guards as live ones.
struct WorkoutCommandQueue {
    struct Entry: Equatable {
        let command: WorkoutCommand
        let enqueuedAt: Date
    }

    /// Oldest entries are evicted beyond this — a long disconnection should
    /// not replay an unbounded tap backlog into the session.
    let maxCount: Int
    /// Entries older than this are dropped at drain time — a stale `logSet`
    /// from a session the user abandoned must not fire into a later one
    /// (the phone's phase guards can't tell those apart).
    let maxAge: TimeInterval

    private(set) var entries: [Entry] = []

    init(maxCount: Int = 32, maxAge: TimeInterval = 10 * 60) {
        self.maxCount = maxCount
        self.maxAge = maxAge
    }

    var isEmpty: Bool { entries.isEmpty }

    mutating func enqueue(_ command: WorkoutCommand, now: Date = Date()) {
        entries.append(Entry(command: command, enqueuedAt: now))
        if entries.count > maxCount {
            entries.removeFirst(entries.count - maxCount)
        }
    }

    /// Empty the queue, returning the still-fresh commands in FIFO order.
    mutating func drain(now: Date = Date()) -> [WorkoutCommand] {
        defer { entries = [] }
        return entries
            .filter { now.timeIntervalSince($0.enqueuedAt) <= maxAge }
            .map(\.command)
    }
}
