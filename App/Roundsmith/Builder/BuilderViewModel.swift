import Foundation
import Observation
import WorkoutCore

/// The builder: one workout being made or changed, step by step. Everything typed goes into a
/// `WorkoutDraft` (WorkoutCore); the store is not touched until Save, which adds or updates one row.
/// What is wrong with the draft is `Workout.validate()` and nothing else.
@MainActor
@Observable
final class BuilderViewModel {
    /// Where the draft came from, which decides what Save does and whether closing loses anything.
    nonisolated enum Origin: Equatable, Sendable {
        /// A new, empty workout. Save adds it.
        case new
        /// A workout that exists nowhere else yet (it came from the quick generate form). Save adds it.
        case unsaved
        /// A saved workout. Save writes over that row.
        case saved(UUID)
    }

    var draft: WorkoutDraft
    let origin: Origin
    /// False until Save is pressed with something wrong, so a new workout does not open with complaints.
    private(set) var showsIssues = false
    var errorMessage: String?
    /// True once the workout has been saved. A second press then saves nothing.
    private(set) var isSaved = false

    /// The last delete, kept so it can be undone. It counts only while the blocks are as it left them.
    private var lastRemoval: WorkoutDraft.Removal?
    /// Goes up with every delete, so the screen can tell two deletes apart that read the same
    /// ("Deleted “Work”" twice).
    private(set) var deleteCount = 0

    @ObservationIgnored private let store: any WorkoutStoring
    @ObservationIgnored private let initial: WorkoutDraft

    /// A new workout: empty, or starting from `workout` (which is then unsaved work from the first moment).
    init(store: any WorkoutStoring, starting workout: Workout? = nil) {
        self.store = store
        let draft = workout.map { WorkoutDraft($0) } ?? WorkoutDraft()
        self.draft = draft
        initial = draft
        origin = workout == nil ? .new : .unsaved
    }

    /// The saved workout in row `id`, to be changed.
    init(store: any WorkoutStoring, editing id: UUID, workout: Workout) {
        self.store = store
        let draft = WorkoutDraft(workout)
        self.draft = draft
        initial = draft
        origin = .saved(id)
    }

    // MARK: What the screen says

    var title: String {
        if case .saved = origin {
            return "Edit workout"
        }
        return "New workout"
    }

    /// True while closing the builder would lose something.
    var isDirty: Bool {
        guard !isSaved else { return false }
        return origin == .unsaved || draft != initial
    }

    /// "Total 24:30 · 31 steps"
    var totalLine: String {
        let steps = draft.stepCount
        return "Total \(TimeText.clock(draft.totalSeconds)) · \(steps) \(steps == 1 ? "step" : "steps")"
    }

    /// The sentences about the workout as a whole: none until a save was refused, then live.
    var workoutMessages: [String] {
        showsIssues ? draft.workoutMessages : []
    }

    /// The sentences about one block: none until a save was refused, then live.
    func messages(for id: UUID) -> [String] {
        showsIssues ? draft.messages(for: id) : []
    }

    /// "Fix 2 problems to save", once a save was refused and while something is still wrong.
    var problemLine: String? {
        let count = draft.problemCount
        guard showsIssues, count > 0 else { return nil }
        return "Fix \(count) \(count == 1 ? "problem" : "problems") to save"
    }

    // MARK: Blocks

    /// Adds a step at the end and returns its id, so its editor can open.
    func addStep() -> UUID {
        draft.add(.step(WorkoutDraft.newStep))
    }

    /// Adds a repeat block at the end and returns its id, so its editor can open.
    func addRepeat() -> UUID {
        draft.add(.repeating(WorkoutDraft.newRepeat))
    }

    func update(_ id: UUID, to block: WorkoutBlock) {
        guard draft.block(id) != block else { return }
        draft.update(id, to: block)
    }

