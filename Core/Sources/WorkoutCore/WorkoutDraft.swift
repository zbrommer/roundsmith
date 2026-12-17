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

    /// Takes the block with this id out and returns what was taken, so it can be put back. Nothing
    /// happens for an unknown id.
    @discardableResult
    public mutating func delete(_ id: UUID) -> Removal? {
        guard let index = index(of: id) else { return nil }
        return delete(atOffsets: IndexSet(integer: index))
    }

    /// Takes the blocks at these places out and returns what was taken, or nil when nothing was. Places
    /// outside the list are ignored.
    @discardableResult
    public mutating func delete(atOffsets offsets: IndexSet) -> Removal? {
        let taken = items.enumerated().filter { offsets.contains($0.offset) }
        guard !taken.isEmpty else { return nil }
        items = items.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        return Removal(entries: taken.map { Removal.Entry(index: $0.offset, item: $0.element) }, itemsAfter: items)
    }

    /// Blocks that were deleted, with the place each had, and the list as the delete left it.
    public struct Removal: Sendable, Hashable {
        public struct Entry: Sendable, Hashable {
            public let index: Int
            public let item: Item
        }

        /// In the order the blocks had in the list.
        public let entries: [Entry]
        public let itemsAfter: [Item]

        /// "Deleted “Chair squat”", "Deleted repeat block" or "Deleted 2 steps".
        public var summary: String {
            guard entries.count == 1, let only = entries.first else {
                return "Deleted \(entries.count) steps"
            }
            switch only.item.block {
            case .step(let step):
                return "Deleted “\(step.name.trimmedName)”"
            case .repeating:
                return "Deleted repeat block"
            }
        }
    }

    /// True while the list is exactly as `removal` left it, which is when undoing it puts every block
    /// back where it was.
    public func canRestore(_ removal: Removal) -> Bool {
        items == removal.itemsAfter
    }

    /// Puts deleted blocks back where they were, with the identities they had. Does nothing, and returns
    /// false, when the list has changed since the delete.
    @discardableResult
    public mutating func restore(_ removal: Removal) -> Bool {
        guard canRestore(removal) else { return false }
        for entry in removal.entries {
            items.insert(entry.item, at: min(max(entry.index, 0), items.count))
        }
        return true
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

/// One step as its editor holds it: a `WorkoutStep` out.
///
/// An empty name field means the kind's own name ("Warm-up", "Work", "Rest", "Cool-down"), which the
/// field shows as its placeholder; a step that has that name opens with the field empty, so the name
/// follows the kind until the user types one. The time is whole seconds, set with wheels (`TimeWheel`).
public struct StepForm: Sendable, Hashable {
    public var name: String
    public var kind: StepKind
    public var seconds: Int
    public var tip: String

    public init(_ step: WorkoutStep) {
        let trimmed = step.name.trimmedName
        name = trimmed == step.kind.defaultName ? "" : trimmed
        kind = step.kind
        seconds = step.seconds
        tip = step.tip ?? ""
    }

    /// The step the form describes: names trimmed, an empty name replaced by the kind's, an empty tip
    /// left out.
    public var step: WorkoutStep {
        let trimmedName = name.trimmedName
        let trimmedTip = tip.trimmedName
        return WorkoutStep(
            name: trimmedName.isEmpty ? kind.defaultName : trimmedName,
            seconds: seconds,
            kind: kind,
            tip: trimmedTip.isEmpty ? nil : trimmedTip
        )
    }
}

/// One repeat block as its editor holds it: a `RepeatBlock` out.
///
/// The exercises are rows (`ExerciseList`). `rounds` is a number, or `nil` for one round per exercise,
/// as in the quick generate form. A block whose rounds equal its number of exercises opens with `nil`,
/// so it goes on following the exercises; any other block opens with its rounds as they are.
public struct RepeatForm: Sendable, Hashable {
    public var rounds: Int?
    public var workSeconds: Int
    public var restSeconds: Int
    public var exercises: ExerciseList

    /// A block without exercises opens with one empty row, ready to type in.
    public init(_ block: RepeatBlock) {
        exercises = ExerciseList(block.exercises)
        rounds = block.rounds == max(exercises.names.count, 1) ? nil : block.rounds
        workSeconds = block.workSeconds
        restSeconds = block.restSeconds
    }

    /// The rounds set, or one per exercise (at least 1) while none are set.
    public var roundCount: Int {
        rounds ?? max(exercises.names.count, 1)
    }

    public var block: RepeatBlock {
        RepeatBlock(rounds: roundCount, workSeconds: workSeconds, restSeconds: restSeconds, exercises: exercises.names)
    }
}
