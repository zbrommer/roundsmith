import Foundation
import Testing
@testable import WorkoutCore

@Suite struct WorkoutDraftTests {
    let warmUp = WorkoutBlock.step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp))
    let intervals = WorkoutBlock.repeating(RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 10, exercises: ["Squat", "Lunge"]))
    let coolDown = WorkoutBlock.step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown))

    private func draft() -> WorkoutDraft {
        WorkoutDraft(name: "Legs", blocks: [warmUp, intervals, coolDown])
    }

    @Test func aWorkoutGoesInAndComesOutUnchanged() {
        #expect(WorkoutDraft(frozenVersion1Workout).workout == frozenVersion1Workout)
        for starter in StarterTemplates.all {
            #expect(WorkoutDraft(starter).workout == starter)
        }
    }

    @Test func everyItemHasItsOwnIdentityEvenWhenBlocksAreEqual() {
        let twins = WorkoutDraft(name: "Twins", blocks: [warmUp, warmUp, warmUp])
        #expect(Set(twins.items.map(\.id)).count == 3)
    }

    @Test func theNameIsTrimmedInTheWorkoutAndKeptInTheDraft() {
        var edited = draft()
        edited.name = "  Legs day \n"
        #expect(edited.name == "  Legs day \n")
        #expect(edited.workout.name == "Legs day")
    }

    @Test func addPutsABlockAtTheEnd() {
        var edited = draft()
        let id = edited.add(.step(WorkoutDraft.newStep))
        #expect(edited.items.last?.id == id)
        #expect(edited.workout.blocks == [warmUp, intervals, coolDown, .step(WorkoutDraft.newStep)])
        #expect(edited.block(id) == .step(WorkoutDraft.newStep))
    }

    @Test func updateReplacesOneBlockAndKeepsItsIdentity() {
        var edited = draft()
        let id = edited.items[1].id
        let longer = WorkoutBlock.repeating(RepeatBlock(rounds: 5, workSeconds: 30, restSeconds: 10, exercises: ["Squat"]))
        edited.update(id, to: longer)
        #expect(edited.workout.blocks == [warmUp, longer, coolDown])
        #expect(edited.items[1].id == id)

        edited.update(UUID(), to: warmUp)
        #expect(edited.workout.blocks == [warmUp, longer, coolDown])
    }

    @Test func deleteTakesOutOnlyThatBlock() {
        var edited = WorkoutDraft(name: "Twins", blocks: [warmUp, warmUp, coolDown])
        let second = edited.items[1].id
        let first = edited.items[0].id
        edited.delete(second)
        #expect(edited.items.map(\.id).first == first)
        #expect(edited.workout.blocks == [warmUp, coolDown])
        edited.delete(UUID())
        #expect(edited.items.count == 2)

        var byPlace = draft()
        byPlace.delete(atOffsets: IndexSet([0, 2, 9]))
        #expect(byPlace.workout.blocks == [intervals])
    }

    @Test func duplicatePutsTheCopyDirectlyBelowWithANewIdentity() {
        var edited = draft()
        let source = edited.items[0].id
        let copy = edited.duplicate(source)
        #expect(edited.workout.blocks == [warmUp, warmUp, intervals, coolDown])
        #expect(edited.items[0].id == source)
        #expect(edited.items[1].id == copy)
        #expect(copy != source)
        #expect(edited.duplicate(UUID()) == nil)
        #expect(edited.items.count == 4)
    }

    @Test func movesLikeTheList() {
        var edited = draft()
        edited.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(edited.workout.blocks == [intervals, coolDown, warmUp])

        let id = edited.items[2].id
        #expect(edited.canMoveUp(id))
        #expect(!edited.canMoveDown(id))
        edited.moveUp(id)
        #expect(edited.workout.blocks == [intervals, warmUp, coolDown])
        edited.moveUp(id)
        #expect(edited.workout.blocks == [warmUp, intervals, coolDown])
        #expect(!edited.canMoveUp(id))
        edited.moveUp(id)
        #expect(edited.workout.blocks == [warmUp, intervals, coolDown])
        edited.moveDown(id)
        #expect(edited.workout.blocks == [intervals, warmUp, coolDown])
        #expect(edited.items[1].id == id)

        #expect(!edited.canMoveUp(UUID()))
        #expect(!edited.canMoveDown(UUID()))
    }

    @Test func totalsComeFromTheExpandedWorkout() {
        // 60 + (30 + 10 + 30) + 90 = 220 s in 5 steps.
        #expect(draft().totalSeconds == 220)
        #expect(draft().stepCount == 5)
        #expect(WorkoutDraft().totalSeconds == 0)
    }

    @Test func aValidDraftHasNoSentences() {
        let good = draft()
        #expect(good.isValid)
        #expect(good.problemCount == 0)
        #expect(good.workoutMessages.isEmpty)
        #expect(good.items.allSatisfy { good.messages(for: $0.id).isEmpty })
    }

    @Test func anEmptyDraftSaysWhatIsMissing() {
        let empty = WorkoutDraft()
        #expect(!empty.isValid)
        #expect(empty.workoutMessages == ["Give the workout a name.", "Add at least one step."])
        #expect(empty.problemCount == 2)
    }

    @Test func eachBlockGetsItsOwnSentences() {
        var edited = draft()
        let step = edited.add(.step(WorkoutStep(name: "Hold", seconds: 0, kind: .work)))
        let block = edited.add(.repeating(RepeatBlock(rounds: 0, workSeconds: 0, restSeconds: 30, exercises: [])))
        #expect(edited.messages(for: step) == ["Set a time longer than 0 seconds."])
        #expect(edited.messages(for: block) == [
            "Set at least 1 round.", "Set a work time longer than 0 seconds.", "Add at least one exercise.",
        ])
        #expect(edited.messages(for: edited.items[0].id).isEmpty)
        #expect(edited.messages(for: UUID()).isEmpty)
        #expect(edited.workoutMessages.isEmpty)
        #expect(edited.problemCount == 4)

        // The sentences follow the block when it moves.
        edited.move(fromOffsets: IndexSet(integer: 4), toOffset: 0)
        #expect(edited.items[0].id == block)
        #expect(edited.messages(for: block).count == 3)
        #expect(edited.messages(for: step) == ["Set a time longer than 0 seconds."])
    }

    @Test func theNewBlocksAreWhatTheBuilderPromises() {
        var edited = WorkoutDraft(name: "New")
        let step = edited.add(.step(WorkoutDraft.newStep))
        #expect(edited.messages(for: step).isEmpty)
        #expect(edited.isValid)
        let block = edited.add(.repeating(WorkoutDraft.newRepeat))
        #expect(edited.messages(for: block) == ["Add at least one exercise."])
    }
}

