import Foundation

/// A workout while it is being built or edited: the name and the blocks, each block with an identity of
/// its own. A list that reorders, deletes and duplicates rows needs to tell two equal blocks apart, and
/// the values in `Workout.blocks` cannot.
///
/// A draft holds whatever was entered, valid or not. `workout` is the workout it stands for and `issues`
/// is what `Workout.validate()` says about that; nothing is checked anywhere else.
public struct WorkoutDraft: Sendable, Hashable {
    public struct Item: Sendable, Hashable, Identifiable {
        public let id: UUID
        public var block: WorkoutBlock

        public init(id: UUID = UUID(), block: WorkoutBlock) {
            self.id = id
            self.block = block
        }
    }

    public var name: String
    public private(set) var items: [Item]

    public init(name: String = "", blocks: [WorkoutBlock] = []) {
        self.name = name
        self.items = blocks.map { Item(block: $0) }
    }

    public init(_ workout: Workout) {
        self.init(name: workout.name, blocks: workout.blocks)
    }

    /// The step a new "Add step" row starts as: 30 seconds of work, named by its kind.
    public static let newStep = WorkoutStep(name: StepKind.work.defaultName, seconds: 30, kind: .work)

    /// The block a new "Add repeat block" row starts as. It has no exercise yet, which the user is told
    /// when they save without adding one.
    public static let newRepeat = RepeatBlock(rounds: 1, workSeconds: 30, restSeconds: 30, exercises: [])

    // MARK: The workout it stands for

    /// The workout as it would be saved: the name trimmed, the blocks in order.
    public var workout: Workout {
        Workout(name: name.trimmedName, blocks: items.map(\.block))
    }

    public var issues: [ValidationIssue] {
        workout.validate()
    }

    public var isValid: Bool {
        issues.isEmpty
    }

    public var totalSeconds: Int {
        workout.totalSeconds
    }

    public var stepCount: Int {
        workout.stepCount
    }

    /// The sentences about the workout as a whole (its name, having no steps), each once.
    public var workoutMessages: [String] {
        Self.sentences(issues.filter { $0.blockIndex == nil }, repeating: false)
    }

    /// The sentences about one block, each once, in the order found. Empty for an unknown id.
    public func messages(for id: UUID) -> [String] {
        guard let index = index(of: id) else { return [] }
        var repeating = false
        if case .repeating = items[index].block {
            repeating = true
        }
        return Self.sentences(issues.filter { $0.blockIndex == index }, repeating: repeating)
    }

    /// How many sentences the draft shows in all. Zero when it can be saved.
    public var problemCount: Int {
        workoutMessages.count + items.reduce(0) { $0 + messages(for: $1.id).count }
    }

    /// In a repeat block a time that is not above 0 can only be the work time, so the sentence names it.
    private static func sentences(_ issues: [ValidationIssue], repeating: Bool) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for issue in issues {
            let message = repeating && issue.problem == .durationNotPositive
                ? "Set a work time longer than 0 seconds."
                : issue.message
            if seen.insert(message).inserted {
                result.append(message)
            }
        }
        return result
    }

    // MARK: Blocks

    public func index(of id: UUID) -> Int? {
        items.firstIndex { $0.id == id }
    }

    public func block(_ id: UUID) -> WorkoutBlock? {
        index(of: id).map { items[$0].block }
    }

    /// Adds a block at the end and returns its id.
    @discardableResult
    public mutating func add(_ block: WorkoutBlock) -> UUID {
        let item = Item(block: block)
        items.append(item)
        return item.id
    }

    /// Replaces the block with this id. Nothing happens for an unknown id.
    public mutating func update(_ id: UUID, to block: WorkoutBlock) {
        guard let index = index(of: id) else { return }
        items[index].block = block
    }

    /// Takes the block with this id out. Nothing happens for an unknown id.
    public mutating func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Takes the blocks at these places out. Places outside the list are ignored.
    public mutating func delete(atOffsets offsets: IndexSet) {
        items = items.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
    }

    /// Adds a copy of the block directly below it and returns the copy's id, or nil for an unknown id.
    @discardableResult
    public mutating func duplicate(_ id: UUID) -> UUID? {
        guard let index = index(of: id) else { return nil }
        let copy = Item(block: items[index].block)
        items.insert(copy, at: index + 1)
        return copy.id
    }

    /// The same result as SwiftUI's `move(fromOffsets:toOffset:)`.
    public mutating func move(fromOffsets offsets: IndexSet, toOffset: Int) {
        items = items.moving(fromOffsets: offsets, toOffset: toOffset)
    }

    public mutating func moveUp(_ id: UUID) {
        guard let index = index(of: id) else { return }
        items = items.movingUp(index)
    }

    public mutating func moveDown(_ id: UUID) {
        guard let index = index(of: id) else { return }
        items = items.movingDown(index)
    }

    public func canMoveUp(_ id: UUID) -> Bool {
        items.first?.id != id && index(of: id) != nil
    }

    public func canMoveDown(_ id: UUID) -> Bool {
        items.last?.id != id && index(of: id) != nil
    }
}

