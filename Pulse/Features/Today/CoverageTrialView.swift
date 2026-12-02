import SwiftUI

struct CoverageTrialView: View {
    let planned: Workout?
    let workouts: [Workout]
    let onStart: (Workout) -> Void
    @Environment(RepositoryContainer.self) private var repos

    var body: some View {
        CoverageCard(planned: planned, workouts: workouts, onStart: onStart,
                     preferences: repos.coverage, sessions: repos.sessions, catalog: repos.exercises,
                     bufferedSessions: { repos.pendingStore.all() })
    }
}

private struct CoverageCard: View {
    let planned: Workout?
    let workouts: [Workout]
    let onStart: (Workout) -> Void
    @Environment(Theme.self) private var theme
    @State private var model: CoverageTrialModel
    @State private var details = false
    @State private var preview: CoverageOption?
    @State private var reason = ""

    init(planned: Workout?, workouts: [Workout], onStart: @escaping (Workout) -> Void,
         preferences: any CoverageRepository, sessions: any SessionRepository, catalog: any ExerciseRepository,
         bufferedSessions: @escaping () -> [WorkoutSession]) {
        self.planned = planned
        self.workouts = workouts
        self.onStart = onStart
        _model = State(initialValue: CoverageTrialModel(preferences: preferences, sessions: sessions, catalog: catalog,
                                                      bufferedSessions: bufferedSessions))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            Button {
                details = true
            } label: {
                HStack {
                    Text("Muscle sets and suggestions").pulseStyle(.rowTitle)
                    Spacer()
                    Image(systemName: "chevron.right")
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("coverage.open")
            if let planned, let muscle = model.candidate, !model.hasResponseToday(for: planned.id) {
                let count = model.counts[muscle] ?? MuscleCoverage()
                let options = CoverageOption.options(for: muscle, planned: planned, workouts: workouts,
                                                     exercises: model.exercises, settings: model.settings)
                if !options.isEmpty {
                    Text("\(muscle.rawValue) · \(count.sets) of \(CoverageCalculator.target(for: muscle, settings: model.settings)) sets in \(model.settings.lookbackDays) days")
                        .pulseStyle(.bodyEmphasis)
                    Text(count.lastTrained.map { "Last trained \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "No completed sets recorded.")
                        .pulseStyle(.caption).foregroundStyle(theme.inkSoft)
                    TextField("Reason for your choice (optional)", text: $reason).textFieldStyle(.roundedBorder)
                    ForEach(options) { option in
                        Button("Preview · \(option.title)") { preview = option }
                            .accessibilityIdentifier("coverage.option.\(option.kind.rawValue)")
                    }
                    HStack(spacing: theme.spacing[3]) {
                        Button("Ignore today") { record(.ignored, planned: planned) }
                        Button("Dismiss suggestion") { record(.dismissed, planned: planned) }
                    }.pulseStyle(.caption)
                }
            }
            if let error = model.error {
                Text(error).pulseStyle(.caption)
                Button("Retry coverage") { Task { await model.load(details: true) } }
            }
        }
        .disabled(model.working)
        .foregroundStyle(theme.ink)
        .padding(theme.spacing[3])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        .task(id: planned?.id) { await model.load() }
        .sheet(isPresented: $details) {
            CoverageSettingsView(model: model, planned: planned, workouts: workouts)
        }
        .sheet(item: $preview) { option in
            if let planned {
                NavigationStack {
                    Form {
                        Section {
                            LabeledContent("Planned", value: planned.name)
                            Text(option.title).pulseStyle(.bodyEmphasis)
                        }
                        Section(option.workout.name) {
                            ForEach(option.workout.exercises) { slot in
                                LabeledContent(slot.exercise.name, value: "\(slot.sets.count) sets")
                            }
                        }
                        Section {
                            TextField("Reason for your choice (optional)", text: $reason)
                            Button("Accept change for today") {
                                Task {
                                    if await model.respond(.accepted, action: option.title, reason: reason, workout: planned.id) {
                                        reason = ""
                                        preview = nil
                                        onStart(option.workout)
                                    }
                                }
                            }
                            .accessibilityIdentifier("coverage.accept")
                            if let error = model.error { Text(error).pulseStyle(.caption) }
                        }
                    }
                    .navigationTitle("Workout preview")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close preview") { preview = nil }
                                .accessibilityIdentifier("coverage.cancelPreview")
                        }
                    }
                    .disabled(model.working)
                    .interactiveDismissDisabled(model.working)
                }
            }
        }
    }

    private func record(_ decision: CoverageResponse.Decision, planned: Workout) {
        Task {
            if await model.respond(decision, action: "Keep \(planned.name)", reason: reason, workout: planned.id) {
                reason = ""
            }
        }
    }
}

private struct CoverageSettingsView: View {
    let model: CoverageTrialModel
    let planned: Workout?
    let workouts: [Workout]
    private var hasSuggestion: Bool {
        guard let planned, let muscle = model.candidate else { return false }
        return !CoverageOption.options(for: muscle, planned: planned, workouts: workouts,
                                       exercises: model.exercises, settings: model.settings).isEmpty
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(Theme.self) private var theme
    @State private var draft = CoverageSettings()
    @State private var ready = false
    @State private var editingMuscles = false
    @State private var editingExercises = false
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Working sets in the last 7 days") {
                    Text("Each full working, AMRAP or failure set counts once for its primary muscle. Warm-ups, drop sets, secondary muscles and partials add no extra sets.")
                        .pulseStyle(.caption).accessibilityIdentifier("coverage.rules")
                    if model.historyReady {
                        ForEach(TrainingMuscle.allCases.filter { model.weeklyCounts[$0] != nil || model.settings.targets[$0.rawValue] != nil }) { muscle in
                            let entry = model.weeklyCounts[muscle] ?? MuscleCoverage()
                            VStack(alignment: .leading) {
                                let target = model.settings.targets[muscle.rawValue] ?? 0
                                Text("\(muscle.rawValue) · \(entry.sets) sets" + (target > 0 ? " / \(target) target" : ""))
                                Text(entry.lastTrained.map { "Last trained \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "No completed sets recorded")
                                    .pulseStyle(.caption).foregroundStyle(theme.inkSoft)
                            }
                        }
                    }
                }
                Section("Personal targets and attribution") {
                    DisclosureGroup("Weekly set targets", isExpanded: $editingMuscles) {
                        ForEach(TrainingMuscle.allCases) { muscle in
                            let key = muscle.rawValue
                            Stepper("\(key) · \(draft.targets[key] ?? 0)", value: Binding(get: { draft.targets[key] ?? 0 }, set: {
                                draft.targets[key] = $0 == 0 ? nil : $0
                            }), in: 0...100)
                        }
                    }
                    DisclosureGroup("Primary muscle per exercise", isExpanded: $editingExercises) {
                        ForEach(model.exercises.sorted { $0.name < $1.name }) { exercise in
                            Picker(exercise.name, selection: Binding(get: { draft.attributions[exercise.id.uuidString] ?? "" }, set: {
                                draft.attributions[exercise.id.uuidString] = $0.isEmpty ? nil : $0
                            })) {
                                let inferred = TrainingMuscle.primary(for: exercise, settings: CoverageSettings())
                                Text(inferred.map { "Catalog · \($0.rawValue)" } ?? "Unassigned").tag("")
                                ForEach(TrainingMuscle.allCases) { Text($0.rawValue).tag($0.rawValue) }
                            }
                        }
                    }
                }
                Section("Missed-day trial") {
                    Picker("Compare", selection: $draft.mode) {
                        ForEach(CoverageTrialMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Lookback", selection: $draft.lookbackDays) {
                        ForEach([7,14,28], id: \.self) { Text("\($0) days").tag($0) }
                    }
                    if draft.mode != .planned {
                        Stepper("Minimum shortfall · \(draft.minimumShortfall) sets", value: $draft.minimumShortfall, in: 1...30)
                    }
                    if draft.mode == .recency {
                        Stepper("Days since training · \(draft.minimumDays)", value: $draft.minimumDays, in: 1...90)
                    }
                    Text("Targets scale to the selected lookback. The planned workout stays first. Time-based suggestions need a recorded training date.")
                        .pulseStyle(.caption)
                    Button("Save settings") {
                        Task { if await model.save(draft) { dismiss() } }
                    }.disabled(!ready || model.working)
                    if let planned, !hasSuggestion, !model.settings.targets.isEmpty,
                       !model.hasResponseToday(for: planned.id) {
                        TextField("Why keep or change the plan?", text: $reason)
                        Button("Record keeping \(planned.name)") {
                            Task { _ = await model.respond(.accepted, action: "Keep \(planned.name)", reason: reason, workout: planned.id) }
                        }.disabled(model.working)
                        Button("Record wanting a change") {
                            Task { _ = await model.respond(.dismissed, action: "Wanted a change to \(planned.name)", reason: reason, workout: planned.id) }
                        }.disabled(model.working)
                    }
                }
                Section("Trial results") {
                    if model.responses.isEmpty {
                        Text("No responses yet. Compare the three modes in your workouts before choosing a rule.")
                    } else {
                        ForEach(CoverageTrialMode.allCases) { mode in
                            let rows = model.responses.filter { $0.mode == mode }
                            if !rows.isEmpty {
                                Text("\(mode.rawValue) · \(rows.filter { $0.decision == .accepted }.count) accepted, \(rows.filter { $0.decision == .ignored }.count) ignored, \(rows.filter { $0.decision == .dismissed }.count) dismissed")
                            }
                        }
                        ForEach(model.responses.prefix(10)) { response in
                            VStack(alignment: .leading) {
                                Text("\(response.date.formatted(date: .abbreviated, time: .omitted)) · \(response.decision.rawValue.capitalized) · \(response.action)")
                                Text("\(response.mode.rawValue) · \(response.lookbackDays)d window · \(response.sets)/\(response.target) sets · \(response.minimumShortfall) set threshold" + (response.mode == .recency ? " · \(response.minimumDays)d since training" : ""))
                                    .pulseStyle(.caption)
                                if !response.reason.isEmpty { Text(response.reason).pulseStyle(.caption) }
                            }
                        }
                    }
                }
                if let error = model.error {
                    Text(error)
                    Button("Retry") { Task { await load() } }
                }
            }
            .navigationTitle("Muscle sets")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        await model.load(details: true)
        if model.loaded {
            draft = model.settings
            ready = model.historyReady
        }
    }
}

#Preview {
    CoverageTrialView(planned: SampleData.program.workouts.first, workouts: SampleData.program.workouts, onStart: { _ in })
        .environment(Theme()).environment(RepositoryContainer(useMock: true))
}
