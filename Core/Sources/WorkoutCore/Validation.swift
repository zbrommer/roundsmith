import Foundation

/// One thing wrong with a workout as entered. `blockIndex` is nil when it concerns the workout itself.
public struct ValidationIssue: Sendable, Hashable {
    public enum Problem: String, Sendable, Hashable, CaseIterable {
        /// The workout's name is blank.
        case emptyWorkoutName
        /// The workout has no blocks.
        case noBlocks
        /// A step's name is blank.
        case emptyStepName
        /// A step's duration, or a repeat block's work time, is zero or negative.
        case durationNotPositive
        /// A duration is above `WorkoutModel.maxStepSeconds`.
        case durationTooLong
        /// A repeat block has zero or negative rounds.
        case roundsNotPositive
        /// A repeat block has more than `WorkoutModel.maxRounds` rounds.
        case tooManyRounds
        /// A repeat block's rest time is negative (0 is allowed and means no rest).
        case restNegative
        /// A repeat block has no exercise names.
        case noExercises
        /// One of a repeat block's exercise names is blank.
        case emptyExerciseName
    }

    public let problem: Problem
    public let blockIndex: Int?

    public init(_ problem: Problem, blockIndex: Int? = nil) {
        self.problem = problem
        self.blockIndex = blockIndex
    }
}

extension String {
    /// The string without leading and trailing whitespace and newlines.
    var trimmedName: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Workout {
    /// Everything wrong with the workout, in block order. Empty means the workout is valid.
    ///
    /// Validation only reports. `expanded()` accepts any workout and applies the lenient rules written on it.
    public func validate() -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if name.trimmedName.isEmpty {
            issues.append(ValidationIssue(.emptyWorkoutName))
        }
        if blocks.isEmpty {
            issues.append(ValidationIssue(.noBlocks))
        }
        for (index, block) in blocks.enumerated() {
            switch block {
            case .step(let step):
                if step.name.trimmedName.isEmpty {
                    issues.append(ValidationIssue(.emptyStepName, blockIndex: index))
                }
                if step.seconds <= 0 {
                    issues.append(ValidationIssue(.durationNotPositive, blockIndex: index))
                }
                if step.seconds > WorkoutModel.maxStepSeconds {
                    issues.append(ValidationIssue(.durationTooLong, blockIndex: index))
                }
            case .repeating(let repeatBlock):
                if repeatBlock.rounds <= 0 {
                    issues.append(ValidationIssue(.roundsNotPositive, blockIndex: index))
                }
                if repeatBlock.rounds > WorkoutModel.maxRounds {
                    issues.append(ValidationIssue(.tooManyRounds, blockIndex: index))
                }
                if repeatBlock.workSeconds <= 0 {
                    issues.append(ValidationIssue(.durationNotPositive, blockIndex: index))
                }
                if repeatBlock.workSeconds > WorkoutModel.maxStepSeconds || repeatBlock.restSeconds > WorkoutModel.maxStepSeconds {
                    issues.append(ValidationIssue(.durationTooLong, blockIndex: index))
                }
                if repeatBlock.restSeconds < 0 {
                    issues.append(ValidationIssue(.restNegative, blockIndex: index))
                }
                if repeatBlock.exercises.isEmpty {
                    issues.append(ValidationIssue(.noExercises, blockIndex: index))
                }
                if repeatBlock.exercises.contains(where: { $0.trimmedName.isEmpty }) {
                    issues.append(ValidationIssue(.emptyExerciseName, blockIndex: index))
                }
            }
        }
        return issues
    }

    /// True when `validate()` finds nothing.
    public var isValid: Bool {
        validate().isEmpty
    }
}
