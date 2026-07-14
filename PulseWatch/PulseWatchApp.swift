import SwiftUI

@main
struct PulseWatchApp: App {
    @State private var model = WatchSessionModel(channel: WCSessionWatchSyncChannel(),
                                                 health: WatchHealthKitSessionController())

    var body: some Scene {
        WindowGroup { WatchRootView(model: model) }
    }
}
