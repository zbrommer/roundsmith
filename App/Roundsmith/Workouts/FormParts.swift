import SwiftUI
import UIKit
import WorkoutCore

/// Wheels side by side in one `UIPickerView`: two for a time (minutes, seconds), one for rounds.
///
/// One picker with several components, not several SwiftUI wheel pickers in a row: the components of one
/// picker share its width without their touch areas reaching into each other. `selection` holds the
/// chosen row of each column.
struct WheelPicker: UIViewRepresentable {
    nonisolated struct Column: Equatable {
        /// What VoiceOver calls the wheel: "Minutes".
        let label: String
        /// One title per row: "0 min", "1 min", …
        let titles: [String]
    }

    static let height: CGFloat = 162

    let columns: [Column]
    @Binding var selection: [Int]
    let id: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        picker.accessibilityIdentifier = id
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        picker.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return picker
    }

    func updateUIView(_ picker: UIPickerView, context: Context) {
        let coordinator = context.coordinator
        let columnsChanged = coordinator.parent.columns != columns
        coordinator.parent = self
        if columnsChanged {
            picker.reloadAllComponents()
        }
        for (column, row) in selection.enumerated() where column < columns.count {
            let last = columns[column].titles.count - 1
            guard last >= 0 else { continue }
            let target = min(max(row, 0), last)
            if picker.selectedRow(inComponent: column) != target {
                picker.selectRow(target, inComponent: column, animated: false)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPickerView, context: Context) -> CGSize? {
        var width: CGFloat = 280
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            width = proposed
        }
        return CGSize(width: width, height: Self.height)
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate, UIPickerViewAccessibilityDelegate {
        var parent: WheelPicker

        init(_ parent: WheelPicker) {
            self.parent = parent
        }

        func numberOfComponents(in pickerView: UIPickerView) -> Int {
            parent.columns.count
        }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            guard parent.columns.indices.contains(component) else { return 0 }
            return parent.columns[component].titles.count
        }

        func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? {
            guard parent.columns.indices.contains(component) else { return nil }
            let titles = parent.columns[component].titles
            return titles.indices.contains(row) ? titles[row] : nil
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            parent.selection = parent.columns.indices.map { pickerView.selectedRow(inComponent: $0) }
        }

        func pickerView(_ pickerView: UIPickerView, accessibilityLabelForComponent component: Int) -> String? {
            guard parent.columns.indices.contains(component) else { return nil }
            return parent.columns[component].label
        }
    }
}

/// The scroll identity of the row that holds a wheel row's wheels.
private nonisolated func wheelRowID(_ row: String) -> String {
    "\(row).wheel.row"
}

/// A form with wheel rows. When a wheel opens below the last rows of the form it would open out of
/// sight, so the form scrolls just far enough to show it.
struct WheelForm<Content: View>: View {
    /// The id of the form's one open wheel row, if any.
    let open: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            Form(content: content)
                .onChange(of: open) { _, row in
                    guard let row else { return }
                    // After the new row has been laid out. A wheel that has closed again by then has
                    // no row to scroll to, and nothing moves.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(250))
                        withAnimation {
                            proxy.scrollTo(wheelRowID(row))
                        }
                    }
                }
        }
    }
}

/// The row a wheel belongs to: a title on the left, the value on the right. A tap opens the wheel in a
/// row of its own directly below, and a second tap closes it.
///
/// The wheel opens in the form, not in a sheet: the form stays in view, the total in the pinned bar
/// follows the wheel as it turns, and the quick generate form (a sheet itself) does not have to put a
/// second sheet on top of the first. `open` is the id of the form's one open wheel row, so opening one
/// closes the other.
private struct WheelRow: View {
    let title: String
    let value: String
    let id: String
    let columns: [WheelPicker.Column]
    @Binding var selection: [Int]
    @Binding var open: String?

    private var isOpen: Bool {
        open == id
    }