    /// Deleting does not ask first: the delete can be undone until the blocks change again.
    func deleteBlock(_ id: UUID) {
        if let removal = draft.delete(id) {
            lastRemoval = removal
            deleteCount += 1
        }
    }

    func deleteBlocks(atOffsets offsets: IndexSet) {
        if let removal = draft.delete(atOffsets: offsets) {
            lastRemoval = removal
            deleteCount += 1
        }
    }

    /// "Deleted “Chair squat”": what Undo would bring back. Nil when there is nothing to undo: nothing was
    /// deleted, the blocks have changed since, or the workout is saved.
    var undoLine: String? {
        guard !isSaved, let lastRemoval, draft.canRestore(lastRemoval) else { return nil }
        return lastRemoval.summary
    }

    /// Puts the last deleted blocks back where they were.
    func undoDelete() {
        guard undoLine != nil, let removal = lastRemoval else { return }
        draft.restore(removal)
        lastRemoval = nil
    }

    func duplicate(_ id: UUID) {
        draft.duplicate(id)
    }

    func move(fromOffsets offsets: IndexSet, toOffset: Int) {
        draft.move(fromOffsets: offsets, toOffset: toOffset)
    }

    func moveUp(_ id: UUID) {
        draft.moveUp(id)
    }

    func moveDown(_ id: UUID) {
        draft.moveDown(id)
    }

    // MARK: Save

    /// Saves the workout and returns it: a new one goes to the top of the list, a saved one keeps its
    /// row. Returns nil, and saves nothing, when the draft has problems (they are then shown), when the
    /// store refuses (`errorMessage` says why, and the draft stays as typed), or when it was saved already.
    func save() -> Workout? {
        guard !isSaved else { return nil }
        let workout = draft.workout
        guard workout.isValid else {
            showsIssues = true
            return nil
        }
        do {
            if case .saved(let id) = origin {
                try store.update(id, to: workout)
            } else {
                try store.add(workout)
            }
            isSaved = true
            return workout
        } catch {
            errorMessage = WorkoutListViewModel.text(for: error)
            return nil
        }
    }

    // MARK: Words

    /// "6 rounds · 0:30 work · 1:30 rest"; "no rest" when the rest is 0.
    static func repeatLine(_ block: RepeatBlock) -> String {
        let rounds = "\(block.rounds) \(block.rounds == 1 ? "round" : "rounds")"
        let rest = block.restSeconds > 0 ? "\(TimeText.clock(block.restSeconds)) rest" : "no rest"
        return "\(rounds) · \(TimeText.clock(block.workSeconds)) work · \(rest)"
    }

    /// The same for the eye, beside a tile that has the rounds: "30 s work, 15 s rest, 2:45 in all".
    static func timingLine(_ block: RepeatBlock) -> String {
        let rest = block.restSeconds > 0 ? "\(LengthText.short(block.restSeconds)) rest" : "no rest"
        return "\(LengthText.short(block.workSeconds)) work, \(rest), \(total(of: .repeating(block))) in all"
    }

    /// What VoiceOver reads for a block's row.
    static func spoken(_ block: WorkoutBlock) -> String {
        switch block {
        case .step(let step): "\(step.name), \(word(for: step.kind)), \(TimeText.clock(step.seconds))"
        case .repeating(let repeatBlock): "\(exerciseLine(repeatBlock)), \(repeatLine(repeatBlock)), \(total(of: block))"
        }
    }

    /// The exercise names in round order, or what to do when there are none.
    static func exerciseLine(_ block: RepeatBlock) -> String {
        block.exercises.isEmpty ? "No exercises yet" : block.exercises.joined(separator: ", ")
    }

    /// How long one block runs, as "4:30".
    static func total(of block: WorkoutBlock) -> String {
        TimeText.clock(Workout(name: "", blocks: [block]).totalSeconds)
    }

    /// The kind's word as the kind buttons and the rows write it: "Warm-up", "Work", "Rest", "Cool-down".
    static func word(for kind: StepKind) -> String {
        kind.defaultName
    }
}
