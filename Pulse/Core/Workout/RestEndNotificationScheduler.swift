import Foundation
import UserNotifications

/// Schedules an iPhone local notification for the rest-timer end so a locked or
/// backgrounded phone still cues the user (BAK-237). The in-app chime
/// (`RestCueService`) only sounds while the app is frontmost and `RestView`'s
/// timeline is ticking — pocketed phone, screen locked, every rest is a missed
/// cue. Mirrors the watch's `RestCueScheduling` seam (BAK-230): protocol + real
/// `UNUserNotificationCenter` impl + inert no-op, so unit tests and the
/// `-uiMock` path never touch the (cross-process) notification center.
protocol RestEndNotificationScheduling {
    /// Replace any pending rest-end notification with one for the given rest
    /// window; `nil` clears it (rest skipped / finished in-app / session over).
    func schedule(restEndsAt: Date?, now: Date)
}

/// Inert default for previews, unit tests, and the `-uiMock` path — a real
/// scheduler there would raise the system authorization alert mid-UI-test and
/// leave stray notifications pending across runs.
struct NoopRestEndNotificationScheduler: RestEndNotificationScheduling {
    func schedule(restEndsAt: Date?, now: Date) {}
}

/// Real scheduler over `UNUserNotificationCenter`. One pending request at a
/// time, keyed by a fixed identifier, so rescheduling always replaces rather
/// than stacks.
final class UNRestEndNotificationScheduler: NSObject, RestEndNotificationScheduling,
                                            UNUserNotificationCenterDelegate {
    private static let endID = "pulse.rest.end"

    private let center = UNUserNotificationCenter.current()
    private var authorizationRequested = false

    override init() {
        super.init()
        // Foreground suppression: `afterRest` cancels the pending request when
        // the in-app timer finishes, but the trigger fires at exactly
        // `restEndsAt` while the tick (0.2s cadence) lands just after it — the
        // notification can beat the cancel. The delegate's `willPresent`
        // returning no options swallows that race, so a frontmost app never
        // shows a banner over the rest ring the chime already announced.
        center.delegate = self
    }

    func schedule(restEndsAt: Date?, now: Date) {
        // Every call resets the schedule: an adjusted/skipped rest replaces or
        // clears the old notification instead of leaving a stale one to fire.
        center.removePendingNotificationRequests(withIdentifiers: [Self.endID])
        guard let end = restEndsAt else { return }
        let interval = end.timeIntervalSince(now)
        guard interval > 0 else { return }
        requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Time for the next set."
        // Reuse the bundled end chime (bundle-root .caf, well under the 30s
        // notification-sound limit) so a locked-phone cue sounds exactly like
        // the in-app one. If iOS can't resolve it, it falls back to default.
        content.sound = UNNotificationSound(named: UNNotificationSoundName("rest-end.caf"))
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.endID, content: content, trigger: trigger))
    }

    private func requestAuthorizationIfNeeded() {
        // Lazy — first real rest, not app launch (mirrors the watch scheduler).
        // If the user declines, notifications silently don't fire; the in-app
        // chime and rest ring are unaffected.
        guard !authorizationRequested else { return }
        authorizationRequested = true
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: UNUserNotificationCenterDelegate
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        // Frontmost app: suppress banner and sound — RestView is ticking and
        // `RestCueService` already plays the chime; presenting here would
        // double-cue every foreground rest end.
        completionHandler([])
    }
}
