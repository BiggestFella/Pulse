import SwiftUI

/// One folder row.
struct FolderRow: View {
    let folder: LibraryFolder
    let onTap: () -> Void
    var body: some View {
        LibraryRow(
            onTap: onTap,
            leading: { FolderIcon(color: folder.color) },
            content: { RowNameBlock(name: folder.name, sub: folder.sub) })
        .accessibilityIdentifier("folder.\(folder.name)")
    }
}

/// One workout row inside the Library (a workout that lives in this folder / at root).
struct LibraryWorkoutRow: View {
    let workout: Workout
    let onTap: () -> Void
    var body: some View {
        LibraryRow(
            onTap: onTap,
            content: { RowNameBlock(
                name: workout.name,
                sub: "\(workout.exercises.count) exercise\(workout.exercises.count == 1 ? "" : "s")") })
        .accessibilityIdentifier("workout.\(workout.name)")
    }
}

/// One program row inside the Library.
struct LibraryProgramRow: View {
    let program: Program
    let onTap: () -> Void
    var body: some View {
        LibraryRow(
            onTap: onTap,
            content: { RowNameBlock(name: program.name, sub: "\(program.weeks)-week program") })
        .accessibilityIdentifier("program.\(program.name)")
    }
}

/// One recent-workout row (display-only in this release).
struct RecentRow: View {
    let workout: WorkoutSummary
    var body: some View {
        LibraryRow(content: { RowNameBlock(name: workout.name, sub: workout.sub) })
            .accessibilityIdentifier("recent.\(workout.id)")
    }
}

/// One catalog exercise row, with an optional PR tag.
struct CatalogRow: View {
    let exercise: CatalogExercise
    let onTap: () -> Void
    @Environment(Theme.self) private var theme

    /// CUSTOM badge and/or PR tag, in that order. `LibraryRow.trailing` takes a
    /// single erased view, so they're composed here.
    private var trailing: AnyView? {
        guard exercise.isCustom || exercise.hasPR else { return nil }
        return AnyView(HStack(spacing: theme.spacing[0]) {
            if exercise.isCustom {
                // `.monoBadge` — the scale's style for "PR/NEW pills", matching
                // the picker's marker for the same exercise.
                Text("CUSTOM").pulseStyle(.monoBadge).foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("library.custom.\(exercise.name)")
            }
            if exercise.hasPR { PrTag() }
        })
    }

    var body: some View {
        LibraryRow(
            onTap: onTap,
            content: { RowNameBlock(name: exercise.name, sub: exercise.subline) },
            trailing: trailing)
        .accessibilityIdentifier("library.exercise.\(exercise.name)")
    }
}
