import XCTest
@testable import Pulse

@MainActor
final class SessionDetailModelTests: XCTestCase {
    private func model(_ store: MockStore, id: WorkoutSession.ID) -> SessionDetailModel {
        SessionDetailModel(sessionID: id,
                           sessionRepo: InMemorySessionRepository(store: store),
                           workoutRepo: InMemoryWorkoutRepository(store: store),
                           programRepo: InMemoryProgramRepository(store: store),
                           exerciseRepo: InMemoryExerciseRepository(store: store))
    }

    private func anySessionID(_ store: MockStore) -> WorkoutSession.ID {
        store.sessions.sorted { $0.startedAt > $1.startedAt }.first!.id
    }

    func testLoadPopulatesSessionAndLoadedPhase() async {
        let store = MockStore()
        let id = anySessionID(store)
        let m = model(store, id: id)
        await m.load()
        XCTAssertEqual(m.phase, .loaded)
        XCTAssertNotNil(m.session)
        XCTAssertFalse(m.session?.name.isEmpty ?? true)
    }

    func testLogRowsPreserveExerciseOrderAndMapFields() async {
        // The legs workout (4 days ago in SampleData) has a known structure.
        let store = MockStore()
        let legsSession = store.sessions.first { $0.workoutID == SampleData.legsWorkout.id }!
        let m = model(store, id: legsSession.id)
        await m.load()
        let log = m.session?.log ?? []
        XCTAssertFalse(log.isEmpty)
        // First logged exercise in the legs workout is Back Squat.
        XCTAssertEqual(log.first?.name, "Back Squat")
        // Detail strings carry "@ <weight>kg".
        XCTAssertTrue(log.first?.detail.contains("kg") ?? false)
        // Per-exercise volume label is non-empty.
        XCTAssertFalse(log.first?.volumeLabel.isEmpty ?? true)
    }

    func testSupersetMembersCombineIntoOneRow() async {
        // Legs workout has a "B" superset: Leg Curl + Calf Raise.
        let store = MockStore()
        let legsSession = store.sessions.first { $0.workoutID == SampleData.legsWorkout.id }!
        let m = model(store, id: legsSession.id)
        await m.load()
        let log = m.session?.log ?? []
        // Neither superset member appears as its own standalone row.
        XCTAssertFalse(log.contains { $0.name == "Leg Curl" })
        XCTAssertFalse(log.contains { $0.name == "Calf Raise" })
        // A combined superset row exists.
        XCTAssertTrue(log.contains { $0.name.contains("superset") })
    }

    func testBodyweightAndFailureRowsRender() async {
        // Build a one-exercise session with a failure bodyweight set.
        let store = MockStore(seeded: false)
        let pushup = SampleData.exercises.first { $0.name == "Push-Up" }!
        store.exercises = [pushup]
        let workout = Workout(name: "Bodyweight", order: 0,
                              exercises: [WorkoutExercise(exercise: pushup, variationID: nil,
                                                          supersetGroup: nil,
                                                          sets: [SetSpec(reps: 18, rir: 0, type: .failure)])])
        store.programs = [Program(name: "P", weeks: 1, isActive: true, workouts: [workout])]
        let session = WorkoutSession(
            workoutID: workout.id, startedAt: Date(), endedAt: Date(),
            sets: [SessionSet(exerciseID: pushup.id, order: 0, reps: 18, weight: 0, type: .failure)])
        store.sessions = [session]
        let m = model(store, id: session.id)
        await m.load()
        let row = m.session?.log.first
        XCTAssertEqual(row?.name, "Push-Up")
        XCTAssertEqual(row?.detail, "To failure · 18")
        XCTAssertEqual(row?.volumeLabel, "BW")
    }

    func testZeroPRDetailRendersPlusZeroDash() async {
        // A session with only warmups → no PR.
        let store = MockStore(seeded: false)
        let ex = SampleData.exercises.first!
        store.exercises = [ex]
        let workout = Workout(name: "Warmups", order: 0,
                              exercises: [WorkoutExercise(exercise: ex, variationID: nil,
                                                          supersetGroup: nil,
                                                          sets: [SetSpec(reps: 8, rir: 0, type: .warmup)])])
        store.programs = [Program(name: "P", weeks: 1, isActive: true, workouts: [workout])]
        let session = WorkoutSession(
            workoutID: workout.id, startedAt: Date(), endedAt: Date(),
            sets: [SessionSet(exerciseID: ex.id, order: 0, reps: 8, weight: 40, type: .warmup)])
        store.sessions = [session]
        let m = model(store, id: session.id)
        await m.load()
        XCTAssertEqual(m.session?.prCount, 0)
        XCTAssertNil(m.session?.prSource)
        XCTAssertEqual(m.prValueLabel, "+0")
        XCTAssertEqual(m.prSubLabel, "—")
        XCTAssertFalse(m.prIsAccent)
    }

