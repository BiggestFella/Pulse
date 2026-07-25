import XCTest
@testable import Pulse

final class ExerciseRowDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> Exercise {
        try SupabaseDecoding.decoder
            .decode(ExerciseRow.self, from: json.data(using: .utf8)!)
            .toModel()
    }

    func testCuratedRowIsNotCustomAndHasNoNotes() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Bench Press",
         "muscle_group":"Chest","default_variation_id":null,"user_id":null,
         "archived_at":null,"variations":[],"exercise_notes":[]}
        """)
        XCTAssertFalse(ex.isCustom)
        XCTAssertNil(ex.notes)
        XCTAssertNil(ex.archivedAt)
    }

    func testOwnedRowIsCustomAndCarriesArchivedAt() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Belt Squat",
         "muscle_group":"Legs","default_variation_id":null,
         "user_id":"99999999-9999-9999-9999-999999999999",
         "archived_at":"2026-07-26T10:00:00Z","variations":[],"exercise_notes":[]}
        """)
        XCTAssertTrue(ex.isCustom)
        XCTAssertNotNil(ex.archivedAt)
    }

    func testEmbeddedNoteBecomesExerciseNotes() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Bench Press",
         "muscle_group":"Chest","default_variation_id":null,"user_id":null,
         "archived_at":null,"variations":[],
         "exercise_notes":[{"text":"seat pin 4"}]}
        """)
        XCTAssertEqual(ex.notes, "seat pin 4")
    }

    func testVariationOwnershipAndArchiveDecode() throws {
        let ex = try decode("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Shoulder Press",
         "muscle_group":"Shoulders","default_variation_id":null,"user_id":null,
         "archived_at":null,"exercise_notes":[],
         "variations":[
           {"id":"22222222-2222-2222-2222-222222222222","name":"Barbell",
            "equipment":null,"user_id":null,"archived_at":null},
           {"id":"33333333-3333-3333-3333-333333333333","name":"Smith",
            "equipment":"Smith machine",
            "user_id":"99999999-9999-9999-9999-999999999999",
            "archived_at":"2026-07-26T10:00:00Z"}]}
        """)
        XCTAssertFalse(ex.variations[0].isCustom)
        XCTAssertTrue(ex.variations[1].isCustom)
        XCTAssertEqual(ex.variations[1].equipment, "Smith machine")
        XCTAssertNotNil(ex.variations[1].archivedAt)
    }
}
