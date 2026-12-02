import SwiftUI
import Supabase

/// The composition root. Bundles one instance of each repository and selects
/// mock vs live at construction. Injected into the SwiftUI environment at the
/// app root so any model resolves its repositories from the environment rather
/// than constructing them. Mock repos share a single `MockStore` so writes are
/// visible across repositories within the running instance.
@MainActor
@Observable
final class RepositoryContainer {
    let programs: any ProgramRepository
    let workouts: any WorkoutRepository
    let exercises: any ExerciseRepository
    let sessions: any SessionRepository
    let schedule: any ScheduleRepository
    let stats: any StatsRepository
    let prs: any PRRepository
    let user: any UserRepository
    let settings: any SettingsRepository
    let folders: any FolderRepository
    let mockWorkoutHistory: MockHistoryRepository?
    let machines: any MachineRepository
    let positions: any PositionRepository
    let pendingHistory: PendingWorkoutHistory?
    let coverage: any CoverageRepository
    let rollingCycles: any RollingCycleRepository
    /// Apple Health seam: pulls in steps + bodyweight and exports finished workouts.
    /// Mock path uses the no-op (Health reads as unavailable) so `-uiMock`/preview
    /// runs are unchanged; the live path uses the real HealthKit-backed service.
    let health: any HealthService
    /// Persists finished active-workout sessions (the active flow writes here).
    /// Always a `BufferedSessionWriter` so a finished workout survives flaky
    /// connectivity (BAK-32) — it buffers to `pendingStore` and flushes on reconnect.
    let sessionWriter: any SessionWriter
    /// Durable buffer of finished-but-unsynced sessions; drives the Today tab's
    /// "pending sync" indicator (BAK-32).
    let activeSessionStore: any ActiveSessionPersisting
    let pendingStore: PendingSessionStore
    private let bufferedWriter: BufferedSessionWriter
    /// Set while the most recent content read was served from the offline read
    /// cache; drives the Today tab's one-line "offline copy" notice (BAK-236).
    let offlineReads: OfflineReadStatus
    /// The on-disk snapshots behind the caching decorators (nil on the mock
    /// path). Held so a future sign-out path (BAK-8) can `removeAll()` — cached
    /// reads are per-account data and must not survive an account switch.
    private let readCache: OfflineReadCache?

    /// Non-nil only on the Supabase path; `bootstrap()` restores the session
    /// (and, in DEBUG, signs in the dev user from the launch environment).
    private let authGateway: AuthGateway?

