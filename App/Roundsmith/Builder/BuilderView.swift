import SwiftUI
import WorkoutCore

/// One open builder. Made when New or Edit is chosen, so its view model is made once.
struct BuilderSession: Identifiable {
    let id = UUID()
    let model: BuilderViewModel
}

/// The builder: the workout's name and its blocks, in order. A tap on a block opens its editor; the
/// row's menu copies, moves and deletes it; "Reorder" switches on the drag handles. A deleted block can be
/// brought back with Undo. Nothing is saved until Save, and Cancel asks first when there is something to
/// lose.
struct BuilderView: View {
    @Bindable var model: BuilderViewModel
    /// Called with the workout once it has been saved, just before the builder closes.
    let onSaved: (Workout) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var editing: UUID?
    @State private var editMode: EditMode = .inactive
    @State private var asksDiscard = false

    var body: some View {
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 8) {
                    NamedField(title: "Name", focus: { nameFocused = true }) {
                        TextField("Workout name", text: $model.draft.name)
                            .submitLabel(.done)
                            .focused($nameFocused)
                            .accessibilityIdentifier("builder.name")
                    }
                    ForEach(model.workoutMessages, id: \.self) { message in
                        IssueLabel(message: message, id: "builder.issue")
                    }
                }
                .plainRow()
                HStack {
                    PartHeading(title: "Steps")
                    if model.draft.items.count > 1 || editMode.isEditing {
                        Button(editMode.isEditing ? "Finish reordering" : "Reorder") {
                            withAnimation {
                                editMode = editMode.isEditing ? .inactive : .active
                            }
                        }
                        .font(.headline)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("builder.reorder")
                    }
                }
                .plainRow(top: 14, bottom: 0)
                ForEach(Array(model.draft.items.enumerated()), id: \.element.id) { index, item in
                    row(item, at: index)
                        .plainRow(top: 8, bottom: 8)
                }
                .onMove { offsets, target in
                    model.move(fromOffsets: offsets, toOffset: target)
                }
                .onDelete { offsets in
                    model.deleteBlocks(atOffsets: offsets)
                }
                HStack(spacing: 10) {
                    Button {
                        openEditor(model.addStep())
                    } label: {
                        WideLabel(title: "Step", systemImage: "plus")
                    }
                    .accessibilityLabel("Add step")
                    .accessibilityIdentifier("builder.addStep")
                    Button {
                        openEditor(model.addRepeat())
                    } label: {
                        WideLabel(title: "Repeat block", systemImage: "repeat")
                    }
                    .accessibilityLabel("Add repeat block")
                    .accessibilityIdentifier("builder.addRepeat")
                }
                .buttonStyle(BlockButtonStyle.quiet)
                .plainRow(top: 10)
                NoteText(text: "A repeat block is rounds of work and rest, with a different exercise each round if you like.")
                    .plainRow(bottom: 16)
            }
            .plainList()
            .environment(\.editMode, $editMode)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        cancel()
                    }
                    .accessibilityIdentifier("builder.cancel")
                }
            }
            .navigationDestination(item: $editing) { id in
                editor(for: id)
            }
            // VoiceOver says what was deleted and that it can be undone; the bar itself appears at the
            // bottom of the screen, away from where the reader was.
            // Every delete is announced, also one that reads like the one before it.
            .onChange(of: model.deleteCount) {
                if let line = model.undoLine {
                    AccessibilityNotification.Announcement("\(line). Undo is at the bottom of the screen.").post()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionBar
            }
            // An alert, not a confirmation dialog: a dialog can be drawn as a popover that shows only the
            // destructive choice, and both choices have to be on screen.
            .alert("Discard changes?", isPresented: $asksDiscard) {
                Button("Discard changes", role: .destructive) {
                    dismiss()
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("What you changed here has not been saved.")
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
        .interactiveDismissDisabled(model.isDirty)
    }

    // MARK: Parts

    private func row(_ item: WorkoutDraft.Item, at index: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                openEditor(item.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    BlockSummary(block: item.block)
                        .padding(.trailing, 4)
                    ForEach(model.messages(for: item.id), id: \.self) { message in
                        IssueLabel(message: message, id: "builder.issue")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(([BuilderViewModel.spoken(item.block)] + model.messages(for: item.id)).joined(separator: ", "))
            .accessibilityIdentifier("block.\(index)")
            Menu {
                Button {
                    openEditor(item.id)
                } label: {
                    Label(Self.editTitle(for: item.block), systemImage: "pencil")
                }
                Button {
                    model.duplicate(item.id)
                } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
                Button {
                    model.moveUp(item.id)
                } label: {
                    Label("Move up", systemImage: "arrow.up")
                }
                .disabled(!model.draft.canMoveUp(item.id))
                Button {
                    model.moveDown(item.id)
                } label: {
                    Label("Move down", systemImage: "arrow.down")
                }
                .disabled(!model.draft.canMoveDown(item.id))
                // In a section of its own, so Delete does not sit directly under Move down.
                Section {
                    Button(role: .destructive) {
                        model.deleteBlock(item.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            } label: {
                MoreLabel()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More for step \(index + 1)")
            .accessibilityIdentifier("block.menu.\(index)")
        }
    }

    /// The live total, how many problems stand in the way (after a refused save) and Save. Pinned to the
    /// bottom, on top of the keyboard when it is up. Nothing in it closes the keyboard: Return does, and
    /// so does dragging the list.
    private var actionBar: some View {
        let plan = model.draft.workout.expanded()
        return VStack(alignment: .leading, spacing: 12) {
            if let undo = model.undoLine {
                undoBar(undo)
            }
            if let problems = model.problemLine {
                IssueLabel(message: problems, id: "builder.problems")
            }
            TotalAndButtons {
                TotalLine(words: WorkoutListViewModel.stepCount(of: plan), plan: plan, spoken: model.totalLine, id: "builder.total")
                Button {
                    save()
                } label: {
                    WideLabel(title: "Save")
                }
                .buttonStyle(BlockButtonStyle.main)
                .disabled(model.isSaved)
                .accessibilityIdentifier("builder.save")
            }
        }
        .pinnedBar()
    }

    /// Shown after a delete, until the blocks change again: what was deleted and a button that brings it
    /// back. No timer takes it away, so nobody has to race it.
    private func undoBar(_ line: String) -> some View {
        HStack(spacing: 12) {
            Text(line)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("builder.undoLine")
            Button("Undo") {
                model.undoDelete()
                AccessibilityNotification.Announcement("Put back").post()
            }
            .font(.headline)
            .frame(minHeight: 44)
            .accessibilityIdentifier("builder.undo")
        }
        .padding(.horizontal, 16)
        .background(Theme.surface.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func editor(for id: UUID) -> some View {
        switch model.draft.block(id) {
        case .step(let step):
            StepEditorView(model: model, id: id, step: step)
        case .repeating(let block):
            RepeatEditorView(model: model, id: id, block: block)
        case nil:
            Text("This step is no longer in the workout.")
        }
    }

    // MARK: Actions

    private func openEditor(_ id: UUID) {
        nameFocused = false
        editing = id
    }

    /// What the row's menu calls opening the editor: a repeat block is not a step.
    static func editTitle(for block: WorkoutBlock) -> String {
        switch block {
        case .step: "Edit step"
        case .repeating: "Edit repeat block"
        }
    }

    private func save() {
        guard let workout = model.save() else { return }
        onSaved(workout)
        dismiss()
    }

    private func cancel() {
        if model.isDirty {
            asksDiscard = true
        } else {
            dismiss()
        }
    }
}

/// What a block is: a tile with its time (a repeat block: its rounds, orange over mint) and two lines of
/// words. The kind is always a word beside its colour, never the colour alone.
struct BlockSummary: View {
    let block: WorkoutBlock

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // At the accessibility sizes the words go under the tile, where they have the row's width.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 14))
        layout {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text.color)
                Text(detail)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.quiet.color)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: String {
        switch block {
        case .step(let step): step.name
        case .repeating(let repeatBlock): BuilderViewModel.exerciseLine(repeatBlock)
        }
    }

    private var detail: String {
        switch block {
        case .step(let step): BuilderViewModel.word(for: step.kind)
        case .repeating(let repeatBlock): BuilderViewModel.timingLine(repeatBlock)
        }
    }

    private var tile: some View {
        VStack(spacing: 0) {
            FigureText(figure, size: 30)
                .foregroundStyle(StepPalette.ink.color)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ground)
            if case .repeating(let repeatBlock) = block, repeatBlock.restSeconds > 0 {
                StepPalette.color(for: .rest)
                    .frame(height: 16)
            }
        }
        .frame(width: 78, height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var figure: String {
        switch block {
        case .step(let step): TimeText.clock(step.seconds)
        case .repeating(let repeatBlock): "\(repeatBlock.rounds)\u{00D7}"
        }
    }

    private var ground: Color {
        switch block {
        case .step(let step): StepPalette.color(for: step.kind)
        case .repeating: StepPalette.color(for: .work)
        }
    }
}
