import Foundation

extension ValidationIssue.Problem {
    /// One plain sentence that tells the user what to change.
    public var message: String {
        switch self {
        case .emptyWorkoutName: return "Give the workout a name."
        case .noBlocks: return "Add at least one step."
        case .emptyStepName: return "Give this step a name."
        case .durationNotPositive: return "Set a time longer than 0 seconds."
        case .durationTooLong: return "A single step can be at most 24 hours."
        case .roundsNotPositive: return "Set at least 1 round."
        case .tooManyRounds: return "Use at most \(WorkoutModel.maxRounds) rounds."
        case .restNegative: return "Rest cannot be less than 0 seconds."
        case .noExercises: return "Add at least one exercise."
        case .emptyExerciseName: return "Give every exercise a name."
        }
    }
}

extension ValidationIssue {
    /// The problem's sentence.
    public var message: String { problem.message }
}

/// The quick generate form as the user filled it in: a workout and its problems out.
///
/// The exercises are rows (`ExerciseList`). Times are whole seconds, set with wheels (`TimeWheel`), and
/// 0 means none for the rest, the warm-up and the cool-down. Rounds are a number, or `nil` for one round
/// per exercise (`RoundsWheel`).
public struct QuickForm: Sendable, Hashable {
    public var name: String
    public var exercises: ExerciseList
    public var workSeconds: Int
    /// 0 means no rest between rounds.
    public var restSeconds: Int
    /// `nil` means one round per exercise.
    public var rounds: Int?
    /// 0 means no warm-up.
    public var warmUpSeconds: Int
    /// 0 means no cool-down.
    public var coolDownSeconds: Int

    public init(
        name: String = "My workout",
        exercises: [String] = [],
        workSeconds: Int = 30,
        restSeconds: Int = 30,
        rounds: Int? = nil,
        warmUpSeconds: Int = 0,
        coolDownSeconds: Int = 0
    ) {
        self.name = name
        self.exercises = ExerciseList(exercises)
        self.workSeconds = workSeconds
        self.restSeconds = restSeconds
        self.rounds = rounds
        self.warmUpSeconds = warmUpSeconds
        self.coolDownSeconds = coolDownSeconds
    }

    /// The rounds set, or one per exercise (at least 1) while none are set.
    public var roundCount: Int {
        rounds ?? max(exercises.names.count, 1)
    }

    /// The workout the form describes: an optional warm-up step, one repeat block, an optional cool-down
    /// step. It is not checked here; `issues` says what is wrong with it.
    public var workout: Workout {
        Workout.quick(
            name: name.trimmedName,
            exercises: exercises.names,
            workSeconds: workSeconds,
            restSeconds: restSeconds,
            rounds: roundCount,
            warmUp: warmUpSeconds > 0 ? [WorkoutStep(name: StepKind.warmUp.defaultName, seconds: warmUpSeconds, kind: .warmUp)] : [],
            coolDown: coolDownSeconds > 0 ? [WorkoutStep(name: StepKind.coolDown.defaultName, seconds: coolDownSeconds, kind: .coolDown)] : []
        )
    }

    /// True when the form says something a new form does not: closing it would lose what was entered.
    /// Rows are compared by what they say, so an added row that is still empty is not a change.
    public var hasEntries: Bool {
        let fresh = QuickForm()
        return name != fresh.name
            || exercises.names != fresh.exercises.names
            || workSeconds != fresh.workSeconds
            || restSeconds != fresh.restSeconds
            || rounds != fresh.rounds
            || warmUpSeconds != fresh.warmUpSeconds
            || coolDownSeconds != fresh.coolDownSeconds
    }

    /// Everything `validate()` reports about `workout`.
    public var issues: [ValidationIssue] {
        workout.validate()
    }

    /// The sentences for `issues`, each once, in the order found. In this form a time that is not above 0
    /// can only be the work time, so that sentence names it.
    public var messages: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for issue in issues {
            let message = issue.problem == .durationNotPositive ? "Set a work time longer than 0 seconds." : issue.message
            if seen.insert(message).inserted {
                result.append(message)
            }
        }
        return result
    }
}
