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
    /// the keyboard. While a field has the keyboard it also holds the Done button that closes it (the
    /// number pad has no key for that). Done is here and not in a keyboard toolbar, so the form has one
    /// bar above the keyboard, not two.
    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.summary)
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityIdentifier("quick.summary")
                Spacer(minLength: 8)
                if focus != nil {
                    Button("Done") {
                        focus = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Done, close the keyboard")
                    .accessibilityIdentifier("keyboard.done")
                }
            }
            // As tall with the Done button as without it, so the bar does not jump when it appears.
            .frame(minHeight: 34)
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

    private func numberField(_ text: Binding<String>, placeholder: String, label: String, field: Field, id: String) -> some View {
        NumberField(text: text, placeholder: placeholder, label: label, id: id, field: field, focus: $focus)
    }

    // MARK: Actions

    private func save(start: Bool) {
        guard let workout = model.save() else { return }
        onSaved(workout, start)
        dismiss()
    }
}

/// A number-pad field that keeps digits only.
///
/// When the field gets the keyboard, everything in it is selected, so typing replaces the old number and
/// one press of delete clears it. Without that, a tap on a field that holds "30" can leave the caret in
/// front of the digits: delete then does nothing and typing 45 gives "4530". A second tap in the field
/// places the caret as usual.
private struct NumberField: View {
    @Binding var text: String
    let placeholder: String
    let label: String
    let id: String
    let field: QuickGenerateView.Field
    let focus: FocusState<QuickGenerateView.Field?>.Binding

    @State private var selection: TextSelection?

    var body: some View {
        TextField(
            text: $text,
            selection: $selection,
            prompt: Text(placeholder),
            axis: .horizontal
        ) {
            Text(label)
        }
        .keyboardType(.numberPad)
        .multilineTextAlignment(.trailing)
        .frame(width: 64)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .focused(focus, equals: field)
        // Digits only (a paste can bring anything). The field and the form hold the same text, and the
        // caret goes to the end of what is left.
        .onChange(of: text) { _, typed in
            let digits = QuickForm.digits(typed)
            if digits != typed {
                text = digits
                selection = TextSelection(insertionPoint: digits.endIndex)
            }
        }
        // Runs again each time the field gets or loses the keyboard; the wait ends early when it does.
        .task(id: focus.wrappedValue == field) {
            guard focus.wrappedValue == field else { return }
            selectAll()
            // Once more a moment later: the tap that gave the field the keyboard also places a caret,
            // and that can land after the selection above. Not when the text changed in between.
            let held = text
            do {
                try await Task.sleep(for: .milliseconds(80))
            } catch {
                return
            }
            if text == held {
                selectAll()
            }
        }
    }

    private func selectAll() {
        let held = text
        guard !held.isEmpty else { return }
        selection = TextSelection(range: held.startIndex..<held.endIndex)
    }
}
