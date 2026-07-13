import Foundation
import UserNotifications

/// Schedules the wrist rest cues (T-10s warning + rest end) as local
/// notifications so they fire even when watchOS suspends the app on wrist-down
/// — a suspended `Task.sleep` simply never resumes, which is why the haptics
/// only used to fire when the screen happened to stay awake (BAK-230).
/// Seam-first per repo convention so the model stays testable/inert without
/// touching the real (cross-process) notification center.
protocol RestCueScheduling {
    /// Replace any pending cues with ones for the given rest window; `nil`
    /// clears them (rest skipped / ended / session over). Called on every
    /// inbound snapshot, so the schedule always reflects the phone's truth.
    func schedule(restEndsAt: Date?, now: Date)
}

/// Real scheduler over `UNUserNotificationCenter`. Notification sound delivery
/// is what drives the wrist haptic, including while suspended; the delegate
/// keeps cues sounding when the app happens to be frontmost too.
final class UNRestCueScheduler: NSObject, RestCueScheduling, UNUserNotificationCenterDelegate {
    private static let warnID = "pulse.rest.warn"
    private static let endID = "pulse.rest.end"
    private static let cueIDs = [warnID, endID]

    private let center = UNUserNotificationCenter.current()
    private var authorizationRequested = false

    override init() {
        super.init()
        // Without a delegate watchOS drops notifications for a frontmost app —
        // the cue must sound (and buzz) whether the app is awake or suspended.
        center.delegate = self
    }

    func schedule(restEndsAt: Date?, now: Date) {
        // Every snapshot resets the schedule: an adjusted/skipped rest replaces
        // or clears the old cues instead of stacking stale ones.
        center.removePendingNotificationRequests(withIdentifiers: Self.cueIDs)
        guard let end = restEndsAt else { return }
        requestAuthorizationIfNeeded()
        let toEnd = end.timeIntervalSince(now)
        if toEnd - 10 > 0 {
            add(id: Self.warnID, title: "Get ready",
                body: "Rest ends in 10 seconds.", after: toEnd - 10)
        }
        if toEnd > 0 {
            add(id: Self.endID, title: "Rest over",
                body: "Time for the next set.", after: toEnd)
        }
    }

    private func add(id: String, title: String, body: String, after interval: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default   // the sound is what carries the wrist haptic
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func requestAuthorizationIfNeeded() {
        // Lazy — first real rest, not app launch. If the user declines, cues
        // silently don't fire (the rest ring itself still renders).
        guard !authorizationRequested else { return }
        authorizationRequested = true
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: UNUserNotificationCenterDelegate
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        // Frontmost app: still play the cue (sound → haptic) without a banner
        // covering the rest ring.
        completionHandler([.sound])
    }
}
