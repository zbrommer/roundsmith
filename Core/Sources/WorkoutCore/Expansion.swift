import Foundation

/// One step of an expanded workout, with its place in the whole.
public struct TimedStep: Codable, Sendable, Hashable, Identifiable {
    /// Position in `ExpandedWorkout.steps`, from 0.
    public let index: Int
    public let name: String
    public let kind: StepKind
    public let tip: String?
    /// Duration in whole seconds, always above 0.
    public let seconds: Int
    /// Seconds from the start of the workout to the start of this step.
    public let startOffset: Int
    /// Index of the block in `Workout.blocks` this step came from.
    public let blockIndex: Int
    /// Round X of Y, from 1, when the step is in a repeat block. A rest belongs to the round it follows.
    public let round: Int?
    public let roundCount: Int?

    public var id: Int { index }

    /// Seconds from the start of the workout to the end of this step.
    public var endOffset: Int { startOffset + seconds }
}

/// A workout as a flat list of timed steps. This is what the timer engine runs.
public struct ExpandedWorkout: Codable, Sendable, Hashable {
    public let name: String
    public let steps: [TimedStep]
    public let totalSeconds: Int
}

extension Workout {
    /// The workout as a flat list of timed steps with start offsets and the total time.
    ///
    /// Expansion never fails. It is lenient with input that `validate()` reports:
    /// - a step of 0 or fewer seconds is left out;
    /// - a repeat block with 0 or fewer rounds, or 0 or fewer work seconds, is left out;
    /// - rest of 0 or fewer seconds means no rest steps;
    /// - a blank step or exercise name (or an empty exercise list) becomes the kind's default name;
    /// - a duration above `WorkoutModel.maxStepSeconds` and rounds above `WorkoutModel.maxRounds` are cut to those limits.
    /// Names are trimmed of surrounding whitespace. A workout with nothing left has no steps and a total of 0.
    public func expanded() -> ExpandedWorkout {
        var steps: [TimedStep] = []
        var offset = 0

        func add(name: String, kind: StepKind, tip: String?, seconds: Int, blockIndex: Int, round: Int?, roundCount: Int?) {
            let trimmed = name.trimmedName
            let length = min(seconds, WorkoutModel.maxStepSeconds)
            steps.append(TimedStep(
                index: steps.count,
                name: trimmed.isEmpty ? kind.defaultName : trimmed,
                kind: kind,
                tip: tip,
                seconds: length,
                startOffset: offset,
                blockIndex: blockIndex,
                round: round,
                roundCount: roundCount
            ))
            offset += length
        }

        for (blockIndex, block) in blocks.enumerated() {
            switch block {
            case .step(let step):
                guard step.seconds > 0 else { continue }
                add(name: step.name, kind: step.kind, tip: step.tip, seconds: step.seconds,
                    blockIndex: blockIndex, round: nil, roundCount: nil)
            case .repeating(let repeatBlock):
                guard repeatBlock.rounds > 0, repeatBlock.workSeconds > 0 else { continue }
                let rounds = min(repeatBlock.rounds, WorkoutModel.maxRounds)
                for round in 1...rounds {
                    let exercise = repeatBlock.exercises.isEmpty ? "" : repeatBlock.exercises[(round - 1) % repeatBlock.exercises.count]
                    add(name: exercise, kind: .work, tip: nil, seconds: repeatBlock.workSeconds,
                        blockIndex: blockIndex, round: round, roundCount: rounds)
                    if round < rounds, repeatBlock.restSeconds > 0 {
                        add(name: StepKind.rest.defaultName, kind: .rest, tip: nil, seconds: repeatBlock.restSeconds,
                            blockIndex: blockIndex, round: round, roundCount: rounds)
                    }
                }
            }
        }
        return ExpandedWorkout(name: name.trimmedName, steps: steps, totalSeconds: offset)
    }

    /// Total time of the expanded workout, in seconds.
    public var totalSeconds: Int {
        expanded().totalSeconds
    }
}
