import SwiftUI
import WorkoutCore

/// One open player. Made when a workout is tapped, so its view model is made once, not on every redraw.
struct PlayerSession: Identifiable {
    let id = UUID()
    let model: PlayerViewModel
}

/// One open quick generate form.
struct QuickSession: Identifiable {
    let id = UUID()
    let model: QuickGenerateViewModel
}

/// The entry screen: the saved workouts. Tap one to open the player; the row's menu edits, copies, moves
/// and deletes it; "+" makes a new one, in the builder or with the quick generate form; the gear opens
/// Settings.
struct WorkoutListView: View {
    private enum AfterSheet {
        case start(Workout)
        case editSteps(Workout)
    }

    let model: WorkoutListViewModel
    let services: AppServices

    @State private var session: PlayerSession?
    @State private var quick: QuickSession?
    @State private var builder: BuilderSession?
    @State private var settings: SettingsSession?
    /// What the quick generate form asked for, done once its sheet has gone.
    @State private var afterSheet: AfterSheet?
    @State private var pendingDelete: StoredWorkout?

    var body: some View {
        NavigationStack {
            Group {
                if let loadError = model.loadError {
                    StoreErrorView(title: "Your workouts could not be read", detail: loadError) {
                        model.reload()
                    }
                } else if model.rows.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle(AppInfo.name)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if model.loadError == nil, !model.rows.isEmpty {
                        EditButton()
                            .accessibilityIdentifier("list.edit")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        settings = SettingsSession(model: SettingsViewModel(
                            store: services.settings,
                            voices: services.voices,
                            preview: services.preview,
                            haptics: services.haptics
                        ))
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("list.settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            openBuilder(model.makeBuilder())
                        } label: {
                            Label("New workout", systemImage: "square.and.pencil")
                        }
                        Button {
                            openQuickGenerate()
                        } label: {
                            Label("Quick generate", systemImage: "bolt")
                        }
                    } label: {
                        Label("Add a workout", systemImage: "plus")
                    }
                    .disabled(model.loadError != nil)
                    .accessibilityIdentifier("list.add")
                }
            }
        }
        .fullScreenCover(item: $session) { session in
            PlayerView(model: session.model)
        }
        .fullScreenCover(item: $builder) { builder in
            BuilderView(model: builder.model) { _ in
                model.reload()
            }
        }
        .sheet(item: $quick, onDismiss: doPending) { quick in
            QuickGenerateView(model: quick.model) { outcome in
                switch outcome {
                case .saved(let workout, let start):
                    model.reload()
                    if start {
                        afterSheet = .start(workout)
                    }
                case .editSteps(let workout):
                    afterSheet = .editSteps(workout)
                }
            }
        }
        .sheet(item: $settings) { settings in
            SettingsView(model: settings.model)
        }
        .confirmationDialog(
            pendingDelete.map { WorkoutListViewModel.deleteTitle(for: $0) } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { row in
            Button("Delete workout", role: .destructive) {
                model.delete(row.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(WorkoutListViewModel.deleteMessage(for: row))
        }
        .alert(
            "That did not work",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: Parts

    private var list: some View {
        List {
            Section {
                ForEach(model.rows) { row in
                    rowView(row)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                pendingDelete = row
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if row.workout != nil {
                                Button {
                                    model.duplicate(row.id)
                                } label: {
                                    Label("Duplicate", systemImage: "plus.square.on.square")
                                }
                                .tint(.blue)
                            }
                        }
                }
                .onMove { offsets, target in
                    model.move(fromOffsets: offsets, toOffset: target)
                }
            } footer: {
                modelLine
            }
        }
    }

    private func rowView(_ row: StoredWorkout) -> some View {
        HStack(spacing: 8) {
            switch row.content {
            case .workout(let workout):
                Button {
                    openPlayer(workout)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name)
                            .foregroundStyle(Color.primary)
                        Text(WorkoutListViewModel.summary(of: workout))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("workout.\(row.name)")
            case .unreadable(let reason):
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                    Label(WorkoutListViewModel.explanation(of: reason), systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("workout.unreadable.\(row.name)")
            }
            Menu {
                if row.workout != nil {
                    Button {
                        openBuilder(model.makeBuilder(editing: row))
                    } label: {
                        Label("Edit workout", systemImage: "pencil")
                    }
                    Button {
                        model.duplicate(row.id)
                    } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                }
                Button {
                    model.moveUp(row.id)
                } label: {
                    Label("Move up", systemImage: "arrow.up")
                }
                .disabled(!model.canMoveUp(row.id))
                Button {
                    model.moveDown(row.id)
                } label: {
                    Label("Move down", systemImage: "arrow.down")
                }
                .disabled(!model.canMoveDown(row.id))
                Button(role: .destructive) {
                    pendingDelete = row
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More for \(row.name)")
            .accessibilityIdentifier("workout.menu.\(row.name)")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            ContentUnavailableView {
                Label("No workouts yet", systemImage: "list.bullet.rectangle")
            } description: {
                Text("Type in your exercises and timings to make one, build one step by step, or bring back the starter workouts.")
            } actions: {
                Button("Quick generate") {
                    openQuickGenerate()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("empty.quick")
                Button("New workout") {
                    openBuilder(model.makeBuilder())
                }
                .accessibilityIdentifier("empty.new")
                Button("Add the starter workouts") {
                    model.addStarters()
                }
                .accessibilityIdentifier("empty.starters")
            }
            modelLine
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .padding(.bottom)
        }
    }

    private var modelLine: some View {
        Text(AppInfo.modelLine(version: String(describing: WorkoutModel.modelVersion)))
            .accessibilityIdentifier("modelLine")
    }

    // MARK: Actions

    /// Opens the player with the settings as they are now. The player keeps them for its whole run:
    /// Settings cannot be reached while a player is open.
    private func openPlayer(_ workout: Workout) {
        session = PlayerSession(model: PlayerViewModel(
            workout: workout,
            audio: services.audio,
            haptics: services.haptics,
            screen: services.screen,
            settings: services.settings.load()
        ))
    }

    private func openQuickGenerate() {
        quick = QuickSession(model: model.makeQuickGenerate())
    }

    private func openBuilder(_ builderModel: BuilderViewModel?) {
        guard let builderModel else { return }
        builder = BuilderSession(model: builderModel)
    }

    private func doPending() {
        guard let pending = afterSheet else { return }
        afterSheet = nil
        switch pending {
        case .start(let workout):
            openPlayer(workout)
        case .editSteps(let workout):
            openBuilder(model.makeBuilder(starting: workout))
        }
    }
}

/// Shown instead of the list when the store did not open, could not be set up, or could not be read.
/// Nothing is deleted or replaced; the file stays as it is. "Try again" does the same thing once more.
struct StoreErrorView: View {
    let title: String
    let detail: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text("Roundsmith has not changed or deleted anything.")
            Text(detail)
                .font(.footnote)
        } actions: {
            Button("Try again", action: retry)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("storeError.retry")
        }
    }
}
