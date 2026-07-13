import XCTest
@testable import Pulse

/// BAK-239 — the kg↔lb conversion seam. Canonical storage is always kg; these
/// tests pin the conversion constant, the round-trip contract (enter 135 lb →
/// store ~61.23 kg → redisplay "135 lb"), the stepper increments, and the
/// display rounding shared with the watch/widget targets.
final class UnitsTests: XCTestCase {

    // Raw values must match the `user_settings.units` vocabulary
    // (`check (units in ('kg','lb'))` — migration 0019).
    func testRawValuesMatchSchemaVocabulary() {
        XCTAssertEqual(Units.kg.rawValue, "kg")
        XCTAssertEqual(Units.lb.rawValue, "lb")
        XCTAssertEqual(Units.allCases, [.kg, .lb])
    }

    func testDisplayLabels() {
        XCTAssertEqual(Units.kg.displayLabel, "KG · METRIC")
        XCTAssertEqual(Units.lb.displayLabel, "LB · IMPERIAL")
    }

    func testKgConversionIsIdentity() {
        XCTAssertEqual(Units.kg.fromKg(61.5), 61.5)
        XCTAssertEqual(Units.kg.toKg(61.5), 61.5)
    }

    func testPoundConversionUsesExactInternationalDefinition() {
        XCTAssertEqual(Units.lb.toKg(1), 0.45359237, accuracy: 1e-12)
        XCTAssertEqual(Units.lb.fromKg(0.45359237), 1, accuracy: 1e-12)
    }

    func testToKgAndFromKgAreInverse() {
        let kg = Units.lb.toKg(Units.lb.fromKg(87.3))
        XCTAssertEqual(kg, 87.3, accuracy: 1e-9)
    }

    // The ticket's acceptance example: stepper shows 135 lb, stores ~61.23 kg,
    // redisplays 135 lb.
    func testLbEntryRoundTripsThroughCanonicalKg() {
        let storedKg = Units.lb.toKg(135)
        XCTAssertEqual(storedKg, 61.2350, accuracy: 0.0005)
        XCTAssertEqual(Units.lb.numeral(fromKg: storedKg), "135")
        XCTAssertEqual(WeightFormat.weight(storedKg, unit: .lb), "135 lb")
    }

    func testStepIncrementsAre2Point5KgAnd5Lb() {
        XCTAssertEqual(Units.kg.stepKg, 2.5)
        XCTAssertEqual(Units.lb.stepKg, 5 * 0.45359237, accuracy: 1e-12)
    }

    // Nudging a kg-canonical value by the lb step keeps the lb display on
    // whole-pound jumps (the stepper contract in ActiveSetView).
    func testLbStepperNudgesLandOnWholePounds() {
        var kg = Units.lb.toKg(135)
        kg += Units.lb.stepKg
        XCTAssertEqual(WeightFormat.weight(kg, unit: .lb), "140 lb")
        kg -= 2 * Units.lb.stepKg
        XCTAssertEqual(WeightFormat.weight(kg, unit: .lb), "130 lb")
    }

    func testNumeralRoundsToOneDecimalAndTrims() {
        XCTAssertEqual(Units.kg.numeral(fromKg: 60), "60")
        XCTAssertEqual(Units.kg.numeral(fromKg: 62.5), "62.5")
        XCTAssertEqual(Units.lb.numeral(fromKg: 60), "132.3")      // 132.277… lb
        // A weight originally entered in lb still reads sensibly in kg mode.
        XCTAssertEqual(Units.kg.numeral(fromKg: Units.lb.toKg(135)), "61.2")
    }

    func testCodableUsesRawValueStrings() throws {
        let data = try JSONEncoder().encode([Units.kg, Units.lb])
        XCTAssertEqual(String(data: data, encoding: .utf8), #"["kg","lb"]"#)
        XCTAssertEqual(try JSONDecoder().decode([Units].self, from: data), [.kg, .lb])
    }
}
