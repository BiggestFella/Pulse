import SwiftUI

/// A receipt in performed order. Both session screens edit the same set identity.
struct LoggedSetEditor: View {
    let sets: () -> [SessionSet]
    let knownExercises: () -> [Exercise]
    var machineName: (SessionSet) -> String? = { _ in nil }
    let units: Units
    let catalog: () async throws -> [Exercise]
    let machines: (Exercise.ID) async throws -> [Machine]
    let save: (SessionSet, Exercise) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(Theme.self) private var theme
    @State private var editing: SessionSet?

    var body: some View {
        NavigationStack {
            List(sets()) { set in
                let exercise = knownExercises().first { $0.id == set.exerciseID }
                let name = "\(set.order + 1). \(exercise?.name ?? "Exercise")"
                let performance = set.performanceLabel(units: units, exercise: exercise, machineName: machineName(set))
                Button { editing = set } label: {
                    VStack(alignment: .leading, spacing: theme.spacing[0]) {
                        Text(name)
                            .pulseStyle(.rowName).foregroundStyle(theme.ink)
                        Text(performance)
                            .pulseStyle(.caption).foregroundStyle(theme.inkSoft)
                    }
                }
                .accessibilityLabel(name + ", " + performance)
                .accessibilityIdentifier("loggedSet.\(set.order)")
            }
            .navigationTitle("Logged sets")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("loggedSets.done")
                }
            }
            .sheet(item: $editing) { set in
                SetCorrectionForm(set: set, knownExercises: knownExercises(), units: units,
                                  catalog: catalog, machines: machines, save: save)
            }
        }
    }
}

private struct SetCorrectionForm: View {
    let original: SessionSet
    let units: Units
    let catalog: () async throws -> [Exercise]
    let machines: (Exercise.ID) async throws -> [Machine]
    let save: (SessionSet, Exercise) async throws -> Void

    @State private var exercises: [Exercise]
    @State private var options: [Machine] = []
    @State private var draft: SessionSet
    @State private var reps: String
    @State private var weight: String
    @State private var partials: String
    @State private var saving = false
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var reload = 0
    @Environment(\.dismiss) private var dismiss

    init(set: SessionSet, knownExercises: [Exercise], units: Units,
         catalog: @escaping () async throws -> [Exercise],
         machines: @escaping (Exercise.ID) async throws -> [Machine],
         save: @escaping (SessionSet, Exercise) async throws -> Void) {
        original = set
        self.units = units
        self.catalog = catalog
        self.machines = machines
        self.save = save
        _exercises = State(initialValue: knownExercises)
        _draft = State(initialValue: set)
        _reps = State(initialValue: String(set.reps))
        _weight = State(initialValue: units.numeral(fromKg: set.weight))
        _partials = State(initialValue: set.partialReps.map(String.init) ?? "")
    }

    private var exercise: Exercise? { exercises.first { $0.id == draft.exerciseID } }
    private var machineOptions: [Machine] {
        let allowsMachines = exercise?.allowsMachineTagging(for: draft.variationID) != false
        return options.filter { $0.id == draft.machineID || (allowsMachines && $0.archivedAt == nil) }
    }

