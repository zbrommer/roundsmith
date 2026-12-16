import Foundation
import Testing
@testable import WorkoutCore

// Timeline of `sampleWorkout()` (95 s):
// 0 Warm 0-10 | 1 A 10-30 (round 1) | 2 Rest 30-40 | 3 B 40-60 (round 2) | 4 Rest 60-70 | 5 A 70-90 (round 3) | 6 Cool 90-95

@Suite struct EngineStateTests {
    @Test func idleShowsTheFirstStepAndTheFullTime() {
        let clock = ManualClock(t0)
        let engine = WorkoutEngine(workout: sampleWorkout(), clock: clock)
        let state = engine.state
        #expect(state.status == .idle)
        #expect(state.currentStep?.name == "Warm")
        #expect(state.nextStep?.name == "A")
        #expect(state.stepRemaining == 10)
        #expect(state.workoutRemaining == 95)
        #expect(state.progress == 0)
    }

    @Test func startRunsFromTheStoredEndDate() {
        let clock = ManualClock(t0)
        var engine = WorkoutEngine(workout: sampleWorkout(), clock: clock)
        let events = engine.start()
        #expect(events == [started(engine, 0, at: 0)])
        #expect(engine.snapshot.phase == .running(endDate: after(95)))

        clock.advance(by: 4)
        let state = engine.state
        #expect(state.status == .running)
        #expect(state.currentStep?.index == 0)
        #expect(state.nextStep?.index == 1)
        #expect(state.stepRemaining == 6)
        #expect(state.workoutRemaining == 91)
        #expect(state.progress == 4.0 / 95.0)
        #expect(state.round == nil)
    }

    @Test func stateIsReadAtAnyTimeWithoutChangingTheEngine() {
        let clock = ManualClock(t0)
        let engine = startedEngine(clock)
        let before = engine.snapshot
        let later = engine.state(at: after(45))
        #expect(later.currentStep?.name == "B")
        #expect(later.round == 2)
        #expect(later.roundCount == 3)
        #expect(later.stepRemaining == 15)
        #expect(later.nextStep?.name == "Rest")
        #expect(engine.snapshot == before)
        #expect(engine.state.currentStep?.name == "Warm")
    }

    @Test func wholeSecondsRoundUp() {
        let clock = ManualClock(t0)
        let engine = startedEngine(clock)
        #expect(engine.state.stepSecondsLeft == 10)
        clock.advance(by: 0.5)
        #expect(engine.state.stepSecondsLeft == 10)
        #expect(engine.state.workoutSecondsLeft == 95)
        clock.set(after(9.5))
        #expect(engine.state.stepSecondsLeft == 1)
    }

    @Test func startTwiceDoesNothing() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 4)
        #expect(engine.start() == [])
        #expect(engine.snapshot.phase == .running(endDate: after(95)))
    }

    @Test func commandsBeforeStartDoNothing() {
        let clock = ManualClock(t0)
        var engine = WorkoutEngine(workout: sampleWorkout(), clock: clock)
        #expect(engine.skip() == [])
        #expect(engine.back() == [])
        #expect(engine.pause() == [])
        #expect(engine.resume() == [])
        #expect(engine.advance() == [])
        #expect(engine.upcomingEvents() == [])
        #expect(engine.snapshot.phase == .idle)
    }
}

@Suite struct EnginePauseResumeTests {
    @Test func pauseStoresRemainingAndResumeSetsANewEndDate() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 4)
        #expect(engine.pause() == [])
        #expect(engine.snapshot.phase == .paused(remaining: 91))

        clock.advance(by: 100)
        let paused = engine.state
        #expect(paused.status == .paused)
        #expect(paused.currentStep?.index == 0)
        #expect(paused.stepRemaining == 6)
        #expect(paused.workoutRemaining == 91)
        #expect(engine.advance() == [])

        #expect(engine.resume() == [])
        #expect(engine.snapshot.phase == .running(endDate: after(195)))
        clock.advance(by: 1)
        let running = engine.state
        #expect(running.status == .running)
        #expect(running.stepRemaining == 5)
        #expect(running.workoutRemaining == 90)
    }

    @Test func pauseHandsOutWhatCameDueFirst() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 12)
        #expect(engine.pause() == [
            tick(3, step: 0, at: 7), tick(2, step: 0, at: 8), tick(1, step: 0, at: 9), started(engine, 1, at: 10),
        ])
        #expect(engine.state.currentStep?.name == "A")
        #expect(engine.state.stepRemaining == 18)
    }

    @Test func noEventIsRepeatedOrLostAcrossAPause() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 8)
        #expect(engine.pause() == [tick(3, step: 0, at: 7), tick(2, step: 0, at: 8)])
        clock.advance(by: 50)
        engine.resume()
        // Resumed at 58 with 2 s of the warm-up left: the last tick is due at 59, the next step at 60.
        clock.advance(by: 2)
        #expect(engine.advance() == [tick(1, step: 0, at: 59), started(engine, 1, at: 60)])
    }

    @Test func skipAndBackWhilePausedStayPaused() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 4)
        engine.pause()
        #expect(engine.skip() == [started(engine, 1, at: 4)])
        #expect(engine.snapshot.phase == .paused(remaining: 85))
        #expect(engine.state.status == .paused)
        #expect(engine.state.currentStep?.name == "A")
        #expect(engine.state.stepRemaining == 20)

        // At the very start of a step, back goes to the previous one.
        #expect(engine.back() == [started(engine, 0, at: 4)])
        #expect(engine.snapshot.phase == .paused(remaining: 95))
        #expect(engine.state.currentStep?.name == "Warm")
    }
}

