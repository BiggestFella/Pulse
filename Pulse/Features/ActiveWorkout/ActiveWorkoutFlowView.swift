import SwiftUI

struct ActiveWorkoutFlowView: View {
    @Bindable var model: ActiveWorkoutModel
    @Environment(Theme.self) private var theme
    @State private var liveActivity: WorkoutLiveActivityController?
    /// Mirrors the active session to the paired Apple Watch (BAK-37). A
    /// projection like `liveActivity` — synced at the same engine-transition
    /// points and torn down implicitly when the session ends (idle snapshot).
    @State private var watchBridge: WatchSyncBridge?

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()

            Group {
                switch model.phase {
                case .pre:     PreWorkoutView(model: model)
                case .active:  ActiveSetView(model: model)
                case .rest:    RestView(model: model)
                case .summary: SummaryView(model: model)
                }
            }
            .id(model.phase)
            .transition(.phaseMount)
            .accessibilityElement(children: .contain)   // surface phase id; keep child ids queryable
            .accessibilityIdentifier("activeFlow.phase.\(phaseID)")
        }
        .animation(.easeOut(duration: 0.28), value: model.phase)
        .task { await model.loadPRBaselines() }
        .sheet(item: Binding(get: { model.activeSheet }, set: { model.activeSheet = $0 })) { sheet in
            Group {
                switch sheet {
                case .swap:    SwapSheet(model: model)
                case .add:     SwapSheet(model: model, adding: true)
                case .editLog:
                    LoggedSetEditor(sets: { model.performedSets }, knownExercises: { model.receiptExercises },
                                    machineName: model.receiptMachineName, units: model.units, catalog: model.correctionCatalog,
                                    machines: model.correctionMachines, save: model.correctSet)
                case .history: HistorySheet(model: model)
                case .jump:    JumpSheet(model: model)
                case .machine: MachinePickerSheet(model: model)
                }
            }
            // The Swap sheet hosts the full exercise picker (its own grabber +
            // rounded shell), so it takes the large detent with no system
            // indicator and a corner radius matching the picker's clipped shell;
            // History / Jump keep the lighter medium-or-large treatment.
            .presentationDetents(sheet == .swap || sheet == .add || sheet == .editLog ? [.large] : [.medium, .large])
            .presentationDragIndicator(sheet == .swap ? .hidden : .automatic)
            .presentationCornerRadius(sheet == .swap ? theme.radiusSheet : 26)
        }
        // The controller is a projection of engine state. Every field of the
        // pushed ContentState derives from one of the values observed below
        // (phase, stepIdx, restEndsAt, swaps, doneSteps) or the theme palette,
        // so re-pushing on each change covers all engine transitions — logSet,
        // afterRest, skipSet, jump, swap, rest-adjust — plus theme switching.
        .onAppear {
            // Both projections are gated out of the UI-test mock world (BAK-264):
            // the Live Activity controller's sync() calls Activity.request, and
            // the watch bridge activates WCSession + pushes applicationContext on
            // every engine transition — both add nondeterministic cross-process
            // load to the UI suite (the same reason the widget snapshot is gated
            // in AppShell). Production is unaffected. The `liveActivity?`/
            // `watchBridge?` optional-chained sync calls below no-op while nil.
            if liveActivity == nil, !RepositoryContainer.useMock() {
                liveActivity = WorkoutLiveActivityController(model: model)
            }
            if watchBridge == nil, !RepositoryContainer.useMock() {
                watchBridge = WatchSyncBridge(
                    model: model,
                    channel: WCSessionWorkoutSyncChannel(),
                    soundOnRestEnd: { model.soundOnRestEnd })
            }
            liveActivity?.sync()
            watchBridge?.sync()
        }
        .onChange(of: model.phase) { liveActivity?.sync(); watchBridge?.sync() }
        .onChange(of: model.stepIdx) { liveActivity?.sync(); watchBridge?.sync() }
        .onChange(of: model.restEndsAt) { liveActivity?.sync(); watchBridge?.sync() }
        .onChange(of: model.swaps) {
            liveActivity?.sync(); watchBridge?.sync()
            Task { await model.loadPRBaselines() }   // re-baseline the swapped-in exercise (BAK-81)
        }
        .onChange(of: model.doneSteps) { liveActivity?.sync(); watchBridge?.sync() }
        // The suggestion loads async after a step change; once it lands, re-push
        // so the watch/Live Activity targets upgrade from the last-weight
        // fallback to the suggested load (BAK-229).
        .onChange(of: model.currentSuggestion) { liveActivity?.sync(); watchBridge?.sync() }
        .onChange(of: model.targetLoaded) { watchBridge?.sync() }
        .onChange(of: model.watchTargetID) { watchBridge?.sync() }
        .onChange(of: theme.palette) { liveActivity?.sync() }
        // Session ended/abandoned: AppShell removes this takeover view while the
        // controller is still alive; isActive is false by now, so it ends the
        // Activity and pushes the idle snapshot to the watch.
        .onDisappear { liveActivity?.sync(); watchBridge?.sync() }
    }

    private var phaseID: String {
        switch model.phase {
        case .pre: return "pre"; case .active: return "active"
        case .rest: return "rest"; case .summary: return "summary"
        }
    }
}

#Preview {
    let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                               historyRepo: MockHistoryRepository(),
                               sessionWriter: MockSessionWriter())
    m.startWorkout(ActiveWorkoutSample.workout)
    return ActiveWorkoutFlowView(model: m).environment(Theme())
}
