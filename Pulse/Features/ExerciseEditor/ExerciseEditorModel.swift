import Foundation
import Observation

/// Create / edit a custom exercise, or attach a variation to any exercise.
///
/// Saving is a sequence, not one write: `0019_value_constraints_and_catalog_integrity.sql`
/// constrains `exercises.(default_variation_id, id)` as an FK against
/// `variations(id, exercise_id)`, so a default variation can only be set once
/// that variation already exists on that exercise. Hence: save the exercise,
/// save each variation, then re-save the exercise carrying the default.
///
/// PostgREST gives the client no transaction, so a mid-sequence failure leaves a
/// valid exercise with fewer variations than intended. The editor reports it and
/// the Save button is the retry — which is why the sequence is idempotent: the
/// exercise id is stable for the editor's lifetime (a retry upserts the same row
/// instead of minting a second exercise) and the first write carries whatever
/// default a previous attempt already persisted instead of clearing it.
@MainActor
@Observable
final class ExerciseEditorModel {
    /// One editable variation row. `id` is minted client-side and becomes the
    /// persisted variation id, so the default can be chosen before the save.
    struct VariationDraft: Identifiable, Equatable {
        var id = UUID()
        var name: String = ""
        var equipment: String? = nil
        /// Non-nil for a variation that already exists server-side.
        var existing: Variation? = nil

        var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    let intent: ExerciseEditorIntent

    var name: String = ""
    var muscleGroup: MuscleGroup = .other
    var notes: String = ""
    var variations: [VariationDraft] = []
    var defaultVariationDraftID: UUID? = nil

    private(set) var saving = false
    private(set) var errorText: String? = nil

    private let repo: any ExerciseRepository
    private let catalog: [Exercise]

    /// The id a `.create` writes to. Stable for this editor's lifetime so a
    /// retry after a partial failure updates the row the failed attempt already
    /// inserted rather than creating a duplicate exercise.
    private let newExerciseID = UUID()

    /// The default variation this editor has actually persisted so far, if any.
    /// Carried into the first write of a retry so that re-saving never clears a
    /// default that is already stored (`default_variation_id` is written as an
    /// explicit `null` when nil, precisely so clearing is possible).
    private var persistedDefaultVariationID: Variation.ID?

    init(intent: ExerciseEditorIntent, repo: any ExerciseRepository, catalog: [Exercise]) {
        self.intent = intent
        self.repo = repo
        self.catalog = catalog

        switch intent {
        case let .create(prefillName, prefillMuscle):
            name = prefillName ?? ""
            muscleGroup = prefillMuscle ?? .other
        case let .edit(exercise):
            name = exercise.name
            muscleGroup = MuscleGroup.from(catalog: exercise.muscleGroup)
            notes = exercise.notes ?? ""
            variations = exercise.variations
                .filter { $0.archivedAt == nil }
                .map { VariationDraft(id: $0.id, name: $0.name, equipment: $0.equipment, existing: $0) }
            defaultVariationDraftID = exercise.defaultVariationID
        case let .addVariation(exercise):
            name = exercise.name
            muscleGroup = MuscleGroup.from(catalog: exercise.muscleGroup)
            notes = exercise.notes ?? ""
            // Only the new variation is editable here; existing ones are shown
            // read-only by the view, not loaded as drafts.
        }
    }

    // MARK: Derived state

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Non-blank variation drafts, in the order the user entered them.
    private var usableDrafts: [VariationDraft] { variations.filter { !$0.isBlank } }

    var canSave: Bool {
        if saving { return false }
        switch intent {
        case .addVariation: return !usableDrafts.isEmpty
        case .create, .edit: return !trimmedName.isEmpty
        }
    }

