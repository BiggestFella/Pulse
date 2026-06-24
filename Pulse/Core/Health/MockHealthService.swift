import Foundation

/// In-memory Health stand-in for SwiftUI previews and unit tests. Returns canned
/// reads and records writes so callers (the export decorator, the Health model) are
/// assertable without touching HealthKit.
@MainActor
final class MockHealthService: HealthService {
    var available: Bool
    var state: HealthAuthState
    var stepsByDay: [DaySteps]
    var weights: [BodyweightSample]
    /// When set, every read throws it — drives the model's `.error` state.
    var readError: Error?
    /// When set, `saveWorkout` throws it — drives the export "best-effort" path.
    var saveError: Error?
    /// Simulates the user's choice at the permission sheet: when false, a
    /// `.notDetermined` service resolves to `.denied` on request (i.e. a decline).
    var grantsOnRequest = true

    private(set) var didRequestAuthorization = false
    private(set) var savedWorkouts: [(start: Date, end: Date)] = []
    private(set) var savedWeights: [BodyweightSample] = []

    init(available: Bool = true,
         state: HealthAuthState = .authorized,
         stepsByDay: [DaySteps]? = nil,
         weights: [BodyweightSample]? = nil) {
        self.available = available
        self.state = state
        self.stepsByDay = stepsByDay ?? MockHealthService.sampleSteps()
        self.weights = weights ?? MockHealthService.sampleWeights()
    }

    var isAvailable: Bool { available }
    func authorizationState() -> HealthAuthState { state }

    @discardableResult
    func requestAuthorization() async -> Bool {
        didRequestAuthorization = true
        guard available else { return false }
        if state == .notDetermined { state = grantsOnRequest ? .authorized : .denied }
        // Mirrors real HealthKit: the prompt completes without error regardless of
        // what the user chose (read grants are undiscoverable), so this is `true`.
        return true
    }

    func steps(on date: Date) async throws -> Int {
        if let readError { throw readError }
        guard state != .denied else { return 0 }   // denied → no read access
        let cal = Calendar.current
        return stepsByDay.first { cal.isDate($0.date, inSameDayAs: date) }?.steps
            ?? stepsByDay.last?.steps ?? 0
    }

    func dailySteps(lastDays days: Int) async throws -> [DaySteps] {
        if let readError { throw readError }
        guard state != .denied else { return [] }
        return Array(stepsByDay.suffix(days))
    }

    func latestBodyweight() async throws -> BodyweightSample? {
        if let readError { throw readError }
        guard state != .denied else { return nil }
        return weights.last
    }

    func bodyweightHistory(lastDays days: Int) async throws -> [BodyweightSample] {
        if let readError { throw readError }
        guard state != .denied else { return [] }
        return weights
    }

    func saveWorkout(start: Date, end: Date) async throws {
        if let saveError { throw saveError }
        savedWorkouts.append((start, end))
    }

    func saveBodyweight(kg: Double, on date: Date) async throws {
        if let saveError { throw saveError }
        let sample = BodyweightSample(date: date, kg: kg)
        savedWeights.append(sample)
        weights.append(sample)
    }

    // MARK: - sample data

    static func sampleSteps(now: Date = .now) -> [DaySteps] {
        let cal = Calendar.current
        let base = [6200, 8100, 5400, 11020, 7300, 9450, 8800]
        return base.enumerated().map { i, steps in
            let day = cal.date(byAdding: .day, value: -(base.count - 1 - i),
                               to: cal.startOfDay(for: now)) ?? now
            return DaySteps(date: day, steps: steps)
        }
    }

    static func sampleWeights(now: Date = .now) -> [BodyweightSample] {
        let cal = Calendar.current
        let base = [82.4, 82.1, 81.9, 81.6, 81.7, 81.3, 81.0]
        return base.enumerated().map { i, kg in
            let day = cal.date(byAdding: .day, value: -(base.count - 1 - i) * 10,
                               to: cal.startOfDay(for: now)) ?? now
            return BodyweightSample(date: day, kg: kg)
        }
    }
}
