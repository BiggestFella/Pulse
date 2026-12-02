import SwiftUI

struct ActiveSetView: View {
    let model: ActiveWorkoutModel
    @Environment(Theme.self) private var theme

    @State private var reps: Int = 0
    @State private var weight: Double = 0
    @State private var editedWeight = false
    @State private var editedReps = false
    @State private var entryRevision: Int?
    @State private var rir: Int? = nil   // unset until the lifter taps a chip

    @State private var partials = 0
    @State private var cuesExpanded = false
    private var canLogEntry: Bool { entryRevision == model.targetRevision && (model.targetLoaded || editedWeight) }

    private var step: WorkoutStep { model.currentStep }
    private var exIdx: Int { step.exIdx }
    private var exercise: WorkoutExercise { model.workout.exercises[exIdx] }
    private var setSpec: SetSpec { exercise.sets[step.setIdx] }
    private var isFailure: Bool { setSpec.type == .failure }
    /// RIR capture is offered only for effort-bearing sets; never for warmups,
    /// to-failure (RIR is implicitly 0), or dropsets.
    private var capturesRIR: Bool { setSpec.type == .working || setSpec.type == .amrap }
    /// The user's display unit — `weight` state stays canonical kg throughout;
    /// only rendering and the stepper/manual-entry boundaries convert (BAK-239).
    private var units: Units { model.units }
    private var failureBottom: String { weight > 0 ? "Max reps @ \(WeightFormat.weight(weight, unit: units))." : "Max reps." }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing[2]) {
                    progressSegments
                    exerciseHeader
                    actionChips
                    WorkoutPositionGuidance(model: model, index: exIdx)
                    if let s = model.currentSuggestion { suggestionPill(s) }
                    if !model.currentCues.isEmpty {
                        DisclosureGroup("Setup cues", isExpanded: $cuesExpanded) {
                            ForEach(Array(model.currentCues.enumerated()), id: \.offset) { _, cue in
                                Text(cue).pulseStyle(.caption).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .pulseStyle(.caption)
                    }
                    heroCard
                    // BAK-30: failure/AMRAP sets also show the entry controls so you can
                    // record the weight you used and the reps you actually hit.
                    steppers
                    if capturesRIR { rirSelector }
                    if exercise.supersetGroup != nil { partnerPeek }
                    HStack {
                        Toggle("Lengthened partials", isOn: Binding(get: { partials > 0 },
                            set: { partials = $0 ? max(1, partials) : 0 }))
                            .accessibilityIdentifier("active.partials")
                        if partials > 0 { Stepper("\(partials)", value: $partials, in: 1...999) }
                    }.pulseStyle(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer
        }
        .padding(theme.spacing[5])
        // The model owns the suggestion lifecycle — it clears + reloads on every
        // step change (BAK-229); the view only awaits the load to seed steppers.
        .task(id: model.targetRevision) {
            let revision = model.targetRevision
            partials = 0
            cuesExpanded = model.isStartingExercise
            entryRevision = revision
            editedWeight = false
            editedReps = false
            reps = model.seedReps
            weight = model.seedWeight
            rir = nil
            await model.awaitSuggestion()
            guard !Task.isCancelled, model.targetRevision == revision else { return }
            if !editedReps { reps = model.seedReps }
            if !editedWeight { weight = model.seedWeight }
        }
    }

    /// Optional Reps-In-Reserve chips (0,1,2,3,4+). Tapping toggles; logging
    /// without tapping leaves `rir == nil` (the fast path stays unblocked).
    private var rirSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("RIR (REPS IN RESERVE)")
                .pulseStyle(.monoLabel)
                .foregroundStyle(theme.inkSoft)
            HStack(spacing: 6) {
                ForEach(RIRSelectorOption.all, id: \.self) { option in
                    let selected = rir == option.value
                    Button { rir = (selected ? nil : option.value) } label: {
                        Text(option.label)
                            .pulseStyle(.monoLabel)
                            .foregroundStyle(selected ? theme.onAccent : theme.ink)
                            .padding(.vertical, 6).padding(.horizontal, 12)
                            .background(selected ? theme.accent : .clear, in: Capsule())
                            .overlay(Capsule().strokeBorder(
                                selected ? .clear : theme.inkFaint, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("active.rir.\(option.value)")
                }
            }
        }
        .accessibilityIdentifier("active.rirSelector")
    }

    /// Informational progression pill — the steppers are already pre-seeded with
    /// this value, so the pill is read-only (lowest friction, per spec). Mono
    /// label per the design system; sits next to the History chip.
    private func suggestionPill(_ s: ProgressionSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SUGGESTED · \(WeightFormat.weight(s.weight, unit: units)) × \(s.reps)")
                .pulseStyle(.monoLabel)
                .foregroundStyle(theme.accent2)
            Text(s.rationale)
                .pulseStyle(.monoLabel)
                .foregroundStyle(theme.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusChip))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusChip).strokeBorder(theme.inkFaint, lineWidth: 1))
        .accessibilityIdentifier("active.suggestionPill")
    }

    private var topBar: some View {
        HStack {
            Button { model.endWorkout() } label: { Image(systemName: "chevron.left").foregroundStyle(theme.ink) }
                .accessibilityIdentifier("active.back")
            Spacer()
            Text("EX \(exIdx + 1) / \(model.workout.exercises.count)")
                .pulseStyle(.monoBody)
                .foregroundStyle(theme.inkSoft)
            Spacer()
            Menu {
                Button("Add exercise") { model.activeSheet = .add }
                Button("Move exercise to the end") { model.deferCurrentExercise() }.disabled(!model.canDefer)
                Button("Correct logged set") { model.activeSheet = .editLog }.disabled(model.loggedSets.isEmpty)
                Button("Finish early") { model.finishEarly() }.disabled(model.loggedSets.isEmpty)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(theme.inkSoft)
            }
            .accessibilityLabel("Workout actions").accessibilityIdentifier("active.actions")
        }
    }

    private var progressSegments: some View {
        HStack(spacing: 4) {
            ForEach(exercise.sets.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 6)
                    .fill(model.doneSteps.contains(where: { model.steps[$0].exIdx == exIdx && model.steps[$0].setIdx == i }) ? theme.accent
                          : i == step.setIdx ? theme.accent2 : theme.inkFaint)
                    .frame(height: 6)
            }
        }
        .accessibilityIdentifier("active.progress")
    }

    private var exerciseHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrowText)
                    .pulseStyle(.monoLabel)
                    .foregroundStyle(theme.inkSoft)
                    .accessibilityIdentifier("active.eyebrow")
                Text(model.displayName(forExercise: exIdx) + ".")
                    .font(.title2.bold())
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("active.exerciseName")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: theme.spacing[0]) {
                if let varName = model.displayedVariationName(forExercise: exIdx) {
                    Button { model.activeSheet = .swap } label: {
                        Text("\(varName) ⇆").pulseStyle(.monoLabel).foregroundStyle(theme.ink)
                    }
                    .accessibilityIdentifier("active.variationChip")
                }
            }
        }
    }

    /// Which physical machine this slot's sets are tagged with (BAK-311).
    /// Visible whenever the host provides machines — the picker sheet is also
    /// where machines are created, so the chip is the entry point even before
    /// any exist for this exercise. Untagged renders quieter (inkSoft).
    private var machineChip: some View {
        let name = model.selectedMachineName(forExercise: exIdx)
        return Button { model.activeSheet = .machine } label: {
            Text("▣ \(name ?? "Machine")")
                .pulseStyle(.monoLabel)
                .foregroundStyle(theme.onAccent)
                .lineLimit(1)
        }
        .accessibilityIdentifier("active.machineChip")
    }

    private var eyebrowText: String {
        var s = exercise.exercise.muscleGroup.uppercased()
        if let label = step.ssLabel(in: model.workout) { s += " · \(label)" }
        if let tempo = exercise.tempo { s += " · TEMPO \(tempo.display)" }
        if model.isExerciseSwapped(exIdx) { s += " · SWAPPED" }
        return s
    }

    private var actionChips: some View {
        HStack(spacing: 6) {
            chip("⇆ Swap", .swap, id: "active.chip.swap")
            chip("↻ History", .history, id: "active.chip.history")
            chip("☰ Jump", .jump, id: "active.chip.jump")
        }
    }
    private func chip(_ label: String, _ sheet: ActiveWorkoutModel.ActiveSheet, id: String) -> some View {
        Button(label) { model.activeSheet = sheet }
            .pulseStyle(.monoLabel)
            .foregroundStyle(theme.ink)
            .padding(.vertical, 6).padding(.horizontal, 10)
            .overlay(Capsule().strokeBorder(theme.inkFaint, lineWidth: 1))
            .accessibilityIdentifier(id)
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            HStack(alignment: .top) {
                SetTypePill(label: model.setTypeLabel(setSpec.type), isWorking: setSpec.type == .working)
                if model.supportsMachines { machineChip }
                Spacer()
                Text("SET \(step.setIdx + 1) / \(exercise.sets.count)")
                    .pulseStyle(.monoLabel)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
            }
            Lockup(value: isFailure ? "" : "\(reps)",
                   top: isFailure ? "To failure" : "Set \(step.setIdx + 1)",
                   bottom: isFailure ? failureBottom : "Reps @ \(WeightFormat.weight(weight, unit: units)).",
                   failure: isFailure)

            if model.supportsMachines {
                Text(model.setup(for: exIdx).convention.label)
                    .pulseStyle(.monoLabel).foregroundStyle(theme.onAccent)
                    .accessibilityIdentifier("active.loadConvention")
                if let group = model.targetHistory {
                    Text("\(SessionDateLabel.row(group.date)) · \(group.sets.map { "\(WeightFormat.weight($0.weight, unit: units)) × \($0.reps)" }.joined(separator: " · "))")
                        .pulseStyle(.caption).foregroundStyle(theme.onAccent)
                        .accessibilityIdentifier("active.targetHistory")
                } else if model.historyUnavailable {
                    Text("History unavailable · enter your load").pulseStyle(.caption).foregroundStyle(theme.onAccent)
                } else if model.targetLoaded && model.selectedMachineID(forExercise: exIdx) != nil {
                    Text("First-set baseline · tap weight to edit")
                        .pulseStyle(.caption).foregroundStyle(theme.onAccent)
                        .accessibilityIdentifier("active.firstBaseline")
                }
            }
            HStack {
                Text(isFailure && weight == 0 ? "BODYWEIGHT" : WeightFormat.eyebrow(weight: weight, reps: reps, unit: units))
                    .pulseStyle(.monoLabel)
                    .foregroundStyle(theme.onAccent.opacity(0.85))
                    .accessibilityIdentifier("active.hero.footer")
                Spacer()
                repSchedule
            }
        }
        .padding(.init(top: 16, leading: 18, bottom: 20, trailing: 18))
        .background(theme.accent, in: RoundedRectangle(cornerRadius: 20))
    }

    private var repSchedule: some View {
        let working = exercise.sets.enumerated().filter { $0.element.type != .warmup }
        return HStack(spacing: 0) {
            ForEach(Array(working.enumerated()), id: \.offset) { k, pair in
                let (i, spec) = pair
                Text("\(spec.reps)")
                    .underline(i == step.setIdx, color: theme.accent2)
                    .foregroundStyle(theme.onAccent)
                if k < working.count - 1 {
                    Text(" → ").foregroundStyle(theme.onAccent.opacity(0.5))
                }
            }
        }
        .pulseStyle(.monoLabelEmphasis)
        .accessibilityIdentifier("active.repSchedule")
    }

    private var steppers: some View {
        // Weight steps by 2.5 kg in metric, 5 lb in imperial (`Units.stepKg`);
        // manual entry is typed in the display unit and converted to kg at the
        // input boundary, so `weight` (and the logged set) stays canonical kg.
        HStack(spacing: 8) {
            StepperField(label: "WEIGHT", value: WeightFormat.weight(weight, unit: units),
                         allowsDecimal: true, idBase: "active.stepper.weight",
                         onDec: { adjustWeight(increasing: false) },
                         onInc: { adjustWeight(increasing: true) },
                         onManualSet: { editedWeight = true; weight = model.selectedMachine(for: exIdx)?.selectable(max(0, units.toKg($0))) ?? max(0, units.toKg($0)) })
            StepperField(label: "REPS", value: "\(reps)", accent: true,
                         allowsDecimal: false, idBase: "active.stepper.reps",
                         onDec: { editedReps = true; reps = max(0, reps - 1) }, onInc: { editedReps = true; reps += 1 },
                         onManualSet: { editedReps = true; reps = max(0, Int($0.rounded())) })
        }
    }

    private func adjustWeight(increasing: Bool) {
        editedWeight = true
        if let machine = model.selectedMachine(for: exIdx) {
            weight = machine.adjacent(to: weight, increasing: increasing, fallback: units.stepKg)
        } else {
            weight = max(0, weight + (increasing ? units.stepKg : -units.stepKg))
        }
    }

    private var partnerPeek: some View {
        Group {
            if let partnerIdx = step.supersetPartnerExIdx {
                let partner = model.workout.exercises[partnerIdx]
                let pSet = partner.sets.indices.contains(step.setIdx) ? partner.sets[step.setIdx] : partner.sets.first
                let goesToPartner = !model.restsAfterCurrentSet && model.nextStep?.exIdx == partnerIdx
                HStack(spacing: 10) {
                    Text(WorkoutStep(exIdx: partnerIdx, setIdx: step.setIdx, rest: false,
                                     supersetPartnerExIdx: exIdx).ssLabel(in: model.workout) ?? "")
                        .font(.title2.bold()).foregroundStyle(theme.accent2)
                    VStack(alignment: .leading) {
                        Text(model.displayName(forExercise: partnerIdx))
                            .font(.subheadline.bold()).foregroundStyle(theme.ink)
                        Text("\(goesToPartner ? "NEXT IN PAIR" : "PAIRED") · \(pSet?.reps ?? 0) REPS")
                            .pulseStyle(.monoLabel)
                            .foregroundStyle(theme.inkSoft)
                    }
                    Spacer()
                }
                .padding(theme.spacing[2])
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.accent2, lineWidth: 2))
                .opacity(0.85)
                .accessibilityIdentifier("active.partnerPeek")
            }
        }
    }

    private var footer: some View {
        VStack(spacing: theme.spacing[1]) {
            HStack(spacing: theme.spacing[2]) {
                ForEach([1, 2], id: \.self) { fewer in
                    Button("Log \(max(0, reps - fewer)) reps (−\(fewer))") {
                        model.logSet(reps: reps - fewer, weight: weight, rir: rir, partials: partials)
                    }
                    .pulseStyle(.caption).disabled(reps < fewer || !canLogEntry)
                    .accessibilityIdentifier("active.quick.\(fewer)")
                }
            }
            HStack(spacing: theme.spacing[1]) {
                Button("Skip") { model.skipSet() }
                    .buttonStyle(PressableButtonStyle(variant: .secondary, size: .md))
                    .accessibilityIdentifier("active.skip")
                Button(model.logButtonLabel) { model.logSet(reps: reps, weight: weight, rir: rir, partials: partials) }
                    .buttonStyle(PressableButtonStyle(variant: .primary, size: .md))
                    .frame(maxWidth: .infinity)
                    .disabled(!canLogEntry)
                    .accessibilityIdentifier("active.log")
            }
        }
    }
}

