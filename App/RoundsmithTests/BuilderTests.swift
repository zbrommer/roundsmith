import Foundation
import SwiftUI
import Testing
import WorkoutCore
@testable import Roundsmith

@Suite(.serialized)
@MainActor
struct BuilderViewModelTests {
    let store: SwiftDataWorkoutStore

    init() throws {
        store = SwiftDataWorkoutStore(container: try StoreFactory.container(at: memoryLocation()))
        try store.add(simple("Old"))
    }

    private func names() throws -> [String] {
        try store.all().map(\.name)
    }

    @Test func aNewWorkoutShowsNoProblemsUntilASaveIsRefused() throws {
        let model = BuilderViewModel(store: store)
        #expect(model.title == "New workout")
        #expect(!model.isDirty)
        #expect(model.workoutMessages.isEmpty)
        #expect(model.problemLine == nil)
        #expect(model.totalLine == "Total 0:00 · 0 steps")

        #expect(model.save() == nil)
        #expect(model.showsIssues)
        #expect(model.workoutMessages == ["Give the workout a name.", "Add at least one step."])
        #expect(model.problemLine == "Fix 2 problems to save")
        #expect(try names() == ["Old"])
        #expect(!model.isSaved)

        // From then on the problems follow the draft.
        model.draft.name = "Mine"
        #expect(model.problemLine == "Fix 1 problem to save")
        let block = model.addRepeat()
        #expect(model.workoutMessages.isEmpty)
        #expect(model.messages(for: block) == ["Add at least one exercise."])
        model.update(block, to: .repeating(RepeatBlock(rounds: 2, workSeconds: 5, restSeconds: 5, exercises: ["Squat", "Lunge"])))
        #expect(model.messages(for: block).isEmpty)
        #expect(model.problemLine == nil)
    }

    @Test func aValidNewWorkoutIsAddedAtTheTopOnce() throws {
        let model = BuilderViewModel(store: store)
        model.draft.name = "  Mine "
        let step = model.addStep()
        model.update(step, to: .step(WorkoutStep(name: "Warm-up", seconds: 10, kind: .warmUp)))
        let block = model.addRepeat()
        model.update(block, to: .repeating(RepeatBlock(rounds: 2, workSeconds: 5, restSeconds: 5, exercises: ["Squat", "Lunge"])))
        #expect(model.isDirty)
        #expect(model.totalLine == "Total 0:25 · 4 steps")
        // Nothing reaches the store before Save.
        #expect(try names() == ["Old"])

        let expected = Workout(name: "Mine", blocks: [
            .step(WorkoutStep(name: "Warm-up", seconds: 10, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 2, workSeconds: 5, restSeconds: 5, exercises: ["Squat", "Lunge"])),
        ])
        #expect(model.save() == expected)
        let all = try store.all()
        #expect(all.map(\.name) == ["Mine", "Old"])
        #expect(all[0].content == .workout(expected))
        #expect(model.isSaved)
        #expect(!model.isDirty)

        // A second press saves nothing.
        #expect(model.save() == nil)
        #expect(try names() == ["Mine", "Old"])
    }

    @Test func editingSavesOverTheSameRow() throws {
        let id = try store.add(frozenWorkout)
        let row = try #require(try store.all().first)
        let list = WorkoutListViewModel(store: store)
        let model = try #require(list.makeBuilder(editing: row))
        #expect(model.title == "Edit workout")
        #expect(model.origin == .saved(id))
        #expect(model.draft.workout == frozenWorkout)
        #expect(!model.isDirty)

        model.draft.name = "Thawed"
        let last = try #require(model.draft.items.last).id
        model.deleteBlock(last)
        #expect(model.isDirty)
        #expect(try names() == ["Frozen", "Old"])

        var expected = frozenWorkout
        expected.name = "Thawed"
        expected.blocks.removeLast()
        #expect(model.save() == expected)
        let all = try store.all()
        #expect(all.map(\.name) == ["Thawed", "Old"])
        #expect(all[0].id == id)
        #expect(all[0].content == .workout(expected))
    }

    @Test func anEditThatIsUndoneByHandIsNotDirty() throws {
        let id = try store.add(frozenWorkout)
        let model = BuilderViewModel(store: store, editing: id, workout: frozenWorkout)
        model.draft.name = "Other"
        #expect(model.isDirty)
        model.draft.name = "Frozen"
        #expect(!model.isDirty)
        // Writing a block back as it was changes nothing.
        let first = try #require(model.draft.items.first)
        model.update(first.id, to: first.block)
        #expect(!model.isDirty)
    }