    /// BAK-218 regression: "Week N" comes from the session's ordinal among
    /// completed sessions (the Today hero card formula), not the workout's
    /// template position — which made every receipt say "Week 1".
    func testSubLineWeekAdvancesWithCompletedSessionOrdinal() async {
        let store = MockStore(seeded: false)
        let ex = SampleData.exercises.first!
        store.exercises = [ex]
        let push = Workout(name: "Push", order: 0,
                           exercises: [WorkoutExercise(exercise: ex, variationID: nil,
                                                       supersetGroup: nil,
                                                       sets: [SetSpec(reps: 8, rir: 2, type: .working)])])
        let pull = Workout(name: "Pull", order: 1, exercises: [])
        let legs = Workout(name: "Legs", order: 2, exercises: [])
        store.programs = [Program(name: "Push Pull Legs", weeks: 4, isActive: true,
                                  workouts: [push, pull, legs])]  // perWeek = 3
        // Five completed sessions, oldest first; the 5th lands in Week 2.
        let base = Date(timeIntervalSince1970: 1_750_000_000)
        let sessions = (0..<5).map { i in
            WorkoutSession(
                workoutID: push.id,
                startedAt: base.addingTimeInterval(Double(i) * 86_400),
                endedAt: base.addingTimeInterval(Double(i) * 86_400 + 3_600),
                sets: [SessionSet(exerciseID: ex.id, order: 0, reps: 8, weight: 50, type: .working)])
        }
        store.sessions = sessions

        let fifth = model(store, id: sessions[4].id)
        await fifth.load()
        XCTAssertEqual(fifth.session?.subLine, "PPL · Week 2 · Day 5 · completed")

        let first = model(store, id: sessions[0].id)
        await first.load()
        XCTAssertEqual(first.session?.subLine, "PPL · Week 1 · Day 1 · completed")
    }

    func testUnknownIDSetsErrorPhase() async {
        let m = model(MockStore(), id: UUID())
        await m.load()
        XCTAssertEqual(m.phase, .error)
        XCTAssertNil(m.session)
    }

    func testFailingRepoSetsErrorPhase() async {
        let store = MockStore()
        let id = anySessionID(store)
        store.forceError = true
        let m = model(store, id: id)
        await m.load()
        XCTAssertEqual(m.phase, .error)
    }

    /// BAK-232: LOG row identities derive from content, so a reload yields the
    /// same ids (SwiftUI can diff instead of remove+insert every row).
    func testLogRowIDsAreStableAcrossReloads() async {
        let store = MockStore()
        let legsSession = store.sessions.first { $0.workoutID == SampleData.legsWorkout.id }!
        let m = model(store, id: legsSession.id)
        await m.load()
        let first = m.session?.log.map(\.id) ?? []
        await m.load()
        let second = m.session?.log.map(\.id) ?? []
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second)
        XCTAssertEqual(Set(first).count, first.count, "ids must also be unique")
    }

    /// Spec decision 4: archiving is the only delete this feature has, and "all
    /// logged sets, PRs and stats stay intact and correct". Names used to resolve
    /// from `fetchCatalog()`, which excludes archived rows, so every past row for
    /// an archived exercise rendered as the literal placeholder "Exercise" —
    /// permanently, since there is no unarchive.
    func testArchivedExerciseKeepsItsNameInTheLog() async {
        let store = MockStore()
        let legsSession = store.sessions.first { $0.workoutID == SampleData.legsWorkout.id }!
        let m = model(store, id: legsSession.id)
        await m.load()
        let before = m.session?.log.map(\.name) ?? []
        XCTAssertTrue(before.contains("Back Squat"))
        XCTAssertFalse(before.contains("Exercise"))

        let squatID = store.exercises.first { $0.name == "Back Squat" }!.id
        let repo = InMemoryExerciseRepository(store: store)
        try? await repo.archiveExercise(id: squatID)
        let stillInCatalog = (try? await repo.fetchCatalog())?.contains { $0.id == squatID }
        XCTAssertEqual(stillInCatalog, false,
                       "precondition: the archived exercise has left the pick-list catalog")

        await m.load()
        XCTAssertEqual(m.session?.log.map(\.name) ?? [], before,
                       "archiving must not change how already-logged rows read")
    }

    /// The superset title is built from every member, so an unresolved member has
    /// to degrade to the placeholder rather than vanish: a `compactMap` turned a
    /// two-exercise superset into a one-name title.
    func testSupersetTitleKeepsBothMembersAfterOneIsArchived() async {
        let store = MockStore()
        let legsSession = store.sessions.first { $0.workoutID == SampleData.legsWorkout.id }!
        let m = model(store, id: legsSession.id)
        await m.load()
        let before = m.session?.log.first { $0.name.hasSuffix(" superset") }
        XCTAssertNotNil(before)

        let curlID = store.exercises.first { $0.name == "Leg Curl" }!.id
        try? await InMemoryExerciseRepository(store: store).archiveExercise(id: curlID)
        await m.load()
        let after = m.session?.log.first { $0.name.hasSuffix(" superset") }
        XCTAssertEqual(after?.name, before?.name)
        XCTAssertTrue(after?.name.contains(" / ") ?? false,
                      "both members must still be named")
    }

    func testDuplicateAndRepeatInvokeHooks() async {
        let store = MockStore()
        let id = anySessionID(store)
        var duplicated: WorkoutSession.ID?
        var repeated: WorkoutSession.ID?
        let m = SessionDetailModel(
            sessionID: id,
            sessionRepo: InMemorySessionRepository(store: store),
            workoutRepo: InMemoryWorkoutRepository(store: store),
            programRepo: InMemoryProgramRepository(store: store),
            exerciseRepo: InMemoryExerciseRepository(store: store),
            onDuplicate: { duplicated = $0 },
            onRepeat: { repeated = $0 })
        await m.load()
        m.duplicate()
        m.repeatWorkout()
        XCTAssertEqual(duplicated, id)
        XCTAssertEqual(repeated, id)
    }
}
