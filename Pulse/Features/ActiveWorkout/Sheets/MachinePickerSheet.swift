import SwiftUI
import PhotosUI

struct MachinePickerSheet: View {
    let model: ActiveWorkoutModel
    @Environment(Theme.self) private var theme
    @Environment(\.machinePhotoStore) private var photos
    @State private var editor: Machine?
    @State private var adding = false
    @State private var busy = false
    @State private var photoVersion = 0

    private var slot: Int { model.currentStep.exIdx }
    private var options: [Machine] { model.machineOptions(forExercise: slot) }
    private var allowsMachines: Bool { model.allowsMachineTagging(forExercise: slot) }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            Text(allowsMachines ? "MACHINE" : "LOAD SETUP")
                .pulseStyle(.monoBody).foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("machine.header")
            Text(model.displayName(forExercise: slot)).pulseStyle(.rowTitle)
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing[2]) {
                    if allowsMachines {
                        ForEach(options.sorted { lhs, rhs in
                            let preferred = model.preferredMachine(forExercise: slot)?.id
                            return lhs.id == preferred && rhs.id != preferred
                        }) { machine in row(machine) }
                        Button("No machine") {
                            model.selectMachine(nil, forExercise: slot)
                            model.activeSheet = nil
                        }
                        .buttonStyle(.bordered).accessibilityIdentifier("machine.row.none")
                    }
                    if model.selectedMachineID(forExercise: slot) == nil {
                        Picker("Logging convention", selection: Binding(
                            get: { model.setup(for: slot).convention },
                            set: { model.setConvention($0, forExercise: slot) })) {
                            ForEach(LoadConvention.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("load.conventionPicker")
                    }
                    if allowsMachines, let message = model.machineError {
                        Text(message).pulseStyle(.caption).foregroundStyle(theme.inkSoft)
                        Button("Retry loading machines") { Task { await model.refreshMachines(forExercise: slot) } }
                    }
                }
            }
            if allowsMachines {
                Button {
                    adding = true
                    editor = Machine(exerciseID: model.displayedExercise(forExercise: slot).id, name: "")
                } label: { Label("Add machine", systemImage: "plus") }
                .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
                .accessibilityIdentifier("machine.add")
            }
        }
        .padding(theme.spacing[5]).foregroundStyle(theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading).background(theme.bg)
        .disabled(busy)
        .task { await model.refreshMachines(forExercise: slot) }
        .sheet(item: $editor) { machine in
            MachineSetupEditor(initial: machine, units: model.units, adding: adding) { draft in
                await model.saveSetup(draft, forExercise: slot, select: adding) != nil
            } onFinish: {
                photoVersion += 1
                editor = nil
                if adding { model.activeSheet = nil }
            }
        }
    }

    private func row(_ machine: Machine) -> some View {
        let preferred = model.preferredMachine(forExercise: slot)?.id == machine.id
        return HStack(spacing: theme.spacing[2]) {
            Button {
                model.selectMachine(machine.id, forExercise: slot)
                model.activeSheet = nil
            } label: {
                HStack(spacing: theme.spacing[2]) {
                    if let url = photos.photoURL(for: machine.id), let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: theme.spacing[6] * 2, height: theme.spacing[6] * 2)
                            .clipShape(RoundedRectangle(cornerRadius: theme.radiusChip)).id(photoVersion)
                    }
                    VStack(alignment: .leading) {
                        Text(machine.name).pulseStyle(.rowTitle)
                        Text(preferred ? "Preferred" : "Alternative").pulseStyle(.caption)
                        if !machine.notes.isEmpty { Text(machine.notes).pulseStyle(.rowSub) }
                    }
                    Spacer()
                    if model.selectedMachineID(forExercise: slot) == machine.id {
                        Image(systemName: "checkmark").foregroundStyle(theme.accent)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("machine.row.\(machine.name)")
            Menu {
                if !preferred {
                    Button("Make preferred") {
                        busy = true
                        Task { await model.preferMachine(machine.id, forExercise: slot); busy = false }
                    }
                }
                Button("Edit details") { adding = false; editor = machine }
                Button("Archive", role: .destructive) {
                    busy = true
                    Task {
                        await model.archiveMachine(machine.id, forExercise: slot)
                        if !options.contains(where: { $0.id == machine.id }) { photos.deletePhoto(for: machine.id) }
                        busy = false
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").padding(theme.spacing[2])
            }
            .accessibilityLabel("Options for \(machine.name)")
        }
        .padding(theme.spacing[2])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
    }
}

private struct MachineSetupEditor: View {
    @Environment(Theme.self) private var theme
    @Environment(\.machinePhotoStore) private var photos
    @Environment(\.dismiss) private var dismiss
    let units: Units
    let adding: Bool
    let save: (Machine) async -> Bool
    let onFinish: () -> Void
    @State private var draft: Machine
    @State private var loadList: String
    @State private var photo: PhotosPickerItem?
    @State private var removePhoto = false
    @State private var saving = false
    @State private var error: String?

    init(initial: Machine, units: Units, adding: Bool,
         save: @escaping (Machine) async -> Bool, onFinish: @escaping () -> Void) {
        self.units = units
        self.adding = adding
        self.save = save
        self.onFinish = onFinish
        _draft = State(initialValue: initial)
        _loadList = State(initialValue: initial.stack.map { WeightFormat.numeral($0, unit: units) }.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nickname", text: $draft.name).accessibilityIdentifier("machine.addField")
                TextField("Location or notes", text: $draft.notes, axis: .vertical)
                Picker("Logging convention", selection: $draft.convention) {
                    ForEach(LoadConvention.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Section("Available loads (\(units.suffix))") {
                    TextField("e.g. 11, 19, 31", text: $loadList)
                        .accessibilityIdentifier("machine.stack")
                    Text("Leave blank for freely adjustable weights.").pulseStyle(.caption)
                }
                Section {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(photo == nil ? "Choose on-device photo" : "Photo selected", systemImage: "photo")
                    }
                    if photos.photoURL(for: draft.id) != nil || photo != nil {
                        Button("Remove photo", role: .destructive) { photo = nil; removePhoto = true }
                    }
                }
                if let error { Text(error).pulseStyle(.caption).foregroundStyle(theme.ink) }
            }
            .navigationTitle(adding ? "Add machine" : "Edit machine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await submit() } }
                        .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("machine.addButton")
                }
            }
            .disabled(saving)
        }.interactiveDismissDisabled(saving)
    }

    private func submit() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let fields = loadList.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = fields.isEmpty ? [] : fields.components(separatedBy: ",")
        let numbers = parts.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == parts.count, numbers.allSatisfy({ Machine.validLoad(units.toKg($0)) }) else {
            error = "Enter valid stack weights separated by commas."
            return
        }
        // Keep exact kg when only a name or photo changes in imperial display.
        let original = draft.stack.map { WeightFormat.numeral($0, unit: units) }.joined(separator: ", ")
        if fields != original { draft.loadsKg = Array(Set(numbers.map { units.toKg($0) })).sorted() }
        var data: Data?
        if let photo {
            data = try? await photo.loadTransferable(type: Data.self)
            guard let data, UIImage(data: data) != nil else {
                error = "Couldn’t read that photo. Choose it again."
                return
            }
        }
        guard await save(draft) else {
            error = "Couldn’t save this machine. Check your connection and retry."
            return
        }
        do {
            if let data { try photos.savePhoto(data, for: draft.id) }
            else if removePhoto { photos.deletePhoto(for: draft.id) }
            onFinish()
        } catch {
            self.error = "Machine saved. Couldn’t save its photo on this device."
        }
    }
}

#Preview {
    let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                   historyRepo: MockHistoryRepository(tagged: true),
                                   sessionWriter: MockSessionWriter(), machineRepo: MockMachineRepository())
    model.startWorkout(ActiveWorkoutSample.workout)
    return MachinePickerSheet(model: model).environment(Theme())
}
