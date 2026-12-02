import SwiftUI

enum TodayScheduleSheet: String, Identifiable {
    case cycle, choose
    var id: Self { self }
}

struct RollingCycleEditor: View {
    let model: TodayModel
    @Environment(\.dismiss) private var dismiss
    @Environment(Theme.self) private var theme
    @State private var enabled: Bool
    @State private var ids: [UUID]
    @State private var rest: Set<Int>
    @State private var choosingWorkout = false
    @State private var saving = false
    @State private var error: String?

    init(model: TodayModel) {
        self.model = model
        _enabled = State(initialValue: model.cycle != nil)
        let available = Set(model.availableWorkouts.map(\.id))
        _ids = State(initialValue: model.cycle?.workoutIDs.filter(available.contains) ?? [])
        _rest = State(initialValue: model.cycle?.restWeekdays ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Follow a rolling cycle", isOn: $enabled)
                    .accessibilityIdentifier("cycle.enabled")
                if enabled {
                    Section {
                        ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                            HStack {
                                Text(name(id))
                                Spacer()
                                Button { ids.swapAt(index - 1, index) } label: { Image(systemName: "arrow.up") }
                                    .buttonStyle(.borderless)
                                    .disabled(index == 0)
                                    .accessibilityLabel("Move " + name(id) + " earlier")
                                Button { ids.remove(at: index) } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Remove " + name(id))
                            }
                        }
                        Button("Add workout") { choosingWorkout = true }
                            .accessibilityIdentifier("cycle.add")
                            .disabled(runnableWorkouts.isEmpty)
                    } header: { Text("Workout order") } footer: {
                        Text("Changing the order starts a new cycle with the first workout.")
                    }
                    Section("Preferred rest days") {
                        ForEach(Array(["Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"].enumerated()), id: \.offset) { offset, day in
                            Toggle(day, isOn: Binding(get: { rest.contains(offset + 1) }, set: { selected in
                                if selected { rest.insert(offset + 1) } else { rest.remove(offset + 1) }
                            }))
                        }
                    }
                } else {
                    Text("Today follows your dated and weekday plans.").pulseStyle(.sub)
                }
                if let error { Text(error).foregroundStyle(theme.ink).pulseStyle(.sub) }
            }
            .tint(theme.accent)
            .navigationTitle("Workout cycle")
            .navigationDestination(isPresented: $choosingWorkout) {
                List(runnableWorkouts) { workout in
                    Button(workout.name) {
                        ids.append(workout.id)
                        choosingWorkout = false
                    }
                }
                .navigationTitle("Add workout")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || (enabled && ids.isEmpty))
                }
            }
            .disabled(saving)
        }
    }

    private var runnableWorkouts: [Workout] {
        model.availableWorkouts.filter { $0.exercises.contains { !$0.sets.isEmpty } }
    }

    private func name(_ id: UUID) -> String { model.availableWorkouts.first { $0.id == id }?.name ?? "Workout" }
    private func save() async {
        saving = true
        defer { saving = false }
        do { try await model.saveCycle(ids: enabled ? ids : [], rest: rest); dismiss() }
        catch { self.error = "Couldn’t save your cycle. Try again." }
    }
}

struct TodayChoiceSheet: View {
    let model: TodayModel
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(model.availableWorkouts) { workout in
                NavigationLink(value: workout.id) { Text(workout.name) }
            }
            .navigationTitle("Choose for today")
            .navigationDestination(for: UUID.self) { id in
                if let workout = model.availableWorkouts.first(where: { $0.id == id }) {
                    List {
                        Section("Exercises") {
                            ForEach(workout.exercises) { row in
                                LabeledContent(row.exercise.name, value: "\(row.sets.count) sets")
                            }
                        }
                        Button("Choose for today") {
                            Task {
                                saving = true
                                defer { saving = false }
                                do { try await model.chooseForToday(workout); dismiss() }
                                catch { self.error = "Couldn’t save today’s choice. Try again." }
                            }
                        }
                        .disabled(saving || workout.exercises.allSatisfy { $0.sets.isEmpty })
                        .accessibilityIdentifier("choice.confirm")
                        if let error { Text(error).pulseStyle(.sub) }
                    }
                    .navigationTitle(workout.name)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Close preview") { dismiss() }.accessibilityIdentifier("choice.closePreview")
                        }
                    }
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(theme.accent)
    }
}

#Preview {
    RollingCycleEditor(model: TodayModel.mock()).environment(Theme())
}
