import Foundation
import Observation

/// Read-only 1RM calculator / what-if model. Pure derived state — no
/// persistence, no repositories. The est-1RM reuses the canonical Epley math
/// (`epley1RM`); this type adds NO new formula. `weight` stays canonical kg;
/// `unit` drives display + the stepper/table plate jump (2.5 kg / 5 lb — BAK-239).
@MainActor
@Observable
final class OneRepMaxCalculatorModel {
    /// Weight on the bar, canonical kg. Floored at 0, stepped by `unit.stepKg`
    /// (2.5 kg metric / 5 lb imperial — matches the active flow).
    private(set) var weight: Double
    /// Reps performed. Floored at 1 (est-1RM is the bar weight at 1 rep).
    private(set) var reps: Int
    /// Display unit (BAK-239). Fixed for the sheet's lifetime.
    let unit: Units

    /// Legacy kg step, kept for the kg-fixed test/call sites.
    static let weightStep = 2.5

    /// One row of the %-of-1RM working-weight table.
    struct PercentRow: Identifiable, Equatable {
        var percent: Int        // e.g. 90, 85 …
        var weight: Double      // working weight, canonical kg, rounded to a plate jump
        var id: Int { percent }
    }

    /// Common training intensities surfaced in the table (high → low).
    static let percents: [Int] = [90, 85, 80, 75, 70]

    init(weight: Double = 60, reps: Int = 5, unit: Units = .kg) {
        self.weight = max(0, weight)
        self.reps = max(1, reps)
        self.unit = unit
    }

    /// Estimated one-rep max for the current inputs (Epley, via the shared helper).
    var estimatedOneRepMax: Double { epley1RM(weight: weight, reps: reps) }

    /// The %-of-1RM table for the current estimate, rounded to the nearest
    /// plate jump in the display unit (2.5 kg / 5 lb).
    var percentRows: [PercentRow] {
        let oneRM = estimatedOneRepMax
        return Self.percents.map { p in
            PercentRow(percent: p,
                       weight: Self.workingWeight(forPercent: p, of: oneRM, step: unit.stepKg))
        }
    }

    /// `percent`% of `oneRM`, rounded to the nearest `step` kg (a real plate
    /// jump: 2.5 kg metric, 5 lb ≙ 2.268 kg imperial).
    static func workingWeight(forPercent percent: Int, of oneRM: Double,
                              step: Double = 2.5) -> Double {
        rounded(toNearest: step, oneRM * Double(percent) / 100)
    }

    /// Round `value` to the nearest multiple of `step` (ties round up). `step`
    /// must be > 0; returns `value` unchanged otherwise.
    static func rounded(toNearest step: Double, _ value: Double) -> Double {
        guard step > 0 else { return value }
        return (value / step).rounded() * step
    }

    func incrementWeight() { weight += unit.stepKg }
    func decrementWeight() { weight = max(0, weight - unit.stepKg) }
    func incrementReps() { reps += 1 }
    func decrementReps() { reps = max(1, reps - 1) }
}
