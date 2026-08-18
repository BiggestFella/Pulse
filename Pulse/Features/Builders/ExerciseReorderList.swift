import SwiftUI

/// Inline drag-to-reorder list for the workout editor.
///
/// Deliberately *not* a `List`. A `List` has no intrinsic height, so nesting one
/// in the builder's `ScrollView` meant pinning it to a guessed `rows * rowHeight`
/// frame with scrolling disabled — which hid the bottom exercise two ways over:
/// anything the List laid out past that frame (content insets, a row taller than
/// the guess) was clipped by the List's own scroll view, and a scroll-disabled
/// scroll view still swallows the pan, so the editor couldn't be scrolled down
/// over it to reach the row either. BAK-55 patched the row heights; the last row
/// still disappeared on REORDER and came back on DONE, so it could never be moved.
///
/// A plain `VStack` is sized by its content instead of by arithmetic and adds no
/// nested scroll view, so every row is laid out and the editor scrolls normally.
/// The drag below replaces the List's edit-mode reorder: press the ≡ handle and
/// drag. The gesture is scoped to the handle so a drag anywhere else still
/// scrolls the editor.
struct ExerciseReorderList: View {
    let items: [BuilderExercise]
    /// Flat move in `items` coordinates: the element at `from` ends up at `to`.
    let onMove: (Int, Int) -> Void

    @Environment(Theme.self) private var theme
    @ScaledMetric private var rowHeight: CGFloat = 48
    @ScaledMetric private var handleWidth: CGFloat = 44
    @State private var draggingID: BuilderExercise.ID?
    /// Finger travel not yet absorbed by a committed move — i.e. how far the
    /// dragged row is currently lifted out of its slot.
    @State private var dragOffset: CGFloat = 0
    /// Translation already absorbed by the moves committed during this drag.
    /// `DragGesture.translation` is measured from the finger-down point, so each
    /// committed move has to be subtracted or the row keeps re-triggering it.
    @State private var consumed: CGFloat = 0

    /// Distance the finger must travel to swap one position.
    private var step: CGFloat { rowHeight + theme.spacing[1] }

    var body: some View {
        VStack(spacing: theme.spacing[1]) {
            ForEach(items) { item in
                row(item)
                    // The lifted row draws over its neighbours as they slide past.
                    .zIndex(draggingID == item.id ? 1 : 0)
                    .offset(y: draggingID == item.id ? dragOffset : 0)
            }
        }
        .animation(.snappy(duration: 0.2), value: items.map(\.id))
    }

    private func row(_ item: BuilderExercise) -> some View {
        let lifted = draggingID == item.id
        return HStack(spacing: theme.spacing[2]) {
            // The handle is its own accessibility element rather than a combined
            // part of the row: dragging is unusable under VoiceOver, so it carries
            // the equivalent Move up / Move down actions — and an element of its
            // own is also the only way a UI test can aim a drag at it (a combined
            // row element takes the union of its *visible* children's frames, so
            // hiding the handle put it outside the row element's own frame).
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(lifted ? theme.accent : theme.inkFaint)
                .frame(width: handleWidth, height: rowHeight)
                .contentShape(Rectangle())
                .gesture(drag(item))
                .accessibilityIdentifier("reorder-handle-\(item.exercise.name)")
                .accessibilityLabel("Reorder \(item.exercise.name)")
                .accessibilityHint("Drag to reorder, or use the move actions")
                .accessibilityAction(named: "Move up") { shift(item, by: -1) }
                .accessibilityAction(named: "Move down") { shift(item, by: 1) }
            Text(item.exercise.name)
                .pulseStyle(.rowTitle)
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .accessibilityIdentifier("reorder-row-\(item.exercise.name)")
            Spacer(minLength: 0)
        }
        .padding(.trailing, theme.spacing[3])
        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusChip))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusChip)
            .stroke(lifted ? theme.accent : .clear, lineWidth: 2))
    }

    private func drag(_ item: BuilderExercise) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if draggingID != item.id {
                    draggingID = item.id
                    consumed = 0
                }
                guard let from = items.firstIndex(where: { $0.id == item.id }) else { return }
                var offset = value.translation.height - consumed
                // Commit a move once the finger has cleared half a row, then fold
                // that distance into `consumed` so `offset` stays relative to the
                // row's *new* slot.
                let steps = Int((offset / step).rounded())
                if steps != 0 {
                    let to = min(max(from + steps, 0), items.count - 1)
                    if to != from {
                        onMove(from, to)
                        consumed += CGFloat(to - from) * step
                        offset = value.translation.height - consumed
                    }
                }
                dragOffset = offset
            }
            .onEnded { _ in endDrag() }
    }

    private func endDrag() {
        draggingID = nil
        dragOffset = 0
        consumed = 0
    }

    private func shift(_ item: BuilderExercise, by delta: Int) {
        guard let from = items.firstIndex(where: { $0.id == item.id }) else { return }
        let to = from + delta
        guard to >= 0, to < items.count else { return }
        onMove(from, to)
    }
}

/// Preview host — the list is stateless, so the reorder has to be applied by an
/// owner for the drag to show anything.
private struct ReorderPreviewHost: View {
    @State private var items: [BuilderExercise] = SampleData.exercises.prefix(4).map {
        BuilderExercise(exercise: $0, variationID: nil, supersetGroup: nil, sets: [])
    }
    var body: some View {
        ExerciseReorderList(items: items) { from, to in
            items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }
}

#Preview {
    ReorderPreviewHost().padding().environment(Theme())
}
