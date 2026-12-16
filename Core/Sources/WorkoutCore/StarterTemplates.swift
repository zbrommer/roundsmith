import Foundation

/// The workouts a new install starts with, as data: an 8-week interval plan and an easy day.
/// The app copies them into its own storage; nothing here stores anything.
public enum StarterTemplates {
    public static let warmUp: [WorkoutStep] = [
        WorkoutStep(name: "March in place", seconds: 60, kind: .warmUp),
        WorkoutStep(name: "Arm circles", seconds: 30, kind: .warmUp),
        WorkoutStep(name: "Slow chair squats", seconds: 60, kind: .warmUp),
        WorkoutStep(name: "Hip swings", seconds: 60, kind: .warmUp),
        WorkoutStep(name: "Brisk march with knee lifts", seconds: 120, kind: .warmUp),
    ]

    public static let coolDown: [WorkoutStep] = [
        WorkoutStep(name: "Slow walk", seconds: 120, kind: .coolDown),
        WorkoutStep(name: "Calf stretch", seconds: 60, kind: .coolDown),
        WorkoutStep(name: "Quad stretch", seconds: 60, kind: .coolDown),
        WorkoutStep(name: "Hamstring stretch", seconds: 60, kind: .coolDown),
        WorkoutStep(name: "Chest stretch", seconds: 30, kind: .coolDown),
    ]

    /// The work moves, one per round in this order, wrapping.
    public static let workMoves: [String] = [
        "Fast march",
        "Chair squat",
        "Step-up",
        "Counter push-up",
        "Side steps",
        "Punches",
        "Glute bridge",
        "Counter plank",
    ]

    /// Work seconds, rest seconds and rounds for weeks 1 to 8.
    private static let intervals: [(work: Int, rest: Int, rounds: Int)] = [
        (30, 90, 6),
        (30, 90, 6),
        (30, 60, 8),
        (30, 60, 8),
        (30, 45, 10),
        (40, 40, 10),
        (40, 30, 12),
        (45, 30, 12),
    ]

    public static var weekCount: Int { intervals.count }

    /// "Week 1" to "Week 8". Nil for any other number.
    public static func week(_ number: Int) -> Workout? {
        guard number >= 1, number <= intervals.count else { return nil }
        let plan = intervals[number - 1]
        return Workout.quick(
            name: "Week \(number)",
            exercises: workMoves,
            workSeconds: plan.work,
            restSeconds: plan.rest,
            rounds: plan.rounds,
            warmUp: warmUp,
            coolDown: coolDown
        )
    }

    /// Warm-up, a 20-minute easy walk, cool-down.
    public static let easyDay = Workout(
        name: "Easy day",
        blocks: warmUp.map { WorkoutBlock.step($0) }
            + [WorkoutBlock.step(WorkoutStep(name: "Easy walk", seconds: 1200, kind: .work))]
            + coolDown.map { WorkoutBlock.step($0) }
    )

    /// Week 1 to Week 8, then Easy day.
    public static let all: [Workout] = (1...weekCount).compactMap { week($0) } + [easyDay]
}
