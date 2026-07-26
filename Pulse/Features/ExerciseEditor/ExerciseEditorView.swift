import SwiftUI

/// Create / edit a custom exercise, or add a variation to any exercise. Sheet
/// chrome matches `ExercisePickerSheet`; every colour, gap and radius is a Theme
/// token.
///
/// The view never constructs its own intent: `.edit` is only valid for an
/// exercise the user owns (`isCustom`), so the host decides between `.edit` and
/// `.addVariation` and this view just renders what it was handed.
struct ExerciseEditorView: View {
    @State private var model: ExerciseEditorModel
    /// Called with the persisted exercise so the host can select it, push to it,
    /// or reload its catalog.
    let onSaved: (Exercise) -> Void
    let onArchived: () -> Void
    let onCancel: () -> Void

    @State private var didSeed = false
    @Environment(Theme.self) private var theme

    init(model: ExerciseEditorModel,
         onSaved: @escaping (Exercise) -> Void,
         onArchived: @escaping () -> Void,
         onCancel: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.onSaved = onSaved
        self.onArchived = onArchived
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing[4]) {
                    if !isAddVariation {
                        nameField
                        muscleField
                    }
                    variationsSection
                    notesField
                    if model.hasBlankedExistingVariation {
                        Text("Give every variation a name, or remove it with the trash button.")
                            .pulseStyle(.body).foregroundStyle(theme.inkSoft)
                            .accessibilityIdentifier("exercise-editor-blank-variation")
                    }
                    if let errorText = model.errorText {
                        // `.body` — Hanken 400 15pt, the scale's documented style
                        // for "sentences, empty/error copy". NOT `.rowSub`, which
                        // is uppercase mono 10pt.
                        Text(errorText).pulseStyle(.body).foregroundStyle(theme.inkSoft)
                            .accessibilityIdentifier("exercise-editor-error")
                    }
                    if model.canArchive { archiveButton }
                }
                .padding(.horizontal, theme.spacing[5])
                .padding(.bottom, theme.spacing[3])
            }
            .scrollIndicators(.hidden)
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bg)
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: theme.radiusSheet,
                                   topTrailingRadius: theme.radiusSheet)
                .stroke(theme.ink, lineWidth: 2).ignoresSafeArea(edges: .bottom)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: theme.radiusSheet,
                                          topTrailingRadius: theme.radiusSheet))
        .onAppear {
            guard !didSeed else { return }
            didSeed = true
            // `.addVariation` exists to type one variation, so open with a row
            // ready. The model deliberately loads no drafts for this intent (the
            // parent's variations are shown read-only below).
            if isAddVariation, model.variations.isEmpty { model.addVariationDraft() }
        }
        // `.contain` keeps the sheet queryable by its own id while leaving the
        // header, footer buttons and fields individually addressable — without it
        // SwiftUI propagates the container id onto its direct children, so
        // `exercise-editor-save` / `-cancel` both come back as `exercise-editor`
        // (BAK-25, same fix as `exdetail.e1rmTrend`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exercise-editor")
    }

    private var isAddVariation: Bool { model.intent.isAddVariation }

    private var header: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            Capsule().fill(theme.inkFaint).frame(width: 42, height: 4)
                .frame(maxWidth: .infinity).padding(.top, theme.spacing[3])
            StatLabel(model.intent.eyebrow)
                .accessibilityIdentifier("eyebrow-\(model.intent.eyebrow)")
            Text(model.intent.title).pulseStyle(.h1).foregroundStyle(theme.ink)
            // `.addVariation` hides the name field (the parent may be curated and
            // is not the user's to rename), so name the parent here instead.
            if isAddVariation {
                Text(model.name).pulseStyle(.body).foregroundStyle(theme.inkSoft)
            }
        }
        .padding(.horizontal, theme.spacing[5]).padding(.bottom, theme.spacing[3])
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            StatLabel("NAME")
            TextField("Exercise name", text: $model.name)
                .pulseStyle(.rowTitle)
                .foregroundStyle(theme.ink)
                .padding(theme.spacing[3])
                .overlay(RoundedRectangle(cornerRadius: theme.radiusChip)
                    .stroke(theme.inkFaint, lineWidth: 2))
                .accessibilityIdentifier("exercise-editor-name")
            if let dup = model.duplicateWarning {
                Text("\(dup) already exists.")
                    .pulseStyle(.body).foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("exercise-editor-duplicate")
            }
        }
    }

    private var muscleField: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            StatLabel("MUSCLE GROUP")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: theme.spacing[1]) {
                    ForEach(MuscleGroup.allCases) { group in
                        PillChip(label: group.rawValue,
                                 selected: model.muscleGroup == group,
                                 fill: theme.accent, onFill: theme.onAccent) {
                            model.muscleGroup = group
                        }
                        .accessibilityIdentifier("exercise-editor-muscle-\(group.rawValue)")
                    }
                }
            }
        }
    }

    private var variationsSection: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            StatLabel("VARIATIONS")
            if isAddVariation { existingVariationList }
            ForEach(Array(model.variations.enumerated()), id: \.element.id) { index, draft in
                variationRow(index: index, draft: draft)
            }
            Button {
                model.addVariationDraft()
            } label: {
                HStack(spacing: theme.spacing[1]) {
                    Image(systemName: "plus").pulseStyle(.iconSmall)
                    Text("Add variation").pulseStyle(.rowName)
                }
                .foregroundStyle(theme.accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise-editor-add-variation")
        }
    }

    /// `.addVariation` shows the parent's own variations read-only — they may not
    /// be the user's to rename, and loading them as drafts would make the save's
    /// removal diff think the user deleted them all.
    @ViewBuilder private var existingVariationList: some View {
        if case let .addVariation(exercise) = model.intent {
            ForEach(exercise.variations.filter { $0.archivedAt == nil }) { variation in
                HStack(spacing: theme.spacing[2]) {
                    Text(variation.name).pulseStyle(.rowName).foregroundStyle(theme.inkSoft)
                    Spacer()
                    if let equipment = variation.equipment {
                        // Same style as the editable row's equipment field.
                        Text(equipment).pulseStyle(.caption).foregroundStyle(theme.inkFaint)
                    }
                }
                .padding(theme.spacing[3])
                .overlay(RoundedRectangle(cornerRadius: theme.radiusChip)
                    .stroke(theme.inkFaint, lineWidth: 1))
            }
        }
    }

    private func variationRow(index: Int, draft: ExerciseEditorModel.VariationDraft) -> some View {
        HStack(spacing: theme.spacing[2]) {
            VStack(alignment: .leading, spacing: theme.spacing[1]) {
                TextField("Variation", text: nameBinding(index))
                    .pulseStyle(.rowName)
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("exercise-editor-variation-name-\(index)")
                TextField("Equipment (optional)", text: equipmentBinding(index))
                    .pulseStyle(.caption)
                    .foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("exercise-editor-variation-equipment-\(index)")
            }
            // Default marker — hidden for .addVariation, where the parent's
            // default belongs to a row the user may not own.
            if !isAddVariation {
                Button {
                    model.defaultVariationDraftID =
                        model.defaultVariationDraftID == draft.id ? nil : draft.id
                } label: {
                    Image(systemName: model.defaultVariationDraftID == draft.id
                          ? "star.fill" : "star")
                        .pulseStyle(.iconMedium)
                        .foregroundStyle(model.defaultVariationDraftID == draft.id
                                         ? theme.accent : theme.inkFaint)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("exercise-editor-variation-default-\(index)")
            }
            Button {
                model.removeVariationDraft(at: index)
            } label: {
                Image(systemName: "trash")
                    .pulseStyle(.iconMedium)
                    .foregroundStyle(theme.inkSoft)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise-editor-variation-remove-\(index)")
        }
        .padding(theme.spacing[3])
        .overlay(RoundedRectangle(cornerRadius: theme.radiusChip)
            .stroke(theme.inkFaint, lineWidth: 1))
    }

    /// Index-guarded bindings: a row can be trashed while SwiftUI still has the
    /// old body in hand, and an unguarded `$model.variations[index]` traps on the
    /// stale index.
    private func nameBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { model.variations.indices.contains(index) ? model.variations[index].name : "" },
            set: { new in
                guard model.variations.indices.contains(index) else { return }
                model.variations[index].name = new
            })
    }

    private func equipmentBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: {
                guard model.variations.indices.contains(index) else { return "" }
                return model.variations[index].equipment ?? ""
            },
            set: { new in
                guard model.variations.indices.contains(index) else { return }
                model.variations[index].equipment = new.isEmpty ? nil : new
            })
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            StatLabel("NOTES")
            TextField("Setup cues", text: $model.notes, axis: .vertical)
                .lineLimit(3...6)
                .pulseStyle(.body)
                .foregroundStyle(theme.ink)
                .padding(theme.spacing[3])
                .overlay(RoundedRectangle(cornerRadius: theme.radiusChip)
                    .stroke(theme.inkFaint, lineWidth: 2))
                .accessibilityIdentifier("exercise-editor-notes")
        }
    }

    private var archiveButton: some View {
        Button("Archive exercise") {
            Task {
                try? await model.archive()
                if model.errorText == nil { onArchived() }
            }
        }
        .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
        .disabled(model.saving)
        .accessibilityIdentifier("exercise-editor-archive")
    }

    private var footer: some View {
        HStack(spacing: theme.spacing[2]) {
            Button("Cancel", action: onCancel)
                .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
                .accessibilityIdentifier("exercise-editor-cancel")
            Button("Save") {
                Task {
                    if let saved = try? await model.save() { onSaved(saved) }
                }
            }
            .buttonStyle(PressableButtonStyle(variant: .primary, size: .md))
            .disabled(!model.canSave)
            .accessibilityIdentifier("exercise-editor-save")
        }
        .padding(theme.spacing[5])
    }
}

#Preview {
    let store = MockStore()
    return ExerciseEditorView(
        model: ExerciseEditorModel(
            intent: .create(prefillName: "Belt Squat", prefillMuscle: .legs),
            repo: InMemoryExerciseRepository(store: store),
            catalog: store.exercises),
        onSaved: { _ in }, onArchived: {}, onCancel: {})
        .environment(Theme())
}
