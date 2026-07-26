import SwiftUI

/// Identifiable wrapper so `.sheet(item:)` can drive the Set Editor by id.
private struct EditingItem: Identifiable { let id: BuilderExercise.ID }

struct WorkoutBuilderView: View {
    @State private var model: WorkoutBuilderModel
    private let settingsModel: () -> WorkoutSettingsModel
    @State private var showSettings = false
    /// The editor sheet, presented as a *sibling* of the picker sheet — two
    /// `.sheet`s on one view can never be up at once, so the picker is dismissed
    /// first and `pendingEditorIntent` is promoted in its `onDismiss`. Presenting
    /// both in the same tick silently drops the second.
    @State private var editorIntent: ExerciseEditorIntent?
    @State private var pendingEditorIntent: ExerciseEditorIntent?
    /// Captured when the create row is tapped, because dismissing the picker
    /// clears `model.replacingItemID`: a create started from a *replace* picker
    /// still has to replace that row rather than append.
    @State private var editorReplacesItemID: BuilderExercise.ID?
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric private var reorderRowHeight: CGFloat = 48

    init(model: WorkoutBuilderModel, settingsModel: @escaping () -> WorkoutSettingsModel) {
        _model = State(initialValue: model)
        self.settingsModel = settingsModel
    }

    var body: some View {
        BuilderScaffold(
            eyebrow: "EDIT WORKOUT", primaryLabel: "Save workout →",
            saving: model.saveState == .saving,
            onOverflow: { showSettings = true },
            onCancel: { dismiss() },
            onPrimary: { Task { await model.save() } }
        ) {
            switch model.loadState {
            case .loaded: loadedContent
            case .error:
                Text("Couldn't load this workout.")
                    .pulseStyle(.body).foregroundStyle(theme.inkSoft)
                    .frame(maxWidth: .infinity).padding(.top, theme.spacing[5])
                    .accessibilityIdentifier("editor.error")
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity).padding(.top, theme.spacing[5])
                    .accessibilityIdentifier("editor.loading")
            }
        }
        .task { await model.load() }
        .sheet(isPresented: $showSettings, onDismiss: { Task { await model.load() } }) {
            WorkoutSettingsSheet(model: settingsModel(), title: model.name,
                                 onDeleted: { dismiss() })
                .environment(theme).presentationDetents([.large])
        }
        .sheet(item: Binding(get: { model.editingItemID.map { EditingItem(id: $0) } },
                             set: { model.editingItemID = $0?.id })) { box in
            SetEditorSheet(model: model, itemID: box.id)
                .environment(theme)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $model.pickerPresented, onDismiss: {
            model.replacingItemID = nil
            if let pending = pendingEditorIntent {
                pendingEditorIntent = nil
                editorIntent = pending
            }
        }) {
            ExercisePickerSheet(
                catalog: model.catalog, loading: model.catalogLoading, errorText: model.catalogError,
                alreadyAdded: model.replacingItemID == nil ? model.addedExerciseIDs : [],
                initialMuscles: model.targets.map(\.rawValue),
                mode: model.replacingItemID == nil ? .add : .replace,
                onCreate: { prefillName, prefillMuscle in
                    editorReplacesItemID = model.replacingItemID
                    pendingEditorIntent = .create(
                        prefillName: prefillName.isEmpty ? nil : prefillName,
                        prefillMuscle: prefillMuscle.map { MuscleGroup.from(catalog: $0) })
                    model.pickerPresented = false
                },
                onRetry: { Task { await model.loadCatalog() } },
                onCancel: { model.replacingItemID = nil; model.pickerPresented = false },
                onConfirm: { picked in
                    if let id = model.replacingItemID, let first = picked.first {
                        model.replaceExercise(itemID: id, with: first)
                        model.replacingItemID = nil
                    } else {
                        model.addExercises(picked); model.isReordering = false
                    }
                    model.pickerPresented = false
                })
            .environment(theme)
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
            .task { if model.catalog.isEmpty { await model.loadCatalog() } }
        }
        .sheet(item: $editorIntent) { intent in
            ExerciseEditorView(
                model: ExerciseEditorModel(intent: intent,
                                           repo: model.editorRepository,
                                           catalog: model.catalog.flatMap(\.exercises)),
                onSaved: { saved in
                    editorIntent = nil
                    let replacing = editorReplacesItemID
                    editorReplacesItemID = nil
                    // Applied by value, and before any reload: `loadCatalog()`
                    // swallows a failure into `catalogError`, and the picker that
                    // would surface it is already gone — resolving `saved` through
                    // the catalog would turn a transient reload failure into a save
                    // that silently did nothing.
                    if let replacing {
                        model.replaceExercise(itemID: replacing, with: saved,
                                              variationID: saved.defaultVariationID)
                    } else {
                        model.addExercise(saved, variationID: saved.defaultVariationID)
                        model.isReordering = false
                    }
                    // Refresh anyway, so the next picker open lists the new row.
                    Task { await model.loadCatalog() }
                },
                onArchived: { editorIntent = nil; editorReplacesItemID = nil },
                onCancel: { editorIntent = nil; editorReplacesItemID = nil })
            .environment(theme)
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
        .onChange(of: model.saveState) { _, new in if new == .saved { dismiss() } }
    }

