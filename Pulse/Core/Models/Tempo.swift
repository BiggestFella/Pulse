import Foundation

/// A 4-part lifting tempo, seconds per phase, in the standard coaching order:
/// **eccentric · pauseBottom · concentric · pauseTop** (e.g. "3-1-1-0").
/// A `concentric` of 0 means "explosive / as fast as possible" and renders as `X`.
///
/// Lives on a `WorkoutExercise` — a prescription (per exercise), not per set and not
/// on the catalog `Exercise`. Persisted as the canonical `"E-PB-C-PT"` string in a
/// single nullable `workout_exercises.tempo` column; `nil` == no tempo prescribed.
struct Tempo: Codable, Equatable, Hashable {
    var eccentric: Int
    var pauseBottom: Int
    var concentric: Int
    var pauseTop: Int

    init(eccentric: Int, pauseBottom: Int, concentric: Int, pauseTop: Int) {
        self.eccentric = eccentric
        self.pauseBottom = pauseBottom
        self.concentric = concentric
        self.pauseTop = pauseTop
    }

    /// Parse the canonical `"E-PB-C-PT"` form. `nil` on anything malformed: wrong part
    /// count, non-integer or negative parts. Lenient on surrounding whitespace only.
    init?(canonical: String) {
        let trimmed = canonical.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let ints = parts.map { Int($0) }
        guard ints.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        self.init(eccentric: ints[0]!, pauseBottom: ints[1]!,
                  concentric: ints[2]!, pauseTop: ints[3]!)
    }

    /// Canonical persisted form, e.g. "3-1-1-0".
    var canonical: String { "\(eccentric)-\(pauseBottom)-\(concentric)-\(pauseTop)" }

    /// Human cue; explosive concentric (0) renders as "X", phases joined with "·".
    /// e.g. Tempo(3,1,0,0).display == "3·1·X·0".
    var display: String {
        let c = concentric == 0 ? "X" : String(concentric)
        return "\(eccentric)·\(pauseBottom)·\(c)·\(pauseTop)"
    }

    /// Seconds of tension for one rep (future time-under-tension / volume math).
    var perRepSeconds: Int { eccentric + pauseBottom + concentric + pauseTop }

    /// Common prescriptions surfaced as builder preset chips (spec examples).
    static let presets: [Tempo] = [
        Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0),  // controlled
        Tempo(eccentric: 3, pauseBottom: 0, concentric: 1, pauseTop: 0),  // 3s negative
        Tempo(eccentric: 0, pauseBottom: 3, concentric: 1, pauseTop: 0),  // 3s pause
    ]
}
