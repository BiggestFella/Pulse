import XCTest
@testable import Pulse

/// BAK-239 — the 1RM calculator's stepper increments and %-table rounding
/// follow the units preference (2.5 kg metric / 5 lb imperial) while `weight`
/// stays canonical kg.
@MainActor
final class OneRepMaxCalculatorUnitsTests: XCTestCase {

    func testLbStepperStepsFivePoundsInCanonicalKg() {
        let model = OneRepMaxCalculatorModel(weight: Units.lb.toKg(135), reps: 5, unit: .lb)
        model.incrementWeight()
        XCTAssertEqual(model.weight, Units.lb.toKg(140), accuracy: 1e-9)
        model.decrementWeight()
        model.decrementWeight()
        XCTAssertEqual(model.weight, Units.lb.toKg(130), accuracy: 1e-9)
    }

    func testKgStepperKeepsLegacyTwoPointFiveStep() {
        let model = OneRepMaxCalculatorModel(weight: 60, reps: 5)
        model.incrementWeight()
        XCTAssertEqual(model.weight, 62.5, accuracy: 1e-9)
    }

    func testWeightStillFloorsAtZero() {
        let model = OneRepMaxCalculatorModel(weight: 1, reps: 5, unit: .lb)
        model.decrementWeight()
        XCTAssertEqual(model.weight, 0, accuracy: 1e-9)
    }

    func testLbPercentRowsRoundToFivePoundJumps() {
        let model = OneRepMaxCalculatorModel(weight: 100, reps: 5, unit: .lb)
        for row in model.percentRows {
            let pounds = Units.lb.fromKg(row.weight)
            let remainder = pounds.truncatingRemainder(dividingBy: 5)
            XCTAssertLessThan(min(remainder, 5 - remainder), 1e-6,
                              "row \(row.percent)% (\(pounds) lb) is not a 5 lb jump")
        }
    }

    func testKgPercentRowsKeepTwoPointFiveRounding() {
        let model = OneRepMaxCalculatorModel(weight: 100, reps: 5)
        for row in model.percentRows {
            let remainder = row.weight.truncatingRemainder(dividingBy: 2.5)
            XCTAssertLessThan(min(remainder, 2.5 - remainder), 1e-9)
        }
    }
}
