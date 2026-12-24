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
/// and deletes it; "New workout" at the bottom makes one, in the builder or with the quick generate form;
/// the button at the top opens Settings.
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
            .background(Theme.ground.color)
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
                        Label("Settings", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("list.settings")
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
            ForEach(model.rows) { row in
                rowView(row)
                    .plainRow(top: 10, bottom: 14)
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
        }
        .plainList()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            newWorkoutButton
        }
    }

    /// Two ways to make a workout, behind one button.
    private var newWorkoutButton: some View {
        Menu {
            Button {
                openBuilder(model.makeBuilder())
            } label: {
                Label("Step by step", systemImage: "list.bullet")
            }
            Button {
                openQuickGenerate()
            } label: {
                Label("Quick generate", systemImage: "bolt")
            }
        } label: {
            WideLabel(title: "New workout", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(BlockButtonStyle.main)
        .accessibilityIdentifier("list.add")
        .pinnedBar()
    }

    /// Room for the "…" button in the top right corner of a row.
    private static let menuWidth: CGFloat = 44

    @ViewBuilder
    private func rowView(_ row: StoredWorkout) -> some View {
        switch row.content {
        case .workout(let workout):
            // The whole row opens the player. The menu lies on top of its corner, not inside the button,
            // so the two are separate targets.
            Button {
                openPlayer(workout)
            } label: {
                WorkoutRowLabel(name: row.name, plan: workout.expanded(), menuWidth: Self.menuWidth)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("workout.\(row.name)")
            .overlay(alignment: .topTrailing) {
                rowMenu(row)
            }
        case .unreadable(let reason):
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name)
                        .font(.title3.weight(.bold))
                    Label(WorkoutListViewModel.explanation(of: reason), systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.quiet.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("workout.unreadable.\(row.name)")
                rowMenu(row)
            }
        }
    }

    private func rowMenu(_ row: StoredWorkout) -> some View {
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
            MoreLabel()
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("More for \(row.name)")
        .accessibilityIdentifier("workout.menu.\(row.name)")
    }

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                GhostStrip()
                    .frame(height: 62)
                    .padding(.bottom, 20)
                Text("No workouts yet")
                    .font(.title.weight(.heavy))
                    .accessibilityAddTraits(.isHeader)
                Text("Type your exercises and timings, and Roundsmith builds the workout.")
                    .font(.title3)
                    .foregroundStyle(Theme.quiet.color)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 24)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Theme.text.color)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                Button {
                    openQuickGenerate()
                } label: {
                    WideLabel(title: "Quick generate", large: true)
                }
                .buttonStyle(BlockButtonStyle.go)
                .accessibilityIdentifier("empty.quick")
                HStack(spacing: 10) {
                    Button {
                        openBuilder(model.makeBuilder())
                    } label: {
                        WideLabel(title: "Step by step")
                    }
                    .accessibilityIdentifier("empty.new")
                    Button {
                        model.addStarters()
                    } label: {
                        WideLabel(title: "Add starters")
                    }
                    .accessibilityLabel("Add the starter workouts")
                    .accessibilityIdentifier("empty.starters")
                }
                .buttonStyle(BlockButtonStyle.quiet)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 8)
        }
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

/// What a readable row shows: the name, what the rounds are, the total, and the workout as a strip.
private struct WorkoutRowLabel: View {
    let name: String
    let plan: ExpandedWorkout
    let menuWidth: CGFloat

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // At the accessibility sizes the total goes under the words, which then have the row's width.
            let layout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.title3.weight(.bold))
                    Text(WorkoutListViewModel.detail(of: plan))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Theme.quiet.color)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                FigureText(TimeText.clock(plan.totalSeconds), size: 34)
                    .layoutPriority(1)
            }
            .padding(.trailing, menuWidth)
            WorkoutStrip(steps: plan.steps)
                .frame(height: 14)
        }
        .foregroundStyle(Theme.text.color)
        .contentShape(Rectangle())
    }
}

/// The "…" of a row's menu, drawn at the row's right edge with a full-size touch area.
struct MoreLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.title3.weight(.bold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(Theme.quiet.color)
            .frame(width: 44, height: 44, alignment: .trailing)
            .contentShape(Rectangle())
    }
}

/// The strip of a workout that does not exist yet.
private struct GhostStrip: View {
    private static let lengths = [10, 7, 13, 7, 13, 7, 13, 10]

    var body: some View {
        Canvas { context, size in
            for segment in StripLayout.segments(lengths: Self.lengths, width: size.width, gap: 6) {
                let frame = CGRect(x: segment.x, y: 0, width: segment.width, height: size.height).insetBy(dx: 1, dy: 1)
                context.stroke(Path(roundedRect: frame, cornerRadius: 9), with: .color(Theme.quiet.color),
                               style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Shown instead of the list when the store did not open, could not be set up, or could not be read.
/// Nothing is deleted or replaced; the file stays as it is. "Try again" does the same thing once more.
struct StoreErrorView: View {
    let title: String
    let detail: String
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 48, weight: .semibold))
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title.weight(.heavy))
                    .accessibilityAddTraits(.isHeader)
                Text("Roundsmith has not changed or deleted anything.")
                    .font(.title3)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet.color)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 24)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Theme.text.color)
        .background(Theme.ground.color)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: retry) {
                WideLabel(title: "Try again")
            }
            .buttonStyle(BlockButtonStyle.main)
            .accessibilityIdentifier("storeError.retry")
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 8)
        }
    }
}