@Suite struct EngineSkipBackTests {
    @Test func skipAtTheFirstStep() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 4)
        #expect(engine.skip() == [started(engine, 1, at: 4)])
        let state = engine.state
        #expect(state.currentStep?.name == "A")
        #expect(state.round == 1)
        #expect(state.roundCount == 3)
        #expect(state.nextStep?.name == "Rest")
        #expect(state.stepRemaining == 20)
        #expect(state.workoutRemaining == 85)
        #expect(engine.snapshot.phase == .running(endDate: after(89)))
    }

    @Test func backAtTheFirstStepAlwaysRestartsIt() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 1)
        #expect(engine.back() == [started(engine, 0, at: 1)])
        #expect(engine.state.currentStep?.index == 0)
        #expect(engine.state.stepRemaining == 10)
        #expect(engine.state.workoutRemaining == 95)

        clock.advance(by: 5)
        #expect(engine.back() == [started(engine, 0, at: 6)])
        #expect(engine.state.stepRemaining == 10)
        #expect(engine.snapshot.phase == .running(endDate: after(101)))
    }

    @Test func backLateInTheLastStepRestartsIt() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 94)
        engine.advance()
        #expect(engine.state.currentStep?.name == "Cool")
        #expect(engine.state.nextStep == nil)
        #expect(engine.back() == [started(engine, 6, at: 94)])
        #expect(engine.state.currentStep?.name == "Cool")
        #expect(engine.state.stepRemaining == 5)
    }

    @Test func backEarlyInTheLastStepGoesToThePreviousStep() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 92)
        engine.advance()
        #expect(engine.back() == [started(engine, 5, at: 92)])
        let state = engine.state
        #expect(state.currentStep?.name == "A")
        #expect(state.round == 3)
        #expect(state.roundCount == 3)
        #expect(state.stepRemaining == 20)
        #expect(state.nextStep?.name == "Cool")
        #expect(state.workoutRemaining == 25)
    }

    @Test func backAtExactlyTheWindowRestartsTheStep() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 43)
        engine.advance()
        #expect(engine.back() == [started(engine, 3, at: 43)])
        #expect(engine.state.currentStep?.name == "B")
    }

    @Test func skipAtTheLastStepFinishes() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 91)
        engine.advance()
        #expect(engine.skip() == [finished(at: 91)])
        #expect(engine.snapshot.phase == .finished)
        let state = engine.state
        #expect(state.status == .finished)
        #expect(state.currentStep == nil)
        #expect(state.progress == 1)
        #expect(state.workoutRemaining == 0)
    }

    @Test func skipAndBackInsideARepeatBlock() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 45)
        engine.advance()
        #expect(engine.state.currentStep?.name == "B")

        // 5 s into B: back restarts B.
        #expect(engine.back() == [started(engine, 3, at: 45)])
        #expect(engine.state.currentStep?.index == 3)
        #expect(engine.state.round == 2)
        #expect(engine.state.stepRemaining == 20)

        // Pressed again at once: the rest of round 1.
        #expect(engine.back() == [started(engine, 2, at: 45)])
        #expect(engine.state.currentStep?.kind == .rest)
        #expect(engine.state.round == 1)
        #expect(engine.state.stepRemaining == 10)

        #expect(engine.skip() == [started(engine, 3, at: 45)])
        #expect(engine.skip() == [started(engine, 4, at: 45)])
        let state = engine.state
        #expect(state.currentStep?.kind == .rest)
        #expect(state.round == 2)
        #expect(state.roundCount == 3)
        #expect(state.nextStep?.name == "A")
        #expect(state.nextStep?.round == 3)
        #expect(state.workoutRemaining == 35)
    }

    @Test func skipHandsOutWhatCameDueThenTheNewStep() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 8)
        #expect(engine.skip() == [tick(3, step: 0, at: 7), tick(2, step: 0, at: 8), started(engine, 1, at: 8)])
        // The skipped step's last tick never comes.
        clock.advance(by: 2)
        #expect(engine.advance() == [])
    }

    @Test func finishEndsTheWorkoutFromAnyPhase() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 12)
        #expect(engine.finish() == [
            tick(3, step: 0, at: 7), tick(2, step: 0, at: 8), tick(1, step: 0, at: 9), started(engine, 1, at: 10),
            finished(at: 12),
        ])
        #expect(engine.state.status == .finished)
        #expect(engine.state.progress == 1)

        clock.advance(by: 5)
        #expect(engine.finish() == [])
        #expect(engine.skip() == [])
        #expect(engine.back() == [])
        #expect(engine.pause() == [])
        #expect(engine.resume() == [])
        #expect(engine.start() == [])
        #expect(engine.advance() == [])
        #expect(engine.snapshot.phase == .finished)

        var paused = startedEngine(ManualClock(t0))
        paused.pause()
        #expect(paused.finish() == [finished(at: 0)])
        #expect(paused.snapshot.phase == .finished)
    }
}

