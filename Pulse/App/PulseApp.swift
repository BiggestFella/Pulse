import SwiftUI

@main
struct PulseApp: App {
    @State private var theme = Theme()

    // The data-layer composition root. Defaults to the real Supabase backend; the
    // `-uiMock` launch argument forces the in-memory mock (used by tests/previews).
    @State private var container = RepositoryContainer(useMock: RepositoryContainer.useMock())

    /// The in-memory mirror of the user's kg/lb preference (BAK-239). AppShell
    /// seeds it from persisted settings and re-injects it as the read-only
    /// `\.weightUnit` environment value; the You tab writes it.
    @State private var unitsStore = UnitsStore()

    var body: some Scene {
        WindowGroup {
            AppShell(container: container, unitsStore: unitsStore)
                .environment(theme)
                .environment(container)
                .environment(unitsStore)
        }
    }
}
