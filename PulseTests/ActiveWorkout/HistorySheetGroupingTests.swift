import XCTest
@testable import Pulse

// BAK-310 — pure section-building for the History sheet: per-variation
// filtering inside each session, emptied sessions dropped, and the survivors
// given contiguous alternation slots + flat row offsets (the `history.set.<n>`
// identifier contract the BAK-312 scroll test addresses rows by).
final class HistorySheetGroupingTests: XCTestCase {

    private let exID = UUID()
    private let varA = UUID()
    private let varB = UUID()

    private func set(_ order: Int, variation: UUID? = nil, weight: Double = 50) -> SessionSet {
        SessionSet(exerciseID: exID, variationID: variation, order: order,
                   reps: 10, weight: weight, type: .working)
    }

    private func day(_ n: Int) -> Date {
        SampleData.calendar.date(from: DateComponents(year: 2026, month: 8, day: n))!
    }

    func testUnfilteredKeepsEverySessionWithContiguousSlotsAndOffsets() {
        let groups = [HistoricSetGroup(id: UUID(), date: day(17), sets: [set(0), set(1)]),
                      HistoricSetGroup(id: UUID(), date: day(15), sets: [set(2)]),
                      HistoricSetGroup(id: UUID(), date: day(12), sets: [set(3), set(4), set(5)])]
        let sections = HistorySheetGrouping.sections(groups, forVariation: nil, filtered: false)
        XCTAssertEqual(sections.map(\.slot), [0, 1, 2])
        XCTAssertEqual(sections.map(\.rowOffset), [0, 2, 3])
        XCTAssertEqual(sections.map(\.date), [day(17), day(15), day(12)])
        XCTAssertEqual(sections.map { $0.sets.count }, [2, 1, 3])
    }

    func testFilteringDropsEmptiedSessionsAndReassignsSlots() {
        // Middle session has no variation-A sets — it must vanish entirely, and
        // the third session must take slot 1 (colours alternate on *visible*
        // sessions) with its row offset following the first's rows.
        let groups = [HistoricSetGroup(id: UUID(), date: day(17),
                                       sets: [set(0, variation: varA), set(1, variation: varB)]),
                      HistoricSetGroup(id: UUID(), date: day(15), sets: [set(2, variation: varB)]),
                      HistoricSetGroup(id: UUID(), date: day(12),
                                       sets: [set(3, variation: varA), set(4, variation: varA)])]
        let sections = HistorySheetGrouping.sections(groups, forVariation: varA, filtered: true)
        XCTAssertEqual(sections.map(\.date), [day(17), day(12)])
        XCTAssertEqual(sections.map(\.slot), [0, 1])
        XCTAssertEqual(sections.map(\.rowOffset), [0, 1])
        XCTAssertEqual(sections.flatMap { $0.sets.map(\.order) }, [0, 3, 4])
    }

    func testNilVariationMatchesUntaggedSetsWhenFiltered() {
        // `nil` selects legacy/bare rows — same contract historySets had.
        let groups = [HistoricSetGroup(id: UUID(), date: day(17),
                                       sets: [set(0), set(1, variation: varA)])]
        let sections = HistorySheetGrouping.sections(groups, forVariation: nil, filtered: true)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].sets.map(\.order), [0])
    }

    func testAllSessionsEmptiedYieldsNoSections() {
        let groups = [HistoricSetGroup(id: UUID(), date: day(17), sets: [set(0, variation: varB)])]
        let sections = HistorySheetGrouping.sections(groups, forVariation: varA, filtered: true)
        XCTAssertTrue(sections.isEmpty)
    }

    func testEmptyInputYieldsNoSections() {
        XCTAssertTrue(HistorySheetGrouping.sections([], forVariation: nil, filtered: false).isEmpty)
    }
}