@Suite struct EngineCatchUpTests {
    @Test func aClockJumpAcrossSeveralSteps() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 65)

        // The state is right before anything catches up.
        let state = engine.state
        #expect(state.status == .running)
        #expect(state.currentStep?.index == 4)
        #expect(state.currentStep?.kind == .rest)
        #expect(state.round == 2)
        #expect(state.stepRemaining == 5)
        #expect(state.workoutRemaining == 30)
        #expect(state.nextStep?.name == "A")

        #expect(engine.advance() == [
            tick(3, step: 0, at: 7), tick(2, step: 0, at: 8), tick(1, step: 0, at: 9),
            started(engine, 1, at: 10),
            tick(3, step: 1, at: 27), tick(2, step: 1, at: 28), tick(1, step: 1, at: 29),
            started(engine, 2, at: 30),
            tick(3, step: 2, at: 37), tick(2, step: 2, at: 38), tick(1, step: 2, at: 39),
            started(engine, 3, at: 40),
            tick(3, step: 3, at: 57), tick(2, step: 3, at: 58), tick(1, step: 3, at: 59),
            started(engine, 4, at: 60),
        ])
        #expect(engine.advance() == [])
        #expect(engine.snapshot.phase == .running(endDate: after(95)))
    }

    @Test func aClockJumpPastTheEnd() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 1_000)

        let state = engine.state
        #expect(state.status == .finished)
        #expect(state.currentStep == nil)
        #expect(state.nextStep == nil)
        #expect(state.stepRemaining == 0)
        #expect(state.workoutRemaining == 0)
        #expect(state.progress == 1)

        let events = engine.advance()
        // 6 step starts after the first, 3 ticks in each of 7 steps, 1 finish.
        #expect(events.count == 28)
        #expect(startedNames(events) == ["A", "Rest", "B", "Rest", "A", "Cool"])
        #expect(events.last == finished(at: 95))
        #expect(events.map(\.at) == events.map(\.at).sorted())
        #expect(engine.snapshot.phase == .finished)
        #expect(engine.advance() == [])
    }

    @Test func theEndIsReachedExactlyAtTheEndDate() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.set(after(94.5))
        #expect(engine.state.status == .running)
        #expect(engine.state.stepRemaining == 0.5)
        engine.advance()
        clock.set(after(95))
        #expect(engine.state.status == .finished)
        #expect(engine.advance() == [finished(at: 95)])
    }

    @Test func eventsComeOnceAsTheClockMoves() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 6.5)
        #expect(engine.advance() == [])
        clock.advance(by: 0.5)
        #expect(engine.advance() == [tick(3, step: 0, at: 7)])
        #expect(engine.advance() == [])
        clock.advance(by: 3)
        #expect(engine.advance() == [tick(2, step: 0, at: 8), tick(1, step: 0, at: 9), started(engine, 1, at: 10)])
    }

    @Test func theSnapshotOnlyChangesWhenSomethingHappens() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        let atStart = engine.snapshot
        clock.advance(by: 6.5)
        #expect(engine.advance() == [])
        #expect(engine.snapshot == atStart)
        clock.advance(by: 0.5)
        #expect(engine.advance() == [tick(3, step: 0, at: 7)])
        #expect(engine.snapshot.eventCursor == after(7))
        #expect(engine.snapshot != atStart)
    }

    @Test func aClockThatGoesBackwardsRepeatsNothing() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.set(after(8))
        #expect(engine.advance() == [tick(3, step: 0, at: 7), tick(2, step: 0, at: 8)])
        clock.set(after(5))
        #expect(engine.advance() == [])
        #expect(engine.state.stepRemaining == 5)
        clock.set(after(9))
        #expect(engine.advance() == [tick(1, step: 0, at: 9)])
    }
}