    init(useMock: Bool) {
        // BAK-32: the active flow always writes through a BufferedSessionWriter so
        // a finished session is buffered on-device before the remote attempt and
        // flushed when connectivity returns. Under `-uiMock` the buffer points at a
        // throwaway temp dir so UI tests start with an empty pending list.
        let monitor = ConnectivityMonitor()
        let readStatus = OfflineReadStatus()
        offlineReads = readStatus
        let store: PendingSessionStore
        let baseWriter: any SessionWriter
        if useMock {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("pending-sessions-uitest-\(UUID().uuidString)")
            activeSessionStore = NoopActiveSessionStore()
            store = PendingSessionStore(directory: dir)
            let mockStore = MockStore()
            // `-uiTestError` forces every mock repository call to throw, so the
            // Today screen's error + retry state (composed from the container, BAK-24)
            // is exercisable from a UI test.
            mockStore.forceError = CommandLine.arguments.contains("-uiTestError")
            let rotation = InMemoryRollingCycleRepository()
            var coveragePreferences = CoverageSettings()
            if CommandLine.arguments.contains("-uiTestRollingCycle") {
                var upper = SampleData.pushWorkout
                var lower = SampleData.legsWorkout
                upper.name = "Upper A"
                lower.name = "Lower"
                upper.weekdays = Array(1...7)
                let twoSets = (0..<2).map { _ in SetSpec(reps: 8, rir: 2, type: .working) }
                upper.exercises = [WorkoutExercise(exercise: upper.exercises[0].exercise, sets: twoSets)]
                lower.exercises = [WorkoutExercise(exercise: lower.exercises[0].exercise, sets: twoSets)]
                if CommandLine.arguments.contains("-uiTestConfiguredCycle") {
                    rotation.cycle = RollingCycle(workoutIDs: [upper.id, lower.id], restWeekdays: [],
                                                  startedAt: Date.now.addingTimeInterval(-7 * 86400))
                }
                mockStore.programs[0].workouts = [upper, lower]
                mockStore.schedule = [:]
                mockStore.sessions = []
                if CommandLine.arguments.contains("-uiTestCoveragePreview") {
                    let squat = lower.exercises[0].exercise
                    coveragePreferences.mode = .shortfall
                    coveragePreferences.targets[TrainingMuscle.quads.rawValue] = 6
                    coveragePreferences.attributions[squat.id.uuidString] = TrainingMuscle.quads.rawValue
                    let day = Date.now.addingTimeInterval(-5 * 86400)
                    let set = SessionSet(exerciseID: squat.id, order: 0, reps: 8, weight: 30, type: .working)
                    mockStore.sessions = [WorkoutSession(workoutID: lower.id, startedAt: day, endedAt: day, sets: [set])]
                }
            }
            rollingCycles = rotation
            programs = InMemoryProgramRepository(store: mockStore)
            workouts = InMemoryWorkoutRepository(store: mockStore)
            exercises = InMemoryExerciseRepository(store: mockStore)
            let history = MockHistoryRepository(tagged: true, store: mockStore)
            sessions = InMemorySessionRepository(store: mockStore, workoutHistory: history)
            schedule = InMemoryScheduleRepository(store: mockStore)
            stats = InMemoryStatsRepository(store: mockStore)
            prs = InMemoryPRRepository(store: mockStore)
            folders = InMemoryFolderRepository(store: mockStore)
            machines = MockMachineRepository()
            pendingHistory = nil
            positions = InMemoryPositionRepository(store: mockStore)
            coverage = InMemoryCoverageRepository(preferences: coveragePreferences)
            user = InMemoryUserRepository()
            settings = InMemorySettingsRepository()
            // `-uiTestSaveFail` makes the first save throw so the summary's
            // save-failure + retry path (BAK-31) is exercisable from a UI test.
            // `-uiTestOffline` makes every save throw a connectivity error so the
            // offline buffer + pending-sync path (BAK-32) is exercisable.
            let writer = MockSessionWriter()
            writer.workoutHistory = history
            mockWorkoutHistory = history
            writer.onSave = { session in
                mockStore.sessions.removeAll { $0.id == session.id }
                mockStore.sessions.append(session)
            }
            if CommandLine.arguments.contains("-uiTestSaveFail") {
                writer.failOnce = NSError(domain: "Pulse.UITest", code: -1)
            }
            if CommandLine.arguments.contains("-uiTestOffline") {
                writer.failAlways = URLError(.notConnectedToInternet)
            }
            baseWriter = writer
            authGateway = nil
            readCache = nil   // mock world stays undecorated + deterministic (BAK-236)
            // No-op on the mock path: Health reads as unavailable so the Today steps
            // tile stays hidden and UI-test layout is unaffected.
            health = NoopHealthService()
        } else {
            mockWorkoutHistory = nil
            let config: AppConfig
            if let loaded = try? AppConfig.fromBundle() {
                config = loaded
            } else {
                print("[Supabase] WARNING: config missing from Info.plist/Secrets.xcconfig — using placeholder; data calls will fail until real config is provided.")
                config = .placeholder
            }
            let client = SupabaseClientProvider.make(config)
            struct OwnedID: Decodable { let id: UUID }
            let ownsWorkout: (UUID, UUID) async throws -> Bool = { workout, owner in
                let matches: [OwnedID] = try await client.from("workouts").select("id,programs!inner(user_id)")
                    .eq("id", value: workout).eq("programs.user_id", value: owner).limit(1).execute().value
                return !matches.isEmpty
            }
            let account = { client.auth.currentUser?.id }
            activeSessionStore = FileActiveSessionStore(account: account, ownsLegacyWorkout: ownsWorkout)
            store = PendingSessionStore(account: account, ownsLegacySession: { session, owner in
                let saved: [OwnedID] = try await client.from("sessions").select("id")
                    .eq("id", value: session.id).eq("user_id", value: owner).limit(1).execute().value
                if !saved.isEmpty { return true }
                guard let workout = session.workoutID else { return false }
                return try await ownsWorkout(workout, owner)
            })
            authGateway = AuthGateway(client: client)
            // BAK-236: content reads go through offline caching decorators —
            // remote-first, falling back to the last synced snapshot only on
            // offline-class failures. Writes through the same decorators drop
            // the snapshots they made stale.
            let cache = OfflineReadCache(account: { client.auth.currentUser?.id })
            let setupCache = WorkoutSetupCache(storage: cache, account: { client.auth.currentUser?.id })
            readCache = cache
            let sessionRepo = SupabaseSessionRepository(client: client, setupCache: setupCache)
            let history = PendingWorkoutHistory(store: store, cache: setupCache, fetchSession: sessionRepo.fetchSession(id:))
            pendingHistory = history
            positions = BufferedPositionRepository(remote: SupabasePositionRepository(client: client, cache: cache),
                                                  cache: setupCache, history: history)
            coverage = SupabaseCoverageRepository(client: client)
            rollingCycles = CachedRollingCycleRepository(wrapping: SupabaseRollingCycleRepository(client: client),
                                                        cache: cache, status: readStatus,
                                                        account: { client.auth.currentUser?.id })
            programs = CachedProgramRepository(
                wrapping: SupabaseProgramRepository(client: client),
                cache: cache, status: readStatus)
            workouts = CachedWorkoutRepository(
                wrapping: SupabaseWorkoutRepository(client: client),
                cache: cache, status: readStatus)
            exercises = SupabaseExerciseRepository(client: client)
            sessions = sessionRepo
            schedule = CachedScheduleRepository(
                wrapping: SupabaseScheduleRepository(client: client),
                cache: cache, status: readStatus)
            stats = SupabaseStatsRepository(client: client)
            prs = SupabasePRRepository(client: client)
            folders = SupabaseFolderRepository(client: client)
            machines = SupabaseMachineRepository(client: client, setupCache: setupCache)
            user = SupabaseUserRepository(client: client)
            settings = SupabaseSettingsRepository(client: client)
            health = HealthKitService()
            // Mirror finished sessions to Apple Health (best-effort, opt-in) before
            // the canonical save is buffered, so a successful save exports exactly once.
            baseWriter = HealthExportingSessionWriter(
                wrapping: SupabaseSessionWriter(client: client, setupCache: setupCache), health: health)
        }

        pendingStore = store
        let buffered = BufferedSessionWriter(wrapping: baseWriter, store: store, monitor: monitor)
        bufferedWriter = buffered
        sessionWriter = buffered
    }

