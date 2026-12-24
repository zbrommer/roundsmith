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

/// The scroll identity of the row that holds a tile's wheels.
private nonisolated func wheelRowID(_ tile: String) -> String {
    "\(tile).wheel.row"
}

/// A form with wheel tiles. When a wheel opens below the last rows of the form it would open out of
/// sight, so the form scrolls just far enough to show it.
struct WheelForm<Content: View>: View {
    /// The id of the form's one open wheel, if any.
    let open: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            List(content: content)
                .plainList()
                .onChange(of: open) { _, tile in
                    guard let tile else { return }
                    // After the new row has been laid out. A wheel that has closed again by then has
                    // no row to scroll to, and nothing moves.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(250))
                        withAnimation {
                            proxy.scrollTo(wheelRowID(tile))
                        }
                    }
                }
        }
    }
}

/// The two wheels of a time, minutes and seconds.
struct TimeWheels: View {
    @Binding var seconds: Int
    /// The minutes the time had before a wheel changed it, when the wheels do not offer them (a stored
    /// time of an hour or more). They stay an entry of the minutes wheel while the form is on screen.
    @Binding var keptMinutes: Int?
    let id: String

    private var minuteChoices: [Int] {
        TimeWheel.minuteChoices(showing: seconds, keeping: keptMinutes)
    }

    var body: some View {
        WheelPicker(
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
            id: id
        )
        .frame(height: WheelPicker.height)
    }
}

/// The one wheel of a repeat block's rounds. Its first entry is "One per exercise".
struct RoundsWheels: View {
    @Binding var rounds: Int?
    /// The rounds before the wheel changed them, when the wheel does not offer them (a stored number
    /// above 99). They stay an entry of the wheel while the form is on screen.
    @Binding var keptRounds: Int?
    let id: String

    private var choices: [Int?] {
        RoundsWheel.choices(showing: rounds, keeping: keptRounds)
    }

    var body: some View {
        WheelPicker(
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
            id: id
        )
        .frame(height: WheelPicker.height)
    }
}

/// One value of a form that is set with a wheel, and how its tile looks.
struct WheelTile: Identifiable {
    enum Value {
        /// `zeroText` is what the tile says for 0 ("No rest", "None").
        case time(Binding<Int>, zeroText: String?)
        case rounds(Binding<Int?>, exerciseCount: Int)
    }

    let id: String
    let title: String
    let value: Value
    let ground: Color
    let ink: Color
    /// The smaller tiles of what a workout can do without.
    var small = false

    /// The ring inside the edge of the open tile. It is in what the tile is written in, so it shows on every
    /// tile: the screen's text colour would be lost on the dark Rounds tile.
    var mark: Color { ink }

    /// What VoiceOver reads after the title: "1 min 30 sec", "No rest", "2 · one per exercise".
    var spoken: String {
        switch value {
        case .time(let seconds, let zeroText):
            if seconds.wrappedValue <= 0, let zeroText { return zeroText }
            return TimeWheel.text(seconds.wrappedValue)
        case .rounds(let rounds, let count):
            return RoundsWheel.text(rounds.wrappedValue, exercises: count)
        }
    }

    /// The large figure on the tile: "1:30", "None", "2".
    var figure: String {
        switch value {
        case .time(let seconds, let zeroText):
            if seconds.wrappedValue <= 0, let zeroText { return zeroText }
            return TimeText.clock(seconds.wrappedValue)
        case .rounds(let rounds, let count):
            return "\(rounds.wrappedValue ?? max(count, 1))"
        }
    }

    /// A word under the title, when the figure alone does not say everything.
    var note: String? {
        if case .rounds(let rounds, _) = value, rounds.wrappedValue == nil {
            return "one per exercise"
        }
        return nil
    }
}

/// Values side by side as tiles. A tap opens a tile's wheel in a row of its own directly below them, and
/// a second tap closes it. The tile is `<id>` and its wheel `<id>.wheel`.
///
/// The wheel opens in the form, not in a sheet: the form stays in view, the total in the pinned bar
/// follows the wheel as it turns, and the quick generate form (a sheet itself) does not have to put a
/// second sheet on top of the first. `open` is the id of the form's one open wheel, so opening one closes
/// the other.
struct WheelTiles: View {
    let tiles: [WheelTile]
    @Binding var open: String?

