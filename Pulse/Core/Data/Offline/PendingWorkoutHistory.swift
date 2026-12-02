import Foundation

/// Overlay finished, unacknowledged logs on a bounded history query. Fetch the
/// complete receipt for each buffered session before filtering by setup or pair:
/// a corrected row may no longer match the original exercise, machine or position.
@MainActor
struct PendingWorkoutHistory {
    let store: PendingSessionStore
    var cache: WorkoutSetupCache? = nil
    let fetchSession: (UUID) async throws -> WorkoutSession?

    struct Receipts {
        let buffered: [WorkoutSession]
        let confirmed: [WorkoutSession]

        func merged(with other: [WorkoutSession] = []) -> [WorkoutSession] {
            let known = Set(confirmed.map(\.id))
            return WorkoutSession.mergingBuffered(buffered, into: confirmed + other.filter { !known.contains($0.id) })
        }
    }

    func read<Value>(exercise: UUID, fetch: () async throws -> Value?,
                     combine: (Value?, Receipts) -> Value?) async throws -> Value? {
        guard let owner = store.scope else { throw RepositoryError.notFound }
        let pending = store.all(in: owner).filter {
            $0.endedAt != nil && $0.sets.contains { $0.exerciseID == exercise }
        }
        var remote: Value?
        var offlineError: Error?
        do { remote = try await fetch() }
        catch {
            guard !pending.isEmpty, SaveClassification.isOffline(error) else { throw error }
            offlineError = error
        }
        guard store.scope == owner else { throw RepositoryError.notFound }
        guard !pending.isEmpty else { return remote }

        var confirmed: [WorkoutSession] = []
        for session in pending {
            try Task.checkCancellation()
            do {
                if let cache {
                    // A cached full receipt retains confirmed corrections if the next
                    // read is offline. Empty means the parent has not reached Supabase.
                    let rows: [WorkoutSession] = try await cache.read("target.\(exercise).receipt.\(session.id)") {
                        try await fetchSession(session.id).map { [$0] } ?? []
                    }
                    confirmed.append(contentsOf: rows)
                } else if let row = try await fetchSession(session.id) {
                    confirmed.append(row)
                }
            } catch {
                guard SaveClassification.isOffline(error) else { throw error }
            }
            guard store.scope == owner else { throw RepositoryError.notFound }
        }
        let result = combine(remote, Receipts(buffered: pending, confirmed: confirmed))
        if result == nil, let offlineError { throw offlineError }
        return result
    }

    func latestWorkingGroup(for setup: WorkoutSetup, fetch: () async throws -> HistoricSetGroup?) async throws -> HistoricSetGroup? {
        try await read(exercise: setup.exerciseID, fetch: fetch) { remote, receipts in
            let indexed = remote.map { group in
                WorkoutSession(id: group.id, workoutID: nil, startedAt: group.date, endedAt: group.date, sets: group.sets)
            }
            let groups = receipts.merged(with: indexed.map { [$0] } ?? []).map {
                HistoricSetGroup(id: $0.id, date: $0.startedAt, sets: $0.sets)
            }
            return setup.latest(in: groups)
        }
    }

    func lastPosition(exercise: UUID, pair: PositionPair, fetch: () async throws -> PositionPerformance?) async throws -> PositionPerformance? {
        try await read(exercise: exercise, fetch: fetch) { remote, receipts in
            // A full receipt supersedes the indexed match for that set. Without
            // a full receipt, the indexed server set wins over its buffered copy.
            let remoteIsConfirmed = remote.map { indexed in
                receipts.confirmed.contains { $0.sets.contains { $0.id == indexed.setId } }
            } ?? false
            let indexed = remoteIsConfirmed ? nil : remote
            let local = PositionPerformance.latest(in: receipts.merged(), exercise: exercise, pair: pair,
                                                   excluding: indexed?.setId)
            return [indexed, local].compactMap { $0 }.sorted(by: PositionPerformance.precedes).first
        }
    }
}
