import Supabase
import XCTest
@testable import Pulse

@MainActor
final class SessionQueueAndCorrectionTests: XCTestCase {
    private func engine(machines: (any MachineRepository)? = nil) -> ActiveWorkoutModel {
        ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                           historyRepo: MockHistoryRepository(), sessionWriter: MockSessionWriter(),
                           machineRepo: machines)
    }

    func testDeferAddReturnRestoreAndFinishOnlyPerformedWork() throws {
        let model = engine()
        let prescription = SetSpec(reps: 9, rir: 1, type: .working)
        let exercises = ["Fly", "Row", "Accessory"].map {
            WorkoutExercise(exercise: Exercise(name: $0, muscleGroup: "Back", variations: []),
                            supersetGroup: nil, sets: [prescription])
        }
        let template = Workout(name: "Gym", order: 0, exercises: exercises)
        model.startWorkout(template)
        model.beginSets()
        model.deferCurrentExercise()
        XCTAssertEqual(model.currentStep.exIdx, 1)
        model.logSet(reps: 8, weight: 25)
        let extra = Exercise(name: "Pullover", muscleGroup: "Back", variations: [])
        model.addExercise(extra, variationID: nil)
        XCTAssertEqual(model.displayName(forExercise: model.currentStep.exIdx), "Pullover")
        model.logSet(reps: 12, weight: 15)
        let restored = engine()
        restored.restore(from: try JSONDecoder().decode(ActiveSessionSnapshot.self,
                                                         from: JSONEncoder().encode(model.snapshot)))
        restored.jump(toExerciseIndex: 0)
        restored.logSet(reps: 7, weight: 10)
        restored.finishEarly()
        XCTAssertEqual(restored.phase, .summary)
        let sets = restored.performedSets
        XCTAssertEqual(sets.map(\.exerciseID), [exercises[1].exercise.id, extra.id, exercises[0].exercise.id])
        XCTAssertEqual(sets.map(\.order), [0, 1, 2])
        XCTAssertEqual(sets.map(\.templateOrder), [1, nil, 0])
        XCTAssertEqual(restored.outstandingStepCount, 1)
        restored.resumeOutstanding()
        XCTAssertEqual(restored.currentStep.exIdx, 2)
        XCTAssertEqual(template.exercises.count, 3)
    }

    func testReattributionPreservesIDOrderAndOriginalPrescriptionAcrossRelaunch() async throws {
        let store = MockStore(seeded: false)
        let model = engine(machines: InMemoryMachineRepository(store: store))
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        model.logSet(reps: 8, weight: 25)
        let initial = try XCTUnwrap(model.performedSets.first)
        let variation = Variation(name: "Neutral")
        let replacement = Exercise(name: "Cable row", muscleGroup: "Back", variations: [variation])
        var edited = initial
        edited.exerciseID = replacement.id
        edited.variationID = variation.id
        let station = Machine(exerciseID: replacement.id, name: "Cable station A")
        store.machines = [station]
        _ = try await model.correctionMachines(replacement.id)
        edited.machineID = station.id
        edited.weight = 42
        edited.reps = 12
        model.correctSet(edited, exercise: replacement)
        let restored = engine()
        restored.restore(from: model.snapshot)
        XCTAssertEqual(restored.performedSets, [edited])
        XCTAssertEqual(restored.performedSets.first?.id, initial.id)
        XCTAssertEqual(restored.logRows.first?.name, replacement.name)
        XCTAssertTrue(restored.logRows.first?.summaryLine.contains("42 kg") == true)
        XCTAssertTrue(restored.logRows.first?.summaryLine.contains("Neutral") == true)
        XCTAssertTrue(restored.logRows.first?.summaryLine.contains("Cable station A") == true)
        XCTAssertEqual(restored.workout.exercises.first?.exercise.id, initial.exerciseID)
    }

    func testCompletedSetCorrectionUpdatesSameSetAndHistory() async throws {
        let store = MockStore()
        let repo = InMemorySessionRepository(store: store)
        let session = try XCTUnwrap(store.sessions.first)
        var edited = try XCTUnwrap(session.sets.first { $0.type == .working })
        let detail = SessionDetailModel(sessionID: session.id, sessionRepo: repo,
                                       workoutRepo: InMemoryWorkoutRepository(store: store),
                                       programRepo: InMemoryProgramRepository(store: store),
                                       exerciseRepo: InMemoryExerciseRepository(store: store))
        await detail.load()
        edited.reps = 30
        edited.weight = 123
        try await detail.correctSet(edited)
        XCTAssertEqual(detail.performedSets.first(where: { $0.id == edited.id }), edited)
        let history = try await SessionHistory(sessions: repo).recentSets(exerciseID: edited.exerciseID)
        XCTAssertEqual(history.filter { $0.id == edited.id }, [edited])

        let recorded = Exercise(name: "Corrected movement", muscleGroup: "Back", variations: [])
        let variation = Variation(name: "Neutral grip")
        var selected = recorded
        selected.variations = [variation]
        edited.exerciseID = selected.id
        edited.variationID = variation.id
        store.exercises.append(selected)
        try await detail.correctSet(edited, exercise: selected)
        let next = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                      historyRepo: SessionHistory(sessions: repo),
                                      sessionWriter: MockSessionWriter(), autoProgress: false)
        next.startWorkout(Workout(name: "Next session", order: 0, exercises: [
            WorkoutExercise(exercise: selected, variationID: variation.id, supersetGroup: nil,
                            sets: [SetSpec(reps: 9, rir: 1, type: .working)])
        ]))
        next.beginSets()
        await next.awaitSuggestion()
        XCTAssertEqual(next.seedWeight, 123)
        XCTAssertEqual(next.seedReps, 30)
    }

    func testReconnectAfterInterruptedFinishUsesTheSameSessionAndSetIDs() async throws {
        let firstWriter = MockSessionWriter()
        firstWriter.failAlways = URLError(.notConnectedToInternet)
        let original = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                          historyRepo: MockHistoryRepository(), sessionWriter: firstWriter)
        original.startWorkout(ActiveWorkoutSample.workout)
        original.beginSets()
        original.logSet(reps: 7, weight: 20)
        original.finishEarly()
        await original.finishAndSave()
        let snapshot = original.snapshot
        let writer = MockSessionWriter()
        let restored = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                          historyRepo: MockHistoryRepository(), sessionWriter: writer)
        restored.restore(from: snapshot)
        await restored.finishAndSave()
        XCTAssertEqual(try XCTUnwrap(writer.saved.first?.id), snapshot.sessionID)
        XCTAssertEqual(writer.saved.first?.sets, original.performedSets)
    }

    func testConfirmedPartialsAndCorrectedSetSeed() async throws {
        let model = engine()
        let exercise = Exercise(name: "Row", muscleGroup: "Back", variations: [], notes: "Brace\nPull low\nFinish tall")
        let spec = SetSpec(reps: 10, rir: 2, type: .working, weight: 20)
        model.startWorkout(Workout(name: "Pull", order: 0, exercises: [
            WorkoutExercise(exercise: exercise, supersetGroup: nil, sets: [spec, spec, spec])
        ]))
        model.beginSets()
        XCTAssertEqual(model.currentCues, ["Brace", "Pull low"])
        model.logSet(reps: 9, weight: 20, partials: 3)
        var first = try XCTUnwrap(model.performedSets.first)
        XCTAssertEqual(first.reps, 9)
        XCTAssertEqual(first.partialReps, 3)
        first.weight = 17
        first.reps = 8
        model.correctSet(first, exercise: exercise)
        model.afterRest()
        await model.awaitSuggestion()
        XCTAssertEqual(model.seedWeight, 17)
        XCTAssertEqual(model.performedSets.map(\.id), [first.id])
        model.logSet(reps: 11, weight: 22)
        XCTAssertNil(model.performedSets.last?.partialReps)
    }
}

