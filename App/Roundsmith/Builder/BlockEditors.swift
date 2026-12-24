import SwiftUI
import WorkoutCore

/// One step: name, kind, time and an optional tip. Every change goes into the builder's draft at once;
/// going back keeps it, and only the builder's Save writes anything.
struct StepEditorView: View {
    let model: BuilderViewModel
    let id: UUID

    @State private var form: StepForm
    @State private var keptMinutes: Int?
    @FocusState private var focus: Field?
    @Environment(\.verticalSizeClass) private var heightClass

    nonisolated enum Field: Hashable {
        case name, tip
    }

    init(model: BuilderViewModel, id: UUID, step: WorkoutStep) {
        self.model = model
        self.id = id
        _form = State(initialValue: StepForm(step))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            WheelForm(open: nil) {
                TimeWheels(seconds: $form.seconds, keptMinutes: $keptMinutes, id: "step.time.wheel")
                    .plainRow()
                kinds
                    .plainRow()
                ForEach(model.messages(for: id), id: \.self) { message in
                    IssueLabel(message: message, id: "editor.issue")
                        .plainRow()
                }
                NamedField(title: "Name", focus: { focus = .name }) {
                    // Left empty, the step is called by its kind: that is what the empty field shows.
                    TextField(form.kind.defaultName, text: $form.name)
                        .submitLabel(.done)
                        .focused($focus, equals: .name)
                        .accessibilityLabel("Step name")
                        .accessibilityIdentifier("step.name")
                }
                .plainRow(top: 10)
                NamedField(title: "Tip, shown while it runs", focus: { focus = .tip }) {
                    TextField("Optional", text: $form.tip)
                        .submitLabel(.done)
                        .focused($focus, equals: .tip)
                        .accessibilityLabel("Tip, shown while the step runs")
                        .accessibilityIdentifier("step.tip")
                }
                .plainRow(top: 10, bottom: 16)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Theme.ground.color)
        .navigationTitle("Step")
        .navigationBarTitleDisplayMode(.inline)
        // The bar is in the step's colour too, and its own words are dark on it, in dark mode as well.
        .toolbarBackground(StepPalette.color(for: form.kind), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        .onChange(of: form) { _, changed in
            model.update(id, to: .step(changed.step))
        }
    }

    /// The step's time on its colour. Low while the keyboard is up or the phone is on its side: the field
    /// being typed in needs the room.
    private var header: some View {
        BigNumber(text: TimeText.clock(form.step.seconds), spoken: summary, id: "step.summary", steady: true)
            .foregroundStyle(StepPalette.ink.color)
            .frame(height: focus != nil || heightClass == .compact ? 48 : 130)
            .padding(.horizontal, 24)
            .padding(.top, 4)
            .padding(.bottom, 20)
            .background(StepPalette.color(for: form.kind).ignoresSafeArea(edges: [.top, .horizontal]))
    }

    /// The four kinds, two by two. The chosen one has its colour, a border and a checkmark.
    private var kinds: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                kindButton(.warmUp)
                kindButton(.work)
            }
            GridRow {
                kindButton(.rest)
                kindButton(.coolDown)
            }
        }
    }

    private func kindButton(_ kind: StepKind) -> some View {
        let chosen = form.kind == kind
        return Button {
            form.kind = kind
        } label: {
            HStack(spacing: 10) {
                if chosen {
                    Image(systemName: "checkmark")
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(StepPalette.color(for: kind))
                        .frame(width: 14, height: 14)
                }
                Text(BuilderViewModel.word(for: kind))
            }
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .overlay {
                if chosen {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Theme.text.color, lineWidth: 3)
                }
            }
        }
        .buttonStyle(BlockButtonStyle(fill: chosen ? StepPalette.color(for: kind) : Theme.surface.color,
                                      ink: chosen ? StepPalette.ink.color : Theme.text.color, corner: 18))
        .accessibilityLabel(BuilderViewModel.word(for: kind))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("step.kind.\(kind.rawValue)")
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
            RoundTiles(work: $form.workSeconds, rest: $form.restSeconds, rounds: $form.rounds,
                       exerciseCount: form.exercises.names.count, id: "repeat", open: $openWheel)
            ExerciseRows(list: $form.exercises, focus: $focus, field: { Field.exercise($0) }, id: "repeat")
        }
        // Always in edit mode, which is what puts a drag handle on every exercise row.
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Repeat block")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                TotalLine(words: "\(form.block.rounds) \(form.block.rounds == 1 ? "round" : "rounds")",
                          plan: Workout(name: "", blocks: [.repeating(form.block)]).expanded(),
                          spoken: summary, id: "editor.summary")
                ForEach(model.messages(for: id), id: \.self) { message in
                    IssueLabel(message: message, id: "editor.issue")
                }
            }
            .pinnedBar()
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