    @Test func leavingWithoutSaveLeavesTheStoreAsItWas() throws {
        let id = try store.add(frozenWorkout)
        let before = try store.all()
        let model = BuilderViewModel(store: store, editing: id, workout: frozenWorkout)
        model.draft.name = "Changed"
        model.duplicate(try #require(model.draft.items.first).id)
        model.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(model.isDirty)
        #expect(try store.all() == before)
    }

    @Test func aWorkoutFromTheQuickFormIsUnsavedWorkFromTheStart() throws {
        let list = WorkoutListViewModel(store: store)
        let quick = QuickForm(name: "Quick", exercises: ["Squat", "Lunge"]).workout
        let model = list.makeBuilder(starting: quick)
        #expect(model.title == "New workout")
        #expect(model.origin == .unsaved)
        #expect(model.isDirty)
        #expect(try names() == ["Old"])
        #expect(model.save() == quick)
        #expect(try names() == ["Quick", "Old"])
        #expect(!model.isDirty)
    }

    @Test func aQuickFormEndsOnceBySaveOrByHandOver() throws {
        let handed = QuickGenerateViewModel(store: store)
        handed.form.exercises = ExerciseList(["Squat"])
        #expect(handed.handOver() == handed.form.workout)
        #expect(handed.hasEnded)
        // After the hand-over nothing is saved from the form, and it is not handed over twice.
        #expect(handed.save() == nil)
        #expect(handed.handOver() == nil)
        #expect(try names() == ["Old"])

        let saved = QuickGenerateViewModel(store: store)
        saved.form.exercises = ExerciseList(["Squat"])
        #expect(saved.save() != nil)
        #expect(saved.hasEnded)
        #expect(saved.handOver() == nil)
        #expect(try names() == ["My workout", "Old"])

        // A form with problems can still go to the builder, which says what is wrong.
        let empty = QuickGenerateViewModel(store: store)
        #expect(empty.handOver() != nil)
    }

    @Test func blocksAreCopiedMovedAndDeleted() throws {
        let model = BuilderViewModel(store: store, starting: frozenWorkout)
        let ids = model.draft.items.map(\.id)
        model.moveDown(ids[0])
        #expect(model.draft.items.map(\.id) == [ids[1], ids[0], ids[2], ids[3], ids[4]])
        model.moveUp(ids[0])
        #expect(model.draft.items.map(\.id) == ids)
        model.duplicate(ids[4])
        #expect(model.draft.items.count == 6)
        #expect(model.draft.items[5].block == model.draft.items[4].block)
        model.deleteBlocks(atOffsets: IndexSet([4, 5]))
        #expect(model.draft.items.map(\.id) == Array(ids.prefix(4)))
    }

    @Test func aStoreThatRefusesKeepsTheDraftAndSaysWhy() {
        let refusing = RefusingStore(rows: [])
        let model = BuilderViewModel(store: refusing, starting: frozenWorkout)
        #expect(model.save() == nil)
        #expect(model.errorMessage == "Could not save: the disk is full")
        #expect(!model.isSaved)
        #expect(model.isDirty)
        #expect(model.draft.workout == frozenWorkout)

        let editing = BuilderViewModel(store: refusing, editing: UUID(), workout: frozenWorkout)
        editing.draft.name = "Other"
        #expect(editing.save() == nil)
        #expect(editing.errorMessage == "Could not save: the disk is full")
        #expect(editing.draft.name == "Other")
    }

    @Test func aRowThatCannotBeReadHasNoBuilder() {
        let list = WorkoutListViewModel(store: store)
        let damaged = StoredWorkout(id: UUID(), name: "Broken", content: .unreadable(.damaged))
        #expect(list.makeBuilder(editing: damaged) == nil)
    }

    @Test func aDeletedBlockCanBeBroughtBackUntilTheBlocksChange() throws {
        let workout = Workout(name: "Legs", blocks: [
            .step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 10, exercises: ["Squat", "Lunge"])),
            .step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown)),
        ])
        let id = try #require(try store.all().first?.id)
        let model = BuilderViewModel(store: store, editing: id, workout: workout)
        let original = model.draft
        #expect(model.undoLine == nil)

        // Delete from the menu: the bar says what went, and Undo puts it back where it was.
        model.deleteBlock(original.items[1].id)
        #expect(model.draft.workout.blocks.count == 2)
        #expect(model.undoLine == "Deleted repeat block")
        model.undoDelete()
        #expect(model.draft == original)
        #expect(model.undoLine == nil)
        #expect(!model.isDirty)

        // Delete by swiping: the same.
        model.deleteBlocks(atOffsets: IndexSet(integer: 0))
        #expect(model.undoLine == "Deleted “March”")
        model.undoDelete()
        #expect(model.draft == original)

        // A second delete replaces the first: Undo brings back the last one only. Each delete counts,
        // so the screen announces both even when they read the same.
        let counted = model.deleteCount
        model.deleteBlock(original.items[0].id)
        model.deleteBlock(original.items[2].id)
        #expect(model.deleteCount == counted + 2)
        #expect(model.undoLine == "Deleted “Walk”")
        model.undoDelete()
        #expect(model.draft.workout.blocks == [workout.blocks[1], workout.blocks[2]])
        #expect(model.undoLine == nil)
        model.undoDelete()
        #expect(model.draft.workout.blocks == [workout.blocks[1], workout.blocks[2]])
    }

    @Test func undoIsWithdrawnWhenTheBlocksChangeAndStaysThroughARename() throws {
        let workout = Workout(name: "Legs", blocks: [
            .step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp)),
            .step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown)),
        ])
        let model = BuilderViewModel(store: store, starting: workout)
        model.deleteBlock(model.draft.items[0].id)
        #expect(model.undoLine != nil)

        // The name is not a block: Undo stays.
        model.draft.name = "Legs day"
        #expect(model.undoLine == "Deleted “March”")

        // A block added: putting the old one back "where it was" no longer means anything.
        _ = model.addStep()
        #expect(model.undoLine == nil)
        let changed = model.draft
        model.undoDelete()
        #expect(model.draft == changed)
    }

    @Test func aSavedWorkoutOffersNoUndo() throws {
        let workout = Workout(name: "Legs", blocks: [
            .step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp)),
            .step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown)),
        ])
        let model = BuilderViewModel(store: store, starting: workout)
        model.deleteBlock(model.draft.items[0].id)
        #expect(model.save() != nil)
        #expect(model.undoLine == nil)
        model.undoDelete()
        #expect(model.draft.workout.blocks.count == 1)
    }

    @Test func deletingABlockThatIsNotThereOffersNoUndo() {
        let model = BuilderViewModel(store: store)
        model.deleteBlock(UUID())
        model.deleteBlocks(atOffsets: IndexSet(integer: 3))
        #expect(model.undoLine == nil)
    }

    @Test func theMenuNamesWhatItOpens() {
        #expect(BuilderView.editTitle(for: .step(WorkoutDraft.newStep)) == "Edit step")
        #expect(BuilderView.editTitle(for: .repeating(WorkoutDraft.newRepeat)) == "Edit repeat block")
    }

    @Test func theWordsForABlock() {
        let block = RepeatBlock(rounds: 6, workSeconds: 30, restSeconds: 90, exercises: ["Squat", "Lunge"])
        #expect(BuilderViewModel.repeatLine(block) == "6 rounds · 0:30 work · 1:30 rest")
        #expect(BuilderViewModel.exerciseLine(block) == "Squat, Lunge")
        // 6 x 30 + 5 x 90 = 630 s.
        #expect(BuilderViewModel.total(of: .repeating(block)) == "10:30")
        #expect(BuilderViewModel.timingLine(block) == "30 s work, 90 s rest, 10:30 in all")
        #expect(BuilderViewModel.spoken(.repeating(block)).hasSuffix(", 6 rounds \u{B7} 0:30 work \u{B7} 1:30 rest, 10:30"))
        #expect(BuilderViewModel.spoken(.step(WorkoutStep(name: "Go", seconds: 65, kind: .warmUp))) == "Go, Warm-up, 1:05")
        let single = RepeatBlock(rounds: 1, workSeconds: 20, restSeconds: 0, exercises: [])
        #expect(BuilderViewModel.repeatLine(single) == "1 round · 0:20 work · no rest")
        #expect(BuilderViewModel.timingLine(single) == "20 s work, no rest, 0:20 in all")
        #expect(BuilderViewModel.exerciseLine(single) == "No exercises yet")
        #expect(BuilderViewModel.total(of: .step(WorkoutStep(name: "Go", seconds: 65, kind: .work))) == "1:05")
    }
}

