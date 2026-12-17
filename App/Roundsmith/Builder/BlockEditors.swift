import SwiftUI
import WorkoutCore

/// The bar pinned to the bottom of an editor: what the block is now, what is wrong with it (after a
/// refused save), and the button that closes the keyboard.
private struct EditorBar: View {
    let summary: String
    let messages: [String]
    let hasKeyboard: Bool
    let closeKeyboard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(summary)
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityIdentifier("editor.summary")
                Spacer(minLength: 8)
                KeyboardDoneButton(isShown: hasKeyboard, close: closeKeyboard)
            }
            ForEach(messages, id: \.self) { message in
                IssueLabel(message: message, id: "editor.issue")
            }
        }
        .padding()
        .background(.bar)
    }
}

/// One step: name, kind, time and an optional tip. Every change goes into the builder's draft at once;
/// going back keeps it, and only the builder's Save writes anything.
struct StepEditorView: View {
    let model: BuilderViewModel
    let id: UUID

    @State private var form: StepForm
    @FocusState private var focus: Field?

    nonisolated enum Field: Hashable {
        case name, minutes, seconds, tip
    }

    init(model: BuilderViewModel, id: UUID, step: WorkoutStep) {
        self.model = model
        self.id = id
        _form = State(initialValue: StepForm(step))
    }

    var body: some View {
        Form {
            Section {
                TextField(form.kind.defaultName, text: $form.name)
                    .focused($focus, equals: .name)
                    .accessibilityLabel("Step name")
                    .accessibilityIdentifier("step.name")
            } header: {
                Text("Name")
            } footer: {
                Text("Left empty, the step is called \(form.kind.defaultName).")
            }
            Section("Kind") {
                Picker("Kind", selection: $form.kind) {
                    ForEach(StepKind.allCases, id: \.self) { kind in
                        Text(BuilderViewModel.word(for: kind)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("step.kind")
            }
            Section {
                TimeRow(title: "Time", minutes: $form.time.minutes, seconds: $form.time.seconds,
                        minutesField: Field.minutes, secondsField: Field.seconds, focus: $focus, id: "step")
            } footer: {
                Text("Minutes and seconds are added: 90 seconds is a minute and a half.")
            }
            Section {
                TextField("Optional", text: $form.tip)
                    .focused($focus, equals: .tip)
                    .accessibilityLabel("Tip")
                    .accessibilityIdentifier("step.tip")
            } header: {
                Text("Tip")
            } footer: {
                Text("A short reminder shown on screen while the step runs.")
            }
        }
        .navigationTitle("Step")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            EditorBar(summary: summary, messages: model.messages(for: id), hasKeyboard: focus != nil) {
                focus = nil
            }
        }
        .onChange(of: form) { _, changed in
            model.update(id, to: .step(changed.step))
        }
    }

    /// "WORK · Plank · 0:45"
    private var summary: String {
        let step = form.step
        return "\(StepPalette.label(for: step.kind)) · \(step.name) · \(TimeText.clock(step.seconds))"
    }
}

/// One repeat block: rounds, work and rest times, and the exercises in round order. Every change goes
/// into the builder's draft at once.
struct RepeatEditorView: View {
    let model: BuilderViewModel
    let id: UUID

    @State private var form: RepeatForm
    @State private var editMode: EditMode = .inactive
    @FocusState private var focus: Field?

    nonisolated enum Field: Hashable {
        case rounds, workMinutes, workSeconds, restMinutes, restSeconds
        case exercise(UUID)
    }

    init(model: BuilderViewModel, id: UUID, block: RepeatBlock) {
        self.model = model
        self.id = id
        _form = State(initialValue: RepeatForm(block))
    }

    var body: some View {
        Form {
            Section {
                NumberRow(title: "Rounds", text: $form.rounds, placeholder: String(max(form.names.count, 1)), unit: nil,
                          field: Field.rounds, focus: $focus, id: "repeat.rounds")
                TimeRow(title: "Work", minutes: $form.work.minutes, seconds: $form.work.seconds,
                        minutesField: Field.workMinutes, secondsField: Field.workSeconds, focus: $focus, id: "repeat.work")
                TimeRow(title: "Rest", minutes: $form.rest.minutes, seconds: $form.rest.seconds,
                        minutesField: Field.restMinutes, secondsField: Field.restSeconds, focus: $focus, id: "repeat.rest")
            } header: {
                Text("Timing")
            } footer: {
                Text("Rest 0 means no rest between rounds. Leave rounds empty for one round per exercise.")
            }
            Section {
                ForEach(Array(form.exercises.enumerated()), id: \.element.id) { index, exercise in
                    TextField("Exercise \(index + 1)", text: name(of: exercise.id))
                        .autocorrectionDisabled()
                        .focused($focus, equals: .exercise(exercise.id))
                        .accessibilityLabel("Exercise \(index + 1)")
                        .accessibilityIdentifier("repeat.exercise.\(index)")
                }
                .onMove { offsets, target in
                    form.moveExercises(fromOffsets: offsets, toOffset: target)
                }
                .onDelete { offsets in
                    form.deleteExercises(atOffsets: offsets)
                }
                Button {
                    addExercise()
                } label: {
                    Label("Add exercise", systemImage: "plus")
                }
                .accessibilityIdentifier("repeat.addExercise")
            } header: {
                HStack {
                    Text("Exercises")
                    Spacer()
                    if form.exercises.count > 1 || editMode.isEditing {
                        Button(editMode.isEditing ? "Finish reordering" : "Reorder") {
                            withAnimation {
                                editMode = editMode.isEditing ? .inactive : .active
                            }
                        }
                        .font(.subheadline)
                        .accessibilityIdentifier("repeat.reorder")
                    }
                }
            } footer: {
                Text("Round 1 uses the first exercise, round 2 the second; the list starts over when it runs out. One exercise means the same one every round.")
            }
        }
        .environment(\.editMode, $editMode)
        .navigationTitle("Repeat block")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            EditorBar(summary: summary, messages: model.messages(for: id), hasKeyboard: focus != nil) {
                focus = nil
            }
        }
        .onChange(of: form) { _, changed in
            model.update(id, to: .repeating(changed.block))
        }
    }

    /// "6 rounds · 0:30 work · 1:30 rest · 10:30"
    private var summary: String {
        let block = form.block
        return "\(BuilderViewModel.repeatLine(block)) · \(BuilderViewModel.total(of: .repeating(block)))"
    }

    /// The text of one exercise field, found by identity so it stays right when the fields move.
    private func name(of exercise: UUID) -> Binding<String> {
        Binding(
            get: { form.exercises.first { $0.id == exercise }?.name ?? "" },
            set: { typed in
                if let index = form.exercises.firstIndex(where: { $0.id == exercise }) {
                    form.exercises[index].name = typed
                }
            }
        )
    }

    /// Adds an empty field and, once it is on screen, gives it the keyboard.
    private func addExercise() {
        let added = form.addExercise()
        Task { @MainActor in
            focus = .exercise(added)
        }
    }
}
