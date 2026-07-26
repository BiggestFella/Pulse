import Foundation
import Observation

/// Create / edit a custom exercise, or attach a variation to any exercise.
///
/// Saving is a sequence, not one write: `0019_value_constraints_and_catalog_integrity.sql`
/// constrains `exercises.(default_variation_id, id)` as an FK against
/// `variations(id, exercise_id)`, so a default variation can only be set once
/// that variation already exists on that exercise. So the order is fixed:
///
/// 1. the exercise row,
/// 2. one `saveVariation` per usable draft,
/// 3. the exercise row again, this time carrying the default,
/// 4. the note, and
/// 5. one `archiveVariation` per variation the user trashed.
///
/// Archiving stamps `archived_at` rather than deleting, so step 5 can never
/// violate that FK — but a default pointing at an archived variation resolves to
/// nothing in every pick list, so the default write still has to land first.
///
/// PostgREST gives the client no transaction, so a mid-sequence failure leaves a
/// valid exercise with fewer variations than intended. The editor reports it and
/// the Save button is the retry — which is why every step is idempotent: each
/// write re-sends the *intended* state rather than the state the editor loaded,
/// and re-archiving an already archived variation is a no-op.
///
/// Idempotence rests on knowing which row a retry should update, and **the
/// server owns that id**: `0022_custom_exercises.sql` mints `id` in a
/// BEFORE INSERT trigger for every user-owned catalog row, so the id this editor
/// sends is only a suggestion (curated ids are publicly derivable, so a client
/// that could choose its own id could squat a future catalog row). A retry can
/// therefore only converge if the editor **adopts** what each write returned —
/// see `persistedExerciseID` and `adopt(_:for:)`. Without that, the second
/// attempt would insert a second row and orphan the first.
@MainActor
@Observable
final class ExerciseEditorModel {
    /// One editable variation row. `id` starts client-side (the default can be
    /// chosen before anything is saved) and is **replaced** by the persisted id
    /// the first time this draft is written — the server mints it (0022).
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

    /// The id a `.create`'s *first* attempt suggests. 0022's trigger discards it
    /// and mints its own, so it only matters as a well-formed placeholder.
    private let provisionalExerciseID = UUID()

    /// The id the server actually gave this editor's `.create`, adopted from the
    /// first successful write. Every later step and every retry addresses this
    /// id, so a retry updates the row the failed attempt inserted rather than
    /// inserting a second one.
    private var persistedExerciseID: Exercise.ID?

    /// Variation ids this editor has actually persisted, in write order. Feeds
    /// the removal diff alongside `loadedVariationIDs`: after a part-failed save
    /// the user may trash a variation an earlier attempt already wrote, and
    /// `loadedVariationIDs` cannot know about it (it is empty for `.create`).
    /// Without this the save reports success and leaves the row live everywhere.
    private var persistedVariationIDs: [Variation.ID] = []

    /// What this editor has persisted for `default_variation_id` so far. A plain
    /// `Variation.ID?` can't say this: `nil` would conflate "nothing written yet"
    /// with "the user cleared it", and since the write row encodes the column as
    /// an explicit `null` (precisely so clearing is possible), that ambiguity is
    /// the difference between a retry restoring the loaded default and a retry
    /// wiping it.
    private enum DefaultState: Equatable {
        /// Nothing written by this editor yet — the stored value still stands.
        case unknown
        case set(Variation.ID)
        case cleared
    }
    private var persistedDefault: DefaultState = .unknown

    /// The (non-archived) variations `.edit` loaded, in display order. Anything
    /// here that the user has since trashed is archived by the save's last step.
    /// Empty for `.create` (nothing persisted yet) and for `.addVariation`, which
    /// never loads existing variations as drafts. An array rather than a `Set` so
    /// the archive step's order is deterministic.
    private let loadedVariationIDs: [Variation.ID]

    /// The note as loaded. A save that didn't touch it must not write it: the
    /// workout/program/folder graphs don't embed `exercise_notes`, so an exercise
    /// arriving from one of those carries `notes == nil` even when the user has a
    /// note — and writing that back would delete it.
    private let initialNotes: String

