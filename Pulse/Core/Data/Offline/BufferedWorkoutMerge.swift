import Foundation

extension WorkoutSession {
    /// A sync may have committed the parent and only some of its sets. The log
    /// returned by the server owns every confirmed set, including later edits.
    static func mergingBuffered(_ buffered: [WorkoutSession], into synced: [WorkoutSession]) -> [WorkoutSession] {
        guard !buffered.isEmpty else { return synced }
        var sessions = Dictionary(synced.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for pending in buffered where pending.endedAt != nil {
            guard var remote = sessions[pending.id] else {
                sessions[pending.id] = pending
                continue
            }
            var confirmed = Set(remote.sets.map(\.id))
            remote.sets.append(contentsOf: pending.sets.filter { confirmed.insert($0.id).inserted })
            remote.sets.sort {
                $0.order == $1.order ? $0.id.uuidString < $1.id.uuidString : $0.order < $1.order
            }
            remote.endedAt = remote.endedAt ?? pending.endedAt
            remote.countsTowardRotation = remote.countsTowardRotation ?? pending.countsTowardRotation
            sessions[pending.id] = remote
        }
        return sessions.values.sorted {
            $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt > $1.startedAt
        }
    }
}