    @Environment(\.dynamicTypeSize) private var textSize
    /// What the wheels keep on offer (`TimeWheels.keptMinutes`, `RoundsWheels.keptRounds`), by tile.
    @State private var kept: [String: Int] = [:]

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(tiles) { tile in
                button(tile)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .plainRow()
        if let tile = tiles.first(where: { $0.id == open }) {
            wheel(tile)
                .id(wheelRowID(tile.id))
                .plainRow()
        }
    }

    private func button(_ tile: WheelTile) -> some View {
        let isOpen = open == tile.id
        return Button {
            withAnimation {
                open = isOpen ? nil : tile.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(tile.title)
                    .font(.headline)
                if let note = tile.note {
                    Text(note)
                        .font(.caption)
                }
                Spacer(minLength: 4)
                FigureText(tile.figure, size: tile.small ? 28 : 44)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: tile.small ? 78 : 104, maxHeight: .infinity, alignment: .leading)
            .overlay {
                if isOpen {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .inset(by: 4)
                        .strokeBorder(tile.mark, lineWidth: 3)
                }
            }
        }
        .buttonStyle(BlockButtonStyle(fill: tile.ground, ink: tile.ink, corner: 20))
        .accessibilityLabel("\(tile.title), \(tile.spoken)")
        .accessibilityHint(isOpen ? "Closes the wheel" : "Opens the wheel to change it")
        .accessibilityIdentifier(tile.id)
    }

    @ViewBuilder
    private func wheel(_ tile: WheelTile) -> some View {
        let keep = Binding(get: { kept[tile.id] }, set: { kept[tile.id] = $0 })
        switch tile.value {
        case .time(let seconds, _):
            TimeWheels(seconds: seconds, keptMinutes: keep, id: "\(tile.id).wheel")
        case .rounds(let rounds, _):
            RoundsWheels(rounds: rounds, keptRounds: keep, id: "\(tile.id).wheel")
        }
    }
}

/// The three tiles of rounds of work and rest, the same in the quick generate form (`quick`) and the
/// repeat block editor (`repeat`).
struct RoundTiles: View {
    @Binding var work: Int
    @Binding var rest: Int
    @Binding var rounds: Int?
    let exerciseCount: Int
    let id: String
    @Binding var open: String?

    var tiles: [WheelTile] {
        [
            WheelTile(id: "\(id).work", title: "Work", value: .time($work, zeroText: nil),
                      ground: StepPalette.color(for: .work), ink: StepPalette.ink.color),
            WheelTile(id: "\(id).rest", title: "Rest", value: .time($rest, zeroText: "No rest"),
                      ground: StepPalette.color(for: .rest), ink: StepPalette.ink.color),
            WheelTile(id: "\(id).rounds", title: "Rounds", value: .rounds($rounds, exerciseCount: exerciseCount),
                      ground: Theme.slate.color, ink: StepPalette.white.color),
        ]
    }

    var body: some View {
        WheelTiles(tiles: tiles, open: $open)
    }
}

/// The exercises of a form under their heading, one row each: the name, a delete button, and (the form is
/// in edit mode) a drag handle. Below them the "Add exercise" button. The quick generate form and the
/// repeat block editor both use this.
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
        VStack(alignment: .leading, spacing: 4) {
            PartHeading(title: "Exercises")
            NoteText(text: "One per round, then the list starts over.")
        }
        .plainRow(top: 18, bottom: 4)
        ForEach(Array(list.rows.enumerated()), id: \.element.id) { index, row in
            HStack(spacing: 4) {
                TextField("Exercise \(index + 1)", text: name(of: row.id), axis: .vertical)
                    .font(.title3)
                    .lineLimit(1...3)
                    .frame(minHeight: 44)
                    .background {
                        // A tap above or below the line of text still means the field.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { focus.wrappedValue = field(row.id) }
                    }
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
                Button {
                    list.delete(row.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.quiet.color.opacity(list.canDelete(row.id) ? 1 : 0.35))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!list.canDelete(row.id))
                .accessibilityLabel("Delete exercise \(index + 1)")
                .accessibilityIdentifier("\(id).exercise.delete.\(index)")
            }
            .plainRow(top: 2, bottom: 2, line: true)
        }
        .onMove { offsets, target in
            list.move(fromOffsets: offsets, toOffset: target)
        }
        Button {
            moveKeyboard(to: list.add())
        } label: {
            WideLabel(title: "Add exercise", systemImage: "plus")
        }
        .buttonStyle(BlockButtonStyle.quiet)
        .accessibilityIdentifier("\(id).addExercise")
        .plainRow(top: 10)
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
            .foregroundStyle(Theme.problem.color)
            .accessibilityIdentifier(id)
    }
}
