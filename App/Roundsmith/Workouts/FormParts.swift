import SwiftUI
import WorkoutCore

/// A number-pad field that keeps digits only. The quick generate form and the builder's editors all use
/// this one, so a duration field behaves the same wherever it is.
///
/// When the field gets the keyboard, everything in it is selected, so typing replaces the old number and
/// one press of delete clears it. Without that, a tap on a field that holds "30" can leave the caret in
/// front of the digits: delete then does nothing and typing 45 gives "4530". A second tap in the field
/// places the caret as usual.
struct NumberField<Field: Hashable>: View {
    @Binding var text: String
    let placeholder: String
    let label: String
    let id: String
    let field: Field
    let focus: FocusState<Field?>.Binding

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

/// A row with one number field: "Rounds  [ 3 ]" or "Warm-up  [ 0 ] min".
struct NumberRow<Field: Hashable>: View {
    let title: String
    @Binding var text: String
    let placeholder: String
    let unit: String?
    let field: Field
    let focus: FocusState<Field?>.Binding
    let id: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer()
            NumberField(text: $text, placeholder: placeholder, label: title, id: id, field: field, focus: focus)
            if let unit {
                Text(unit)
                    .foregroundStyle(Color.secondary)
            }
        }
    }
}

/// A time as a minutes field and a seconds field: "Work  [ 0 ] min [ 30 ] sec". The two are added, so 90
/// in the seconds field is a minute and a half. The fields are `<id>.minutes` and `<id>.seconds`.
struct TimeRow<Field: Hashable>: View {
    let title: String
    @Binding var minutes: String
    @Binding var seconds: String
    let minutesField: Field
    let secondsField: Field
    let focus: FocusState<Field?>.Binding
    let id: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer()
            NumberField(text: $minutes, placeholder: "0", label: "\(title) minutes", id: "\(id).minutes",
                        field: minutesField, focus: focus)
            Text("min")
                .foregroundStyle(Color.secondary)
            NumberField(text: $seconds, placeholder: "0", label: "\(title) seconds", id: "\(id).seconds",
                        field: secondsField, focus: focus)
            Text("sec")
                .foregroundStyle(Color.secondary)
        }
    }
}

/// The button that closes the keyboard (the number pad has no key for that). It lives in a screen's
/// pinned bar and is always part of it: while nothing has the keyboard it is invisible and switched off,
/// not taken out, so the bar keeps its height and a touch that began on the button is not lost when the
/// focus changes under it. The touch area is 44 points high.
struct KeyboardDoneButton: View {
    let isShown: Bool
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            Text("Done")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 16)
                .frame(minHeight: 32)
                .background(.quaternary, in: Capsule())
                .frame(minWidth: 64, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isShown ? 1 : 0)
        .disabled(!isShown)
        .accessibilityLabel("Done, close the keyboard")
        .accessibilityIdentifier("keyboard.done")
        .accessibilityHidden(!isShown)
    }
}

/// One sentence about something that has to change before a save, with a warning sign so colour is not
/// the only signal.
struct IssueLabel: View {
    let message: String
    let id: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Color.red)
            .accessibilityIdentifier(id)
    }
}
