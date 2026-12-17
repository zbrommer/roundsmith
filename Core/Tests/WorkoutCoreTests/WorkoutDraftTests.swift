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
    @Test func aTimeSplitsIntoMinutesAndSeconds() {
        let cases: [(Int, String, String)] = [
            (0, "", "0"), (7, "", "7"), (45, "", "45"), (60, "1", ""), (90, "1", "30"), (3600, "60", ""), (-5, "", "0"),
        ]
        for (total, minutes, seconds) in cases {
            let fields = TimeFields(totalSeconds: total)
            #expect(fields.minutes == minutes, "minutes of \(total)")
            #expect(fields.seconds == seconds, "seconds of \(total)")
            #expect(fields.totalSeconds == max(total, 0))
        }
        // The two fields are added, so 90 in the seconds field is a minute and a half.
        #expect(TimeFields(minutes: "", seconds: "90").totalSeconds == 90)
        #expect(TimeFields(minutes: "2", seconds: "75").totalSeconds == 195)
        #expect(TimeFields().totalSeconds == 0)
    }

    @Test func aStepGoesThroughItsFormUnchanged() {
        for block in frozenVersion1Workout.blocks {
            if case .step(let step) = block {
                #expect(StepForm(step).step == step)
            }
        }
        let tipped = WorkoutStep(name: "March", seconds: 75, kind: .warmUp, tip: "Stand tall")
        let form = StepForm(tipped)
        #expect(form.name == "March")
        #expect(form.time == TimeFields(minutes: "1", seconds: "15"))
        #expect(form.tip == "Stand tall")
        #expect(form.step == tipped)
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

    @Test func whatIsTypedBecomesTheStep() {
        var form = StepForm(WorkoutDraft.newStep)
        form.name = "Plank"
        form.time = TimeFields(minutes: "1", seconds: "5")
        form.tip = "  Keep your hips level \n"
        #expect(form.step == WorkoutStep(name: "Plank", seconds: 65, kind: .work, tip: "Keep your hips level"))
        form.tip = "   "
        #expect(form.step.tip == nil)
        form.time = TimeFields()
        #expect(form.step.seconds == 0)
    }

    @Test func aRepeatBlockGoesThroughItsFormUnchanged() {
        let block = RepeatBlock(rounds: 4, workSeconds: 30, restSeconds: 90, exercises: ["Squat", "Push-up"])
        let form = RepeatForm(block)
        #expect(form.rounds == "4")
        #expect(form.work == TimeFields(minutes: "", seconds: "30"))
        #expect(form.rest == TimeFields(minutes: "1", seconds: "30"))
        #expect(form.exercises.map(\.name) == ["Squat", "Push-up"])
        #expect(form.block == block)

        for starter in StarterTemplates.all {
            for case .repeating(let saved) in starter.blocks {
                #expect(RepeatForm(saved).block == saved)
            }
        }
        // Rest 0 means no rest and stays 0.
        let noRest = RepeatBlock(rounds: 1, workSeconds: 20, restSeconds: 0, exercises: ["Hold"])
        #expect(RepeatForm(noRest).block == noRest)

        // Rounds that equal the number of exercises open as an empty field and go on following them.
        var following = RepeatForm(RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 30, exercises: ["Squat", "Lunge"]))
        #expect(following.rounds == "")
        #expect(following.block.rounds == 2)
        let added = following.addExercise()
        following.exercises[2].name = "Jump"
        #expect(following.exercises[2].id == added)
        #expect(following.block == RepeatBlock(rounds: 3, workSeconds: 30, restSeconds: 30, exercises: ["Squat", "Lunge", "Jump"]))
        // A block with no exercise and one round is the same case.
        #expect(RepeatForm(RepeatBlock(rounds: 1, workSeconds: 30, restSeconds: 30, exercises: [])).rounds == "")
        #expect(RepeatForm(RepeatBlock(rounds: 3, workSeconds: 30, restSeconds: 30, exercises: [])).rounds == "3")
    }

    @Test func aNewRepeatBlockOpensWithOneEmptyExerciseAndFollowsTheExercises() {
        var form = RepeatForm(WorkoutDraft.newRepeat)
        #expect(form.rounds == "")
        #expect(form.exercises.map(\.name) == [""])
        #expect(form.block == WorkoutDraft.newRepeat)

        form.exercises[0].name = " Squat "
        let second = form.addExercise()
        #expect(form.exercises.last?.id == second)
        form.exercises[1].name = "Lunge"
        form.addExercise()
        // The empty third field is left out; one round per exercise while rounds is empty.
        #expect(form.block == RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 30, exercises: ["Squat", "Lunge"]))

        form.rounds = "6"
        #expect(form.block.rounds == 6)
        form.rounds = "0"
        #expect(form.block.rounds == 0)
    }

    @Test func exercisesMoveAndGo() {
        var form = RepeatForm(RepeatBlock(rounds: 5, workSeconds: 30, restSeconds: 30, exercises: ["A", "B", "C"]))
        let ids = form.exercises.map(\.id)
        form.moveExercises(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(form.names == ["C", "A", "B"])
        #expect(form.exercises.map(\.id) == [ids[2], ids[0], ids[1]])
        form.deleteExercises(atOffsets: IndexSet(integer: 1))
        #expect(form.names == ["C", "B"])
        // Rounds were written out when the block opened, so they stay.
        #expect(form.block.rounds == 5)
        form.deleteExercises(atOffsets: IndexSet([0, 1, 5]))
        #expect(form.names.isEmpty)
    }
}
