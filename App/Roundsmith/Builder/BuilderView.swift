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
                Section("Name") {
                    TextField("Workout name", text: $model.draft.name)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .accessibilityIdentifier("builder.name")
                    ForEach(model.workoutMessages, id: \.self) { message in
                        IssueLabel(message: message, id: "builder.issue")
                    }
                }
                Section {
                    ForEach(Array(model.draft.items.enumerated()), id: \.element.id) { index, item in
                        row(item, at: index)
                    }
                    .onMove { offsets, target in
                        model.move(fromOffsets: offsets, toOffset: target)
                    }
                    .onDelete { offsets in
                        model.deleteBlocks(atOffsets: offsets)
                    }
                    Button {
                        openEditor(model.addStep())
                    } label: {
                        Label("Add step", systemImage: "plus")
                    }
                    .accessibilityIdentifier("builder.addStep")
                    Button {
                        openEditor(model.addRepeat())
                    } label: {
                        Label("Add repeat block", systemImage: "repeat")
                    }
                    .accessibilityIdentifier("builder.addRepeat")
                } header: {
                    HStack {
                        Text("Steps")
                        Spacer()
                        if model.draft.items.count > 1 || editMode.isEditing {
                            Button(editMode.isEditing ? "Finish reordering" : "Reorder") {
                                withAnimation {
                                    editMode = editMode.isEditing ? .inactive : .active
                                }
                            }
                            .font(.subheadline)
                            .accessibilityIdentifier("builder.reorder")
                        }
                    }
                } footer: {
                    Text("A step is one timed thing. A repeat block is rounds of work and rest, with a different exercise each round if you like.")
                }
            }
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
            .safeAreaInset(edge: .bottom) {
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
                    ForEach(model.messages(for: item.id), id: \.self) { message in
                        IssueLabel(message: message, id: "builder.issue")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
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
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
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
        VStack(alignment: .leading, spacing: 12) {
            if let undo = model.undoLine {
                undoBar(undo)
            }
            Text(model.totalLine)
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityIdentifier("builder.total")
            if let problems = model.problemLine {
                IssueLabel(message: problems, id: "builder.problems")
            }
            Button {
                save()
            } label: {
                Text("Save")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isSaved)
            .accessibilityIdentifier("builder.save")
        }
        .padding()
        .background(.bar)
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
            .buttonStyle(.bordered)
            .accessibilityIdentifier("builder.undo")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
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

/// What a block is, in two or three lines: for a step its name, kind and time; for a repeat block its
/// exercises, its rounds and timings, and how long it runs. The kind is a word on its colour, never the
/// colour alone.
struct BlockSummary: View {
    let block: WorkoutBlock

    var body: some View {
        switch block {
        case .step(let step):
            VStack(alignment: .leading, spacing: 4) {
                Text(step.name)
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    chip(StepPalette.label(for: step.kind), ink: StepPalette.ink, ground: StepPalette.rgb(for: step.kind))
                    Text(TimeText.clock(step.seconds))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                }
            }
        case .repeating(let repeatBlock):
            VStack(alignment: .leading, spacing: 4) {
                Text(BuilderViewModel.exerciseLine(repeatBlock))
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    chip("REPEAT", ink: StepPalette.white, ground: StepPalette.pausedLevel)
                    Text(BuilderViewModel.total(of: block))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                }
                Text(BuilderViewModel.repeatLine(repeatBlock))
                    .multilineTextAlignment(.leading)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    private func chip(_ word: String, ink: StepPalette.RGB, ground: StepPalette.RGB) -> some View {
        Text(word)
            .font(.caption.weight(.bold))
            .foregroundStyle(ink.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(ground.color, in: Capsule())
    }
}
