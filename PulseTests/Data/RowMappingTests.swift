import XCTest
@testable import Pulse

/// Pure mapping tests for the Supabase row DTOs. The network repos can't run in
/// CI, but the row → domain-model decoding is pure and is exercised here against
/// representative embedded-select payloads.
final class RowMappingTests: XCTestCase {

    func testExerciseRowMapsWithVariations() throws {
        let json = #"""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Bench Press",
         "muscle_group":"Chest","default_variation_id":"22222222-2222-2222-2222-222222222222",
         "variations":[{"id":"22222222-2222-2222-2222-222222222222","name":"Barbell","equipment":"Barbell"}]}
        """#.data(using: .utf8)!
        let model = try SupabaseDecoding.decoder.decode(ExerciseRow.self, from: json).toModel()
        XCTAssertEqual(model.name, "Bench Press")
        XCTAssertEqual(model.muscleGroup, "Chest")
        XCTAssertEqual(model.variations.first?.name, "Barbell")
        XCTAssertEqual(model.defaultVariationID?.uuidString, "22222222-2222-2222-2222-222222222222")
    }

    func testProgramRowHydratesAndSortsByOrder() throws {
        // workout_exercises and set_specs deliberately out of order to prove sorting.
        let json = #"""
        {"id":"00000000-0000-0000-0000-0000000000a1","name":"PPL","weeks":8,"is_active":true,
         "workouts":[
           {"id":"00000000-0000-0000-0000-0000000000b2","name":"Pull","weekday":2,"order":1,
            "workout_exercises":[]},
           {"id":"00000000-0000-0000-0000-0000000000b1","name":"Push","weekday":1,"order":0,
            "workout_exercises":[
              {"id":"00000000-0000-0000-0000-0000000000c2","exercise_id":"00000000-0000-0000-0000-0000000000e1",
               "variation_id":null,"superset_group":null,"order":1,
               "exercises":{"id":"00000000-0000-0000-0000-0000000000e1","name":"Dip","muscle_group":"Chest",
                            "default_variation_id":null,"variations":[]},
               "set_specs":[]},
              {"id":"00000000-0000-0000-0000-0000000000c1","exercise_id":"00000000-0000-0000-0000-0000000000e2",
               "variation_id":null,"superset_group":"sg","order":0,
               "exercises":{"id":"00000000-0000-0000-0000-0000000000e2","name":"Bench","muscle_group":"Chest",
                            "default_variation_id":null,"variations":[]},
               "set_specs":[
                 {"id":"00000000-0000-0000-0000-0000000000d2","reps":8,"rir":2,"type":"working","order":1},
                 {"id":"00000000-0000-0000-0000-0000000000d1","reps":5,"rir":3,"type":"warmup","order":0}]}]}]}
        """#.data(using: .utf8)!

        let program = try SupabaseDecoding.decoder.decode(ProgramRow.self, from: json).toModel()

        XCTAssertEqual(program.name, "PPL")
        XCTAssertTrue(program.isActive)
        // Workouts sorted by order: Push (0) before Pull (1).
        XCTAssertEqual(program.workouts.map(\.name), ["Push", "Pull"])

        let push = program.workouts[0]
        // Exercises sorted by order: Bench (0) before Dip (1).
        XCTAssertEqual(push.exercises.map(\.exercise.name), ["Bench", "Dip"])
        XCTAssertEqual(push.exercises[0].supersetGroup, "sg")
        // Set specs sorted by order: warmup (0) before working (1).
        XCTAssertEqual(push.exercises[0].sets.map(\.type), [.warmup, .working])
        XCTAssertEqual(push.exercises[0].sets.map(\.reps), [5, 8])
    }

    func testWorkoutExerciseRowDropsWhenParentMissing() throws {
        // No `exercises` embed → unmappable → compactMap drops it.
        let json = #"""
        {"id":"00000000-0000-0000-0000-0000000000b1","name":"Push","weekday":1,"order":0,
         "workout_exercises":[
           {"id":"00000000-0000-0000-0000-0000000000c1","exercise_id":"00000000-0000-0000-0000-0000000000e2",
            "variation_id":null,"superset_group":null,"order":0,"set_specs":[]}]}
        """#.data(using: .utf8)!
        let workout = try SupabaseDecoding.decoder.decode(WorkoutRow.self, from: json).toModel()
        XCTAssertTrue(workout.exercises.isEmpty)
    }

    func testSessionRowMapsAndSortsSets() throws {
        let json = #"""
        {"id":"00000000-0000-0000-0000-00000000f001","workout_id":"00000000-0000-0000-0000-00000000f0aa",
         "started_at":"2026-06-04T08:00:00+00:00","ended_at":"2026-06-04T09:00:00+00:00",
         "session_sets":[
           {"id":"00000000-0000-0000-0000-00000000f102","exercise_id":"00000000-0000-0000-0000-00000000f0e1",
            "variation_id":null,"reps":8,"weight":100,"type":"working","order":1},
           {"id":"00000000-0000-0000-0000-00000000f101","exercise_id":"00000000-0000-0000-0000-00000000f0e1",
            "variation_id":null,"reps":5,"weight":60,"type":"warmup","order":0}]}
        """#.data(using: .utf8)!
        let session = try SupabaseDecoding.decoder.decode(SessionReadRow.self, from: json).toModel()
        XCTAssertNotNil(session.endedAt)
        XCTAssertEqual(session.sets.map(\.order), [0, 1])
        XCTAssertEqual(session.sets.map(\.weight), [60, 100])
    }

    /// BAK-211: `workout_id` is NULL once the source template was deleted
    /// (`on delete set null`), and `workout_name` carries the snapshot taken at
    /// logging time. Both must decode; a pre-0015 row omitting `workout_name`
    /// must decode to nil.
    func testSessionRowToleratesNullWorkoutIdAndMapsWorkoutName() throws {
        let orphaned = #"""
        {"id":"00000000-0000-0000-0000-00000000f001","workout_id":null,"workout_name":"Push Day",
         "started_at":"2026-06-04T08:00:00+00:00","ended_at":"2026-06-04T09:00:00+00:00",
         "session_sets":[]}
        """#.data(using: .utf8)!
        let session = try SupabaseDecoding.decoder.decode(SessionReadRow.self, from: orphaned).toModel()
        XCTAssertNil(session.workoutID)
        XCTAssertEqual(session.workoutName, "Push Day")

        let legacy = #"""
        {"id":"00000000-0000-0000-0000-00000000f002","workout_id":"00000000-0000-0000-0000-00000000f0aa",
         "started_at":"2026-06-04T08:00:00+00:00","ended_at":null,"session_sets":[]}
        """#.data(using: .utf8)!
        let legacySession = try SupabaseDecoding.decoder.decode(SessionReadRow.self, from: legacy).toModel()
        XCTAssertEqual(legacySession.workoutID?.uuidString.lowercased(),
                       "00000000-0000-0000-0000-00000000f0aa")
        XCTAssertNil(legacySession.workoutName)
    }

    /// BAK-235: `set_specs.weight` (planned target, kg) maps when present, and
    /// both a SQL NULL and a pre-0020 payload omitting the key map to nil.
    func testSetSpecRowMapsWeightPresentNullAndAbsent() throws {
        func decode(_ json: String) throws -> SetSpec {
            try SupabaseDecoding.decoder
                .decode(SetSpecRow.self, from: json.data(using: .utf8)!).toModel()
        }
        let present = try decode(#"""
        {"id":"00000000-0000-0000-0000-0000000000d1","reps":8,"rir":2,"type":"working","order":0,"weight":82.5}
        """#)
        XCTAssertEqual(present.weight, 82.5)

        let null = try decode(#"""
        {"id":"00000000-0000-0000-0000-0000000000d2","reps":8,"rir":2,"type":"working","order":1,"weight":null}
        """#)
        XCTAssertNil(null.weight)

        let absent = try decode(#"""
        {"id":"00000000-0000-0000-0000-0000000000d3","reps":8,"rir":2,"type":"working","order":2}
        """#)
        XCTAssertNil(absent.weight)
    }

    /// BAK-235: a nil planned weight must encode as an explicit `"weight": null`
    /// — PostgREST bulk inserts reject mixed key sets, so every row in one
    /// insert has to carry the same keys.
    func testSetSpecWriteRowEncodesExplicitNullWeight() throws {
        let row = SetSpecWriteRow(id: UUID(), workoutExerciseId: UUID(),
                                  reps: 8, rir: 2, type: "working", order: 0, weight: nil)
        let json = try XCTUnwrap(String(data: SupabaseDecoding.encoder.encode(row),
                                        encoding: .utf8))
        XCTAssertTrue(json.contains(#""weight":null"#), "expected explicit null in \(json)")
    }

    func testSessionSetRowMapsRIRWhenPresentAndNilWhenAbsent() throws {
        // First set carries `rir`; second omits the key entirely (a legacy row
        // written before migration 0006) → must decode to nil.
        let json = #"""
        {"id":"00000000-0000-0000-0000-00000000f001","workout_id":"00000000-0000-0000-0000-00000000f0aa",
         "started_at":"2026-06-04T08:00:00+00:00","ended_at":"2026-06-04T09:00:00+00:00",
         "session_sets":[
           {"id":"00000000-0000-0000-0000-00000000f101","exercise_id":"00000000-0000-0000-0000-00000000f0e1",
            "variation_id":null,"reps":8,"weight":100,"type":"working","order":0,"rir":2},
           {"id":"00000000-0000-0000-0000-00000000f102","exercise_id":"00000000-0000-0000-0000-00000000f0e1",
            "variation_id":null,"reps":5,"weight":60,"type":"warmup","order":1}]}
        """#.data(using: .utf8)!
        let session = try SupabaseDecoding.decoder.decode(SessionReadRow.self, from: json).toModel()
        XCTAssertEqual(session.sets.map(\.rir), [2, nil])
    }

    // BAK-311 — same shape as the `rir` case above: a tagged row maps its
    // `machine_id`, and a legacy row that omits the key (pre-0023) decodes to
    // nil rather than throwing.
    func testSessionSetRowMapsMachineIDWhenPresentAndNilWhenAbsent() throws {
        let machineID = "00000000-0000-0000-0000-00000000f0b1"
        let json = #"""
        {"id":"00000000-0000-0000-0000-00000000f001","workout_id":"00000000-0000-0000-0000-00000000f0aa",
         "started_at":"2026-06-04T08:00:00+00:00","ended_at":"2026-06-04T09:00:00+00:00",
         "session_sets":[
           {"id":"00000000-0000-0000-0000-00000000f101","exercise_id":"00000000-0000-0000-0000-00000000f0e1",
            "variation_id":null,"reps":8,"weight":100,"type":"working","order":0,"rir":2,
            "machine_id":"00000000-0000-0000-0000-00000000f0b1"},
           {"id":"00000000-0000-0000-0000-00000000f102","exercise_id":"00000000-0000-0000-0000-00000000f0e1",
            "variation_id":null,"reps":5,"weight":60,"type":"warmup","order":1}]}
        """#.data(using: .utf8)!
        let session = try SupabaseDecoding.decoder.decode(SessionReadRow.self, from: json).toModel()
        XCTAssertEqual(session.sets.map(\.machineID), [UUID(uuidString: machineID), nil])
    }

    /// BAK-311: like `rir`/`weight`, an untagged set's `machine_id` must encode
    /// as an explicit `null` — PostgREST bulk upserts reject mixed key sets.
    func testSessionSetWriteRowEncodesExplicitNullMachineID() throws {
        let set = SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 60, type: .working)
        let row = SessionSetWriteRow(set: set, sessionID: UUID())
        let json = try XCTUnwrap(String(data: SupabaseDecoding.encoder.encode(row),
                                        encoding: .utf8))
        XCTAssertTrue(json.contains(#""machine_id":null"#), "expected explicit null in \(json)")
    }

    /// `defaultVariationId` must encode as an explicit `null` (a cleared default
    /// is a real user edit), while `archivedAt` isn't a field on this row at all
    /// — archiving is owned exclusively by `archiveExercise`, so a save must
    /// never be able to touch (and thus never able to clear) that column.
    func testExerciseWriteRowNullsDefaultVariationAndHasNoArchivedAtField() throws {
        let row = ExerciseWriteRow(id: UUID(), userId: UUID(), name: "Belt Squat",
                                   muscleGroup: "Legs", defaultVariationId: nil)
        let data = try SupabaseDecoding.encoder.encode(row)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(json.keys.contains("default_variation_id"))   // present…
        XCTAssertTrue(json["default_variation_id"] is NSNull)       // …as null → clears
        XCTAssertFalse(json.keys.contains("archived_at"))           // no such field → preserved
        XCTAssertEqual(json["muscle_group"] as? String, "Legs")     // snake_case strategy
    }

    /// Same contract as above for `variations`: `equipment` clears via explicit
    /// null; `archived_at` is not one of this row's fields.
    func testVariationWriteRowNullsEquipmentAndHasNoArchivedAtField() throws {
        let row = VariationWriteRow(id: UUID(), exerciseId: UUID(), userId: UUID(),
                                    name: "Smith", equipment: nil)
        let data = try SupabaseDecoding.encoder.encode(row)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(json.keys.contains("equipment"))
        XCTAssertTrue(json["equipment"] is NSNull)
        XCTAssertFalse(json.keys.contains("archived_at"))
    }
}
