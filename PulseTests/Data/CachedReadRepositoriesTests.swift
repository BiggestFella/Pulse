import XCTest
@testable import Pulse

/// BAK-236 — offline read cache decorators. Remote-first: success refreshes the
/// snapshot and returns fresh data; an offline-class failure serves the last
/// synced snapshot; a hard failure or an offline failure with no snapshot
/// rethrows (no fabricated empty states). Follows BufferedSessionWriterTests'
/// stub-the-inner-seam pattern.
@MainActor
final class CachedReadRepositoriesTests: XCTestCase {
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func workout(_ name: String = "Push") -> Workout {
        Workout(name: name, order: 0, exercises: [])
    }
    private struct HardError: Error {}
    private let offline = URLError(.notConnectedToInternet)

    // MARK: - Workouts: core semantics

    func testPrivateWorkoutSnapshotsFollowTheSignedInAccount() async throws {
        let directory = tempDir()
        let owner = UUID()
        var current: UUID? = owner
        let cache = OfflineReadCache(directory: directory, account: { current })
        let inner = StubWorkoutRepo(workouts: [workout("Personal workout")])
        let repo = CachedWorkoutRepository(wrapping: inner, cache: cache, status: OfflineReadStatus())
        let original = try await repo.fetchWorkouts()
        inner.failAlways = offline
        current = UUID()
        do { _ = try await repo.fetchWorkouts(); XCTFail("Read a different account’s workout") } catch {}
        current = nil
        XCTAssertNil(cache.load([Workout].self, key: "workouts.list"))
        current = owner
        let restored = try await repo.fetchWorkouts()
        XCTAssertEqual(restored, original)
    }