    init(intent: ExerciseEditorIntent, repo: any ExerciseRepository, catalog: [Exercise]) {
        self.intent = intent
        self.repo = repo
        self.catalog = catalog
        switch intent {
        case .create, .addVariation:
            loadedVariationIDs = []
        case let .edit(exercise):
            loadedVariationIDs = exercise.variations.filter { $0.archivedAt == nil }.map(\.id)
        }
        switch intent {
        case .create:
            initialNotes = ""
        case let .edit(exercise), let .addVariation(exercise):
            initialNotes = exercise.notes ?? ""
        }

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

    /// A draft loaded from a persisted variation whose name the user has emptied.
    /// The save's diff is "loaded variations minus non-blank drafts", so leaving
    /// this saveable would archive that variation server-side while its row is
    /// still on screen — "I emptied a field" is not "I deleted a variation". The
    /// trash button stays the only deletion path, so Save waits for a name.
    /// A blank *new* draft is harmless: `usableDrafts` simply drops it.
    var hasBlankedExistingVariation: Bool {
        variations.contains { $0.existing != nil && $0.isBlank }
    }

    /// Whether the note differs from what the editor loaded — the exact
    /// comparison `saveNotesIfChanged` makes, hoisted so `canSave` can ask it.
    var notesChanged: Bool {
        notes.trimmingCharacters(in: .whitespacesAndNewlines)
            != initialNotes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSave: Bool {
        if saving { return false }
        if hasBlankedExistingVariation { return false }
        switch intent {
        // A changed note is enough on its own. `.addVariation` is the *only*
        // reachable intent for a curated exercise (`.edit` stays gated on
        // `isCustom`), and spec decision 3 is notes on any exercise, curated
        // included — so requiring a variation here meant annotating a built-in
        // movement forced the user to invent a variation that then polluted every
        // pick list for it. `save()` already handles the no-draft case: it writes
        // no exercise row, no variations, no default, and archives nothing.
        case .addVariation: return !usableDrafts.isEmpty || notesChanged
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

    /// Trashes one row. If it was the chosen default, the choice goes with it —
    /// `save()` is what turns that into a stored `null` and archives the
    /// variation server-side; until then this is a local edit only.
    func removeVariationDraft(at index: Int) {
        guard variations.indices.contains(index) else { return }
        let removed = variations.remove(at: index)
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
            for draft in usableDrafts where needsWrite(draft) {
                let persisted = try await repo.saveVariation(
                    variation(from: draft), exerciseID: exerciseID)
                adopt(persisted, for: draft.id)
            }
            try await saveDefaultVariationIfNeeded(exerciseID: exerciseID)
            try await saveNotesIfChanged(exerciseID: exerciseID)
            try await archiveRemovedVariations()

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
            // Nothing is stored yet on the first attempt, so `.unknown` is nil.
            // The id sent is whatever the server last handed back; only before
            // the first success is it the provisional one, and the trigger
            // replaces that. Re-sending an adopted id is what makes the upsert
            // conflict — and therefore update — on a retry.
            let created = try await repo.saveExercise(
                Exercise(id: persistedExerciseID ?? provisionalExerciseID,
                         name: trimmedName,
                         muscleGroup: muscleGroup.rawValue, variations: [],
                         defaultVariationID: defaultToWrite(storedDefault: nil),
                         isCustom: true))
            persistedExerciseID = created.id
            return created.id
        case let .edit(exercise):
            // Same misuse guard as `archive()`: `.edit` is only valid for the
            // user's own exercise. The live repository's RLS rejects a curated
            // row, but the in-memory one matches on id alone, so without this a
            // mock-backed test could rename a catalog exercise and never notice.
            guard exercise.isCustom else { return exercise.id }
            var updated = exercise
            updated.name = trimmedName
            updated.muscleGroup = muscleGroup.rawValue
            updated.defaultVariationID =
                defaultToWrite(storedDefault: exercise.defaultVariationID)
            return try await repo.saveExercise(updated).id
        case let .addVariation(exercise):
            return exercise.id
        }
    }

    /// What the first write should put in `default_variation_id`: whatever is
    /// already stored, unless a previous attempt of this same save already moved
    /// it — a retry re-sends its own intent, never the state it loaded.
    private func defaultToWrite(storedDefault: Variation.ID?) -> Variation.ID? {
        switch persistedDefault {
        case .unknown:      return storedDefault
        case let .set(id):  return id
        case .cleared:      return nil
        }
    }

    /// Takes the persisted row a write returned as the truth about that draft.
    ///
    /// The id is the load-bearing part: 0022 mints it server-side, so the draft's
    /// own id is stale the instant the row exists. Everything downstream keys off
    /// it — the default-variation write needs a **persisted** id (0019's composite
    /// FK rejects anything else), the removal diff compares kept ids against
    /// persisted ones, and a retry's `needsWrite` must recognise this row as
    /// already written rather than upsert it under a second id.
    private func adopt(_ persisted: Variation, for draftID: VariationDraft.ID) {
        guard let index = variations.firstIndex(where: { $0.id == draftID }) else { return }
        variations[index].id = persisted.id
        variations[index].existing = persisted
        if defaultVariationDraftID == draftID { defaultVariationDraftID = persisted.id }
        if !persistedVariationIDs.contains(persisted.id) {
            persistedVariationIDs.append(persisted.id)
        }
    }

    /// A draft that matches the variation it was loaded from needs no write — a
    /// rename would otherwise re-upsert every row, each one re-asserting
    /// ownership server-side for no change.
    private func needsWrite(_ draft: VariationDraft) -> Bool {
        guard let existing = draft.existing else { return true }
        let candidate = variation(from: draft)
        return candidate.name != existing.name || candidate.equipment != existing.equipment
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

    /// The default the user has chosen, as a value that can actually be written:
    /// `nil` means "no default", not "unspecified". A choice whose draft was
    /// dropped as blank counts as no choice.
    private var intendedDefaultID: Variation.ID? {
        guard let chosen = defaultVariationDraftID,
              usableDrafts.contains(where: { $0.id == chosen }) else { return nil }
        return chosen
    }

    /// Second exercise write, carrying the default — which may be `nil`, because
    /// trashing the default variation (or un-starring it) has to be storable.
    /// Skipped entirely for `.addVariation`: the user cannot change a curated
    /// exercise's default, and the row may not even be theirs to write.
    private func saveDefaultVariationIfNeeded(exerciseID: Exercise.ID) async throws {
        guard !intent.isAddVariation else { return }
        let intended = intendedDefaultID
        guard var current = try await repo.fetchExercise(id: exerciseID) else { return }
        // Same misuse guard as `saveExerciseRow`/`archive()`, and needed here too
        // because this method calls `saveExercise` on its own: `.edit` is only
        // valid for the user's own exercise, and the live repository's RLS would
        // reject a curated row — but the in-memory one matches on id alone, so
        // without this a mock-backed test could stamp a default onto a catalog
        // exercise and never notice.
        guard current.isCustom else { return }
        guard current.defaultVariationID != intended else {
            // Already stored — record it so a retry's first write re-sends this
            // state rather than the one the editor loaded.
            persistedDefault = intended.map(DefaultState.set) ?? .cleared
            return
        }
        current.defaultVariationID = intended
        _ = try await repo.saveExercise(current)
        persistedDefault = intended.map(DefaultState.set) ?? .cleared
    }

    /// Delete means archive (spec decision 4): a variation the user trashed is
    /// stamped `archived_at`, so it leaves every pick list while the sets already
    /// logged against it still render its name. Last in the sequence — a failure
    /// here leaves it merely un-archived, which the next Save finishes.
    ///
    /// The diff runs over everything this editor knows exists server-side: the
    /// variations `.edit` loaded **plus** any this editor has itself persisted.
    /// The second half matters after a part-failed save — a `.create` that wrote
    /// its variations and then failed at the note step has an empty
    /// `loadedVariationIDs`, so without it the user could trash those rows, watch
    /// the retry report success, and still find them in every pick list.
    ///
    /// A no-op for `.addVariation`, which deliberately loads no existing
    /// variation as a draft and so must never conclude the user removed them all,
    /// and for an `.edit` of a curated exercise — the same misuse guard
    /// `saveExerciseRow` and `saveDefaultVariationIfNeeded` carry. RLS rejects
    /// archiving a curated variation, but a rejection throws, and a save that can
    /// only ever throw is a stuck sheet rather than a clean refusal.
    private func archiveRemovedVariations() async throws {
        switch intent {
        case .addVariation: return
        case let .edit(exercise): guard exercise.isCustom else { return }
        case .create: break
        }
        let kept = Set(usableDrafts.map(\.id))
        var archived = Set<Variation.ID>()
        for id in loadedVariationIDs + persistedVariationIDs where !kept.contains(id) {
            guard archived.insert(id).inserted else { continue }   // renamed rows are in both
            try await repo.archiveVariation(id: id)
        }
    }

    /// Writes the note only when the user actually changed it — see
    /// `initialNotes`: an unconditional write would clear a note the editor was
    /// never given.
    private func saveNotesIfChanged(exerciseID: Exercise.ID) async throws {
        guard notesChanged else { return }
        try await repo.saveNotes(notes, for: exerciseID)
    }

    /// `canArchive` is the authority on whether this is the user's own exercise:
    /// the live repository would reject a curated row, but the in-memory one
    /// matches on id alone, so without this guard a mock-backed test could
    /// "archive" a catalog exercise and never notice the misuse.
    func archive() async throws {
        guard canArchive, case let .edit(exercise) = intent else { return }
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