extension SessionQueueAndCorrectionTests {
    func testBufferedAndServerPayloadPreservePerformanceFields() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let set = SessionSet(exerciseID: UUID(), order: 0, reps: 9, weight: 20, type: .working,
                             templateOrder: 5, partialReps: 2)
        let session = WorkoutSession(workoutID: UUID(), startedAt: .now, endedAt: .now, sets: [set])
        PendingSessionStore(directory: dir).enqueue(session)
        XCTAssertEqual(PendingSessionStore(directory: dir).all().first?.sets, [set])
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let payload = try encoder.encode(SessionSetWriteRow(set: set, sessionID: session.id))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(fields["template_order"] as? Int, 5)
        XCTAssertEqual(fields["partial_reps"] as? Int, 2)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var canonical = set
        canonical.loadConvention = .total
        XCTAssertEqual(fields["load_convention"] as? String, "total")
        XCTAssertEqual(try decoder.decode(SessionSetReadRow.self, from: payload).toModel(), canonical)
    }
}

extension SessionQueueAndCorrectionTests {
    func testCorrectionFollowsChosenMachineUnlessLifterOverridesConvention() {
        let leg = Exercise(name: "Extension", muscleGroup: "Legs", variations: [])
        let station = Machine(exerciseID: leg.id, name: "Unilateral", convention: .perLeg)
        var draft = SessionSet(exerciseID: leg.id, order: 0, reps: 8, weight: 20, type: .working,
                               loadConvention: .perHand)
        draft.reps = 9
        XCTAssertEqual(draft.loadConvention, .perHand)
        draft.selectCorrectionMachine(station)
        XCTAssertEqual(draft.machineID, station.id)
        XCTAssertEqual(draft.loadConvention, .perLeg)
        draft.loadConvention = .total
        draft.selectCorrectionMachine(station)
        XCTAssertEqual(draft.loadConvention, .total)
        draft.loadConvention = .perLeg
        draft.selectCorrectionMachine(nil)
        XCTAssertNil(draft.machineID)
        XCTAssertEqual(draft.loadConvention, .total)
        draft.selectCorrectionMachine(station)
        let other = Exercise(name: "Curl", muscleGroup: "Arms", variations: [])
        draft.selectCorrectionExercise(other)
        XCTAssertEqual(draft.exerciseID, other.id)
        XCTAssertNil(draft.machineID)
        XCTAssertEqual(draft.loadConvention, .total)
    }

