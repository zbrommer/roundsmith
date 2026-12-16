import Foundation
@testable import WorkoutCore

/// The moment every engine test starts at.
let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

/// `seconds` after `t0`.
func after(_ seconds: TimeInterval) -> Date {
    t0.addingTimeInterval(seconds)
}

/// 95 seconds, 7 steps:
/// 0 Warm 0-10 | 1 A 10-30 (round 1) | 2 Rest 30-40 | 3 B 40-60 (round 2) | 4 Rest 60-70 | 5 A 70-90 (round 3) | 6 Cool 90-95
func sampleWorkout() -> Workout {
    Workout(name: "Sample", blocks: [
        .step(WorkoutStep(name: "Warm", seconds: 10, kind: .warmUp)),
        .repeating(RepeatBlock(rounds: 3, workSeconds: 20, restSeconds: 10, exercises: ["A", "B"])),
        .step(WorkoutStep(name: "Cool", seconds: 5, kind: .coolDown)),
    ])
}

/// 7 seconds, 2 steps: 0 X 0-5 (work) | 1 Y 5-7 (rest)
func shortWorkout() -> Workout {
    Workout(name: "Short", blocks: [
        .step(WorkoutStep(name: "X", seconds: 5, kind: .work)),
        .step(WorkoutStep(name: "Y", seconds: 2, kind: .rest)),
    ])
}

/// An engine on `clock`, already started.
func startedEngine(_ clock: ManualClock, _ workout: Workout = sampleWorkout()) -> WorkoutEngine {
    var engine = WorkoutEngine(workout: workout, clock: clock)
    engine.start()
    return engine
}

func started(_ engine: WorkoutEngine, _ index: Int, at seconds: TimeInterval) -> EngineEvent {
    EngineEvent(at: after(seconds), kind: .stepStarted(engine.snapshot.plan.steps[index]))
}

func tick(_ secondsLeft: Int, step: Int, at seconds: TimeInterval) -> EngineEvent {
    EngineEvent(at: after(seconds), kind: .countdown(secondsLeft: secondsLeft, stepIndex: step))
}

func finished(at seconds: TimeInterval) -> EngineEvent {
    EngineEvent(at: after(seconds), kind: .workoutFinished)
}

/// The names of the steps that started, in order.
func startedNames(_ events: [EngineEvent]) -> [String] {
    events.compactMap { event -> String? in
        if case .stepStarted(let step) = event.kind { return step.name }
        return nil
    }
}