    @ViewBuilder private var loadedContent: some View {
        VStack(alignment: .leading, spacing: theme.spacing[4]) {
            TextField("Workout name", text: $model.name)
                .pulseStyle(.h1)
                .foregroundStyle(theme.ink)
                .accessibilityIdentifier("workout-name")

            HStack {
                StatLabel("EXERCISES · \(model.items.count)")
                    .accessibilityIdentifier("eyebrow-EXERCISES · \(model.items.count)")
                Spacer()
                if model.items.count > 1 {
                    Button { model.isReordering.toggle() } label: {
                        Text(model.isReordering ? "DONE" : "REORDER")
                            .pulseStyle(.monoLabelEmphasis)
                            .tracking(1)
                            .foregroundStyle(theme.accent)
                    }
                    .accessibilityIdentifier("reorder-toggle")
                }
                StatLabel("\(model.totalSets) SETS")
                    .accessibilityIdentifier("eyebrow-\(model.totalSets) SETS")
            }

            if model.isReordering { reorderList } else { exerciseList }

            Button { model.replacingItemID = nil; model.pickerPresented = true } label: {
                Text("+ ADD EXERCISE")
                    .pulseStyle(.monoValue)
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity).padding(theme.spacing[4])
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6])))
            }
            .accessibilityIdentifier("add-exercise")

            Text("Tap ⛓ on an exercise to superset it with the one below.")
                .pulseStyle(.footnote).foregroundStyle(theme.inkSoft)

            if case let .error(msg) = model.saveState {
                Text(msg).foregroundStyle(theme.accent2).accessibilityIdentifier("save-error")
            }
        }
        .padding(.vertical, theme.spacing[3])
    }

    // MARK: Exercise list — runs of linked rows render as one superset card.

    /// Flat, drag-to-reorder list shown only in edit mode. Uses a plain List so
    /// `.onMove` works; superset grouping is suspended here and recomputed from
    /// `items` when the user leaves edit mode.
    private var reorderList: some View {
        List {
            ForEach(model.items) { item in
                HStack(spacing: theme.spacing[2]) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(theme.inkFaint)
                    Text(item.exercise.name)
                        .foregroundStyle(theme.ink)
                        .pulseStyle(.rowTitle)
                    Spacer()
                }
                // Pin each row to reorderRowHeight (zero insets) so the List's row
                // height matches the `count * reorderRowHeight` frame below. Without
                // this, taller edit-mode rows overflow the fixed, scroll-disabled
                // frame and the last row gets clipped (BAK-55).
                .frame(maxWidth: .infinity, minHeight: reorderRowHeight,
                       maxHeight: reorderRowHeight, alignment: .leading)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("reorder-row-\(item.exercise.name)")
            }
            .onMove { model.move(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .scrollDisabled(true)
        .frame(height: CGFloat(model.items.count) * reorderRowHeight)
        .environment(\.editMode, .constant(.active))
    }

    private var exerciseList: some View {
        VStack(spacing: theme.spacing[2]) {
            ForEach(supersetRuns, id: \.startIndex) { run in
                if run.isSuperset {
                    supersetCard(run)
                } else {
                    exerciseRow(idx: run.startIndex, item: model.items[run.startIndex])
                }
            }
        }
    }

    /// A maximal run of consecutive rows sharing one non-nil superset group, or a
    /// single ungrouped row.
    private struct Run {
        let startIndex: Int; let count: Int; let group: String?
        var isSuperset: Bool { group != nil && count >= 2 }
    }
    private var supersetRuns: [Run] {
        var runs: [Run] = []
        var i = 0
        let items = model.items
        while i < items.count {
            if let g = items[i].supersetGroup {
                var j = i
                while j < items.count, items[j].supersetGroup == g { j += 1 }
                runs.append(Run(startIndex: i, count: j - i, group: g))
                i = j
            } else {
                runs.append(Run(startIndex: i, count: 1, group: nil))
                i += 1
            }
        }
        return runs
    }

    private func supersetCard(_ run: Run) -> some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            HStack {
                StatLabel("SUPERSET · \(run.count) MOVES", color: theme.accent2)
                Spacer()
                Button { model.toggleLink(at: run.startIndex) } label: {
                    Text("UNLINK")
                        .pulseStyle(.monoLabelEmphasis)
                        .tracking(1)
                        .foregroundStyle(theme.accent2)
                }
                .accessibilityIdentifier("unlink-\(run.startIndex)")
            }
            ForEach(run.startIndex..<(run.startIndex + run.count), id: \.self) { idx in
                exerciseRow(idx: idx, item: model.items[idx])
            }
        }
        .padding(theme.spacing[3])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.accent2, lineWidth: 2))
    }

    @ViewBuilder
    private func exerciseRow(idx: Int, item: BuilderExercise) -> some View {
        let inSuperset = item.supersetGroup != nil
        HStack(spacing: theme.spacing[2]) {
            Image(systemName: "line.3.horizontal").foregroundStyle(theme.inkFaint)
            BuilderBadge(text: badgeText(idx: idx, item: item), tinted: inSuperset)
            Button { model.editingItemID = item.id } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.exercise.name).foregroundStyle(theme.ink).pulseStyle(.rowTitle)
                    Text(item.subLine).foregroundStyle(theme.inkSoft).pulseStyle(.caption)
                    if let tempo = item.tempo {
                        Text("TEMPO \(tempo.display)")
                            .pulseStyle(.monoLabelEmphasis)
                            .tracking(1)
                            .foregroundStyle(theme.accent2)
                            .accessibilityIdentifier("exercise-tempo-\(item.exercise.name)")
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise-row-\(item.exercise.name)")
            Spacer()
            if idx < model.items.count - 1 {
                Button { model.toggleLink(at: idx) } label: { Image(systemName: "link") }
                    .foregroundStyle(inSuperset ? theme.accent2 : theme.inkSoft)
                    .accessibilityIdentifier("link-\(idx)")
            }
            Menu {
                Button { startReplace(item.id) } label: { Label("Replace exercise", systemImage: "arrow.left.arrow.right") }
                // Archived variations are filtered at this layer, not in the
                // query: `item.subLine` still has to render the name of an
                // archived variation this row already prescribes, but the user
                // must not be offered it as a new choice (spec decision 4).
                let selectable = ExercisePickerLogic.selectableVariations(item.exercise)
                if ExercisePickerLogic.offersVariationChoice(item.exercise) {
                    Menu("Change variation") {
                        ForEach(selectable) { v in
                            Button {
                                model.updateVariation(itemID: item.id, variationID: v.id)
                            } label: {
                                if v.id == item.variationID { Label(v.name, systemImage: "checkmark") } else { Text(v.name) }
                            }
                        }
                    }
                }
                Button(role: .destructive) { model.removeItem(id: item.id) } label: { Label("Remove", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(theme.inkSoft)
            }
            .accessibilityIdentifier("row-menu-\(item.exercise.name)")
        }
        .padding(.vertical, theme.spacing[1])
    }

    private func startReplace(_ id: BuilderExercise.ID) {
        model.replacingItemID = id
        model.pickerPresented = true
    }

    /// Index badge (1-based), or A/B/C/D position within its superset group.
    private func badgeText(idx: Int, item: BuilderExercise) -> String {
        guard let g = item.supersetGroup else { return "\(idx + 1)" }
        let members = model.items.filter { $0.supersetGroup == g }
        guard members.count >= 2, let pos = members.firstIndex(where: { $0.id == item.id }) else {
            return "\(idx + 1)"
        }
        return String(UnicodeScalar(65 + pos)!)
    }
}

#Preview {
    let store = MockStore(seeded: true)
    let workouts = InMemoryWorkoutRepository(store: store)
    let id = store.allWorkouts.first?.id ?? UUID()
    return NavigationStack {
        WorkoutBuilderView(
            model: WorkoutBuilderModel(
                workoutID: id,
                catalog: InMemoryExerciseRepository(store: store),
                workouts: workouts),
            settingsModel: { WorkoutSettingsModel(
                workoutID: id, workoutRepo: workouts,
                scheduleRepo: InMemoryScheduleRepository(store: store),
                folderRepo: InMemoryFolderRepository(store: store)) })
    }
    .environment(Theme())
}