    func testFinishedSessionWriterRequestsInsertOnlyForBufferedSetIDs() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReplayRequestProtocol.self]
        let network = URLSession(configuration: config)
        defer { network.invalidateAndCancel() }
        let url = try XCTUnwrap(URL(string: "https://writer-test.invalid"))
        let client = SupabaseClient(supabaseURL: url, supabaseKey: "test", options: SupabaseClientOptions(
            db: .init(encoder: SupabaseDecoding.encoder, decoder: SupabaseDecoding.decoder),
            auth: .init(storage: try ReplayAuthStorage(), storageKey: "replay-session", autoRefreshToken: false),
            global: .init(session: network)))
        let exercise = UUID()
        let sets = (0..<2).map { SessionSet(exerciseID: exercise, order: $0, reps: 8, weight: 20, type: .working) }
        let workout = WorkoutSession(workoutID: UUID(), startedAt: .now, endedAt: .now, sets: sets)
        let submitted = expectation(forNotification: ReplayRequestProtocol.receivedSets, object: nil)
        try await SupabaseSessionWriter(client: client).save(workout)
        await fulfillment(of: [submitted], timeout: 2)
    }
}

private struct ReplayAuthStorage: AuthLocalStorage {
    let data: Data

    init() throws {
        let user = Supabase.User(id: UUID(), appMetadata: [:], userMetadata: [:], aud: "authenticated",
                                 createdAt: .now, updatedAt: .now)
        data = try JSONEncoder().encode(Session(accessToken: "fixture", tokenType: "bearer", expiresIn: 3600,
                                               expiresAt: Date.now.timeIntervalSince1970 + 3600,
                                               refreshToken: "fixture", user: user))
    }

    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { key == "replay-session" ? data : nil }
    func remove(key: String) throws {}
}

/// Intercepts the actual SDK request before transport. A merge-duplicates
/// header would overwrite a corrected child on lost-ack replay.
private final class ReplayRequestProtocol: URLProtocol {
    static let receivedSets = Notification.Name("ReplayRequestProtocol.receivedSets")

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        if url.lastPathComponent == "session_sets" {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertTrue(query.contains(URLQueryItem(name: "on_conflict", value: "id")))
            XCTAssertTrue(request.value(forHTTPHeaderField: "Prefer")?.contains("resolution=ignore-duplicates") == true)
            NotificationCenter.default.post(name: Self.receivedSets, object: nil)
        } else {
            XCTAssertEqual(url.lastPathComponent, "sessions")
        }
        let response = HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
