import SwiftUI
import PhotosUI

/// Which physical machine the current exercise's sets are tagged with, and the
/// one place machines are managed (BAK-311): create with the inline field,
/// rename / photograph / archive from a row's context menu. The slot's default
/// is seeded upstream to the last-used machine, so the common case never opens
/// this sheet; tapping a row (or "No machine") re-tags the slot, re-scopes the
/// progression suggestion, and dismisses.
struct MachinePickerSheet: View {
    let model: ActiveWorkoutModel
    @Environment(Theme.self) private var theme
    @Environment(\.machinePhotoStore) private var photoStore

    @State private var newName = ""
    @State private var renameTarget: Machine?
    @State private var renameText = ""
    @State private var photoTarget: Machine.ID?
    @State private var showsPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    /// Bumped after any photo write/delete; the row list re-resolves its
    /// thumbnails off this (file contents aren't observable state).
    @State private var photoVersion = 0

    private var exIdx: Int { model.currentStep.exIdx }
    private var machines: [Machine] { model.machineOptions(forExercise: exIdx) }
    private var selectedID: Machine.ID? { model.selectedMachineID(forExercise: exIdx) }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing[2]) {
            Text("MACHINE")
                .pulseStyle(.monoBody)
                .foregroundStyle(theme.inkSoft)
                .accessibilityIdentifier("machine.header")
            Text(model.displayName(forExercise: exIdx))
                .font(.title3.bold()).foregroundStyle(theme.ink)
            Text("Same movement, different apparatus — weights only compare on the same machine.")
                .pulseStyle(.caption)
                .foregroundStyle(theme.inkSoft)
            ScrollView {
                VStack(spacing: theme.spacing[2]) {
                    ForEach(machines) { machine in
                        machineRow(machine)
                    }
                    if !machines.isEmpty { noMachineRow }
                }
                .id(photoVersion)
            }
            .scrollBounceBehavior(.basedOnSize)
            addRow
        }
        .padding(theme.spacing[5])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bg)
        .photosPicker(isPresented: $showsPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) {
            // `photoTarget` is cleared here (not by the picker's dismissal) so
            // the selected item can never race the target it belongs to.
            guard let item = photoItem, let target = photoTarget else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    try? photoStore.savePhoto(data, for: target)
                    photoVersion += 1
                }
                photoItem = nil
                photoTarget = nil
            }
        }
        .alert("Rename machine", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } })
        ) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let target = renameTarget {
                    let name = renameText
                    Task { await model.renameMachine(target.id, to: name, forExercise: exIdx) }
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
    }

    private func machineRow(_ machine: Machine) -> some View {
        let selected = machine.id == selectedID
        return Button {
            model.selectMachine(machine.id, forExercise: exIdx)
            model.activeSheet = nil
        } label: {
            HStack(spacing: theme.spacing[2]) {
                thumbnail(for: machine)
                Text(machine.name)
                    .pulseStyle(.rowTitle)
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .pulseStyle(.iconSmall)
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(theme.spacing[2])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusCard)
                .strokeBorder(selected ? theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("machine.row.\(machine.name)")
        .contextMenu {
            Button("Rename") { renameTarget = machine; renameText = machine.name }
            Button(photoStore.photoURL(for: machine.id) == nil ? "Add photo" : "Replace photo") {
                photoTarget = machine.id
                showsPhotoPicker = true
            }
            if photoStore.photoURL(for: machine.id) != nil {
                Button("Remove photo", role: .destructive) {
                    photoStore.deletePhoto(for: machine.id)
                    photoVersion += 1
                }
            }
            Button("Archive", role: .destructive) {
                // An archived machine never reappears in any picker, so its
                // on-device photo is unreachable from here on — delete it so
                // archiving doesn't leak storage that nothing can ever surface.
                photoStore.deletePhoto(for: machine.id)
                photoVersion += 1
                Task { await model.archiveMachine(machine.id, forExercise: exIdx) }
            }
        }
    }

    /// Explicitly untag the slot — distinct from "never chose", which keeps
    /// the last-used default seeding eligible. Only offered once machines
    /// exist; before that every set is untagged anyway.
    private var noMachineRow: some View {
        let selected = selectedID == nil
        return Button {
            model.selectMachine(nil, forExercise: exIdx)
            model.activeSheet = nil
        } label: {
            HStack {
                Text("No machine")
                    .pulseStyle(.rowTitle)
                    .foregroundStyle(theme.inkSoft)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .pulseStyle(.iconSmall)
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(theme.spacing[2])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("machine.row.none")
    }

    /// The optional identification photo, or a quiet placeholder. Stored
    /// on-device only (see `MachinePhotoStoring`).
    @ViewBuilder private func thumbnail(for machine: Machine) -> some View {
        // 40pt: glanceable identification thumbnail — deliberately under the
        // 44pt HIG hit-target minimum because the whole row is the tap target,
        // not the image.
        if let url = photoStore.photoURL(for: machine.id),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusChip))
        } else {
            RoundedRectangle(cornerRadius: theme.radiusChip)
                .fill(theme.surface2)
                .frame(width: 40, height: 40)
                .overlay(Image(systemName: "photo")
                    .pulseStyle(.iconSmall)
                    .foregroundStyle(theme.inkFaint))
        }
    }

    private var addRow: some View {
        HStack(spacing: theme.spacing[2]) {
            TextField("Add machine (e.g. Hammer press)", text: $newName)
                .textFieldStyle(.plain)
                .pulseStyle(.body)
                .foregroundStyle(theme.ink)
                .accessibilityIdentifier("machine.addField")
            Button("Add") {
                let name = newName
                Task {
                    if await model.addMachine(named: name, forExercise: exIdx) != nil {
                        newName = ""
                    }
                }
            }
            .pulseStyle(.captionEmphasis)
            .foregroundStyle(theme.accent)
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("machine.addButton")
        }
        .padding(theme.spacing[2])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
    }
}
