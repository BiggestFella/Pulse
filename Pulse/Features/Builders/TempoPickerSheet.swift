import SwiftUI

/// Per-exercise tempo picker: tap a preset, or build a custom 4-part tempo with
/// steppers, or clear it. Order: eccentric · pauseBottom · concentric · pauseTop;
/// a concentric of 0 means explosive ("X"). Persists the choice via `onPick`
/// (`nil` clears the prescription). Presented from `SetEditorSheet`.
struct TempoPickerSheet: View {
    let initial: Tempo?
    let onPick: (Tempo?) -> Void
    @Environment(Theme.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Tempo

    init(initial: Tempo?, onPick: @escaping (Tempo?) -> Void) {
        self.initial = initial
        self.onPick = onPick
        _draft = State(initialValue: initial
            ?? Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0))
    }

    var body: some View {
        SheetChrome(eyebrow: "TEMPO", title: "Set tempo.", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: theme.spacing[4]) {
                presets
                custom
                Text("Concentric 0 = explosive (X). Order: eccentric · pause · concentric · pause.")
                    .font(.system(size: 12)).foregroundStyle(theme.inkSoft)
                actions
            }
            .padding(.bottom, theme.spacing[6])
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            StatLabel("PRESETS")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: theme.spacing[1]) {
                    ForEach(Tempo.presets, id: \.canonical) { preset in
                        PillChip(label: preset.display, selected: draft == preset,
                                 fill: theme.accent, onFill: theme.onAccent) {
                            draft = preset
                        }
                        .accessibilityIdentifier("tempo.preset.\(preset.canonical)")
                    }
                }
            }
        }
    }

    private var custom: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            StatLabel("CUSTOM")
            HStack(spacing: theme.spacing[2]) {
                stepper("ECC", id: "ecc", value: $draft.eccentric)
                stepper("PAUSE", id: "pauseBottom", value: $draft.pauseBottom)
                stepper("CONC", id: "conc", value: $draft.concentric)
                stepper("PAUSE", id: "pauseTop", value: $draft.pauseTop)
            }
            Text("Preview: \(draft.display)")
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(theme.ink)
                .accessibilityIdentifier("tempo.preview")
        }
    }

    private func stepper(_ label: String, id: String, value: Binding<Int>) -> some View {
        VStack(spacing: 4) {
            StatLabel(label)
            Stepper(value: value, in: 0...9) {
                Text("\(value.wrappedValue)")
                    .font(.system(.title3, design: .monospaced))
                    .foregroundStyle(theme.ink)
            }
            .labelsHidden()
            .accessibilityIdentifier("tempo.stepper.\(id)")
        }
    }

    private var actions: some View {
        HStack {
            Button { onPick(nil); dismiss() } label: {
                Text("Clear tempo")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.accent2)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tempo.clear")
            Spacer()
            Button { onPick(draft); dismiss() } label: {
                Text("Save").frame(maxWidth: 120)
            }
            .buttonStyle(PressableButtonStyle(variant: .primary, size: .md))
            .accessibilityIdentifier("tempo.save")
        }
    }
}
