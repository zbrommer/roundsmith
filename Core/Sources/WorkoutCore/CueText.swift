import Foundation

/// The words the audio layer speaks. Cue text is derived from a step, never stored with the workout.
public enum CueText {
    /// Spoken when the workout ends.
    public static let workoutFinished = "Workout complete"

    /// Spoken when a step starts: "Go, chair squat" for work, "Easy" for rest, the step's name for
    /// warm-up and cool-down steps.
    public static func spoken(for step: TimedStep) -> String {
        switch step.kind {
        case .work:
            return "Go, \(midSentence(step.name))"
        case .rest:
            return "Easy"
        case .warmUp, .coolDown:
            return step.name
        }
    }

    /// Spoken for an engine event: the step's cue, the number for a countdown tick, or the finish line.
    public static func spoken(for event: EngineEvent.Kind) -> String {
        switch event {
        case .stepStarted(let step):
            return spoken(for: step)
        case .countdown(let secondsLeft, _):
            return String(secondsLeft)
        case .workoutFinished:
            return workoutFinished
        }
    }

    /// "Chair squat" becomes "chair squat"; a name that starts with capitals ("TRX row") is left alone.
    private static func midSentence(_ name: String) -> String {
        guard let first = name.first, first.isUppercase else { return name }
        let rest = name.dropFirst()
        if let second = rest.first, second.isUppercase { return name }
        return first.lowercased() + String(rest)
    }
}
