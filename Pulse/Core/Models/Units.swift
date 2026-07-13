import Foundation

/// Weight unit system (BAK-239). Canonical storage is ALWAYS kg — `lb` is a
/// display/input concern only: every weight renders through a converting
/// formatter (`WeightFormat` / `VolumeFormatter`) and every lb entry converts
/// to kg at the input boundary. Compiled into the watch + widget targets too
/// (see project.yml), so the one conversion constant below is the single
/// source of truth across all three processes.
enum Units: String, Codable, CaseIterable {
    case kg
    case lb

    /// The one kg↔lb conversion constant (exact, by international definition).
    /// Never duplicate this — all conversions go through `fromKg`/`toKg`.
    static let kilogramsPerPound = 0.45359237

    var displayLabel: String {
        switch self {
        case .kg: return "KG · METRIC"
        case .lb: return "LB · IMPERIAL"
        }
    }

    /// Lowercase unit suffix for labels ("60 kg" / "135 lb"). Uppercase at the
    /// call site for eyebrow/mono contexts.
    var suffix: String { rawValue }

    /// Stepper increment expressed in canonical kg: a 2.5 kg plate jump in
    /// metric, a 5 lb jump in imperial. Steppers mutate the kg value by this,
    /// so lb-mode nudges land on whole-pound display values.
    var stepKg: Double {
        switch self {
        case .kg: return 2.5
        case .lb: return 5 * Self.kilogramsPerPound
        }
    }

    /// Canonical kg → display-unit value (display boundary).
    func fromKg(_ kg: Double) -> Double {
        self == .kg ? kg : kg / Self.kilogramsPerPound
    }

    /// Display-unit value → canonical kg (input boundary: steppers, manual entry).
    func toKg(_ value: Double) -> Double {
        self == .kg ? value : value * Self.kilogramsPerPound
    }

    /// Bare display numeral for a canonical-kg weight: converted to this unit,
    /// rounded to one decimal, trailing ".0" trimmed ("135", "62.5"). Lives here
    /// (not `WeightFormat`) so the watch/widget targets share the exact same
    /// rounding without compiling the full formatter stack.
    func numeral(fromKg kg: Double) -> String {
        let value = (fromKg(kg) * 10).rounded() / 10
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%.1f", value)
    }
}
