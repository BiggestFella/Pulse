import Foundation

/// Read-caching decorators for the three content repositories (BAK-236),
/// following the `BufferedSessionWriter`-wraps-`SessionWriter` precedent on
/// the write side. `RepositoryContainer` wraps the live Supabase repositories
/// in these; the `-uiMock` path stays undecorated so UI tests are deterministic.
///
/// Semantics — remote-first with offline fallback (not true stale-while-
/// revalidate): every read tries the wrapped repository first; on success the
/// on-disk snapshot is refreshed and fresh data returned. Only when the remote
/// call fails with an offline-class error (`SaveClassification.isOffline`, the
/// same classification the write side uses) is the last synced snapshot served.
/// Serving the cache immediately and revalidating in the background would need
/// a push channel back into the models (they call each repo once per load) —
/// new architecture this feature doesn't warrant.
///
/// No fabricated empty states: an offline failure with no snapshot for that
/// exact request rethrows the original error, so screens show their real error
/// state rather than a fake "you have no workouts". Hard (non-offline) errors
/// — auth, server rejections — always rethrow; the cache never masks them.
///
/// Write-through: a successful write drops the snapshots it made stale (the
/// next successful read repopulates them). Failed writes drop nothing.

/// Remote-first read with offline fallback to the cached snapshot for `key`.
@MainActor
private func serveRemoteFirst<T: Codable>(
    _ key: String,
    cache: OfflineReadCache,
    status: OfflineReadStatus,
    fetch: () async throws -> T
) async throws -> T {
    guard let scope = cache.scope else { throw RepositoryError.notFound }
    do {
        let fresh = try await fetch()
        guard cache.scope == scope else { throw RepositoryError.notFound }
        cache.save(fresh, key: key)
        status.servedFresh()
        return fresh
    } catch {
        guard cache.scope == scope, SaveClassification.isOffline(error),
              let cached = cache.load(T.self, key: key) else { throw error }
        status.servedFromCache()
        return cached
    }
}

/// Envelope for optional-returning reads, so a cached "genuinely nothing here"
/// (e.g. no active program) is distinguishable from "never fetched" (a miss).
private struct CachedOptional<T: Codable>: Codable {
    let value: T?
}

/// Stable across launches (unlike `String.hashValue`) — used to key a
/// `plans(on:)` request by its exact requested day-set without producing a
/// filename hundreds of characters long. FNV-1a, 64-bit.
private func stableKeyHash(_ string: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in string.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x1_0000_0001_b3
    }
    return String(hash, radix: 16)
}

// MARK: - Workouts

@MainActor
final class CachedWorkoutRepository: WorkoutRepository {
    enum Keys { static let list = "workouts.list" }
    private let inner: any WorkoutRepository
    private let cache: OfflineReadCache
    private let status: OfflineReadStatus

    init(wrapping inner: any WorkoutRepository,
         cache: OfflineReadCache,
         status: OfflineReadStatus) {
        self.inner = inner
        self.cache = cache
        self.status = status
    }

    func fetchWorkouts() async throws -> [Workout] {
        try await serveRemoteFirst(Keys.list, cache: cache, status: status) {
            try await inner.fetchWorkouts()
        }
    }

    // Uncached pass-throughs (the ticket caches the list snapshot). A success
    // still clears the offline-copy signal — it proves the network is back.
    func fetchWorkout(id: Workout.ID) async throws -> Workout? {
        let workout = try await inner.fetchWorkout(id: id)
        status.servedFresh()
        return workout
    }

    func todaysWorkout(on date: Date) async throws -> Workout? {
        let workout = try await inner.todaysWorkout(on: date)
        status.servedFresh()
        return workout
    }

    func saveWorkout(_ workout: Workout) async throws -> Workout {
        let saved = try await inner.saveWorkout(workout)
        // The list snapshot is stale; so is the program graph — it embeds
        // workouts, and a standalone save is parented onto a program.
        cache.remove(prefix: "workouts.")
        cache.remove(prefix: "programs.")
        status.servedFresh()
        return saved
    }

    func deleteWorkout(id: Workout.ID) async throws {
        try await inner.deleteWorkout(id: id)
        // Deletion also clears the workout's plan entries via
        // `on delete set null` (BAK-60), so schedule snapshots are stale too.
        cache.remove(prefix: "workouts.")
        cache.remove(prefix: "programs.")
        cache.remove(prefix: "schedule.")
        status.servedFresh()
    }
}

// MARK: - Programs

@MainActor
final class CachedProgramRepository: ProgramRepository {
    enum Keys {
        static let list = "programs.list"
        static let active = "programs.active"
    }
    private let inner: any ProgramRepository
    private let cache: OfflineReadCache
    private let status: OfflineReadStatus

    init(wrapping inner: any ProgramRepository,
         cache: OfflineReadCache,
         status: OfflineReadStatus) {
        self.inner = inner
        self.cache = cache
        self.status = status
    }

    func fetchPrograms() async throws -> [Program] {
        try await serveRemoteFirst(Keys.list, cache: cache, status: status) {
            try await inner.fetchPrograms()
        }
    }

    func activeProgram() async throws -> Program? {
        try await serveRemoteFirst(Keys.active, cache: cache, status: status) {
            CachedOptional(value: try await inner.activeProgram())
        }.value
    }

    // Uncached pass-through; a success clears the offline-copy signal.
    func fetchProgram(id: Program.ID) async throws -> Program? {
        let program = try await inner.fetchProgram(id: id)
        status.servedFresh()
        return program
    }

