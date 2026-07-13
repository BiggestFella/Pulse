import Foundation

/// Records rest-end notification scheduling calls in order for unit tests.
/// Reference type so the model's stored copy and the test's handle observe the
/// same call log (mirrors `MockRestCueService`).
final class MockRestEndNotificationScheduler: RestEndNotificationScheduling {
    enum Call: Equatable {
        case schedule(Date)   // a pending notification was (re)set for this end
        case cancel           // pending notification cleared (`restEndsAt == nil`)
    }
    private(set) var calls: [Call] = []

    var scheduleCount: Int { calls.filter { if case .schedule = $0 { return true }; return false }.count }
    var cancelCount: Int { calls.filter { $0 == .cancel }.count }
    /// The most recently scheduled end, if any schedule call has been made.
    var lastScheduledEnd: Date? {
        for call in calls.reversed() { if case .schedule(let end) = call { return end } }
        return nil
    }

    func schedule(restEndsAt: Date?, now: Date) {
        if let end = restEndsAt { calls.append(.schedule(end)) } else { calls.append(.cancel) }
    }
}