@Suite struct EditorFormTests {
    @Test func aStepGoesThroughItsFormUnchanged() {
        for block in frozenVersion1Workout.blocks {
            if case .step(let step) = block {
                #expect(StepForm(step).step == step)
            }
        }
        for starter in StarterTemplates.all {
            for case .step(let step) in starter.blocks {
                #expect(StepForm(step).step == step)
            }
        }
        let tipped = WorkoutStep(name: "March", seconds: 75, kind: .warmUp, tip: "Stand tall")
        let form = StepForm(tipped)
        #expect(form.name == "March")
        #expect(form.seconds == 75)
        #expect(form.tip == "Stand tall")
        #expect(form.step == tipped)
    }

    @Test func aTimeAboveTheWheelsSurvivesAnEditOfOtherFields() {
        // Two hours: more than the wheels set. Changing the name, the kind and the tip leaves it alone.
        let long = WorkoutStep(name: "Long walk", seconds: 7200, kind: .work)
        var form = StepForm(long)
        form.name = "Longer walk"
        form.kind = .coolDown
        form.tip = "Easy"
        #expect(form.step == WorkoutStep(name: "Longer walk", seconds: 7200, kind: .coolDown, tip: "Easy"))

        let block = RepeatBlock(rounds: 250, workSeconds: 4000, restSeconds: 3700, exercises: ["Row"])
        var repeating = RepeatForm(block)
        #expect(repeating.rounds == 250)
        repeating.exercises.setName("Ski", for: repeating.exercises.rows[0].id)
        #expect(repeating.block == RepeatBlock(rounds: 250, workSeconds: 4000, restSeconds: 3700, exercises: ["Ski"]))
    }

