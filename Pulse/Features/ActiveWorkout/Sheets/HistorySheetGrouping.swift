import Foundation

/// One prior session as the History sheet renders it: its date, the rows that
/// survived the variation-pill filter, and the layout bookkeeping the sheet
/// needs — an alternation slot for the per-session tint and the flat index of
/// its first row, so the `history.set.<n>` identifier contract (relied on by
/// the BAK-312 scroll test) keeps numbering rows continuously across sessions.
struct HistorySheetSection: Equatable, Identifiable {
    let id: WorkoutSession.ID
    let date: Date
    let sets: [SessionSet]
    /// Position among *visible* sections — even/odd drives the alternating
    /// row tint, so colours always alternate on screen even when the pill
    /// filter drops whole sessions in between.
    let slot: Int
    /// Flat index of this section's first row across all visible rows.
    let rowOffset: Int
}

/// Pure section-building for the History sheet (BAK-310): filter each fetched
/// session's sets per the selected variation pill, drop sessions the filter
/// empties, and assign the survivors their alternation slots and row offsets.
/// Pure so the sheet fetches once and re-sections in-memory as pills change,
/// never re-hitting the repository — same contract `historySets` had.
enum HistorySheetGrouping {
    static func sections(_ groups: [HistoricSetGroup],
                         forVariation variationID: Variation.ID?,
                         filtered: Bool) -> [HistorySheetSection] {
        var out: [HistorySheetSection] = []
        var rowOffset = 0
        for group in groups {
            let sets = filtered ? group.sets.filter { $0.variationID == variationID } : group.sets
            guard !sets.isEmpty else { continue }
            out.append(HistorySheetSection(id: group.id, date: group.date, sets: sets,
                                           slot: out.count, rowOffset: rowOffset))
            rowOffset += sets.count
        }
        return out
    }
}
