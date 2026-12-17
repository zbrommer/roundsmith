import SwiftUI
import WorkoutCore

/// How a quick generate form ended, other than by Cancel.
enum QuickOutcome {
    /// The workout was saved; `start` asks for the player once the sheet has gone.
    case saved(Workout, start: Bool)
    /// Nothing was saved: the workout as typed goes to the builder, to be changed step by step there.
    case editSteps(Workout)
}

/// The quick generate form: exercises and timings in, a saved workout out. Cancel asks first once
/// something has been entered.
struct QuickGenerateView: View {
    @Bindable var model: QuickGenerateViewModel
    /// Called just before the sheet closes by anything but Cancel.
    let onDone: (QuickOutcome) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    /// The id of the one wheel row that is open, if any.
    @State private var openWheel: String?
    @State private var asksDiscard = false

    nonisolated enum Field: Hashable {
        case name
        case exercise(UUID)
    }

    var body: some View {
        NavigationStack {
            WheelForm(open: openWheel) {
                Section("Name") {
                    TextField("Workout name", text: $model.form.name)
                        .submitLabel(.done)
                        .focused($focus, equals: .name)
                        .accessibilityIdentifier("quick.name")
                }
                Section {
                    ExerciseRows(list: $model.form.exercises, focus: $focus, field: { Field.exercise($0) }, id: "quick")
                } header: {
                    Text("Exercises")
                } footer: {
                    Text("Drag the handles to change the order. Round 1 uses the first exercise, round 2 the second; the list starts over when it runs out.")
                }
                Section {
                    TimeRow(title: "Work", seconds: $model.form.workSeconds, id: "quick.work", open: $openWheel)
                    TimeRow(title: "Rest", seconds: $model.form.restSeconds, id: "quick.rest", zeroText: "No rest", open: $openWheel)
                    RoundsRow(rounds: $model.form.rounds, exerciseCount: model.form.exercises.names.count,
                              id: "quick.rounds", open: $openWheel)
                } header: {
                    Text("Timing")
                } footer: {
                    Text("Tap a row to set it with the wheel.")
                }
                Section("Optional") {
                    TimeRow(title: "Warm-up", seconds: $model.form.warmUpSeconds, id: "quick.warmUp", zeroText: "None", open: $openWheel)
                    TimeRow(title: "Cool-down", seconds: $model.form.coolDownSeconds, id: "quick.coolDown", zeroText: "None", open: $openWheel)
                }
            }
            // Always in edit mode, which is what puts a drag handle on every exercise row.
            .environment(\.editMode, .constant(.active))
            .scrollDismissesKeyboard(.immediately)
            // One thing at a time: an open wheel closes when a field takes the keyboard, and the
            // keyboard closes when a wheel opens.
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
            .navigationTitle("Quick generate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if model.isDirty {
                            asksDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("quick.cancel")
                }
                // Nothing is saved here: the workout as typed opens in the builder, which saves it.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit steps") {
                        guard let workout = model.handOver() else { return }
                        onDone(.editSteps(workout))
                        dismiss()
                    }
                    .disabled(model.hasEnded)
                    .accessibilityLabel("Edit steps first")
                    .accessibilityIdentifier("quick.editSteps")
                }
            }
            .safeAreaInset(edge: .bottom) {
                actionBar
            }
            // The builder's question, in the builder's words. An alert shows both answers.
            .alert("Discard changes?", isPresented: $asksDiscard) {
                Button("Discard changes", role: .destructive) {
                    dismiss()
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("What you entered here has not been saved.")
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
        // Swiping the sheet down would close it without asking, so it is held while there is something
        // to lose. Cancel is then the way out, and it asks.
        .interactiveDismissDisabled(model.isDirty)
    }

    // MARK: Parts

    /// The live total, what is wrong (after a refused save), and the two ways to save. Pinned to the
    /// bottom so it is on screen whatever the form is scrolled to; with the keyboard up it sits on top of
    /// the keyboard. Nothing in it closes the keyboard: Return does, and so does dragging the form.
    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.summary)
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityIdentifier("quick.summary")
            ForEach(model.messages, id: \.self) { message in
                IssueLabel(message: message, id: "quick.issue")
            }
            HStack(spacing: 12) {
                Button {
                    save(start: false)
                } label: {
                    Text("Save")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("quick.save")
                Button {
                    save(start: true)
                } label: {
                    Text("Save and start")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("quick.saveAndStart")
            }
            .disabled(model.hasEnded)
        }
        .padding()
        .background(.bar)
    }

    // MARK: Actions

    private func save(start: Bool) {
        guard let workout = model.save() else { return }
        onDone(.saved(workout, start: start))
        dismiss()
    }
}
