import SwiftUI

struct LibraryView: View {
    @Environment(Theme.self) private var theme
    @Environment(RepositoryContainer.self) private var repos
    @State private var model: LibraryModel?
    @State private var path: [LibraryRoute] = []
    @State private var moving: LibraryItemRef?
    @State private var refreshID = 0
    @State private var createParentID: UUID?
    /// The exercise editor, presented as a sheet rather than pushed: it is built
    /// as sheet chrome (grabber + rounded shell), unlike the pushed builders.
    /// Promoted from `pendingEditorIntent` in the chooser sheet's `onDismiss` —
    /// two sheets on one view can never be up at once, so presenting it in the
    /// same tick as the chooser's dismissal would silently do nothing.
    @State private var editorIntent: ExerciseEditorIntent?
    @State private var pendingEditorIntent: ExerciseEditorIntent?
    /// Hands a chosen workout up to the app shell to launch the active session.
    var onStartWorkout: (Workout) -> Void = { _ in }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let model { screen(model) }
                else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("library.loading")
                }
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationDestination(for: LibraryRoute.self) { route in destination(route) }
            .onChange(of: path) { old, new in
                // A pop (returning from a builder or a folder) — refresh the now-visible list.
                if new.count < old.count {
                    refreshID += 1
                    Task { await model?.load() }
                }
            }
        }
        .task {
            guard model == nil else { return }
            let m = LibraryModel(folders: repos.folders, sessionRepo: repos.sessions,
                                 workoutRepo: repos.workouts, exerciseRepo: repos.exercises,
                                 prRepo: repos.prs)
            model = m
            await m.load()
        }
    }

    private func screen(_ model: LibraryModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                topBar(model)
                Text("Library.").pulseStyle(.h1)
                    .foregroundStyle(theme.ink).accessibilityIdentifier("library.h1").padding(.top, theme.spacing[0])
                searchField.padding(.top, theme.spacing[2])
                filterRow(model).padding(.top, theme.spacing[3])
                bodyContent(model).padding(.top, theme.spacing[4])
            }
            .padding(.horizontal, theme.spacing[5]).padding(.top, theme.spacing[1])
        }
        .sheet(isPresented: Binding(get: { model.isCreateSheetPresented },
                                    set: { model.isCreateSheetPresented = $0 }),
               onDismiss: {
            if let pending = pendingEditorIntent {
                pendingEditorIntent = nil
                editorIntent = pending
            }
        }) {
            CreateChooserSheet(
                onPick: { route in
                    model.dismissCreate()
                    if route == .exerciseCreate {
                        pendingEditorIntent = .create(prefillName: nil, prefillMuscle: nil)
                    } else {
                        path.append(route)
                    }
                },
                onClose: { model.dismissCreate() })
                .presentationDetents([.height(430)]).environment(theme)
        }
        .sheet(item: $editorIntent) { intent in
            ExerciseEditorView(
                model: ExerciseEditorModel(intent: intent, repo: repos.exercises,
                                           catalog: model.catalogExercises),
                onSaved: { saved in
                    editorIntent = nil
                    Task { await model.load() }
                    // Land on the new exercise, the same "create then open it"
                    // shape the workout wizard uses.
                    path.append(.exerciseDetail(id: saved.id.uuidString))
                },
                onArchived: { editorIntent = nil },
                onCancel: { editorIntent = nil })
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .environment(theme)
        }
        .sheet(item: $moving) { ref in
            MoveToFolderSheet(model: MoveToFolderModel(moving: ref, folders: repos.folders),
                              onDone: { moving = nil; refreshID += 1; Task { await model.load() } })
                .presentationDetents([.medium, .large]).environment(theme)
        }
        .alert("Delete folder?", isPresented: Binding(
            get: { model.pendingDelete != nil }, set: { if !$0 { model.cancelDelete() } })) {
            Button("Cancel", role: .cancel) { model.cancelDelete() }
            Button("Delete", role: .destructive) { Task { await model.confirmDelete() } }
        } message: {
            Text(deleteMessage(model.pendingDelete))
        }
    }

    private func topBar(_ model: LibraryModel) -> some View {
        HStack {
            StatLabel("LIBRARY")
            Spacer()
            Button { createParentID = nil; model.presentCreate() } label: {
                Image(systemName: "plus").pulseStyle(.iconMedium)
                    .foregroundStyle(theme.ink).frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(theme.inkFaint, lineWidth: 1.5))
            }
            .buttonStyle(.plain).accessibilityIdentifier("library.create")
        }
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(theme.inkSoft)
            Text("Search workouts, exercises…").pulseStyle(.captionEmphasis)
                .foregroundStyle(theme.inkSoft)
            Spacer()
        }
        .padding(.horizontal, theme.spacing[4]).padding(.vertical, theme.spacing[2])
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.inkFaint, lineWidth: 1.5))
        .accessibilityIdentifier("library.search")
    }

    private func filterRow(_ model: LibraryModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(LibraryFilter.allCases, id: \.self) { f in
                    FilterChip(label: f.label, isOn: model.selectedFilter == f) { model.select(f) }
                        .accessibilityIdentifier("chip.\(f.rawValue)")
                }
            }
        }
    }

    @ViewBuilder private func bodyContent(_ model: LibraryModel) -> some View {
        switch model.loadState {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                .accessibilityIdentifier("library.loading")
        case .error:
            VStack(spacing: 12) {
                Text("Couldn't load your library.").pulseStyle(.body).foregroundStyle(theme.inkSoft)
                Button("Retry") { Task { await model.retry() } }
                    .pulseStyle(.captionEmphasis).foregroundStyle(theme.accent)
                    .accessibilityIdentifier("library.retry")
            }
            .frame(maxWidth: .infinity).padding(.top, 40).accessibilityIdentifier("library.error")
        case .loaded:
            if model.selectedFilter == .exercises { exercisesBody(model) }
            else { defaultBody(model) }
        }
    }

    @ViewBuilder private func defaultBody(_ model: LibraryModel) -> some View {
        if model.isAllEmpty {
            emptyState("Nothing here yet. Tap + to build your first workout.")
                .accessibilityIdentifier("library.empty")
        } else if model.isFilteredEmpty {
            // The active chip has no matching content (BAK-232).
            emptyState("Nothing here for this filter yet.")
                .accessibilityIdentifier("library.filterEmpty")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if case let .error(msg) = model.saveState {
                    Text(msg).foregroundStyle(theme.accent2)
                        .accessibilityIdentifier("library.save-error")
                }
                // The Workouts/Folders/Programs chips filter which sections
                // render — the model projects the visible subset (BAK-232).
                FolderContentsSection(
                    folders: model.visibleFolders, workouts: model.visibleWorkouts, programs: model.visiblePrograms,
                    onOpenFolder: { id in
                        let name = model.folders.first { $0.id == id }?.name ?? "Folder"
                        path.append(.folderDetail(folderID: id, name: name))
                    },
                    onOpenWorkout: { workout in path.append(.workoutDetail(id: workout.id, name: workout.name)) },
                    onOpenProgram: { program in path.append(.programDetail(programID: program.id, name: program.name)) },
                    onMove: { moving = $0 },
                    onEdit: { folder in path.append(.folderEdit(folderID: folder.id, name: folder.name, colorToken: folder.color.rawValue)) },
                    onDelete: { folder in Task { await model.requestDelete(folder) } })

                if model.showsRecent {
                    HStack {
                        StatLabel("RECENT")
                        Spacer()
                        StatLabel("BROWSE EXERCISES →")
                            .contentShape(Rectangle())
                            .onTapGesture { model.select(.exercises) }
                            .accessibilityIdentifier("library.browseExercises")
                    }
                    .padding(.top, theme.spacing[1])
                    ForEach(model.recentWorkouts) { RecentRow(workout: $0) }
                }
            }
        }
    }

    @ViewBuilder private func exercisesBody(_ model: LibraryModel) -> some View {
        if model.isCatalogEmpty {
            emptyState("No exercises in your catalog yet.").accessibilityIdentifier("catalog.empty")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.catalog) { group in
                    StatLabel("\(group.muscle) · \(group.items.count)").padding(.top, theme.spacing[1])
                    ForEach(group.items) { ex in
                        CatalogRow(exercise: ex) { path.append(.exerciseDetail(id: ex.id)) }
                    }
                }
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text).pulseStyle(.body).foregroundStyle(theme.inkSoft)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 40)
    }

    @ViewBuilder private func destination(_ route: LibraryRoute) -> some View {
        switch route {
        case .createWizard:
            CreateWizardView(
                model: CreateWizardModel(workouts: repos.workouts,
                                         folders: repos.folders,
                                         folderID: createParentID),   // BAK-54: seed the current folder
                onCreated: { id in
                    if !path.isEmpty { path.removeLast() }            // pop the wizard…
                    path.append(.workoutEditor(id: id))               // …land in the editor
                })
        case .workoutEditor(let id):
            WorkoutBuilderView(
                model: WorkoutBuilderModel(workoutID: id, catalog: repos.exercises, workouts: repos.workouts),
                settingsModel: { WorkoutSettingsModel(
                    workoutID: id, workoutRepo: repos.workouts,
                    scheduleRepo: repos.schedule, folderRepo: repos.folders) })
        case .routineBuilder:
            RoutineBuilderView(model: RoutineBuilderModel(
                routines: repos.programs, workouts: repos.workouts))
        case .folderCreate:
            FolderBuilderView(model: FolderBuilderModel(folders: repos.folders, parentID: createParentID))
        case .exerciseCreate:
            // Never pushed (the chooser routes it to the editor sheet instead);
            // the stub keeps the switch honest if that ever changes.
            routeStub(route)
        case .folderEdit(let id, let name, let colorToken):
            FolderBuilderView(model: FolderBuilderModel(
                folders: repos.folders,
                editing: Folder(id: id, name: name,
                                color: FolderColor(rawValue: colorToken) ?? .default, parentID: nil)))
        case .folderDetail(let id, let name):
            FolderDetailView(
                model: FolderDetailModel(folderID: id, title: name, folders: repos.folders),
                refreshID: refreshID,
                onOpenFolder: { childID, childName in path.append(.folderDetail(folderID: childID, name: childName)) },
                onOpenWorkout: { workout in path.append(.workoutDetail(id: workout.id, name: workout.name)) },
                onOpenProgram: { program in path.append(.programDetail(programID: program.id, name: program.name)) },
                onMove: { moving = $0 },
                onEdit: { folder in path.append(.folderEdit(folderID: folder.id, name: folder.name, colorToken: folder.color.rawValue)) },
                onCreateHere: { createParentID = id; model?.isCreateSheetPresented = true })
        case .exerciseDetail(let id):
            if let uuid = UUID(uuidString: id) {
                ExerciseDetailView(exerciseID: uuid, exerciseRepo: repos.exercises,
                                   sessionRepo: repos.sessions, prRepo: repos.prs,
                                   statsRepo: repos.stats)
            } else { routeStub(route) }
        case .workoutDetail(let id, let name):
            WorkoutDetailView(
                model: WorkoutDetailModel(
                    workoutID: id, title: name,
                    workoutRepo: repos.workouts,
                    onStart: onStartWorkout),
                onEdit: { editID in path.append(.workoutEditor(id: editID)) },
                settingsModel: { WorkoutSettingsModel(
                    workoutID: id, workoutRepo: repos.workouts,
                    scheduleRepo: repos.schedule, folderRepo: repos.folders) })
        case .programDetail(let id, let name):
            ProgramDetailView(model: ProgramDetailModel(
                programID: id, title: name, programRepo: repos.programs,
                onOpenWorkout: { workout in path.append(.workoutDetail(id: workout.id, name: workout.name)) }))
        }
    }

    private func routeStub(_ route: LibraryRoute) -> some View {
        Text(route.marker).pulseStyle(.monoValueLG)
            .foregroundStyle(theme.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.bg.ignoresSafeArea()).accessibilityIdentifier("route.\(route.marker)")
    }
}

#Preview {
    LibraryView().environment(Theme()).environment(RepositoryContainer(useMock: true))
}
