import SwiftUI
import WorkoutCore

/// The bar pinned to the bottom of an editor: what the block is now and what is wrong with it (after a
/// refused save).
private struct EditorBar: View {
    let summary: String
    let messages: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(summary)
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityIdentifier("editor.summary")
            ForEach(messages, id: \.self) { message in
                IssueLabel(message: message, id: "editor.issue")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    @State private var openWheel: String?
    @FocusState private var focus: Field?

    nonisolated enum Field: Hashable {
        case name, tip
    }

    init(model: BuilderViewModel, id: UUID, step: WorkoutStep) {
        self.model = model
        self.id = id
        _form = State(initialValue: StepForm(step))
    }

    var body: some View {
        WheelForm(open: openWheel) {
            Section {
                TextField(form.kind.defaultName, text: $form.name)
                    .submitLabel(.done)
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
                TimeRow(title: "Time", seconds: $form.seconds, id: "step.time", open: $openWheel)
            } footer: {
                Text("Tap the row to set the time with the wheels.")
            }
            Section {
                TextField("Optional", text: $form.tip)
                    .submitLabel(.done)
                    .focused($focus, equals: .tip)
                    .accessibilityLabel("Tip")
                    .accessibilityIdentifier("step.tip")
            } header: {
                Text("Tip")
            } footer: {
                Text("A short reminder shown on screen while the step runs.")
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Step")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            EditorBar(summary: summary, messages: model.messages(for: id))
        }
        .onChange(of: form) { _, changed in
            model.update(id, to: .step(changed.step))
        }
        .onChange(of: focus) { _, field in
            if field != nil {
                openWheel = nil
            }
        }
        .onChange(of: openWheel) { _, wheel in
            if wheel != nil {
                focus = nil
            }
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
    @State private var openWheel: String?
    @FocusState private var focus: Field?

    nonisolated enum Field: Hashable {
        case exercise(UUID)
    }

    init(model: BuilderViewModel, id: UUID, block: RepeatBlock) {
        self.model = model
        self.id = id
        _form = State(initialValue: RepeatForm(block))
    }

    var body: some View {
        WheelForm(open: openWheel) {
            Section {
                RoundsRow(rounds: $form.rounds, exerciseCount: form.exercises.names.count, id: "repeat.rounds", open: $openWheel)
                TimeRow(title: "Work", seconds: $form.workSeconds, id: "repeat.work", open: $openWheel)
                TimeRow(title: "Rest", seconds: $form.restSeconds, id: "repeat.rest", zeroText: "No rest", open: $openWheel)
            } header: {
                Text("Timing")
            } footer: {
                Text("Tap a row to set it with the wheel.")
            }
            Section {
                ExerciseRows(list: $form.exercises, focus: $focus, field: { Field.exercise($0) }, id: "repeat")
            } header: {
                Text("Exercises")
            } footer: {
                Text("Drag the handles to change the order. Round 1 uses the first exercise, round 2 the second; the list starts over when it runs out. One exercise means the same one every round.")
            }
        }
        // Always in edit mode, which is what puts a drag handle on every exercise row.
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Repeat block")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            EditorBar(summary: summary, messages: model.messages(for: id))
        }
        .onChange(of: form) { _, changed in
            model.update(id, to: .repeating(changed.block))
        }
        .onChange(of: focus) { _, field in
            if field != nil {
                openWheel = nil
            }
        }
        .onChange(of: openWheel) { _, wheel in
            if wheel != nil {
                focus = nil
            }
        }
    }

    /// "6 rounds · 0:30 work · 1:30 rest · 10:30"
    private var summary: String {
        let block = form.block
        return "\(BuilderViewModel.repeatLine(block)) · \(BuilderViewModel.total(of: .repeating(block)))"
    }
}
