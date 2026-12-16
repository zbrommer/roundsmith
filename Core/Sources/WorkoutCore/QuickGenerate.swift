import Foundation

extension Workout {
    /// Quick generate: a workout from a list of exercise names and one set of timings.
    ///
    /// The result is the warm-up steps, one repeat block, then the cool-down steps. The exercises rotate one
    /// per round and wrap when there are more rounds than names. The input is not checked here: call
    /// `validate()` on the result before saving it.
    public static func quick(
        name: String,
        exercises: [String],
        workSeconds: Int,
        restSeconds: Int,
        rounds: Int,
        warmUp: [WorkoutStep] = [],
        coolDown: [WorkoutStep] = []
    ) -> Workout {
        let intervals = RepeatBlock(rounds: rounds, workSeconds: workSeconds, restSeconds: restSeconds, exercises: exercises)
        return Workout(
            name: name,
            blocks: warmUp.map { WorkoutBlock.step($0) } + [WorkoutBlock.repeating(intervals)] + coolDown.map { WorkoutBlock.step($0) }
        )
    }
}