@Suite struct EngineEdgeWorkoutTests {
    @Test func aWorkoutWithNoStepsFinishesAtOnce() {
        let clock = ManualClock(t0)
        var engine = WorkoutEngine(workout: Workout(name: "Empty", blocks: []), clock: clock)
        let idle = engine.state
        #expect(idle.status == .idle)
        #expect(idle.currentStep == nil)
        #expect(idle.workoutRemaining == 0)
        #expect(idle.progress == 0)

        #expect(engine.start() == [finished(at: 0)])
        #expect(engine.state.status == .finished)
        #expect(engine.state.progress == 1)
        #expect(engine.upcomingEvents() == [])
        #expect(engine.advance() == [])
    }

    @Test func aWorkoutOfOnlyZeroLengthStepsFinishesAtOnce() {
        let clock = ManualClock(t0)
        let workout = Workout(name: "Zero", blocks: [.step(WorkoutStep(name: "Nothing", seconds: 0, kind: .work))])
        var engine = WorkoutEngine(workout: workout, clock: clock)
        #expect(engine.snapshot.plan.steps.isEmpty)
        #expect(engine.start() == [finished(at: 0)])
        #expect(engine.snapshot.phase == .finished)
    }

    @Test func aSingleStepWorkout() {
        let clock = ManualClock(t0)
        let workout = Workout(name: "One", blocks: [.step(WorkoutStep(name: "Plank", seconds: 5, kind: .work))])
        var engine = startedEngine(clock, workout)
        #expect(engine.state.currentStep?.name == "Plank")
        #expect(engine.state.nextStep == nil)

        clock.advance(by: 2)
        #expect(engine.state.stepRemaining == 3)
        #expect(engine.state.workoutRemaining == 3)
        #expect(engine.state.progress == 0.4)

        // Back in the first moments of the only step restarts it: it now ends at 7.
        // The 3-second tick of the first run was due at this very moment, so it comes first.
        #expect(engine.back() == [tick(3, step: 0, at: 2), started(engine, 0, at: 2)])
        #expect(engine.state.stepRemaining == 5)

        clock.advance(by: 5)
        #expect(engine.state.status == .finished)
        #expect(engine.advance() == [
            tick(3, step: 0, at: 4), tick(2, step: 0, at: 5), tick(1, step: 0, at: 6), finished(at: 7),
        ])
    }

    @Test func skipOnASingleStepWorkoutFinishes() {
        let clock = ManualClock(t0)
        let workout = Workout(name: "One", blocks: [.step(WorkoutStep(name: "Plank", seconds: 5, kind: .work))])
        var engine = startedEngine(clock, workout)
        clock.advance(by: 1)
        #expect(engine.skip() == [finished(at: 1)])
        #expect(engine.state.status == .finished)
    }
}

