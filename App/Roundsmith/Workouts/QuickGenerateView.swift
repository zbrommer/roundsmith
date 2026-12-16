import SwiftUI
import WorkoutCore

/// The quick generate form: exercises and timings in, a saved workout out.
struct QuickGenerateView: View {
    @Bindable var model: QuickGenerateViewModel
    /// Called after a save, with the workout and whether to start it once this sheet has gone.
    let onSaved: (Workout, Bool) -> Void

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
                    timeRow("Work", minutes: $model.form.workMinutes, seconds: $model.form.workSeconds,
                            minutesField: .workMinutes, secondsField: .workSeconds, id: "quick.work")
                    timeRow("Rest", minutes: $model.form.restMinutes, seconds: $model.form.restSeconds,
                            minutesField: .restMinutes, secondsField: .restSeconds, id: "quick.rest")
                    numberRow("Rounds", text: $model.form.rounds, placeholder: model.roundsPlaceholder, unit: nil,
                              field: .rounds, id: "quick.rounds")
                } header: {
                    Text("Timing")
                } footer: {
                    Text("Rest 0 means no rest between rounds. Leave rounds empty for one round per exercise.")
                }
                Section {
                    numberRow("Warm-up", text: $model.form.warmUpMinutes, placeholder: "0", unit: "min",
                              field: .warmUp, id: "quick.warmUp")
                    numberRow("Cool-down", text: $model.form.coolDownMinutes, placeholder: "0", unit: "min",
                              field: .coolDown, id: "quick.coolDown")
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
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focus = nil
                    }
                    .accessibilityIdentifier("keyboard.done")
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
    /// bottom so it is on screen whatever the form is scrolled to.
    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.summary)
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityIdentifier("quick.summary")
            ForEach(model.messages, id: \.self) { message in
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.red)
                    .accessibilityIdentifier("quick.issue")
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
            .disabled(model.isSaved)
        }
        .padding()
        .background(.bar)
    }

    private func timeRow(
        _ title: String, minutes: Binding<String>, seconds: Binding<String>,
        minutesField: Field, secondsField: Field, id: String
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer()
            numberField(minutes, placeholder: "0", label: "\(title) minutes", field: minutesField, id: "\(id).minutes")
            Text("min")
                .foregroundStyle(Color.secondary)
            numberField(seconds, placeholder: "0", label: "\(title) seconds", field: secondsField, id: "\(id).seconds")
            Text("sec")
                .foregroundStyle(Color.secondary)
        }
    }

    private func numberRow(
        _ title: String, text: Binding<String>, placeholder: String, unit: String?, field: Field, id: String
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer()
            numberField(text, placeholder: placeholder, label: title, field: field, id: id)
            if let unit {
                Text(unit)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    /// A number-pad field that keeps digits only.
    private func numberField(_ text: Binding<String>, placeholder: String, label: String, field: Field, id: String) -> some View {
        TextField(placeholder, text: Binding(
            get: { text.wrappedValue },
            set: { text.wrappedValue = QuickForm.digits($0) }
        ))
        .keyboardType(.numberPad)
        .multilineTextAlignment(.trailing)
        .frame(width: 64)
        .focused($focus, equals: field)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: Actions

    private func save(start: Bool) {
        guard let workout = model.save() else { return }
        onSaved(workout, start)
        dismiss()
    }
}
