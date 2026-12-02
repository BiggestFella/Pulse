import XCTest
@testable import Pulse

@MainActor
final class PendingWorkoutHistoryTests: XCTestCase {
    func testBackupLyingCurlSuppliesWeightAndNextPositionUntilReconciliation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PendingSessionStore(directory: dir)
        let mock = MockStore(seeded: false)
        let sessions = InMemorySessionRepository(store: mock)
        var offline = true
        let pending = PendingWorkoutHistory(store: store) { id in
            if offline { throw URLError(.notConnectedToInternet) }
            return try await sessions.fetchSession(id: id)
        }
        let history = SessionHistory(sessions: sessions, pending: pending)
        let exercise = UUID(), backup = UUID(), lying = UUID(), seated = UUID()
        let pair = PositionPair(first: seated, second: lying)
        let setup = WorkoutSetup(exerciseID: exercise, variationID: lying, machineID: backup, convention: .total)
        let set = SessionSet(exerciseID: exercise, variationID: lying, order: 0, reps: 8, weight: 42,
                             type: .working, machineID: backup)
        let lower = WorkoutSession(workoutID: UUID(), workoutName: "Lower A", startedAt: .now, endedAt: .now, sets: [set])
        store.enqueue(lower)
        let group = try await history.latestWorkingGroup(for: setup)
        XCTAssertEqual(group?.sets.first?.weight, 42)
        let offlineWeight = try await pending.latestWorkingGroup(for: setup) { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offlineWeight?.sets.first?.weight, 42)
        let last = try await pending.lastPosition(exercise: exercise, pair: pair) { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(last?.workoutName, "Lower A")
        XCTAssertEqual(last.flatMap { pair.other(than: $0.variationId) }, seated)

        // A confirmed correction can move the same set outside the query entirely.
        offline = false
        var corrected = lower
        corrected.sets[0].variationID = UUID()
        corrected.sets[0].machineID = UUID()
        mock.sessions = [corrected]
        let correctedGroup = try await history.latestWorkingGroup(for: setup)
        let correctedPosition = try await pending.lastPosition(exercise: exercise, pair: pair) { nil }
        XCTAssertNil(correctedGroup)
        XCTAssertNil(correctedPosition)
    }
}

extension PendingWorkoutHistoryTests {
    @MainActor
    private final class RemotePosition: PositionRepository {
        var pairValue: PositionPair?
        var last: PositionPerformance?
        var failure: Error?
        func pair(for exercise: UUID) async throws -> PositionPair? {
            if let failure { throw failure }
            return pairValue
        }
        func save(pair: PositionPair?, for exercise: UUID) async throws {
            if let failure { throw failure }
            pairValue = pair
        }
        func lastPerformance(for exercise: UUID, pair: PositionPair) async throws -> PositionPerformance? {
            if let failure { throw failure }
            return last
        }
        func makeUsual(_ selection: ExerciseSelection, slot: UUID, workout: UUID) async throws { }
    }

    func testOptInAndDatedPerformanceAreAvailableOfflineOnlyToTheirOwner() async throws {
        let first = Variation(name: "Seated"), second = Variation(name: "Lying")
        let exercise = Exercise(name: "Leg Curl", muscleGroup: "Legs", variations: [first, second])
        let pair = PositionPair(first: first.id, second: second.id)
        let owner = UUID()
        var user: UUID? = owner
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = WorkoutSetupCache(storage: OfflineReadCache(directory: dir, account: { user }), account: { user })
        let store = PendingSessionStore(directory: dir, account: { user })
        let remote = RemotePosition()
        var fetchedPending = false
        let history = PendingWorkoutHistory(store: store, cache: cache) { _ in
            fetchedPending = true
            if let failure = remote.failure { throw failure }
            return nil
        }
        let repo = BufferedPositionRepository(remote: remote, cache: cache, history: history)
        try await repo.save(pair: pair, for: exercise.id)
        remote.last = PositionPerformance(variationId: first.id, trainedAt: .distantPast, workoutName: "Earlier",
                                          sessionId: UUID(), setId: UUID(), setOrder: 0)
        let online = try await repo.lastPerformance(for: exercise.id, pair: pair)
        XCTAssertEqual(online, remote.last)
        XCTAssertFalse(fetchedPending, "Without a pending row the indexed query is sufficient")
        remote.failure = URLError(.notConnectedToInternet)
        let warm = try await PositionAdvice.forSlot(exercise: exercise, planned: first.id, repository: repo)
        XCTAssertEqual(warm?.next.id, second.id)
        let pending = WorkoutSession(workoutID: UUID(), workoutName: "Lower A", startedAt: .now, endedAt: .now,
                                     sets: [SessionSet(exerciseID: exercise.id, variationID: second.id, order: 1,
                                                       reps: 8, weight: 42, type: .working, machineID: UUID())])
        store.enqueue(pending)
        let next = try await PositionAdvice.forSlot(exercise: exercise, planned: second.id, repository: repo)
        XCTAssertEqual(next?.next.id, first.id)
        XCTAssertEqual(next?.last.workoutName, "Lower A")
        remote.failure = RepositoryError.forced
        do { _ = try await repo.lastPerformance(for: exercise.id, pair: pair); XCTFail("Masked a server error") } catch RepositoryError.forced { }

        remote.failure = URLError(.notConnectedToInternet)
        user = UUID()
        do { _ = try await repo.pair(for: exercise.id); XCTFail("Leaked pair to another account") } catch { }
        do { _ = try await repo.lastPerformance(for: exercise.id, pair: pair); XCTFail("Leaked performance to another account") } catch { }
        user = owner
        do {
            _ = try await history.lastPosition(exercise: exercise.id, pair: pair) {
                user = UUID()
                return remote.last
            }
            XCTFail("Returned across an account switch")
        } catch RepositoryError.notFound { }
    }

    func testConfirmedCorrectionWinsOverOlderCachedIndexEvenWhenMovedOutsidePair() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exercise = UUID(), pair = PositionPair(first: UUID(), second: UUID())
        let store = PendingSessionStore(directory: dir)
        let set = SessionSet(exerciseID: exercise, variationID: pair.first, order: 3, reps: 8, weight: 39, type: .working)
        let pending = WorkoutSession(workoutID: UUID(), workoutName: "Lower A", startedAt: .now, endedAt: .now, sets: [set])
        store.enqueue(pending)
        var corrected = pending
        corrected.sets[0].variationID = UUID()
        let cached = PositionPerformance.latest(in: [pending], exercise: exercise, pair: pair)
        let history = PendingWorkoutHistory(store: store) { _ in corrected }
        let result = try await history.lastPosition(exercise: exercise, pair: pair) { cached }
        XCTAssertNil(result)
    }
}
