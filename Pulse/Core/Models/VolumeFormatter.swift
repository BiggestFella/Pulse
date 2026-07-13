import Foundation

/// Compact display of a canonical-kg volume as a numeral + magnitude suffix
/// ("2.1" + "M"). Single source of truth for volume formatting so the units
/// feature stays localized — the former per-screen reimplementations
/// (StatsModel, HistoryFormat) rendered the same number three different ways
/// (BAK-232). The `unit` parameter display-converts the kg aggregate at the
/// end (BAK-239) — volume math upstream stays kg.
enum VolumeFormatter {
    struct Compact: Equatable { let value: String; let unit: String }

    static func compact(_ kg: Double, unit: Units = .kg) -> Compact {
        let converted = unit.fromKg(kg)
        let magnitude = Swift.abs(converted)
        // Tier by the *rounded* display value so e.g. 999,950 renders "1M",
        // never "1000K" (BAK-232).
        if magnitude >= 999_950 { return Compact(value: trim(converted / 1_000_000), unit: "M") }
        if magnitude >= 999.95 { return Compact(value: trim(converted / 1_000), unit: "K") }
        return Compact(value: trim(converted), unit: "")
    }

    /// Uppercase one-token abbreviation: "184K" / "1.2M" / "920" (Stats hero,
    /// muscle rows).
    static func abbreviatedUpper(_ kg: Double, unit: Units = .kg) -> String {
        let c = compact(kg, unit: unit)
        return c.value + c.unit
    }

    /// Lowercase variant for history receipts: "12.4k" / "1.2m" / "800".
    static func abbreviated(_ kg: Double, unit: Units = .kg) -> String {
        let c = compact(kg, unit: unit)
        return c.value + c.unit.lowercased()
    }

    /// One decimal, dropping a trailing ".0".
    private static func trim(_ x: Double) -> String {
        let rounded = (x * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.1f", rounded)
    }
}
