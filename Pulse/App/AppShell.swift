import SwiftUI

struct AppShell: View {
    /// Tabs, with a selection binding so widget deep links can switch to Today.
    private enum Tab: Hashable { case today, library, plan, you }
    @State private var selectedTab: Tab = .today
    @Environment(Theme.self) private var theme
    @Environment(\.scenePhase) private var scenePhase
    /// The active-workout session engine. When `isActive`, the app takes over
    /// full-screen (tab bar hidden) and runs the flow.
    @State private var session: ActiveWorkoutModel
    /// Today is the default/first tab. Its Start → callback launches the active
    /// flow. Launch arguments select a mock variant for UI tests.
    @State private var todayModel: TodayModel
    /// Held for dev-user sign-in (`bootstrap()`); children resolve it from the environment.
    private let container: RepositoryContainer
    /// The app-wide kg/lb preference mirror (BAK-239). Seeded here once the
    /// persisted settings load; the You tab writes it; the models that bake
    /// weight strings (session engine, Today recap) are kept in sync below.
    private let unitsStore: UnitsStore
    /// Mirrors the Today snapshot to the widget App Group (BAK-19).
    private let widgetWriter: WidgetSnapshotWriter
    /// Durable store for the in-progress session (BAK-265). Held here so launch
    /// can load a session left behind by a background termination and the resume
    /// banner can discard it; the same instance is injected into `session`.
    private let activeSessionStore: ActiveSessionPersisting
    /// A session recovered from `activeSessionStore` at launch, offered as a
    /// "Resume workout?" banner until the user resumes or discards it (BAK-265).
    @State private var resumable: ActiveSessionSnapshot?
    init(container: RepositoryContainer, unitsStore: UnitsStore = UnitsStore()) {
        self.unitsStore = unitsStore
        self.container = container
        // Seed autoProgress from the default; the persisted value is applied once
        // settings load asynchronously in `.task` (BAK-44), mirroring defaultRestSeconds.
        // Live path uses the real catalog (swaps) + session log (progression); the
        // `-uiMock` path keeps the deterministic mocks for tests/previews (BAK-42).
        let useMock = RepositoryContainer.useMock()
        let swaps: SwapCatalogProviding = useMock
            ? MockSwapAlternativesRepository()
            : CatalogSwapAlternatives(exercises: container.exercises)
        // `-uiTestLongHistory` swaps in many sessions' worth of sets so the History
        // sheet's scrolling is exercisable from a UI test (BAK-312) — the three-set
        // default can't overflow the sheet.
        let history: HistoryRepository
        if useMock {
            history = CommandLine.arguments.contains("-uiTestLongHistory")
                ? LongHistoryRepository()
                : container.mockWorkoutHistory ?? MockHistoryRepository(tagged: true)
        } else {
            history = SessionHistory(sessions: container.sessions, pending: container.pendingHistory)
        }
        // BAK-265: the live path persists the in-progress session to Application
        // Support so a background termination can be resumed. Gated out of the
        // `-uiMock` UI-test path (like the Live Activity / rest cues) so the suite
        // never resumes a session left behind by a previous run.
        let sessionStore = container.activeSessionStore
        self.activeSessionStore = sessionStore
        let session = ActiveWorkoutModel(
            exerciseRepo: swaps,
            historyRepo: history,
            sessionWriter: container.sessionWriter,
            // Cross-process / audio work stays inert under the mock path
            // (BAK-264): RestCueService drives a real AVAudioSession (ducking
            // other apps, playing cues), and the rest-end scheduler raises the
            // system notification-permission alert on the first rest — both
            // would wedge UI tests (BAK-237).
            restCue: useMock ? NoopRestCueService() : RestCueService(),
            restNotifier: useMock
                ? NoopRestEndNotificationScheduler()
                : UNRestEndNotificationScheduler(),
            store: sessionStore,
            autoProgress: UserSettings.default.autoProgressWeight,
            // Separate from `swaps` on purpose: that seam only reads a catalog,
            // while creating an exercise from the Swap sheet needs the writable
            // repository. The saved exercise is swapped in directly (by value),
            // so it doesn't matter that the mock swap catalog is a different
            // source from `container.exercises`.
            editorRepo: container.exercises,
            // Machine tagging (BAK-311). The mock path uses the flow-local
            // MockMachineRepository (exercise-id-agnostic, stable ids) rather
            // than the container's InMemory one: the mock swap catalog mints
            // fresh exercise ids per launch, so per-id seeding can't reach it.
            machineRepo: container.machines)
        session.positionRepository = container.positions
        _session = State(initialValue: session)

        let writer = WidgetSnapshotWriter()
        self.widgetWriter = writer

        // Today now composes from the shared `RepositoryContainer` (BAK-24). The
        // live path uses the real `now`; the mock/UI-test path pins `now` to a
        // deterministic weekday so the suite isn't at the mercy of the calendar day
        // it runs on: a training day (Mon/Wed/Fri) shows the hero, and
        // `-uiTestRestDay` snaps to a rest weekday so today's card is nil. The
        // `-uiTestError` variant is expressed through the container's forced-error
        // mock store (see `RepositoryContainer`).
        let args = ProcessInfo.processInfo.arguments
        let todayNow: Date?
        if useMock && !args.contains("-uiTestRollingCycle") {
            todayNow = args.contains("-uiTestRestDay")
                ? Self.nearestRestWeekday(from: Date())
                : Self.nearestTrainingWeekday(from: Date())
        } else {
            todayNow = nil
        }
        // Today resolves "today" in the device's timezone on the live path; the
        // mock/UI-test path keeps SampleData's UTC calendar so the pinned `now`
        // lands on the same day keys the in-memory repos use (BAK-68).
        let todayCalendar: Calendar = RepositoryContainer.useMock() ? Self.mockCalendar : .current
        // Widget mirroring is inert under the UI-test mock path: it would spawn the
        // widget extension (WidgetCenter reload) on every launch, adding
        // nondeterministic cross-process load to the UI suite (BAK-19).
        let widgetsEnabled = !RepositoryContainer.useMock()
        _todayModel = State(initialValue: TodayModel(
            programs: container.programs,
            workouts: container.workouts,
            stats: container.stats,
            schedule: container.schedule,
            sessions: container.sessions,
            user: container.user,
            now: todayNow,
            calendar: todayCalendar,
            rollingCycles: container.rollingCycles,
            bufferedSessions: { container.pendingStore.all() },
            onStartVariant: { session.startWorkout($0) },
            // Start → fetches the scheduled workout by id and launches the active flow.
            onStartWorkout: { id in Task { @MainActor in
                if let w = try? await container.workouts.fetchWorkout(id: id) {
                    session.startWorkout(w)
                }
            } },
            onOpenSession: { _ in /* handled by TodayView path push */ },
            // Mirror each fresh Today load into the widget snapshot, in the
            // user's persisted palette (BAK-19).
            onSnapshot: widgetsEnabled ? { snapshot in
                let palette = UserDefaults.standard.string(forKey: Theme.paletteDefaultsKey)
                    .flatMap(Palette.init(rawValue:)) ?? .default
                writer.update(from: snapshot, palette: palette)
            } : { _ in }))
    }

