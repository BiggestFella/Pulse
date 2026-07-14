import XCTest
@testable import Pulse

/// BAK-239 — unit-aware output of the two formatting seams (`WeightFormat`,
/// `VolumeFormatter`). Inputs are always canonical kg; only the rendered string
/// converts. The default-unit behavior must stay byte-identical to the old
/// kg-only formatters (covered by the existing tests; spot-checked here).
final class WeightFormatUnitsTests: XCTestCase {

    // MARK: - WeightFormat

    func testDefaultUnitStaysKg() {
        XCTAssertEqual(WeightFormat.weight(62.5), "62.5 kg")
        XCTAssertEqual(WeightFormat.kg(62.5), "62.5 kg")           // legacy alias
        XCTAssertEqual(WeightFormat.kgNumeral(67.5), "67.5")       // legacy alias
    }

    func testWeightInPounds() {
        XCTAssertEqual(WeightFormat.weight(100, unit: .lb), "220.5 lb")   // 220.46…
        XCTAssertEqual(WeightFormat.weight(Units.lb.toKg(225), unit: .lb), "225 lb")
    }

    func testNumeralInPounds() {
        XCTAssertEqual(WeightFormat.numeral(Units.lb.toKg(315), unit: .lb), "315")
    }

    func testEyebrowInPounds() {
        let kg = Units.lb.toKg(135)
        XCTAssertEqual(WeightFormat.eyebrow(weight: kg, reps: 10, unit: .lb),
                       "135 LB · 10 REPS")
    }

    func testEyebrowDefaultStaysKg() {
        XCTAssertEqual(WeightFormat.eyebrow(weight: 60, reps: 10), "60 KG · 10 REPS")
    }

    func testWeightOrBodyweightInPounds() {
        XCTAssertEqual(WeightFormat.weightOrBodyweight(0, unit: .lb), "bodyweight")
        XCTAssertEqual(WeightFormat.weightOrBodyweight(Units.lb.toKg(100), unit: .lb), "100 lb")
    }

    func testVolumeConvertsBeforeAbbreviating() {
        // 1,000 kg ≙ 2,204.6 lb → "2.2k" in lb mode, "1k" in kg mode.
        XCTAssertEqual(WeightFormat.volume(1000, unit: .lb), "2.2k")
        XCTAssertEqual(WeightFormat.volume(1000), "1k")
    }

    func testVolumeZeroIsDashInBothUnits() {
        XCTAssertEqual(WeightFormat.volume(0, unit: .lb), "—")
        XCTAssertEqual(WeightFormat.volume(0), "—")
    }

    // MARK: - VolumeFormatter

    func testCompactConvertsKgAggregateToPounds() {
        // 48,500 kg ≙ 106,923.9 lb → "106.9" + "K".
        let c = VolumeFormatter.compact(48_500, unit: .lb)
        XCTAssertEqual(c.value, "106.9")
        XCTAssertEqual(c.unit, "K")
    }

    func testCompactTiersByConvertedValue() {
        // 460,000 kg ≙ 1,014,127 lb — crosses into the M tier only in lb mode.
        XCTAssertEqual(VolumeFormatter.compact(460_000, unit: .lb).unit, "M")
        XCTAssertEqual(VolumeFormatter.compact(460_000, unit: .kg).unit, "K")
    }

    func testAbbreviatedVariantsInPounds() {
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(48_500, unit: .lb), "106.9K")
        XCTAssertEqual(VolumeFormatter.abbreviated(48_500, unit: .lb), "106.9k")
    }

    func testDefaultUnitKeepsKgBehavior() {
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(12_400), "12.4K")
    }
}
