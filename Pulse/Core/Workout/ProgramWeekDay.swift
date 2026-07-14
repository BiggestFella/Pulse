import Foundation

/// Shared "Week N · Day N" arithmetic for program-progress copy (BAK-218).
/// `sessionOrdinal` is the 1-based ordinal of a completed session — or of the
/// upcoming one, for the Today hero card — and weeks advance every `perWeek`
/// sessions. Single source of truth reused by `TodaySnapshotComposer` and
/// `SessionDetailModel`.
enum ProgramWeekDay {
    static func weekAndDay(sessionOrdinal: Int, perWeek: Int) -> (week: Int, day: Int) {
        let day = max(1, sessionOrdinal)
        let per = max(1, perWeek)
        let week = (day + per - 1) / per
        return (week: week, day: day)
    }
}