    var body: some View {
        Group {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-LA_DEBUG_REST") {
                LiveActivityDebugScreen(state: LiveActivityDebugScreen.restFixture)
            } else if ProcessInfo.processInfo.arguments.contains("-LA_DEBUG_FAILURE") {
                LiveActivityDebugScreen(state: LiveActivityDebugScreen.failureFixture)
            } else if ProcessInfo.processInfo.arguments.contains("-uiTestGallery") {
                DesignSystemGallery()
            } else {
                shell
            }
            #else
            shell
            #endif
        }
        // Fan the preference out as a read-only environment value (BAK-239).
        // Injected here — a View body, where @Observable reads are tracked — so
        // every display surface below re-renders the moment the unit changes.
        .environment(\.weightUnit, unitsStore.unit)
        // Machine photos (BAK-311) live in a temp dir under `-uiMock` so UI
        // tests never touch (or pollute) the simulator's Application Support.
        .environment(\.machinePhotoStore,
                     RepositoryContainer.useMock()
                        ? InMemoryMachinePhotoStore() as any MachinePhotoStoring
                        : FileMachinePhotoStore())
        .task {
            await container.bootstrap()
            if let cycle = try? await container.rollingCycles.load() {
                session.rotationWorkoutIDs = Set(cycle.workoutIDs)
            }
            await container.flushPending()   // BAK-32: drain any buffered session at launch
            await recoverActiveSession()
            // BAK-63/BAK-44: apply the user's persisted preferences here on appear —
            // settings load async but the session is built synchronously (per-workout
            // rest overrides still come from the workout itself).
            if let settings = try? await container.settings.load() {
                session.defaultRestSeconds = settings.defaultRestSeconds
                session.autoProgress = settings.autoProgressWeight
                // Seed the kg/lb preference (BAK-239) — the store fans it out to
                // every display surface; the two models below bake weight strings
                // themselves, so mirror it onto them directly.
                unitsStore.unit = settings.units
                session.units = settings.units
                todayModel.units = settings.units
            }
        }
        .onChange(of: todayModel.cycle) { _, cycle in
            session.rotationWorkoutIDs = Set(cycle?.workoutIDs ?? [])
        }
        // Keep the active flow and Today recap in sync with the You-tab unit preference.
        .onChange(of: unitsStore.unit) { _, unit in
            session.units = unit
            todayModel.units = unit
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning to the foreground is a good moment to retry a pending sync.
            if phase == .active {
                Task {
                    await container.flushPending()
                    await recoverActiveSession()
                }
            }
        }
        // Starting (or resuming) any workout supersedes the recovered session, so
        // drop the resume prompt once a session is running — otherwise finishing
        // that workout would leave the stale banner pointing at the old snapshot
        // (BAK-265).
        .onChange(of: session.isActive) { _, active in
            if active { resumable = nil }
        }
        // Re-skin the widget when the user switches palette (BAK-19) — inert under
        // the UI-test mock path (see init).
        .onChange(of: theme.palette) { _, new in
            if !RepositoryContainer.useMock() { widgetWriter.repaint(palette: new) }
        }
        // Resolve widget deep links (BAK-19).
        .onOpenURL { url in
            switch WidgetDeepLink(url) {
            case .startToday:
                selectedTab = .today
                Task { @MainActor in
                    if let w = try? await TodayWorkoutResolver.workout(
                        on: Date(),
                        schedule: container.schedule,
                        workouts: container.workouts,
                        calendar: .current, rollingCycles: container.rollingCycles,
                        sessions: container.sessions, bufferedSessions: container.pendingStore.all()) {
                        session.startWorkout(w)
                    }
                }
            case .today:
                selectedTab = .today
            case nil:
                break
            }
        }
    }

    /// Session takeover replaces the whole shell (no tab bar) while active.
    @ViewBuilder private var shell: some View {
        if session.isActive && session.belongsToCurrentAccount {
            ActiveWorkoutFlowView(model: session)
                .accessibilityIdentifier("activeFlow.root")
        } else {
            // A recovered session (BAK-265) rides above the tabs as a resume
            // prompt; resuming flips `session.isActive` and takes over full-screen.
            tabs
                .safeAreaInset(edge: .top) {
                    if let saved = resumable, activeSessionStore.owns(saved) {
                        ResumeWorkoutBanner(
                            workoutName: saved.workout.name,
                            startedAt: saved.startedAt,
                            loggedSetCount: saved.loggedSets.count,
                            onResume: {
                                session.restore(from: saved)
                                resumable = nil
                            },
                            onDiscard: {
                                if activeSessionStore.owns(saved) { activeSessionStore.clear() }
                                resumable = nil
                            })
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.28), value: resumable)
        }
    }

    /// Retry legacy ownership verification on foreground after an offline launch.
    private func recoverActiveSession() async {
        await activeSessionStore.recoverHeldReceipts(expiresBefore: .now.addingTimeInterval(-Self.resumeMaxAge),
            canRestore: { !(session.isActive && session.belongsToCurrentAccount) }) { held in
            let local = container.pendingStore.all() + container.pendingStore.quarantined
            return await held.receiptRecovery(in: container.sessions, buffered: local)
        }
        guard !(session.isActive && session.belongsToCurrentAccount) else { return }
        await activeSessionStore.migrateLegacySnapshot()
        guard !(session.isActive && session.belongsToCurrentAccount) else { return }
        guard let saved = activeSessionStore.load() else { resumable = nil; return }
        if saved.phase == .summary {
            let local = container.pendingStore.all() + container.pendingStore.quarantined
            let receipt = await saved.receiptRecovery(in: container.sessions, buffered: local)
            guard !(session.isActive && session.belongsToCurrentAccount), activeSessionStore.owns(saved),
                  activeSessionStore.load() == saved else { return }
            switch receipt {
            case .accepted:
                activeSessionStore.clear()
                resumable = nil
                return
            case .awaitingVerification:
                resumable = nil
                return
            case .finishMissingSets(let receipt):
                var locked = saved
                locked.sessionID = receipt.id
                locked.finishingSession = receipt
                do {
                    try activeSessionStore.saveFinishing(locked)
                    resumable = locked
                } catch { resumable = nil }
                return
            case .resumable: break
            }
        }
        if saved.finishingSession != nil || Date().timeIntervalSince(saved.startedAt) <= Self.resumeMaxAge {
            resumable = saved
        } else {
            activeSessionStore.clear()
            resumable = nil
        }
    }

    /// A recovered session older than this is treated as abandoned and dropped
    /// rather than offered for resume — a day is well past any real workout while
    /// still covering an overnight background kill.
    private static let resumeMaxAge: TimeInterval = 24 * 60 * 60

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            TodayView(model: todayModel,
                      pendingStore: container.pendingStore,
                      // The banner's manual retry also re-attempts quarantined
                      // (hard-failed) sessions (BAK-214).
                      onFlushPending: { await container.retryPendingSync() })
                .tabItem { Label("Today", systemImage: "bolt.fill") }
                .tag(Tab.today)
            LibraryView(onStartWorkout: { session.startWorkout($0) })
                .tabItem { Label("Library", systemImage: "square.stack.fill") }
                .tag(Tab.library)
            PlanView(onStartWorkout: { Task { @MainActor in
                if let w = try? await TodayWorkoutResolver.workout(
                    on: Date(),
                    schedule: container.schedule,
                    workouts: container.workouts,
                    calendar: .current, rollingCycles: container.rollingCycles,
                    sessions: container.sessions, bufferedSessions: container.pendingStore.all()) {
                    session.startWorkout(w)
                }
            } })
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(Tab.plan)
            YouView()
                .tabItem { Label("You", systemImage: "person.fill") }
                .tag(Tab.you)
        }
    }

    // MARK: - Deterministic `now` for the mock/UI-test path (BAK-24)

    /// The shared Monday-first calendar (the mock world's day boundaries), so the
    /// pinned `now` snaps on the same weekday keys the repositories use.
    private static let mockCalendar = SampleData.calendar

    /// Soonest training weekday (Gregorian Mon/Wed/Fri) on or after `date`, so the
    /// mocked Today shows a startable hero. Searching forward keeps `now` on a day
    /// with no logged session (today/future), so the schedule reads `.workout` —
    /// never `.done`, which the hero now suppresses — and the card actually renders.
    static func nearestTrainingWeekday(from date: Date) -> Date {
        snap(from: date, weekdays: [2, 4, 6], step: 1)
    }

    /// Soonest rest weekday (Gregorian Tue/Thu/Sat/Sun) on or after `date`, so
    /// today's card composes to nil and the rest-day hero renders.
    static func nearestRestWeekday(from date: Date) -> Date {
        snap(from: date, weekdays: [1, 3, 5, 7], step: 1)
    }

    private static func snap(from date: Date, weekdays: Set<Int>, step: Int) -> Date {
        var day = mockCalendar.startOfDay(for: date)
        for _ in 0..<7 {
            if weekdays.contains(mockCalendar.component(.weekday, from: day)) { return day }
            day = mockCalendar.date(byAdding: .day, value: step, to: day)!
        }
        return mockCalendar.startOfDay(for: date)
    }
}

#Preview {
    AppShell(container: RepositoryContainer(useMock: true))
        .environment(Theme())
        .environment(UnitsStore())
}
