import SwiftUI

/// Compact column chart of normalized `0...1` values — the shared bar idiom used by
/// the Health steps/bodyweight charts (and the same look as the Stats volume chart).
/// Bars fill the width evenly; the last bar is highlighted as the latest/current
/// point. All colors and spacing come from `Theme`.
struct MiniBarChart: View {
    @Environment(Theme.self) private var theme
    /// Bar heights as fractions of the chart height, oldest → newest.
    let fractions: [Double]
    /// Chart height (and the height of a full, fraction == 1 bar).
    var height: CGFloat = 72
    /// Optional explicit per-bar emphasis (accent2) — e.g. the PR sessions on
    /// the e1RM trend (BAK-240). When nil (the default), the latest bar is
    /// highlighted as before, so existing call sites are unchanged.
    var emphasizedIndices: Set<Int>? = nil

    var body: some View {
        HStack(alignment: .bottom, spacing: theme.spacing[0]) {
            ForEach(Array(fractions.enumerated()), id: \.offset) { index, fraction in
                let emphasized = emphasizedIndices?.contains(index)
                    ?? (index == fractions.count - 1)
                RoundedRectangle(cornerRadius: 3)
                    .fill(emphasized ? theme.accent2 : theme.accent.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(CGFloat(fraction) * height, 3))
            }
        }
        .frame(height: height)
    }
}