    /// Restores/establishes the session on the Supabase path (no-op on mock).
    /// Call once at launch. A signed-out result is tolerated — repository calls
    /// fail with auth errors until real onboarding lands (BAK-8).
    func bootstrap() async {
        guard let authGateway else { return }
        do {
            if try await authGateway.ensureSignedIn() == nil {
                print("[Supabase] no session (and no DEBUG dev credentials) — running signed out; data calls will fail until sign-in (BAK-8).")
            }
        } catch { print("[Supabase] dev sign-in failed: \(error)") }
    }

    /// Drains the offline buffer best-effort (BAK-32). Call on launch and on
    /// foreground; the connectivity monitor also triggers it on reconnect.
    /// Never touches quarantined (hard-failed) sessions — see `retryPendingSync`.
    func flushPending() async { await bufferedWriter.flushPending() }

    /// User-initiated retry (Today's pending-sync banner): also re-attempts
    /// quarantined sessions, unlike the automatic flushes (BAK-214).
    func retryPendingSync() async { await bufferedWriter.retryQuarantined() }

    /// The most recent hard flush failure, for the banner's failed state (BAK-214).
    var lastFlushError: String? { bufferedWriter.lastFlushError }

    /// `-uiMock` launch argument (or DEBUG default) selects the mock path.
    static func useMock(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains("-uiMock")
    }
}