// Timeline of `shortWorkout()` (7 s): 0 X 0-5 | 1 Y 5-7
@Suite struct EngineUpcomingEventTests {
    @Test func listsEveryCueFromNowToTheEnd() {
        let clock = ManualClock(t0)
        let engine = startedEngine(clock, shortWorkout())
        // Y is 2 s long, so it has only the 1-second tick.
        #expect(engine.upcomingEvents() == [
            tick(3, step: 0, at: 2), tick(2, step: 0, at: 3), tick(1, step: 0, at: 4),
            started(engine, 1, at: 5),
            tick(1, step: 1, at: 6),
            finished(at: 7),
        ])

        clock.advance(by: 2.5)
        #expect(engine.upcomingEvents().count == 5)
        #expect(engine.upcomingEvents(limit: 2) == [tick(2, step: 0, at: 3), tick(1, step: 0, at: 4)])
        #expect(engine.upcomingEvents(limit: 0) == [])
    }

    @Test func aStepOfThreeSecondsHasTwoTicksAndOfOneSecondNone() {
        let clock = ManualClock(t0)
        let workout = Workout(name: "Tiny", blocks: [
            .step(WorkoutStep(name: "Three", seconds: 3, kind: .work)),
            .step(WorkoutStep(name: "One", seconds: 1, kind: .rest)),
        ])
        let engine = startedEngine(clock, workout)
        #expect(engine.upcomingEvents() == [
            tick(2, step: 0, at: 1), tick(1, step: 0, at: 2),
            started(engine, 1, at: 3),
            finished(at: 4),
        ])
    }

    @Test func nothingIsUpcomingWhilePausedAndResumeMovesEveryCue() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock, shortWorkout())
        clock.advance(by: 2.5)
        #expect(engine.pause() == [tick(3, step: 0, at: 2)])
        #expect(engine.upcomingEvents() == [])

        clock.advance(by: 10)
        engine.resume()
        // Resumed at 12.5 with 4.5 s left: the workout now ends at 17.
        #expect(engine.upcomingEvents() == [
            tick(2, step: 0, at: 13), tick(1, step: 0, at: 14),
            started(engine, 1, at: 15),
            tick(1, step: 1, at: 16),
            finished(at: 17),
        ])
    }

    @Test func skipAndBackMoveEveryCue() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock, shortWorkout())
        clock.advance(by: 2.5)
        #expect(engine.skip() == [tick(3, step: 0, at: 2), started(engine, 1, at: 2.5)])
        #expect(engine.upcomingEvents() == [tick(1, step: 1, at: 3.5), finished(at: 4.5)])

        // Back at the start of Y goes to X, which starts again now and ends the workout at 9.5.
        #expect(engine.back() == [started(engine, 0, at: 2.5)])
        #expect(engine.upcomingEvents() == [
            tick(3, step: 0, at: 4.5), tick(2, step: 0, at: 5.5), tick(1, step: 0, at: 6.5),
            started(engine, 1, at: 7.5),
            tick(1, step: 1, at: 8.5),
            finished(at: 9.5),
        ])
    }

    @Test func nothingIsUpcomingAfterTheFinish() {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock, shortWorkout())
        engine.finish()
        #expect(engine.upcomingEvents() == [])
    }
}

@Suite struct EngineSnapshotTests {
    private func roundTrip(_ snapshot: EngineSnapshot) throws -> EngineSnapshot {
        let data = try JSONEncoder().encode(snapshot)
        return try JSONDecoder().decode(EngineSnapshot.self, from: data)
    }

    @Test func aRunningSnapshotRestoresAndCatchesUp() throws {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 12)
        engine.advance()

        let restoredSnapshot = try roundTrip(engine.snapshot)
        #expect(restoredSnapshot == engine.snapshot)
        #expect(restoredSnapshot.phase == .running(endDate: after(95)))
        #expect(restoredSnapshot.eventCursor == after(12))

        // Relaunched 23 s later, on a new clock.
        var restored = WorkoutEngine(snapshot: restoredSnapshot, clock: ManualClock(after(35)))
        let state = restored.state
        #expect(state.status == .running)
        #expect(state.currentStep?.index == 2)
        #expect(state.currentStep?.kind == .rest)
        #expect(state.stepRemaining == 5)
        #expect(restored.advance() == [
            tick(3, step: 1, at: 27), tick(2, step: 1, at: 28), tick(1, step: 1, at: 29), started(restored, 2, at: 30),
        ])
    }

    @Test func aPausedSnapshotRestoresPaused() throws {
        let clock = ManualClock(t0)
        var engine = startedEngine(clock)
        clock.advance(by: 12)
        engine.pause()

        let restoredSnapshot = try roundTrip(engine.snapshot)
        #expect(restoredSnapshot == engine.snapshot)
        #expect(restoredSnapshot.phase == .paused(remaining: 83))

        let later = ManualClock(after(5_000))
        var restored = WorkoutEngine(snapshot: restoredSnapshot, clock: later)
        #expect(restored.state.status == .paused)
        #expect(restored.state.currentStep?.name == "A")
        #expect(restored.state.stepRemaining == 18)
        restored.resume()
        later.advance(by: 1)
        #expect(restored.state.status == .running)
        #expect(restored.state.stepRemaining == 17)
    }

    @Test func idleAndFinishedSnapshotsRoundTrip() throws {
        let clock = ManualClock(t0)
        var engine = WorkoutEngine(workout: sampleWorkout(), clock: clock)
        let idle = try roundTrip(engine.snapshot)
        #expect(idle == engine.snapshot)
        #expect(idle.phase == .idle)
        #expect(idle.plan.totalSeconds == 95)

        engine.start()
        engine.finish()
        let finishedSnapshot = try roundTrip(engine.snapshot)
        #expect(finishedSnapshot.phase == .finished)
        #expect(WorkoutEngine(snapshot: finishedSnapshot, clock: clock).state.status == .finished)
    }
}
