import XCTest
@testable import Pulse

@MainActor
final class ExercisePickerLogicTests: XCTestCase {
    private var catalog: [BuilderCatalogGroup] { WorkoutBuilderModel.group(SampleData.exercises) }

    func testModeIsSectionedWithActiveMusclesAndNoSearch() {
        XCTAssertEqual(ExercisePickerLogic.mode(activeMuscles: ["Legs"], search: ""), .sectioned)
    }
    func testModeIsAlphabeticalWhenAllOrSearching() {
        XCTAssertEqual(ExercisePickerLogic.mode(activeMuscles: [], search: ""), .alphabetical)
        XCTAssertEqual(ExercisePickerLogic.mode(activeMuscles: ["Legs"], search: "row"), .alphabetical)
    }
    func testSectionedKeepsOnlyActiveMuscles() {
        let groups = ExercisePickerLogic.sectioned(catalog, activeMuscles: ["Chest"])
        XCTAssertEqual(groups.map(\.muscle), ["Chest"])
    }
    func testAlphabeticalSortsByNameAndFiltersBySearch() {
        let list = ExercisePickerLogic.alphabetical(catalog, activeMuscles: [], search: "row")
        XCTAssertFalse(list.isEmpty)
        XCTAssertEqual(list.map(\.name), list.map(\.name).sorted())
        XCTAssertTrue(list.allSatisfy { $0.name.localizedCaseInsensitiveContains("row") })
    }
    func testLetterIndexIsDistinctUppercaseFirstLetters() {
        let list = ExercisePickerLogic.alphabetical(catalog, activeMuscles: [], search: "")
        let idx = ExercisePickerLogic.letterIndex(list)
        XCTAssertEqual(idx, idx.sorted())
        XCTAssertEqual(Set(idx).count, idx.count)
        XCTAssertTrue(idx.allSatisfy { $0.count == 1 && $0 == $0.uppercased() })
    }

    func testSelectableVariationsExcludeArchivedOnes() {
        let live = Variation(name: "Barbell")
        let archived = Variation(name: "Retired", isCustom: true,
                                 archivedAt: Date(timeIntervalSince1970: 1))
        let ex = Exercise(name: "Bench Press", muscleGroup: "Chest",
                          variations: [live, archived], defaultVariationID: live.id)
        XCTAssertEqual(ExercisePickerLogic.selectableVariations(ex).map(\.name), ["Barbell"])
    }

    /// The gate the builder row menu and the set editor share. It used to be
    /// `exercise.variations.count > 1` inline in each view, which offered archived
    /// variations as choices (spec decision 4: they leave every pick list).
    func testOffersVariationChoiceIgnoresArchivedVariations() {
        let live = Variation(name: "Barbell")
        let archived = Variation(name: "Retired", isCustom: true,
                                 archivedAt: Date(timeIntervalSince1970: 1))
        let onlyOneLeft = Exercise(name: "Bench Press", muscleGroup: "Chest",
                                   variations: [live, archived], defaultVariationID: live.id)
        XCTAssertFalse(ExercisePickerLogic.offersVariationChoice(onlyOneLeft))
        XCTAssertEqual(ExercisePickerLogic.selectableVariations(onlyOneLeft).map(\.name),
                       ["Barbell"])

        let second = Variation(name: "Dumbbell")
        let twoLeft = Exercise(name: "Bench Press", muscleGroup: "Chest",
                               variations: [live, second, archived],
                               defaultVariationID: live.id)
        XCTAssertTrue(ExercisePickerLogic.offersVariationChoice(twoLeft))
        XCTAssertEqual(ExercisePickerLogic.selectableVariations(twoLeft).map(\.name),
                       ["Barbell", "Dumbbell"])

        let single = Exercise(name: "Push-Up", muscleGroup: "Chest", variations: [live])
        XCTAssertFalse(ExercisePickerLogic.offersVariationChoice(single))
    }

    /// A row that already prescribes a since-archived variation must still be able
    /// to display its name — which is why the repository keeps archived variations
    /// in the embed and the filtering happens at this layer.
    func testArchivedVariationIsStillResolvableByIDForDisplay() {
        let live = Variation(name: "Barbell")
        let archived = Variation(name: "Retired", isCustom: true,
                                 archivedAt: Date(timeIntervalSince1970: 1))
        let ex = Exercise(name: "Bench Press", muscleGroup: "Chest",
                          variations: [live, archived], defaultVariationID: live.id)
        XCTAssertEqual(ex.variations.first { $0.id == archived.id }?.name, "Retired")
        XCTAssertFalse(ExercisePickerLogic.selectableVariations(ex).contains { $0.id == archived.id })
    }

    func testSelectableVariationsKeepsOrder() {
        let a = Variation(name: "A"), b = Variation(name: "B")
        let ex = Exercise(name: "X", muscleGroup: "Chest", variations: [a, b])
        XCTAssertEqual(ExercisePickerLogic.selectableVariations(ex).map(\.name), ["A", "B"])
    }
}