    /// The name of a same-named catalog exercise, matched case- and
    /// diacritic-insensitively against the trimmed input. Only ever a warning:
    /// two gyms can legitimately have same-named machines.
    var duplicateWarning: String? {
        guard intent.isCreate, !trimmedName.isEmpty else { return nil }
        return catalog.first {
            $0.name.compare(trimmedName,
                            options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }?.name
    }

    var canArchive: Bool {
        if case let .edit(exercise) = intent { return exercise.isCustom }
        return false
    }

    // MARK: Editing

    func addVariationDraft() { variations.append(VariationDraft()) }

    func removeVariationDraft(at index: Int) {
        guard variations.indices.contains(index) else { return }
        let removed = variations.remove(at: index)
        // Never leave the default pointing at a row that no longer exists.
        if defaultVariationDraftID == removed.id { defaultVariationDraftID = nil }
    }

    // MARK: Save

    /// Returns the persisted exercise as the repository now holds it.
    @discardableResult
    func save() async throws -> Exercise {
        saving = true
        errorText = nil
        defer { saving = false }

        do {
            let exerciseID = try await saveExerciseRow()
            for draft in usableDrafts {
                _ = try await repo.saveVariation(variation(from: draft), exerciseID: exerciseID)
            }
            try await saveDefaultVariationIfNeeded(exerciseID: exerciseID)
            try await repo.saveNotes(notes, for: exerciseID)

            guard let reloaded = try await repo.fetchExercise(id: exerciseID) else {
                throw RepositoryError.notFound
            }
            return reloaded
        } catch {
            // The Save button is the retry: input is never discarded on failure.
            errorText = "Couldn't save. Tap Save to try again."
            throw error
        }
    }

    /// `.addVariation` never writes the exercise row — the parent may be curated
    /// and therefore unwritable — so it just returns the existing id.
    private func saveExerciseRow() async throws -> Exercise.ID {
        switch intent {
        case .create:
            let created = try await repo.saveExercise(
                Exercise(id: newExerciseID, name: trimmedName,
                         muscleGroup: muscleGroup.rawValue, variations: [],
                         defaultVariationID: persistedDefaultVariationID, isCustom: true))
            return created.id
        case let .edit(exercise):
            var updated = exercise
            updated.name = trimmedName
            updated.muscleGroup = muscleGroup.rawValue
            // Keep whatever default is already stored (the exercise's own, or a
            // newer one this editor persisted): this write must never clear it.
            if let persisted = persistedDefaultVariationID {
                updated.defaultVariationID = persisted
            }
            return try await repo.saveExercise(updated).id
        case let .addVariation(exercise):
            return exercise.id
        }
    }

    private func variation(from draft: VariationDraft) -> Variation {
        let equipment = draft.equipment?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Variation(
            id: draft.id,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            equipment: (equipment?.isEmpty ?? true) ? nil : equipment,
            isCustom: true,
            archivedAt: draft.existing?.archivedAt)
    }

    /// Second exercise write, carrying the default. Skipped for `.addVariation`
    /// (the user cannot change a curated exercise's default) and when the chosen
    /// default is a draft that got dropped as blank.
    private func saveDefaultVariationIfNeeded(exerciseID: Exercise.ID) async throws {
        guard !intentIsAddVariation else { return }
        guard let chosen = defaultVariationDraftID,
              usableDrafts.contains(where: { $0.id == chosen }),
              var current = try await repo.fetchExercise(id: exerciseID)
        else { return }
        guard current.defaultVariationID != chosen else {
            persistedDefaultVariationID = chosen
            return
        }
        current.defaultVariationID = chosen
        _ = try await repo.saveExercise(current)
        persistedDefaultVariationID = chosen
    }

    private var intentIsAddVariation: Bool {
        if case .addVariation = intent { return true }
        return false
    }

    func archive() async throws {
        guard case let .edit(exercise) = intent else { return }
        saving = true
        errorText = nil
        defer { saving = false }
        do {
            try await repo.archiveExercise(id: exercise.id)
        } catch {
            errorText = "Couldn't archive. Tap Archive to try again."
            throw error
        }
    }
}
