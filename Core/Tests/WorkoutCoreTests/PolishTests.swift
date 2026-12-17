import Foundation
import Testing
@testable import WorkoutCore

@Suite struct CueSettingsSoundTests {
    @Test func aRunHasSoundWhileVoiceOrBeepsAreOn() {
        #expect(CueSettings().hasSound)
        #expect(CueSettings(voice: false).hasSound)
        #expect(CueSettings(beeps: false).hasSound)
        #expect(!CueSettings(voice: false, beeps: false).hasSound)
        // Taps are not sound: they change nothing here.
        #expect(!CueSettings(voice: false, beeps: false, haptics: true).hasSound)
        #expect(CueSettings(haptics: false).hasSound)
    }
}

@Suite struct QuietMomentTests {
    @Test func theMiddleOfALongStepIsQuietNow() {
        #expect(CuePlan.waitForQuiet(elapsed: 10, remaining: 20) == 0)
        #expect(CuePlan.waitForQuiet(elapsed: 3, remaining: 3.2) == 0)
    }

    @Test func justAfterAStepBeganTheWaitIsTheRestOfTheStartGuard() {
        #expect(abs(CuePlan.waitForQuiet(elapsed: 0.2, remaining: 29.8) - 2.8) < 0.000_001)
        #expect(abs(CuePlan.waitForQuiet(elapsed: 0.2, remaining: 29.8, startGuard: 1) - 0.8) < 0.000_001)
    }

    @Test func insideTheCountdownTheWaitRunsIntoTheNextStep() {
        // 2 s before the end: the beeps are sounding. Quiet can come 3 s into the next step at the earliest.
        #expect(abs(CuePlan.waitForQuiet(elapsed: 28, remaining: 2) - 5) < 0.000_001)
        // Exactly at the edge of the end guard is not quiet yet.
        #expect(abs(CuePlan.waitForQuiet(elapsed: 26.9, remaining: 3.1) - 6.1) < 0.000_001)
    }

    @Test func aStepWithNoQuietMomentSendsTheCallerToTheNextStep() {
        // A 5 s step: the start guard (3 s) and the end guard (3.1 s) overlap, so no moment is quiet.
        for elapsed in stride(from: 0.0, through: 5.0, by: 0.5) {
            let remaining = 5 - elapsed
            #expect(abs(CuePlan.waitForQuiet(elapsed: elapsed, remaining: remaining) - (remaining + 3)) < 0.000_001)
        }
    }

    @Test func aStartGuardThatLeavesNoRoomBeforeTheCountdownAlsoGoesToTheNextStep() {
        // 1 s in, 5 s left: quiet would start at 3 s in, when only 3 s are left. Not enough.
        #expect(abs(CuePlan.waitForQuiet(elapsed: 1, remaining: 5) - 8) < 0.000_001)
    }

    @Test func timesBelowZeroReadAsZero() {
        #expect(abs(CuePlan.waitForQuiet(elapsed: -1, remaining: 30) - 3) < 0.000_001)
        #expect(abs(CuePlan.waitForQuiet(elapsed: 30, remaining: -1) - 3) < 0.000_001)
    }
}

