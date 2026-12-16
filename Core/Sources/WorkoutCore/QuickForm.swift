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

/// The quick generate form as the user typed it: text in, a workout and its problems out.
///
/// Number fields hold text, because that is what a text field gives. `QuickForm.digits` keeps a field to
/// the digits 0 to 9 (digits of other scripts are rewritten as those); an empty field counts as 0. A time is a minutes field and a seconds field added together, so 90
/// in the seconds field is a minute and a half, and 1 and 30 is the same.
public struct QuickForm: Sendable, Hashable {
    /// The largest number a field counts as. Far above anything validation accepts, and small enough that
    /// minutes times 60 cannot overflow.
    public static let fieldLimit = 1_000_000

    public var name: String
    /// One exercise per line.
    public var exercisesText: String
    public var workMinutes: String
    public var workSeconds: String
    public var restMinutes: String
    public var restSeconds: String
    /// Empty means one round per exercise.
    public var rounds: String
    /// Empty or 0 means no warm-up.
    public var warmUpMinutes: String
    /// Empty or 0 means no cool-down.
    public var coolDownMinutes: String

    public init(
        name: String = "My workout",
        exercisesText: String = "",
        workMinutes: String = "",
        workSeconds: String = "30",
        restMinutes: String = "",
        restSeconds: String = "30",
        rounds: String = "",
        warmUpMinutes: String = "",
        coolDownMinutes: String = ""
    ) {
        self.name = name
        self.exercisesText = exercisesText
        self.workMinutes = workMinutes
        self.workSeconds = workSeconds
        self.restMinutes = restMinutes
        self.restSeconds = restSeconds
        self.rounds = rounds
        self.warmUpMinutes = warmUpMinutes
        self.coolDownMinutes = coolDownMinutes
    }

    /// The digits in `text`, written 0 to 9, with everything else removed. A decimal digit of any script
    /// (a number pad can give Arabic-Indic or Devanagari digits) becomes its 0 to 9 form.
    public static func digits(_ text: String) -> String {
        var kept = ""
        for scalar in text.unicodeScalars where scalar.properties.numericType == .decimal {
            if let value = scalar.properties.numericValue, value >= 0, value <= 9 {
                kept += String(Int(value))
            }
        }
        return kept
    }

    /// The number a field stands for: its digits, 0 when there are none, at most `fieldLimit`.
    public static func number(_ text: String) -> Int {
        let kept = digits(text)
        guard !kept.isEmpty else { return 0 }
        guard kept.count <= 9, let value = Int(kept) else { return fieldLimit }
        return min(value, fieldLimit)
    }

    /// Minutes and seconds fields as seconds.
    public static func seconds(minutes: String, seconds: String) -> Int {
        number(minutes) * 60 + number(seconds)
    }

    /// The exercise names: one per line, trimmed, blank lines left out.
    public var exercises: [String] {
        exercisesText
            .components(separatedBy: .newlines)
            .map { $0.trimmedName }
            .filter { !$0.isEmpty }
    }

    public var totalWorkSeconds: Int {
        Self.seconds(minutes: workMinutes, seconds: workSeconds)
    }

    public var totalRestSeconds: Int {
        Self.seconds(minutes: restMinutes, seconds: restSeconds)
    }

    /// The rounds typed, or one per exercise (at least 1) while the field is empty.
    public var roundCount: Int {
        Self.digits(rounds).isEmpty ? max(exercises.count, 1) : Self.number(rounds)
    }

    /// The workout the form describes: an optional warm-up step, one repeat block, an optional cool-down
    /// step. It is not checked here; `issues` says what is wrong with it.
    public var workout: Workout {
        let warmUp = Self.number(warmUpMinutes)
        let coolDown = Self.number(coolDownMinutes)
        return Workout.quick(
            name: name.trimmedName,
            exercises: exercises,
            workSeconds: totalWorkSeconds,
            restSeconds: totalRestSeconds,
            rounds: roundCount,
            warmUp: warmUp > 0 ? [WorkoutStep(name: StepKind.warmUp.defaultName, seconds: warmUp * 60, kind: .warmUp)] : [],
            coolDown: coolDown > 0 ? [WorkoutStep(name: StepKind.coolDown.defaultName, seconds: coolDown * 60, kind: .coolDown)] : []
        )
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