/// RIR chips: 0,1,2,3 plus a "4+" bucket that stores 4.
private struct RIRSelectorOption: Hashable {
    let value: Int
    let label: String
    static let all: [RIRSelectorOption] = [
        .init(value: 0, label: "0"), .init(value: 1, label: "1"),
        .init(value: 2, label: "2"), .init(value: 3, label: "3"),
        .init(value: 4, label: "4+"),
    ]
}

/// Local stepper field (the design system has no shared stepper yet). Label +
/// `−` / value / `+`. The `−`/`+` buttons carry full 44pt hit targets (BAK-29:
/// the old image-sized targets felt slow/unresponsive), and the value is tappable
/// to type an exact figure (BAK-28) while the steppers stay for nudging.
private struct StepperField: View {
    @Environment(Theme.self) private var theme
    let label: String
    let value: String
    var accent: Bool = false
    let allowsDecimal: Bool
    let idBase: String
    let onDec: () -> Void
    let onInc: () -> Void
    let onManualSet: (Double) -> Void

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var valueColor: Color { accent ? theme.accent2 : theme.ink }

    var body: some View {
        VStack(spacing: 6) {
            Text(label).pulseStyle(.monoLabel).foregroundStyle(theme.inkSoft)
            HStack(spacing: 0) {
                stepButton("minus", id: "\(idBase).dec", action: onDec)
                Spacer(minLength: 0)
                valueSlot
                Spacer(minLength: 0)
                stepButton("plus", id: "\(idBase).inc", action: onInc)
            }
            .padding(.vertical, 2).padding(.horizontal, theme.spacing[2])
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusChip))
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var valueSlot: some View {
        if editing {
            TextField(value, text: $draft)   // current value shown as a placeholder hint
                .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.center)
                .font(.title3.bold())
                .foregroundStyle(valueColor)
                .focused($focused)
                .frame(maxWidth: 110)
                .accessibilityIdentifier("\(idBase).field")
                .onSubmit(commit)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { commit() }.accessibilityIdentifier("\(idBase).done")
                    }
                }
        } else {
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .padding(.vertical, 11).padding(.horizontal, 8)
                .contentShape(Rectangle())
                .onTapGesture { beginEdit() }
                .accessibilityIdentifier("\(idBase).value")
        }
    }

    private func stepButton(_ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(theme.ink)
                .frame(width: 44, height: 44)        // HIG-min hit target
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func beginEdit() {
        draft = ""          // start fresh; the current value remains as the placeholder
        editing = true
        focused = true
    }

    private func commit() {
        if let v = Double(draft.replacingOccurrences(of: ",", with: ".")) { onManualSet(v) }
        editing = false
        focused = false
    }
}

#Preview {
    let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                               historyRepo: MockHistoryRepository(),
                               sessionWriter: MockSessionWriter())
    m.startWorkout(ActiveWorkoutSample.workout); m.beginSets()
    return ActiveSetView(model: m).environment(Theme())
}
