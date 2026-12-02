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
    /// Per-slot machine tags (BAK-311). Absent slot = not yet seeded;
    /// stored nil = the user explicitly chose "no machine".
    var machineSelections: [Int: Machine.ID?] = [:]

    var conventionOverrides: [Int: LoadConvention]?
    // Optional so pre-editing snapshots resume with their original template order.
    var finishingSession: WorkoutSession?
    var ownerID: UUID?
    var sessionID: UUID?
    var stepOrder: [Int]?
    var templateStepCount: Int?
    var recordedMachineNames: [UUID: String]?
    var recordedExercises: [UUID: Exercise]?
    var correctedSetIDs: Set<UUID>?

    private enum CodingKeys: String, CodingKey {
        case version, workout, phase, stepIdx, doneSteps, swaps, loggedSets,
             startedAt, restEndsAt, machineSelections, conventionOverrides, finishingSession, ownerID, sessionID, stepOrder, templateStepCount, recordedMachineNames, recordedExercises, correctedSetIDs
    }

    init(workout: Workout, phase: ActiveWorkoutModel.Phase, stepIdx: Int,
         doneSteps: Set<Int>, swaps: [Int: ExerciseSelection],
         loggedSets: [Int: SessionSet], startedAt: Date, restEndsAt: Date?,
         machineSelections: [Int: Machine.ID?] = [:], conventionOverrides: [Int: LoadConvention]? = nil,
         finishingSession: WorkoutSession? = nil, ownerID: UUID? = nil, sessionID: UUID? = nil, stepOrder: [Int]? = nil, templateStepCount: Int? = nil,
         recordedMachineNames: [UUID: String]? = nil, recordedExercises: [UUID: Exercise]? = nil, correctedSetIDs: Set<UUID>? = nil) {
        self.workout = workout; self.phase = phase; self.stepIdx = stepIdx
        self.doneSteps = doneSteps; self.swaps = swaps; self.loggedSets = loggedSets
        self.startedAt = startedAt; self.restEndsAt = restEndsAt
        self.finishingSession = finishingSession
        self.ownerID = ownerID
        self.sessionID = sessionID
        self.stepOrder = stepOrder
        self.templateStepCount = templateStepCount
        self.recordedMachineNames = recordedMachineNames
        self.recordedExercises = recordedExercises
        self.correctedSetIDs = correctedSetIDs
        self.machineSelections = machineSelections
        self.conventionOverrides = conventionOverrides
    }

    /// Hand-written so a snapshot persisted before machine tagging existed
    /// (BAK-311) still decodes — same stance as `Exercise`/`Variation`'s
    /// tolerant decoders — instead of discarding an in-progress session on the
    /// first launch after the update.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        workout = try c.decode(Workout.self, forKey: .workout)
        phase = try c.decode(ActiveWorkoutModel.Phase.self, forKey: .phase)
        stepIdx = try c.decode(Int.self, forKey: .stepIdx)
        doneSteps = try c.decode(Set<Int>.self, forKey: .doneSteps)
        swaps = try c.decode([Int: ExerciseSelection].self, forKey: .swaps)
        loggedSets = try c.decode([Int: SessionSet].self, forKey: .loggedSets)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        restEndsAt = try c.decodeIfPresent(Date.self, forKey: .restEndsAt)
        conventionOverrides = try c.decodeIfPresent([Int: LoadConvention].self, forKey: .conventionOverrides)
        finishingSession = try c.decodeIfPresent(WorkoutSession.self, forKey: .finishingSession)
        ownerID = try c.decodeIfPresent(UUID.self, forKey: .ownerID)
        sessionID = try c.decodeIfPresent(UUID.self, forKey: .sessionID)
        stepOrder = try c.decodeIfPresent([Int].self, forKey: .stepOrder)
        templateStepCount = try c.decodeIfPresent(Int.self, forKey: .templateStepCount)
        recordedMachineNames = try c.decodeIfPresent([UUID: String].self, forKey: .recordedMachineNames)
        recordedExercises = try c.decodeIfPresent([UUID: Exercise].self, forKey: .recordedExercises)
        correctedSetIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .correctedSetIDs)
        machineSelections = try c.decodeIfPresent([Int: Machine.ID?].self,
                                                  forKey: .machineSelections) ?? [:]
    }
}

extension ActiveSessionSnapshot {
    /// An acknowledgement may have been lost after Supabase committed. A parent
    /// row on its own cannot acknowledge a partially written set list. Corrections
    /// can legitimately change values, so reconcile by immutable result IDs.
    func wasAccepted(as session: WorkoutSession) -> Bool {
        guard phase == .summary, session.endedAt != nil else { return false }
        let expectedIDs = Set(finishingSession?.sets.map(\.id) ?? loggedSets.values.map(\.id))
        if let sessionID {
            guard session.id == sessionID else { return false }
        } else if expectedIDs.isEmpty { return false }
        return expectedIDs.isSubset(of: Set(session.sets.map(\.id)))
    }

    var legacyReceiptAnchor: UUID? {
        guard phase == .summary, sessionID == nil else { return nil }
        return loggedSets.values.min { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }?.id
    }

    enum ReceiptRecovery: Equatable {
        case accepted, resumable, awaitingVerification
        case finishMissingSets(WorkoutSession)
    }

    @MainActor
    func receiptRecovery(in repository: any SessionRepository, buffered: [WorkoutSession]) async -> ReceiptRecovery {
        guard phase == .summary else { return .resumable }
        if buffered.contains(where: wasAccepted(as:)) { return .accepted }
        do {
            let remote: WorkoutSession?
            if let sessionID {
                remote = try await repository.fetchSession(id: sessionID)
            } else if let anchor = legacyReceiptAnchor {
                remote = try await repository.fetchSession(containingSet: anchor)
            } else { return .resumable }
            guard let remote else { return .resumable }
            if wasAccepted(as: remote) { return .accepted }
            if sessionID == nil {
                // The anchor already belongs to this parent. Retain its recorded end
                // and rotation outcome when retrying the missing children.
                guard remote.endedAt != nil else { return .awaitingVerification }
                var completed = remote
                completed.sets = loggedSets.values.sorted { $0.order < $1.order }
                return .finishMissingSets(completed)
            }
            return .resumable
        } catch {
            // An unverified old receipt cannot safely be retried with a fresh parent UUID.
            // Modern snapshots retain their original UUID and finalized payload.
            return sessionID == nil && !loggedSets.isEmpty ? .awaitingVerification : .resumable
        }
    }
}
