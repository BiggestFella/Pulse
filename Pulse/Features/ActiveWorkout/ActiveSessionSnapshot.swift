import Foundation

/// A durable, `Codable` capture of an in-progress workout session (BAK-265).
///
/// The active flow lives entirely in memory (`ActiveWorkoutModel` is `@State` on
/// `AppShell`), so when iOS terminates the suspended app — routine under memory
/// pressure — the whole session was lost and the user landed back on the tab bar
/// with their logged work gone. This snapshot is written on every meaningful
/// transition and reloaded on launch so the session can be resumed instead.
///
/// Only the *mutable* session state is stored: `steps` are deterministically
/// rebuilt from `workout` via `buildSteps`, and history-derived caches (PR
/// baselines, suggestions, last weights) reload from the repositories on resume.
struct ActiveSessionSnapshot: Codable, Equatable {
    /// Bumped whenever the stored shape changes so a snapshot written by an older
    /// build is discarded on decode rather than silently mis-read (mirrors the
    /// tolerant-decode stance of `PendingSessionStore`).
    static let currentVersion = 1

    var version: Int = currentVersion
    var workout: Workout
    var phase: ActiveWorkoutModel.Phase
    var stepIdx: Int
    var doneSteps: Set<Int>
    var swaps: [Int: ExerciseSelection]
    var loggedSets: [Int: SessionSet]
    var startedAt: Date
    var restEndsAt: Date?
}