    func saveProgram(_ program: Program) async throws -> Program {
        let saved = try await inner.saveProgram(program)
        // The program graph upserts workout rows too (BAK-182).
        cache.remove(prefix: "programs.")
        cache.remove(prefix: "workouts.")
        status.servedFresh()
        return saved
    }

    func deleteProgram(id: Program.ID) async throws {
        try await inner.deleteProgram(id: id)
        // Cascade deletes the program's workouts, which in turn clears their
        // plan entries — all three snapshot families are stale.
        cache.remove(prefix: "programs.")
        cache.remove(prefix: "workouts.")
        cache.remove(prefix: "schedule.")
        status.servedFresh()
    }

    func setActiveProgram(id: Program.ID) async throws {
        try await inner.setActiveProgram(id: id)
        // A targeted `is_active` flip (BAK-221) — workout rows are untouched,
        // but both program snapshots carry the flag.
        cache.remove(prefix: "programs.")
        status.servedFresh()
    }
}

// MARK: - Schedule

@MainActor
final class CachedScheduleRepository: ScheduleRepository {
    private let inner: any ScheduleRepository
    private let cache: OfflineReadCache
    private let status: OfflineReadStatus

    init(wrapping inner: any ScheduleRepository,
         cache: OfflineReadCache,
         status: OfflineReadStatus) {
        self.inner = inner
        self.cache = cache
        self.status = status
    }

    /// Same local-day formatting `SupabaseScheduleRepository` keys rows by, so
    /// a cache key names the same local calendar day the user scheduled.
    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Codable stand-in for the `upcoming` tuple elements.
    private struct DatedPlan: Codable {
        let date: Date
        let plan: DayPlan
    }

    func plan(for date: Date) async throws -> DayPlan? {
        let key = "schedule.plan.\(Self.dayFmt.string(from: date))"
        return try await serveRemoteFirst(key, cache: cache, status: status) {
            CachedOptional(value: try await inner.plan(for: date))
        }.value
    }

    func plans(on dates: [Date]) async throws -> [Date: DayPlan] {
        let strings = dates.map { Self.dayFmt.string(from: $0) }
        // Keyed by the exact requested day-set: a hit means this precise
        // request was answered before, so a day absent from the snapshot is
        // genuinely unplanned — never a fabricated empty for unfetched days.
        let key = "schedule.plans.\(stableKeyHash(strings.sorted().joined(separator: "|")))"
        do {
            let fresh = try await inner.plans(on: dates)
            // Snapshot by day string, then rebuild against the CALLER's dates on
            // a hit — the protocol promises `result[d]` for the exact instants
            // passed in, and a later same-days request may carry different times.
            var byDay: [String: DayPlan] = [:]
            for (date, plan) in fresh { byDay[Self.dayFmt.string(from: date)] = plan }
            cache.save(byDay, key: key)
            status.servedFresh()
            return fresh
        } catch {
            guard SaveClassification.isOffline(error),
                  let byDay = cache.load([String: DayPlan].self, key: key) else { throw error }
            status.servedFromCache()
            var result: [Date: DayPlan] = [:]
            for (date, string) in zip(dates, strings) {
                if let plan = byDay[string] { result[date] = plan }
            }
            return result
        }
    }

    func upcoming(from date: Date, days: Int) async throws -> [(date: Date, plan: DayPlan)] {
        let key = "schedule.upcoming.\(Self.dayFmt.string(from: date)).\(days)"
        let cached = try await serveRemoteFirst(key, cache: cache, status: status) {
            try await inner.upcoming(from: date, days: days)
                .map { DatedPlan(date: $0.date, plan: $0.plan) }
        }
        return cached.map { (date: $0.date, plan: $0.plan) }
    }

    func setPlan(_ plan: DayPlan?, on date: Date) async throws {
        try await inner.setPlan(plan, on: date)
        cache.remove(prefix: "schedule.")
        status.servedFresh()
    }
}

/// Keep the user's schedule mode alongside cached calendar reads. In particular
/// a saved weekday plan should remain readable when the connection drops.
@MainActor
final class CachedRollingCycleRepository: RollingCycleRepository {
    private let wrapping: any RollingCycleRepository
    private let cache: OfflineReadCache
    private let status: OfflineReadStatus
    private let account: () -> UUID?
    private var revision = 0

    init(wrapping: any RollingCycleRepository, cache: OfflineReadCache, status: OfflineReadStatus,
         account: @escaping () -> UUID?) {
        self.wrapping = wrapping
        self.cache = cache
        self.status = status
        self.account = account
    }

    func load() async throws -> RollingCycle? {
        guard let user = account() else { throw RepositoryError.notFound }
        let key = "rotation." + user.uuidString + ".configuration"
        let requestRevision = revision
        do {
            let cycle = try await wrapping.load()
            guard user == account() else { throw RepositoryError.notFound }
            if requestRevision != revision, let latest = cache.load(CachedOptional<RollingCycle>.self, key: key) {
                return latest.value
            }
            cache.save(CachedOptional(value: cycle), key: key)
            status.servedFresh()
            return cycle
        } catch {
            guard user == account(), SaveClassification.isOffline(error),
                  let cached = cache.load(CachedOptional<RollingCycle>.self, key: key) else { throw error }
            status.servedFromCache()
            return cached.value
        }
    }

    func save(_ cycle: RollingCycle?) async throws {
        guard let user = account() else { throw RepositoryError.notFound }
        try await wrapping.save(cycle)
        guard user == account() else { throw RepositoryError.notFound }
        revision += 1
        cache.save(CachedOptional(value: cycle), key: "rotation." + user.uuidString + ".configuration")
    }
}