    private var validated: SessionSet? {
        guard let count = Int(reps), count >= 0, count <= Int32.max,
              let entered = Double(weight.replacingOccurrences(of: ",", with: ".")),
              entered.isFinite, entered >= 0, entered < Double(Int32.max) else { return nil }
        let extra = Int(partials)
        guard partials.isEmpty || (extra.map { $0 >= 0 && $0 <= Int32.max } == true) else { return nil }
        var result = draft
        result.reps = count
        // Keep the canonical kg value when editing a different field in imperial units.
        if weight != units.numeral(fromKg: original.weight) { result.weight = units.toKg(entered) }
        result.partialReps = extra.flatMap { $0 > 0 ? $0 : nil }
        return result
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Exercise", selection: Binding(get: { draft.exerciseID }, set: { id in
                    guard let exercise = exercises.first(where: { $0.id == id }),
                          draft.exerciseID != id else { return }
                    draft.selectCorrectionExercise(exercise)
                    options = []
                })) {
                    ForEach(exercises) { Text($0.name).tag($0.id) }
                }
                Picker("Variation", selection: Binding(get: { draft.variationID }, set: { variation in
                    draft.selectCorrectionVariation(variation, exercise: exercise)
                })) {
                    Text("None").tag(nil as UUID?)
                    ForEach(exercise?.variations.filter { $0.archivedAt == nil || $0.id == draft.variationID } ?? []) {
                        Text($0.name).tag(Optional($0.id))
                    }
                }
                Picker("Machine", selection: Binding(get: { draft.machineID }, set: { id in
                    if let id {
                        if let machine = machineOptions.first(where: { $0.id == id }) { draft.selectCorrectionMachine(machine) }
                    } else {
                        draft.selectCorrectionMachine(nil)
                    }
                })) {
                    Text("None").tag(nil as UUID?)
                    if let id = draft.machineID, !machineOptions.contains(where: { $0.id == id }) {
                        Text("Recorded machine").tag(Optional(id))
                    }
                    ForEach(machineOptions) {
                        Text($0.name).tag(Optional($0.id))
                    }
                }
                Picker("How the load and reps are counted", selection: Binding(get: { draft.loadConvention ?? .total },
                                                                              set: { draft.loadConvention = $0 })) {
                    ForEach(LoadConvention.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                LabeledContent("Full reps") {
                    TextField("Reps", text: $reps).keyboardType(.numberPad).accessibilityIdentifier("correction.reps")
                }
                LabeledContent("Weight (\(units.suffix))") {
                    TextField("Weight", text: $weight).keyboardType(.decimalPad)
                }
                LabeledContent("Lengthened partials") {
                    TextField("None", text: $partials).keyboardType(.numberPad)
                }
                if let loadError {
                    Text(loadError)
                    Button("Retry loading options") { reload += 1 }
                }
                if let saveError { Text(saveError) }
            }
            .multilineTextAlignment(.trailing)
            .navigationTitle("Correct set")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let validated, let exercise, !saving else { return }
                        saving = true
                        Task {
                            do { try await save(validated, exercise); dismiss() }
                            catch { saveError = "Couldn’t save the correction. Try again." }
                            saving = false
                        }
                    }
                    .accessibilityIdentifier("correction.save")
                    .disabled(validated == nil || exercise == nil || saving)
                }
            }
            .interactiveDismissDisabled(saving)
            .task(id: reload) {
                do {
                    let loaded = try await catalog()
                    let ids = Set(loaded.map(\.id))
                    exercises = (loaded + exercises.filter { !ids.contains($0.id) }).sorted { $0.name < $1.name }
                } catch { loadError = "Couldn’t load the exercise catalog." }
            }
            .task(id: "\(draft.exerciseID)-\(reload)") {
                let id = draft.exerciseID
                do {
                    let result = try await machines(id)
                    guard !Task.isCancelled, id == draft.exerciseID else { return }
                    options = result
                } catch { if !Task.isCancelled { loadError = "Couldn’t load machine options." } }
            }
        }
    }
}

extension SessionSet {
    mutating func selectCorrectionExercise(_ exercise: Exercise) {
        guard exercise.id != exerciseID else { return }
        exerciseID = exercise.id
        variationID = exercise.defaultVariationID
        machineID = nil
        loadConvention = .total
    }

    mutating func selectCorrectionMachine(_ machine: Machine?) {
        guard machineID != machine?.id else { return }
        if let machine, machine.exerciseID != exerciseID { return }
        machineID = machine?.id
        loadConvention = machine?.convention ?? .total
    }

    mutating func selectCorrectionVariation(_ variation: Variation.ID?, exercise: Exercise?) {
        guard variationID != variation else { return }
        let allowedBefore = exercise?.allowsMachineTagging(for: variationID) ?? true
        let allowedAfter = exercise?.allowsMachineTagging(for: variation) ?? true
        variationID = variation
        if allowedBefore != allowedAfter || (!allowedAfter && machineID != nil) {
            machineID = nil
            loadConvention = .total
        }
    }

    func performanceLabel(units: Units, exercise: Exercise? = nil, machineName: String? = nil) -> String {
        let full = "\(reps) reps @ \(WeightFormat.weightOrBodyweight(weight, unit: units))"
        let partials = partialReps.map { " + \($0) partials" } ?? ""
        let variation = variationID.flatMap { id in exercise?.variations.first { $0.id == id }?.name }
        let machine = machineID.map { _ in machineName ?? "Tagged machine" }
        let convention = loadConvention.flatMap { $0 == .total ? nil : $0.label }
        let effort = rir.map { "RIR \($0)" }
        return ([full + partials] + [variation, machine, convention, effort].compactMap { $0 }).joined(separator: " · ")
    }
}

#Preview {
    let ex = ActiveWorkoutSample.bench
    return LoggedSetEditor(sets: { [SessionSet(exerciseID: ex.id, order: 0, reps: 8, weight: 30, type: .working)] },
                           knownExercises: { [ex] }, units: .kg, catalog: { [ex] }, machines: { _ in [] },
                           save: { _, _ in }).environment(Theme())
}
