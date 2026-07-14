import XCTest
@testable import Pulse

final class ProgramWeekDayTests: XCTestCase {
    func testWeekAdvancesEveryPerWeekSessions() {
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 1, perWeek: 3).week, 1)
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 3, perWeek: 3).week, 1)
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 4, perWeek: 3).week, 2)
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 6, perWeek: 3).week, 2)
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 7, perWeek: 3).week, 3)
    }

    func testDayIsTheSessionOrdinal() {
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 5, perWeek: 3).day, 5)
        XCTAssertEqual(ProgramWeekDay.weekAndDay(sessionOrdinal: 1, perWeek: 7).day, 1)
    }

    func testGuardsZeroAndNegativeInputs() {
        let r = ProgramWeekDay.weekAndDay(sessionOrdinal: 0, perWeek: 0)
        XCTAssertEqual(r.week, 1)
        XCTAssertEqual(r.day, 1)
    }
}
