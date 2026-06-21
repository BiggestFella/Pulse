import Foundation

/// App-facing seam over Apple Health. Everything HealthKit-specific lives behind
/// this protocol so models, views, and tests never import HealthKit — mirroring the
/// `RestCueService` pattern (protocol + real impl + noop + mock). All reads return
/// plain value types; all writes are best-effort from the caller's perspective.
protocol HealthService {
    /// Whether Health data is usable on this device at all.
    var isAvailable: Bool { get }

    /// High-level authorization state, proxied from HealthKit's write-share status.
    /// Used only to decide whether to show the "Connect" prompt.
    func authorizationState() -> HealthAuthState

    /// Prompt for read (steps, bodyweight) + write (workouts, bodyweight) access.
    /// Returns `true` once the permission sheet has been presented without error — NOT
    /// that access was granted: iOS deliberately hides read-authorization status, so
    /// callers attempt a read and degrade to empty. Returns `false` only when Health is
    /// unavailable or the request itself couldn't be made.
    @discardableResult
    func requestAuthorization() async -> Bool

    /// Total step count for the local day containing `date`.
    func steps(on date: Date) async throws -> Int
    /// Per-day step totals for the last `days` days (oldest → newest, today last).
    func dailySteps(lastDays days: Int) async throws -> [DaySteps]

    /// Most recent bodyweight sample, if any.
    func latestBodyweight() async throws -> BodyweightSample?
    /// Bodyweight samples over the last `days` days (oldest → newest).
    func bodyweightHistory(lastDays days: Int) async throws -> [BodyweightSample]

    /// Save a strength-training workout spanning `start...end` to Health.
    func saveWorkout(start: Date, end: Date) async throws
    /// Save a bodyweight reading (kg) at `date` to Health.
    func saveBodyweight(kg: Double, on date: Date) async throws
}

/// No-op used by SwiftUI previews and any call site without a real service. Reports
/// Health as unavailable so screens render their "not connected" state and the
/// Today steps tile stays hidden.
struct NoopHealthService: HealthService {
    var isAvailable: Bool { false }
    func authorizationState() -> HealthAuthState { .unavailable }
    @discardableResult
    func requestAuthorization() async -> Bool { false }
    func steps(on date: Date) async throws -> Int { 0 }
    func dailySteps(lastDays days: Int) async throws -> [DaySteps] { [] }
    func latestBodyweight() async throws -> BodyweightSample? { nil }
    func bodyweightHistory(lastDays days: Int) async throws -> [BodyweightSample] { [] }
    func saveWorkout(start: Date, end: Date) async throws {}
    func saveBodyweight(kg: Double, on date: Date) async throws {}
}
