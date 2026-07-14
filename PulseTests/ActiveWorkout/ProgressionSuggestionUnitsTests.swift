import XCTest
@testable import Pulse

/// BAK-239 — the progression *math* stays canonical kg (+2.5 kg per hit
/// target); only the rationale string display-converts to the user's unit.
final class ProgressionSuggestionUnitsTests: XCTestCase {

    private func target(reps: Int) -> SetSpec { SetSpec(reps: reps, rir: 2, type: .working) }
    private func set(_ reps: Int, _ weight: Double) -> SessionSet {
        SessionSet(exerciseID: UUID(), order: 0, reps: reps, weight: weight, type: .working)
    }

    func testLbRationaleDisplayConvertsIncrementButMathStaysKg() throws {
        let input = ProgressionInput(target: target(reps: 8),
                                     lastSets: [set(8, 60)],
                                     increment: 2.5, autoProgress: true,
                                     unit: .lb)
        let s = try XCTUnwrap(suggestProgression(input))
        // Suggested weight is still last + 2.5 kg — never a lb-rounded jump.
        XCTAssertEqual(s.weight, 62.5, accuracy: 0.001)
        // 2.5 kg ≙ 5.51 lb → one-decimal display.
        XCTAssertEqual(s.rationale, "Hit all reps last time → +5.5 lb")
    }

    func testDefaultUnitKeepsKgRationale() throws {
        let input = ProgressionInput(target: target(reps: 8),
                                     lastSets: [set(8, 60)],
                                     increment: 2.5, autoProgress: true)
        let s = try XCTUnwrap(suggestProgression(input))
        XCTAssertEqual(s.rationale, "Hit all reps last time → +2.5 kg")
    }

    func testHoldAndRepeatRationalesAreUnitAgnostic() throws {
        let missed = ProgressionInput(target: target(reps: 8),
                                      lastSets: [set(6, 60)],
                                      increment: 2.5, autoProgress: true,
                                      unit: .lb)
        XCTAssertEqual(try XCTUnwrap(suggestProgression(missed)).rationale,
                       "Missed target last time → hold weight")

        let manual = ProgressionInput(target: target(reps: 8),
                                      lastSets: [set(6, 60)],
                                      increment: 2.5, autoProgress: false,
                                      unit: .lb)
        XCTAssertEqual(try XCTUnwrap(suggestProgression(manual)).rationale,
                       "Repeat last session")
    }
}
