import Foundation

/// Single source of truth for weight display. Weights are ALWAYS canonical kg
/// in — the `unit` parameter converts at the display boundary only (BAK-239).
/// The `unit` defaults to `.kg` so kg-fixed callers (previews, mock fixtures)
/// stay unchanged; unit-aware surfaces pass the user's preference through.
enum WeightFormat {
    /// "60 kg" / "62.5 kg" / "135 lb" — one decimal max, trims a trailing ".0".
    static func weight(_ kg: Double, unit: Units = .kg) -> String {
        "\(numeral(kg, unit: unit)) \(unit.suffix)"
    }

    /// Bare converted number with no unit — for hero/Oswald numerals.
    static func numeral(_ kg: Double, unit: Units = .kg) -> String {
        unit.numeral(fromKg: kg)
    }

    /// Footer eyebrow: "60 KG · 10 REPS" / "135 LB · 10 REPS".
    static func eyebrow(weight: Double, reps: Int, unit: Units = .kg) -> String {
        "\(numeral(weight, unit: unit)) \(unit.suffix.uppercased()) · \(reps) REPS"
    }

    /// "100 kg" for positive weight, "bodyweight" for zero/negative.
    static func weightOrBodyweight(_ kg: Double, unit: Units = .kg) -> String {
        kg > 0 ? weight(kg, unit: unit) : "bodyweight"
    }

    /// "60 kg" — kg-fixed convenience for previews/fixtures that deliberately
    /// stay metric. Unit-aware surfaces use `weight(_:unit:)`.
    static func kg(_ weight: Double) -> String { Self.weight(weight, unit: .kg) }

    /// Bare kg numeral — kg-fixed convenience, see `kg(_:)`.
    static func kgNumeral(_ weight: Double) -> String { numeral(weight, unit: .kg) }

    /// Total volume abbreviated to thousands ("3.6k"); whole numbers under 1000
    /// render rounded ("840"); "—" when zero/negative. Delegates the numeric
    /// abbreviation to `VolumeFormatter` (single source of truth, BAK-232),
    /// keeping only the zero-handling contract here. `value` is canonical kg;
    /// `unit` converts before abbreviating (BAK-239).
    static func volume(_ value: Double, unit: Units = .kg) -> String {
        guard value > 0 else { return "—" }
        return VolumeFormatter.abbreviated(value, unit: unit)
    }
}