    @Test func anEmptyNameIsTheKindsNameAndFollowsTheKind() {
        var form = StepForm(WorkoutDraft.newStep)
        #expect(form.name == "")
        #expect(form.step == WorkoutStep(name: "Work", seconds: 30, kind: .work))
        form.kind = .rest
        #expect(form.step.name == "Rest")
        form.kind = .coolDown
        form.name = "  "
        #expect(form.step.name == "Cool-down")

        // A name the user typed stays when the kind changes.
        form.name = " Walk it off "
        form.kind = .warmUp
        #expect(form.step.name == "Walk it off")
    }

    @Test func whatIsEnteredBecomesTheStep() {
        var form = StepForm(WorkoutDraft.newStep)
        form.name = "Plank"
        form.seconds = TimeWheel.total(minutes: 1, seconds: 5)
        form.tip = "  Keep your hips level \n"
        #expect(form.step == WorkoutStep(name: "Plank", seconds: 65, kind: .work, tip: "Keep your hips level"))
        form.tip = "   "
        #expect(form.step.tip == nil)
        form.seconds = 0
        #expect(form.step.seconds == 0)
    }

    @Test func aRepeatBlockGoesThroughItsFormUnchanged() {
        let block = RepeatBlock(rounds: 4, workSeconds: 30, restSeconds: 90, exercises: ["Squat", "Push-up"])
        let form = RepeatForm(block)
        #expect(form.rounds == 4)
        #expect(form.workSeconds == 30)
        #expect(form.restSeconds == 90)
        #expect(form.exercises.rows.map(\.name) == ["Squat", "Push-up"])
        #expect(form.block == block)

        for starter in StarterTemplates.all {
            for case .repeating(let saved) in starter.blocks {
                #expect(RepeatForm(saved).block == saved)
            }
        }
        // Rest 0 means no rest and stays 0.
        let noRest = RepeatBlock(rounds: 1, workSeconds: 20, restSeconds: 0, exercises: ["Hold"])
        #expect(RepeatForm(noRest).block == noRest)

        // Rounds that equal the number of exercises open as "one per exercise" and go on following them.
        var following = RepeatForm(RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 30, exercises: ["Squat", "Lunge"]))
        #expect(following.rounds == nil)
        #expect(following.block.rounds == 2)
        let added = following.exercises.add()
        following.exercises.setName("Jump", for: added)
        #expect(following.block == RepeatBlock(rounds: 3, workSeconds: 30, restSeconds: 30, exercises: ["Squat", "Lunge", "Jump"]))
        // A block with no exercise and one round is the same case.
        #expect(RepeatForm(RepeatBlock(rounds: 1, workSeconds: 30, restSeconds: 30, exercises: [])).rounds == nil)
        #expect(RepeatForm(RepeatBlock(rounds: 3, workSeconds: 30, restSeconds: 30, exercises: [])).rounds == 3)
    }

    @Test func aNewRepeatBlockOpensWithOneEmptyExerciseAndFollowsTheExercises() {
        var form = RepeatForm(WorkoutDraft.newRepeat)
        #expect(form.rounds == nil)
        #expect(form.exercises.rows.map(\.name) == [""])
        #expect(form.block == WorkoutDraft.newRepeat)

        form.exercises.setName(" Squat ", for: form.exercises.rows[0].id)
        let second = form.exercises.add()
        #expect(form.exercises.rows.last?.id == second)
        form.exercises.setName("Lunge", for: second)
        form.exercises.add()
        // The empty third row is left out; one round per exercise while no rounds are set.
        #expect(form.block == RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 30, exercises: ["Squat", "Lunge"]))

        form.rounds = 6
        #expect(form.block.rounds == 6)
        // Back to one per exercise.
        form.rounds = nil
        #expect(form.block.rounds == 2)
    }

    @Test func roundsThatWereSetStayWhenExercisesGo() {
        var form = RepeatForm(RepeatBlock(rounds: 5, workSeconds: 30, restSeconds: 30, exercises: ["A", "B", "C"]))
        form.exercises.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        form.exercises.delete(atOffsets: IndexSet(integer: 1))
        #expect(form.block == RepeatBlock(rounds: 5, workSeconds: 30, restSeconds: 30, exercises: ["C", "B"]))
        form.exercises.delete(atOffsets: IndexSet([0, 1, 5]))
        #expect(form.block.exercises.isEmpty)
        #expect(form.block.rounds == 5)
    }
}