    var body: some View {
        Button {
            withAnimation {
                open = isOpen ? nil : id
            }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                Text(value)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(isOpen ? Color.accentColor : Color.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
        .accessibilityHint(isOpen ? "Closes the wheel" : "Opens the wheel to change it")
        .accessibilityIdentifier(id)
        if isOpen {
            WheelPicker(columns: columns, selection: $selection, id: "\(id).wheel")
                .frame(height: WheelPicker.height)
                .id(wheelRowID(id))
        }
    }
}

/// A time, set with a minutes wheel and a seconds wheel: "Work  1 min 30 sec". The row is `<id>` and its
/// wheels are `<id>.wheel`. `zeroText` is what the row says for 0 ("No rest", "None").
struct TimeRow: View {
    let title: String
    @Binding var seconds: Int
    let id: String
    var zeroText: String?
    @Binding var open: String?

    /// The minutes the time had before a wheel changed it, when the wheels do not offer them (a stored
    /// time of an hour or more). They stay an entry of the minutes wheel while this row is on screen.
    @State private var keptMinutes: Int?

    private var minuteChoices: [Int] {
        TimeWheel.minuteChoices(showing: seconds, keeping: keptMinutes)
    }

    var body: some View {
        WheelRow(
            title: title,
            value: seconds <= 0 ? (zeroText ?? TimeWheel.text(seconds)) : TimeWheel.text(seconds),
            id: id,
            columns: [
                WheelPicker.Column(label: "Minutes", titles: minuteChoices.map { "\($0) min" }),
                WheelPicker.Column(label: "Seconds", titles: TimeWheel.range.map { "\($0) sec" }),
            ],
            selection: Binding(
                get: {
                    [minuteChoices.firstIndex(of: TimeWheel.minutes(of: seconds)) ?? 0, TimeWheel.seconds(of: seconds)]
                },
                set: { rows in
                    let minutes = minuteChoices
                    guard rows.count == 2, minutes.indices.contains(rows[0]), TimeWheel.range.contains(rows[1]) else { return }
                    let picked = TimeWheel.total(minutes: minutes[rows[0]], seconds: rows[1])
                    if picked != seconds {
                        let before = TimeWheel.minutes(of: seconds)
                        if !TimeWheel.range.contains(before) {
                            keptMinutes = before
                        }
                        seconds = picked
                    }
                }
            ),
            open: $open
        )
    }
}

/// The rounds of a repeat block, set with one wheel whose first entry is "One per exercise". The row is
/// `<id>` and its wheel is `<id>.wheel`.
struct RoundsRow: View {
    @Binding var rounds: Int?
    let exerciseCount: Int
    let id: String
    @Binding var open: String?

    /// The rounds before the wheel changed them, when the wheel does not offer them (a stored number
    /// above 99). They stay an entry of the wheel while this row is on screen.
    @State private var keptRounds: Int?

    private var choices: [Int?] {
        RoundsWheel.choices(showing: rounds, keeping: keptRounds)
    }

    var body: some View {
        WheelRow(
            title: "Rounds",
            value: RoundsWheel.text(rounds, exercises: exerciseCount),
            id: id,
            columns: [
                WheelPicker.Column(label: "Rounds", titles: choices.map { RoundsWheel.title($0) }),
            ],
            selection: Binding(
                get: {
                    [choices.firstIndex(of: rounds) ?? 0]
                },
                set: { rows in
                    let offered = choices
                    guard rows.count == 1, offered.indices.contains(rows[0]) else { return }
                    let picked = offered[rows[0]]
                    if picked != rounds {
                        if let before = rounds, !RoundsWheel.range.contains(before) {
                            keptRounds = before
                        }
                        rounds = picked
                    }
                }
            ),
            open: $open
        )
    }
}

/// The exercises of a form, one row each: a delete button, the name, and (the form is in edit mode) a
/// drag handle. Below them the "Add exercise" row. The quick generate form and the repeat block editor
/// both use this, inside a `Section`.
///
/// A name field grows to more lines when the name is long. Return goes to a new row below, and on the
/// empty last row it closes the keyboard; several lines pasted into one row become a row each
/// (`ExerciseList.breakLines`). The rows are `<id>.exercise.<n>`, their delete buttons
/// `<id>.exercise.delete.<n>`, and the add row `<id>.addExercise`.
struct ExerciseRows<Field: Hashable>: View {
    @Binding var list: ExerciseList
    let focus: FocusState<Field?>.Binding
    let field: (UUID) -> Field
    let id: String

    var body: some View {
        ForEach(Array(list.rows.enumerated()), id: \.element.id) { index, row in
            HStack(spacing: 4) {
                Button {
                    list.delete(row.id)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(list.canDelete(row.id) ? Color.red : Color.secondary.opacity(0.35))
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!list.canDelete(row.id))
                .accessibilityLabel("Delete exercise \(index + 1)")
                .accessibilityIdentifier("\(id).exercise.delete.\(index)")
                TextField("Exercise \(index + 1)", text: name(of: row.id), axis: .vertical)
                    .lineLimit(1...3)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused(focus, equals: field(row.id))
                    .accessibilityLabel("Exercise \(index + 1)")
                    .accessibilityIdentifier("\(id).exercise.\(index)")
                    // A field that grows has no Return of its own: Return puts a line break into the
                    // text, and so does a paste of several lines. Both are taken out here.
                    .onChange(of: row.name) { _, typed in
                        guard typed.contains(where: \.isNewline) else { return }
                        after(list.breakLines(in: row.id))
                    }
                    // Should Return ever reach the field as a submit and not as a line break, it
                    // still means the same.
                    .onSubmit {
                        list.setName(list.name(of: row.id) + "\n", for: row.id)
                    }
            }
        }
        .onMove { offsets, target in
            list.move(fromOffsets: offsets, toOffset: target)
        }
        Button {
            moveKeyboard(to: list.add())
        } label: {
            Label("Add exercise", systemImage: "plus")
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("\(id).addExercise")
    }

    /// The text of one row, found by identity so it stays right when the rows move.
    private func name(of row: UUID) -> Binding<String> {
        Binding(
            get: { list.name(of: row) },
            set: { list.setName($0, for: row) }
        )
    }

    /// A new row is not on screen in the moment it is added, and a field that is not on screen cannot
    /// take the keyboard. So the keyboard moves a moment later, and stays where it was until then. The
    /// row it goes to is next to the one being typed in, or the last row for "Add exercise", which is
    /// directly above that button.
    private func moveKeyboard(to row: UUID) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            focus.wrappedValue = field(row)
        }
    }

    private func after(_ result: ExerciseList.AfterBreak) {
        switch result {
        case .stay:
            break
        case .focus(let row):
            moveKeyboard(to: row)
        case .closeKeyboard:
            focus.wrappedValue = nil
        }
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