    func testServesCachedWorkoutsWhenOffline() async throws {
        let inner = StubWorkoutRepo(workouts: [workout()])
        let status = OfflineReadStatus()
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()), status: status)
        let fresh = try await repo.fetchWorkouts()   // warms the snapshot
        XCTAssertFalse(status.isShowingOfflineCopy)

        inner.failAlways = offline
        let served = try await repo.fetchWorkouts()
        XCTAssertEqual(served, fresh)                // last synced copy, not an error
        XCTAssertTrue(status.isShowingOfflineCopy)   // and the banner signal is up
    }

    func testSuccessRefreshesSnapshotAndReturnsFresh() async throws {
        let inner = StubWorkoutRepo(workouts: [workout("Push")])
        let status = OfflineReadStatus()
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()), status: status)
        _ = try await repo.fetchWorkouts()

        inner.workouts = [workout("Push"), workout("Pull")]
        let fresh = try await repo.fetchWorkouts()
        XCTAssertEqual(fresh.count, 2)               // remote-first: never stale while online
        XCTAssertFalse(status.isShowingOfflineCopy)

        inner.failAlways = offline
        let served = try await repo.fetchWorkouts()
        XCTAssertEqual(served.count, 2)              // the snapshot was refreshed on success
    }

    func testOfflineWithEmptyCacheStillThrows() async {
        let inner = StubWorkoutRepo(); inner.failAlways = offline
        let status = OfflineReadStatus()
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()), status: status)
        do {
            _ = try await repo.fetchWorkouts()
            XCTFail("expected the offline error to rethrow — never fabricate an empty list")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)   // the ORIGINAL error
        } catch { XCTFail("unexpected error: \(error)") }
        XCTAssertFalse(status.isShowingOfflineCopy)  // nothing was served from cache
    }

    func testHardErrorNeverServesCache() async throws {
        let inner = StubWorkoutRepo(workouts: [workout()])
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()),
            status: OfflineReadStatus())
        _ = try await repo.fetchWorkouts()           // snapshot is warm…
        inner.failAlways = HardError()               // …but the failure isn't offline-class
        do {
            _ = try await repo.fetchWorkouts()
            XCTFail("a hard (auth/server) error must rethrow, not be masked by the cache")
        } catch { XCTAssertTrue(error is HardError) }
    }

    func testSnapshotSurvivesRelaunch() async throws {
        let dir = tempDir()
        let inner = StubWorkoutRepo(workouts: [workout()])
        _ = try await CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: dir),
            status: OfflineReadStatus()).fetchWorkouts()

        // Relaunch: a new cache over the same directory still serves offline.
        inner.failAlways = offline
        let relaunched = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: dir),
            status: OfflineReadStatus())
        let served = try await relaunched.fetchWorkouts()
        XCTAssertEqual(served.map(\.name), ["Push"])
    }

    func testOfflineCopySignalClearsOnNextSuccessfulRead() async throws {
        let inner = StubWorkoutRepo(workouts: [workout()])
        let status = OfflineReadStatus()
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()), status: status)
        _ = try await repo.fetchWorkouts()
        inner.failAlways = offline
        _ = try await repo.fetchWorkouts()
        XCTAssertTrue(status.isShowingOfflineCopy)
        inner.failAlways = nil                       // connectivity restored
        _ = try await repo.fetchWorkouts()
        XCTAssertFalse(status.isShowingOfflineCopy)
    }

    // MARK: - Corrupt cache tolerated (BAK-214 robustness mirrored)

    func testCorruptSnapshotIsDiscardedNotServed() async throws {
        let dir = tempDir()
        let inner = StubWorkoutRepo(workouts: [workout()])
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: dir),
            status: OfflineReadStatus())
        _ = try await repo.fetchWorkouts()

        // Corrupt the snapshot on disk (bad write / schema drift).
        let file = dir.appendingPathComponent("workouts.list.json")
        let garbage = Data("not json at all".utf8)
        try garbage.write(to: file)

        inner.failAlways = offline
        do {
            _ = try await repo.fetchWorkouts()       // must not crash, must not serve garbage
            XCTFail("corrupt snapshot should read as a miss → original error rethrows")
        } catch { /* expected: the offline URLError */ }

        // The original bytes were set aside for diagnosis, not silently clobbered.
        let aside = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("unreadable-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: aside[0]), garbage)

        // And the discarded file doesn't poison the next successful refresh.
        inner.failAlways = nil
        _ = try await repo.fetchWorkouts()
        inner.failAlways = offline
        let served = try await repo.fetchWorkouts()
        XCTAssertEqual(served.map(\.name), ["Push"])
    }

    // MARK: - Write-through invalidation

    func testSaveWorkoutDropsWorkoutAndProgramSnapshots() async throws {
        let cache = OfflineReadCache(directory: tempDir())
        let status = OfflineReadStatus()
        let workoutsInner = StubWorkoutRepo(workouts: [workout()])
        let programsInner = StubProgramRepo(
            programs: [Program(name: "PPL", weeks: 4, isActive: true, workouts: [])])
        let workouts = CachedWorkoutRepository(wrapping: workoutsInner, cache: cache, status: status)
        let programs = CachedProgramRepository(wrapping: programsInner, cache: cache, status: status)
        _ = try await workouts.fetchWorkouts()       // warm both snapshot families
        _ = try await programs.fetchPrograms()

        _ = try await workouts.saveWorkout(workout("New"))   // successful write

        // Both snapshots were made stale by the write (the program graph embeds
        // workouts), so offline reads now rethrow instead of serving old data.
        workoutsInner.failAlways = offline
        programsInner.failAlways = offline
        do { _ = try await workouts.fetchWorkouts(); XCTFail("workouts snapshot should be dropped") }
        catch { /* expected */ }
        do { _ = try await programs.fetchPrograms(); XCTFail("programs snapshot should be dropped") }
        catch { /* expected */ }
    }

    func testFailedWriteDropsNothing() async throws {
        let inner = StubWorkoutRepo(workouts: [workout()])
        let repo = CachedWorkoutRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()),
            status: OfflineReadStatus())
        _ = try await repo.fetchWorkouts()
        inner.failAlways = offline
        _ = try? await repo.saveWorkout(workout("New"))      // write fails offline
        let served = try await repo.fetchWorkouts()          // snapshot still intact
        XCTAssertEqual(served.map(\.name), ["Push"])
    }

    // MARK: - Programs: optional snapshot (envelope)

    func testCachedNilActiveProgramIsServedOffline() async throws {
        let inner = StubProgramRepo(programs: [])            // genuinely no active program
        let status = OfflineReadStatus()
        let repo = CachedProgramRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()), status: status)
        let fresh = try await repo.activeProgram()
        XCTAssertNil(fresh)

        inner.failAlways = offline
        let served = try await repo.activeProgram()          // cached nil ≠ cache miss
        XCTAssertNil(served)
        XCTAssertTrue(status.isShowingOfflineCopy)
    }

    func testActiveProgramRoundTripsOffline() async throws {
        let program = Program(name: "PPL", weeks: 4, isActive: true,
                              workouts: [workout("Push")])
        let inner = StubProgramRepo(programs: [program])
        let repo = CachedProgramRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()),
            status: OfflineReadStatus())
        _ = try await repo.activeProgram()
        inner.failAlways = offline
        let served = try await repo.activeProgram()
        XCTAssertEqual(served, program)                      // full hydrated graph survives
    }

    // MARK: - Schedule

    /// Fixed instants inside distinct local days (10:00-ish), so day-string
    /// cache keys are deterministic in any timezone the suite runs in.
    private func day(_ offset: Int, hour: Int = 10) -> Date {
        let base = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        return Calendar.current.date(byAdding: DateComponents(day: offset, hour: hour), to: base)!
    }

    func testChangingAccountsDuringScheduleReadDoesNotReturnOrCacheAnotherPersonsPlan() async throws {
        let date = day(0)
        let a = UUID(), b = UUID()
        var user = a
        let inner = StubScheduleRepo(entries: [date: .workout(UUID())])
        let repo = CachedScheduleRepository(wrapping: inner,
            cache: OfflineReadCache(directory: tempDir(), account: { user }), status: OfflineReadStatus())
        inner.beforePlans = { user = b }
        do { _ = try await repo.plans(on: [date]); XCTFail("Returned a former account’s plan") }
        catch { XCTAssertEqual(error as? RepositoryError, .notFound) }
        inner.beforePlans = nil
        inner.failAlways = offline
        do { _ = try await repo.plans(on: [date]); XCTFail("Stored a former account’s plan") }
        catch { XCTAssertTrue(SaveClassification.isOffline(error)) }
    }

    func testPlansOnServedOfflineForTheExactRequestedDays() async throws {
        let d1 = day(0), d2 = day(2)
        let inner = StubScheduleRepo(entries: [d1: .rest, d2: .workout(UUID())])
        let status = OfflineReadStatus()
        let repo = CachedScheduleRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()), status: status)
        let fresh = try await repo.plans(on: [d1, d2])
        XCTAssertEqual(fresh.count, 2)

        inner.failAlways = offline
        // Same days, different instants: the snapshot is keyed by local day and
        // rebuilt against the caller's dates, per the protocol contract.
        let laterD1 = day(0, hour: 14), laterD2 = day(2, hour: 14)
        let served = try await repo.plans(on: [laterD1, laterD2])
        XCTAssertEqual(served[laterD1], .rest)
        XCTAssertEqual(served[laterD2], fresh[d2])
        XCTAssertTrue(status.isShowingOfflineCopy)

        // A different day-set was never fetched → no snapshot → rethrow, never
        // a fabricated "empty month".
        do { _ = try await repo.plans(on: [d1, day(5)]); XCTFail("expected throw") }
        catch { /* expected */ }
    }

    func testPlanForCachesNilDistinctFromMiss() async throws {
        let planned = day(0), unplanned = day(1), unfetched = day(2)
        let inner = StubScheduleRepo(entries: [planned: .rest])
        let repo = CachedScheduleRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()),
            status: OfflineReadStatus())
        let freshPlanned = try await repo.plan(for: planned)
        let freshUnplanned = try await repo.plan(for: unplanned)   // warms a genuine "no plan"
        XCTAssertEqual(freshPlanned, .rest)
        XCTAssertNil(freshUnplanned)

        inner.failAlways = offline
        let servedPlanned = try await repo.plan(for: planned)
        let servedUnplanned = try await repo.plan(for: unplanned)
        XCTAssertEqual(servedPlanned, .rest)
        XCTAssertNil(servedUnplanned)                        // cached nil is served…
        do { _ = try await repo.plan(for: unfetched); XCTFail("expected throw") }
        catch { /* …but a never-fetched day still throws */ }
    }

    func testUpcomingRoundTripsOffline() async throws {
        let d1 = day(0), d2 = day(1)
        let inner = StubScheduleRepo(entries: [d1: .rest, d2: .workout(UUID())])
        let repo = CachedScheduleRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()),
            status: OfflineReadStatus())
        let fresh = try await repo.upcoming(from: d1, days: 7)
        inner.failAlways = offline
        let served = try await repo.upcoming(from: d1, days: 7)
        XCTAssertEqual(served.map { $0.date }, fresh.map { $0.date })
        XCTAssertEqual(served.map { $0.plan }, fresh.map { $0.plan })
        // A different window was never fetched → rethrow.
        do { _ = try await repo.upcoming(from: d2, days: 7); XCTFail("expected throw") }
        catch { /* expected */ }
    }

    func testSetPlanDropsScheduleSnapshots() async throws {
        let d1 = day(0)
        let inner = StubScheduleRepo(entries: [d1: .rest])
        let repo = CachedScheduleRepository(
            wrapping: inner, cache: OfflineReadCache(directory: tempDir()),
            status: OfflineReadStatus())
        _ = try await repo.plan(for: d1)
        _ = try await repo.plans(on: [d1])
        try await repo.setPlan(.workout(UUID()), on: d1)     // write-through

        inner.failAlways = offline
        do { _ = try await repo.plan(for: d1); XCTFail("plan snapshot should be dropped") }
        catch { /* expected */ }
        do { _ = try await repo.plans(on: [d1]); XCTFail("plans snapshot should be dropped") }
        catch { /* expected */ }
    }

    // MARK: - Stubs (inner-repo seams, BufferedSessionWriterTests-style)

    private final class StubWorkoutRepo: WorkoutRepository {
        var workouts: [Workout]
        var failAlways: Error?
        init(workouts: [Workout] = []) { self.workouts = workouts }
        private func gate() throws { if let e = failAlways { throw e } }
        func fetchWorkouts() async throws -> [Workout] { try gate(); return workouts }
        func fetchWorkout(id: Workout.ID) async throws -> Workout? {
            try gate(); return workouts.first { $0.id == id }
        }
        func todaysWorkout(on date: Date) async throws -> Workout? { try gate(); return workouts.first }
        func saveWorkout(_ workout: Workout) async throws -> Workout { try gate(); return workout }
        func deleteWorkout(id: Workout.ID) async throws {
            try gate(); workouts.removeAll { $0.id == id }
        }
    }

    private final class StubProgramRepo: ProgramRepository {
        var programs: [Program]
        var failAlways: Error?
        init(programs: [Program]) { self.programs = programs }
        private func gate() throws { if let e = failAlways { throw e } }
        func fetchPrograms() async throws -> [Program] { try gate(); return programs }
        func fetchProgram(id: Program.ID) async throws -> Program? {
            try gate(); return programs.first { $0.id == id }
        }
        func activeProgram() async throws -> Program? {
            try gate(); return programs.first { $0.isActive }
        }
        func saveProgram(_ program: Program) async throws -> Program { try gate(); return program }
        func deleteProgram(id: Program.ID) async throws {
            try gate(); programs.removeAll { $0.id == id }
        }
        func setActiveProgram(id: Program.ID) async throws { try gate() }
    }

    private final class StubScheduleRepo: ScheduleRepository {
        /// Keyed by local start-of-day so any instant within a day matches.
        private var entriesByDay: [Date: DayPlan]
        var beforePlans: (() -> Void)?
        var failAlways: Error?
        init(entries: [Date: DayPlan]) {
            entriesByDay = Dictionary(uniqueKeysWithValues: entries.map {
                (Calendar.current.startOfDay(for: $0.key), $0.value)
            })
        }
        private func gate() throws { if let e = failAlways { throw e } }
        func plan(for date: Date) async throws -> DayPlan? {
            try gate(); return entriesByDay[Calendar.current.startOfDay(for: date)]
        }
        func plans(on dates: [Date]) async throws -> [Date: DayPlan] {
            beforePlans?()
            try gate()
            var result: [Date: DayPlan] = [:]
            for d in dates {
                if let p = entriesByDay[Calendar.current.startOfDay(for: d)] { result[d] = p }
            }
            return result
        }
        func upcoming(from date: Date, days: Int) async throws -> [(date: Date, plan: DayPlan)] {
            try gate()
            return entriesByDay.filter { $0.key >= Calendar.current.startOfDay(for: date) }
                .sorted { $0.key < $1.key }
                .map { (date: $0.key, plan: $0.value) }
        }
        func setPlan(_ plan: DayPlan?, on date: Date) async throws {
            try gate()
            let key = Calendar.current.startOfDay(for: date)
            if let plan { entriesByDay[key] = plan } else { entriesByDay[key] = nil }
        }
    }
}