/// A time as the two number fields of a form hold it.
public struct TimeFields: Sendable, Hashable {
    public var minutes: String
    public var seconds: String

    public init(minutes: String = "", seconds: String = "") {
        self.minutes = minutes
        self.seconds = seconds
    }

    /// 90 is "1" and "30", 60 is "1" and an empty seconds field, 45 is an empty minutes field and "45",
    /// 0 (or less) is an empty minutes field and "0".
    public init(totalSeconds: Int) {
        let total = max(totalSeconds, 0)
        let whole = total / 60
        let rest = total % 60
        minutes = whole > 0 ? String(whole) : ""
        seconds = rest > 0 || whole == 0 ? String(rest) : ""
    }

    /// The two fields added together, as `QuickForm.seconds(minutes:seconds:)` does: 90 in the seconds
    /// field is a minute and a half.
    public var totalSeconds: Int {
        QuickForm.seconds(minutes: minutes, seconds: seconds)
    }
}

/// One step as its editor holds it: text in, a `WorkoutStep` out.
///
/// An empty name field means the kind's own name ("Warm-up", "Work", "Rest", "Cool-down"), which the
/// field shows as its placeholder; a step that has that name opens with the field empty, so the name
/// follows the kind until the user types one.
public struct StepForm: Sendable, Hashable {
    public var name: String
    public var kind: StepKind
    public var time: TimeFields
    public var tip: String

    public init(_ step: WorkoutStep) {
        let trimmed = step.name.trimmedName
        name = trimmed == step.kind.defaultName ? "" : trimmed
        kind = step.kind
        time = TimeFields(totalSeconds: step.seconds)
        tip = step.tip ?? ""
    }

    /// The step the form describes: names trimmed, an empty name replaced by the kind's, an empty tip
    /// left out.
    public var step: WorkoutStep {
        let trimmedName = name.trimmedName
        let trimmedTip = tip.trimmedName
        return WorkoutStep(
            name: trimmedName.isEmpty ? kind.defaultName : trimmedName,
            seconds: time.totalSeconds,
            kind: kind,
            tip: trimmedTip.isEmpty ? nil : trimmedTip
        )
    }
}

/// One repeat block as its editor holds it: text in, a `RepeatBlock` out.
///
/// Each exercise is a field of its own with an identity, so the fields can be reordered and deleted. An
/// empty rounds field means one round per exercise, as in the quick generate form. A block whose rounds
/// equal its number of exercises opens with the field empty, so it goes on following the exercises
/// (the placeholder shows the number); any other block opens with its rounds written out.
public struct RepeatForm: Sendable, Hashable {
    public struct Exercise: Sendable, Hashable, Identifiable {
        public let id: UUID
        public var name: String

        public init(id: UUID = UUID(), name: String) {
            self.id = id
            self.name = name
        }
    }

    public var rounds: String
    public var work: TimeFields
    public var rest: TimeFields
    public var exercises: [Exercise]

    /// A block without exercises opens with one empty field, ready to type in.
    public init(_ block: RepeatBlock) {
        let names = block.exercises.map { $0.trimmedName }
        rounds = block.rounds == max(names.count, 1) ? "" : String(max(block.rounds, 0))
        work = TimeFields(totalSeconds: block.workSeconds)
        rest = TimeFields(totalSeconds: block.restSeconds)
        exercises = names.isEmpty ? [Exercise(name: "")] : names.map { Exercise(name: $0) }
    }

    /// The exercise names: trimmed, empty fields left out.
    public var names: [String] {
        exercises.map { $0.name.trimmedName }.filter { !$0.isEmpty }
    }

    /// The rounds typed, or one per exercise (at least 1) while the field is empty.
    public var roundCount: Int {
        QuickForm.digits(rounds).isEmpty ? max(names.count, 1) : QuickForm.number(rounds)
    }

    public var block: RepeatBlock {
        RepeatBlock(rounds: roundCount, workSeconds: work.totalSeconds, restSeconds: rest.totalSeconds, exercises: names)
    }

    /// Adds an empty exercise field at the end and returns its id.
    @discardableResult
    public mutating func addExercise() -> UUID {
        let exercise = Exercise(name: "")
        exercises.append(exercise)
        return exercise.id
    }

    public mutating func deleteExercises(atOffsets offsets: IndexSet) {
        exercises = exercises.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
    }

    public mutating func moveExercises(fromOffsets offsets: IndexSet, toOffset: Int) {
        exercises = exercises.moving(fromOffsets: offsets, toOffset: toOffset)
    }
}