@Suite struct DraftUndoTests {
    let warmUp = WorkoutBlock.step(WorkoutStep(name: " March ", seconds: 60, kind: .warmUp))
    let intervals = WorkoutBlock.repeating(RepeatBlock(rounds: 2, workSeconds: 30, restSeconds: 10, exercises: ["Squat", "Lunge"]))
    let coolDown = WorkoutBlock.step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown))

    private func draft() -> WorkoutDraft {
        WorkoutDraft(name: "Legs", blocks: [warmUp, intervals, coolDown])
    }

    @Test func aDeletedBlockComesBackInItsPlaceWithItsIdentity() throws {
        let original = draft()
        var edited = original
        let removal = try #require(edited.delete(original.items[1].id))
        #expect(edited.workout.blocks == [warmUp, coolDown])
        #expect(edited.canRestore(removal))
        #expect(edited.restore(removal))
        #expect(edited == original)
    }

    @Test func theFirstAndTheLastBlockComeBackToo() throws {
        let original = draft()
        for index in [0, 2] {
            var edited = original
            let removal = try #require(edited.delete(atOffsets: IndexSet(integer: index)))
            #expect(edited.items.count == 2)
            #expect(edited.restore(removal))
            #expect(edited == original)
        }
    }

    @Test func severalBlocksDeletedAtOnceComeBackInOrder() throws {
        let original = WorkoutDraft(name: "Many", blocks: [warmUp, intervals, coolDown, warmUp, coolDown])
        var edited = original
        let removal = try #require(edited.delete(atOffsets: IndexSet([0, 2, 4, 9])))
        #expect(removal.entries.map(\.index) == [0, 2, 4])
        #expect(edited.workout.blocks == [intervals, warmUp])
        #expect(edited.restore(removal))
        #expect(edited == original)
    }

    @Test func deletingNothingReturnsNothing() {
        var edited = draft()
        #expect(edited.delete(UUID()) == nil)
        #expect(edited.delete(atOffsets: IndexSet([7])) == nil)
        #expect(edited == draft())
    }

    @Test func aListThatChangedSinceTheDeleteIsNotRestoredInto() throws {
        var edited = draft()
        let removal = try #require(edited.delete(edited.items[0].id))
        edited.add(.step(WorkoutDraft.newStep))
        let changed = edited
        #expect(!edited.canRestore(removal))
        #expect(!edited.restore(removal))
        #expect(edited == changed)
    }

    @Test func aChangedNameDoesNotStandInTheWayOfUndo() throws {
        var edited = draft()
        let removal = try #require(edited.delete(edited.items[0].id))
        edited.name = "Legs day"
        #expect(edited.restore(removal))
        #expect(edited.workout.blocks == [warmUp, intervals, coolDown])
        #expect(edited.name == "Legs day")
    }

    @Test func theSummarySaysWhatWasDeleted() throws {
        var first = draft()
        let step = try #require(first.delete(first.items[0].id))
        #expect(step.summary == "Deleted “March”")
        var second = draft()
        let block = try #require(second.delete(second.items[1].id))
        #expect(block.summary == "Deleted repeat block")
        var third = draft()
        let two = try #require(third.delete(atOffsets: IndexSet([0, 1])))
        #expect(two.summary == "Deleted 2 steps")
    }
}

@Suite struct QuickFormEntriesTests {
    @Test func aNewFormHasNothingToLose() {
        #expect(!QuickForm().hasEntries)
    }

    @Test func anEmptyRowAddedIsNotAnEntry() {
        var form = QuickForm()
        form.exercises = ExerciseList(["", "  "])
        #expect(!form.hasEntries)
    }

    @Test func anythingEnteredIsSomethingToLose() {
        var named = QuickForm()
        named.name = "Legs"
        #expect(named.hasEntries)
        var typed = QuickForm()
        typed.exercises = ExerciseList(["Squat"])
        #expect(typed.hasEntries)
        var work = QuickForm()
        work.workSeconds = 45
        #expect(work.hasEntries)
        var rest = QuickForm()
        rest.restSeconds = 0
        #expect(rest.hasEntries)
        var rounds = QuickForm()
        rounds.rounds = 4
        #expect(rounds.hasEntries)
        var warm = QuickForm()
        warm.warmUpSeconds = 60
        #expect(warm.hasEntries)
        var cool = QuickForm()
        cool.coolDownSeconds = 60
        #expect(cool.hasEntries)
    }

    @Test func typingSomethingAndTakingItBackLeavesNothingToLose() {
        var form = QuickForm()
        form.exercises = ExerciseList(["Squat"])
        form.exercises = ExerciseList([])
        #expect(!form.hasEntries)
    }
}