@Suite(.serialized)
@MainActor
struct AppRootActivationTests {
    @Test func comingToTheFrontTriesAStoreThatDidNotOpenAndNothingElseDoes() {
        var answers: [StoreOpening] = [
            .failed(title: "Your workouts could not be opened", detail: "locked"),
            .failed(title: "Your workouts could not be opened", detail: "still locked"),
            StoreFactory.open(memoryLocation()),
        ]
        var opens = 0
        let root = AppRoot(open: {
            opens += 1
            return answers.removeFirst()
        }, arguments: ["app"])
        #expect(opens == 1)

        root.sceneChanged(to: .inactive)
        root.sceneChanged(to: .background)
        #expect(opens == 1)

        root.sceneChanged(to: .active)
        #expect(opens == 2)
        guard case .failed(_, let detail) = root.state else {
            Issue.record("a store that still fails was shown as the list")
            return
        }
        #expect(detail == "still locked")

        root.sceneChanged(to: .active)
        #expect(opens == 3)
        guard case .ready(let list) = root.state else {
            Issue.record("the store opened and the error screen stayed")
            return
        }
        #expect(list.rows.count == 9)

        // Once the store is open, coming to the front opens nothing.
        root.sceneChanged(to: .active)
        #expect(opens == 3)
    }
}
