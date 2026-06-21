import SwiftUI

/// Read-only detail for a saved program (BAK-43): its workouts in weekly-split
/// order (tappable through to Workout Detail) plus a "set as active" action.
/// Mirrors `WorkoutDetailView`.
struct ProgramDetailView: View {
    @State private var model: ProgramDetailModel
    @Environment(Theme.self) private var theme

    init(model: ProgramDetailModel) { _model = State(initialValue: model) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                content.padding(.top, 14)
            }
            .padding(.horizontal, 18).padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(theme.bg.ignoresSafeArea())
        .task { await model.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(theme.ink)
                .accessibilityIdentifier("programDetail.title")
                .padding(.top, 8)
            HStack(spacing: 8) {
                StatLabel(model.weeksLabel.uppercased())
                if model.isActive {
                    Text("ACTIVE")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(theme.onAccent)        // highlight text on an accent fill
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(theme.accent, in: Capsule())
                        .accessibilityIdentifier("programDetail.activeBadge")
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.loadState {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                .accessibilityIdentifier("programDetail.loading")
        case .error:
            Text("Couldn't load this program.")
                .font(.system(size: 15)).foregroundStyle(theme.inkSoft)
                .frame(maxWidth: .infinity).padding(.top, 40)
                .accessibilityIdentifier("programDetail.error")
        case .loaded:
            VStack(alignment: .leading, spacing: 6) {
                if !model.isActive {
                    Button { Task { await model.setActive() } } label: {
                        Text("Set as active program").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PressableButtonStyle(variant: .primary, size: .lg))
                    .accessibilityIdentifier("programDetail.setActive")
                    .padding(.bottom, 8)
                }

                StatLabel("WORKOUTS · \(model.workouts.count)")
                if model.workouts.isEmpty {
                    Text("No workouts in this program yet.")
                        .font(.system(size: 14)).foregroundStyle(theme.inkSoft)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("programDetail.empty")
                } else {
                    ForEach(model.workouts) { workout in
                        Button { model.open(workout) } label: { workoutRow(workout) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("programDetail.workout.\(workout.name)")
                    }
                }
            }
        }
    }

    private func workoutRow(_ w: Workout) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(w.name)
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.ink)
            Text(Self.scheduleSub(w))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(theme.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12).padding(.horizontal, 14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.inkFaint, lineWidth: 1.5))
    }

    /// e.g. "MON · WED · 5 exercises" — or "UNSCHEDULED · 1 exercise".
    private static func scheduleSub(_ w: Workout) -> String {
        let days = w.weekdays.sorted().compactMap { dayLetters[$0] }.joined(separator: " · ")
        let n = w.exercises.count
        let ex = "\(n) exercise\(n == 1 ? "" : "s")"
        return days.isEmpty ? "UNSCHEDULED · \(ex)" : "\(days) · \(ex)"
    }
    private static let dayLetters = [1: "MON", 2: "TUE", 3: "WED", 4: "THU", 5: "FRI", 6: "SAT", 7: "SUN"]
}
