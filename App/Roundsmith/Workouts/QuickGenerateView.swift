import SwiftUI
import WorkoutCore

/// How a quick generate form ended, other than by Cancel.
enum QuickOutcome {
    /// The workout was saved; `start` asks for the player once the sheet has gone.
    case saved(Workout, start: Bool)
    /// Nothing was saved: the workout as typed goes to the builder, to be changed step by step there.
    case editSteps(Workout)
}

/// The quick generate form: exercises and timings in, a saved workout out.
struct QuickGenerateView: View {
    @Bindable var model: QuickGenerateViewModel
    /// Called just before the sheet closes by anything but Cancel.
    let onDone: (QuickOutcome) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?

    nonisolated enum Field: Hashable {
        case name, exercises, workMinutes, workSeconds, restMinutes, restSeconds, rounds, warmUp, coolDown
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Workout name", text: $model.form.name)
                        .focused($focus, equals: .name)
                        .accessibilityIdentifier("quick.name")
                }
                Section {
                    TextEditor(text: $model.form.exercisesText)
                        .frame(minHeight: 110)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .exercises)
                        .accessibilityLabel("Exercises, one per line")
                        .accessibilityIdentifier("quick.exercises")
                } header: {
                    Text("Exercises")
                } footer: {
                    Text("One per line. Round 1 uses the first exercise, round 2 the second; the list starts over when it runs out.")
                }
                Section {
                    TimeRow(title: "Work", minutes: $model.form.workMinutes, seconds: $model.form.workSeconds,
                            minutesField: Field.workMinutes, secondsField: Field.workSeconds, focus: $focus, id: "quick.work")
                    TimeRow(title: "Rest", minutes: $model.form.restMinutes, seconds: $model.form.restSeconds,
                            minutesField: Field.restMinutes, secondsField: Field.restSeconds, focus: $focus, id: "quick.rest")
                    NumberRow(title: "Rounds", text: $model.form.rounds, placeholder: model.roundsPlaceholder, unit: nil,
                              field: Field.rounds, focus: $focus, id: "quick.rounds")
                } header: {
                    Text("Timing")
                } footer: {
                    Text("Rest 0 means no rest between rounds. Leave rounds empty for one round per exercise.")
                }
                Section {
                    NumberRow(title: "Warm-up", text: $model.form.warmUpMinutes, placeholder: "0", unit: "min",
                              field: Field.warmUp, focus: $focus, id: "quick.warmUp")
                    NumberRow(title: "Cool-down", text: $model.form.coolDownMinutes, placeholder: "0", unit: "min",
                              field: Field.coolDown, focus: $focus, id: "quick.coolDown")
                } header: {
                    Text("Optional")
                } footer: {
                    Text("0 or empty means none.")
                }
            }
            .navigationTitle("Quick generate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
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
            .alert(
                "That did not work",
                isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    // MARK: Parts

    /// The live total, what is wrong (after a refused save), and the two ways to save. Pinned to the
    /// bottom so it is on screen whatever the form is scrolled to; with the keyboard up it sits on top of
    /// the keyboard. It also holds the Done button that closes the keyboard (`KeyboardDoneButton`), in
    /// this bar and not in a keyboard toolbar, so the form has one bar above the keyboard, not two.
    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.summary)
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityIdentifier("quick.summary")
                Spacer(minLength: 8)
                KeyboardDoneButton(isShown: focus != nil) {
                    focus = nil
                }
            }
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
