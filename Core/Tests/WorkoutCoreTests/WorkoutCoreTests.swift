import Foundation
import Testing
@testable import WorkoutCore

@Test func modelVersionIsOne() {
    #expect(WorkoutModel.modelVersion == 1)
}

@Suite struct ModelJSONTests {
    private func sortedJSON(_ workout: Workout) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(workout), as: UTF8.self)
    }

    @Test func encodesTheDocumentedForm() throws {
        let workout = Workout(name: "T", blocks: [
            .step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 2, workSeconds: 20, restSeconds: 10, exercises: ["A", "B"])),
        ])
        let expected = #"{"blocks":[{"kind":"warmUp","name":"March","seconds":60,"type":"step"},"#
            + #"{"exercises":["A","B"],"restSeconds":10,"rounds":2,"type":"repeat","workSeconds":20}],"#
            + #""name":"T","version":1}"#
        let json = try sortedJSON(workout)
        #expect(json == expected)
    }

    @Test func decodesAHandWrittenFile() throws {
        let json = """
        {
          "name": "From a file",
          "blocks": [
            {"type": "step", "name": "Jog", "seconds": 45, "kind": "coolDown", "tip": "Slow down"},
            {"type": "repeat", "rounds": 4, "workSeconds": 30, "restSeconds": 0, "exercises": ["Row"]}
          ]
        }
        """
        let workout = try JSONDecoder().decode(Workout.self, from: Data(json.utf8))
        #expect(workout == Workout(name: "From a file", blocks: [
            .step(WorkoutStep(name: "Jog", seconds: 45, kind: .coolDown, tip: "Slow down")),
            .repeating(RepeatBlock(rounds: 4, workSeconds: 30, restSeconds: 0, exercises: ["Row"])),
        ]))
    }

    @Test func roundTripsEveryStarterTemplateAndATip() throws {
        let withTip = Workout(name: "Tip", blocks: [.step(WorkoutStep(name: "Plank", seconds: 30, kind: .work, tip: "Hips level"))])
        let workouts = StarterTemplates.all + [withTip]
        #expect(workouts.count == 10)
        for workout in workouts {
            let data = try JSONEncoder().encode(workout)
            let decoded = try JSONDecoder().decode(Workout.self, from: data)
            #expect(decoded == workout)
        }
    }

    @Test func refusesANewerVersion() {
        let json = #"{"version": 2, "name": "Future", "blocks": []}"#
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(Workout.self, from: Data(json.utf8))
        }
    }

    @Test func refusesAnUnknownBlockType() {
        let json = #"{"version": 1, "name": "Odd", "blocks": [{"type": "superset", "name": "x"}]}"#
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(Workout.self, from: Data(json.utf8))
        }
    }
}

@Suite struct ExpansionTests {
    @Test func expandsStepsWithOffsetsBlocksAndRounds() {
        let plan = sampleWorkout().expanded()
        #expect(plan.name == "Sample")
        #expect(plan.totalSeconds == 95)
        #expect(plan.steps.map(\.name) == ["Warm", "A", "Rest", "B", "Rest", "A", "Cool"])
        #expect(plan.steps.map(\.kind) == [.warmUp, .work, .rest, .work, .rest, .work, .coolDown])
        #expect(plan.steps.map(\.seconds) == [10, 20, 10, 20, 10, 20, 5])
        #expect(plan.steps.map(\.startOffset) == [0, 10, 30, 40, 60, 70, 90])
        #expect(plan.steps.map(\.index) == [0, 1, 2, 3, 4, 5, 6])
        #expect(plan.steps.map(\.blockIndex) == [0, 1, 1, 1, 1, 1, 2])
        #expect(plan.steps.map(\.round) == [nil, 1, 1, 2, 2, 3, nil])
        #expect(plan.steps.map(\.roundCount) == [nil, 3, 3, 3, 3, 3, nil])
        #expect(plan.steps[6].endOffset == 95)
    }

    @Test func exerciseNamesRotateAndWrap() {
        let block = RepeatBlock(rounds: 5, workSeconds: 10, restSeconds: 0, exercises: ["One", "Two", "Three"])
        let plan = Workout(name: "Wrap", blocks: [.repeating(block)]).expanded()
        #expect(plan.steps.map(\.name) == ["One", "Two", "Three", "One", "Two"])
        #expect(plan.totalSeconds == 50)
    }

    @Test func noRestAfterTheFinalRound() {
        let block = RepeatBlock(rounds: 3, workSeconds: 20, restSeconds: 10, exercises: ["Squat"])
        let plan = Workout(name: "Rounds", blocks: [.repeating(block)]).expanded()
        #expect(plan.steps.map(\.kind) == [.work, .rest, .work, .rest, .work])
        #expect(plan.steps.last?.kind == .work)
        #expect(plan.totalSeconds == 80)
    }

    @Test func keepsTheTip() {
        let plan = Workout(name: "Tip", blocks: [.step(WorkoutStep(name: "Plank", seconds: 30, kind: .work, tip: "Hips level"))]).expanded()
        #expect(plan.steps.first?.tip == "Hips level")
    }

    @Test func lenientWithNonsenseInput() {
        let workout = Workout(name: "  Odd  ", blocks: [
            .step(WorkoutStep(name: "Zero", seconds: 0, kind: .work)),
            .step(WorkoutStep(name: "Negative", seconds: -5, kind: .work)),
            .step(WorkoutStep(name: "   ", seconds: 7, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 0, workSeconds: 20, restSeconds: 10, exercises: ["Never"])),
            .repeating(RepeatBlock(rounds: 3, workSeconds: 0, restSeconds: 10, exercises: ["Never"])),
            .repeating(RepeatBlock(rounds: 2, workSeconds: 4, restSeconds: -3, exercises: [])),
            .step(WorkoutStep(name: " Long ", seconds: 100_000, kind: .coolDown)),
        ])
        let plan = workout.expanded()
        #expect(plan.name == "Odd")
        #expect(plan.steps.map(\.name) == ["Warm-up", "Work", "Work", "Long"])
        #expect(plan.steps.map(\.seconds) == [7, 4, 4, 86_400])
        #expect(plan.steps.map(\.blockIndex) == [2, 5, 5, 6])
        #expect(plan.totalSeconds == 86_415)
    }

    @Test func roundsAreCutToTheLimit() {
        let block = RepeatBlock(rounds: 5_000, workSeconds: 1, restSeconds: 0, exercises: ["Jump"])
        let plan = Workout(name: "Many", blocks: [.repeating(block)]).expanded()
        #expect(plan.steps.count == 999)
        #expect(plan.steps.last?.roundCount == 999)
    }
}

@Suite struct ValidationTests {
    @Test func aGoodWorkoutHasNoIssues() {
        #expect(sampleWorkout().validate() == [])
        #expect(sampleWorkout().isValid)
    }

    @Test func reportsEachProblemWithItsBlock() {
        let workout = Workout(name: " ", blocks: [
            .step(WorkoutStep(name: "", seconds: 0, kind: .work)),
            .step(WorkoutStep(name: "Long", seconds: 86_401, kind: .work)),
            .repeating(RepeatBlock(rounds: 0, workSeconds: -1, restSeconds: -1, exercises: [])),
            .repeating(RepeatBlock(rounds: 1_000, workSeconds: 90_000, restSeconds: 5, exercises: ["Ok", " "])),
        ])
        #expect(workout.validate() == [
            ValidationIssue(.emptyWorkoutName),
            ValidationIssue(.emptyStepName, blockIndex: 0),
            ValidationIssue(.durationNotPositive, blockIndex: 0),
            ValidationIssue(.durationTooLong, blockIndex: 1),
            ValidationIssue(.roundsNotPositive, blockIndex: 2),
            ValidationIssue(.durationNotPositive, blockIndex: 2),
            ValidationIssue(.restNegative, blockIndex: 2),
            ValidationIssue(.noExercises, blockIndex: 2),
            ValidationIssue(.tooManyRounds, blockIndex: 3),
            ValidationIssue(.durationTooLong, blockIndex: 3),
            ValidationIssue(.emptyExerciseName, blockIndex: 3),
        ])
        #expect(!workout.isValid)
    }

    @Test func aWorkoutWithNoBlocksIsReported() {
        #expect(Workout(name: "Empty", blocks: []).validate() == [ValidationIssue(.noBlocks)])
    }

    @Test func zeroRestIsAllowed() {
        let block = RepeatBlock(rounds: 2, workSeconds: 20, restSeconds: 0, exercises: ["Row"])
        #expect(Workout(name: "No rest", blocks: [.repeating(block)]).validate() == [])
    }
}

@Suite struct QuickGenerateTests {
    @Test func buildsWarmUpIntervalsAndCoolDown() {
        let workout = Workout.quick(
            name: "Quick",
            exercises: ["Push", "Pull", "Squat"],
            workSeconds: 30,
            restSeconds: 15,
            rounds: 5,
            warmUp: [WorkoutStep(name: "Jog", seconds: 60, kind: .warmUp)],
            coolDown: [WorkoutStep(name: "Stretch", seconds: 45, kind: .coolDown)]
        )
        #expect(workout.name == "Quick")
        #expect(workout.blocks.count == 3)
        #expect(workout.blocks[1] == .repeating(RepeatBlock(rounds: 5, workSeconds: 30, restSeconds: 15, exercises: ["Push", "Pull", "Squat"])))
        let plan = workout.expanded()
        #expect(plan.steps.map(\.name) == ["Jog", "Push", "Rest", "Pull", "Rest", "Squat", "Rest", "Push", "Rest", "Pull", "Stretch"])
        // 60 + 5 * 30 + 4 * 15 + 45
        #expect(plan.totalSeconds == 315)
        #expect(workout.totalSeconds == 315)
        #expect(workout.validate() == [])
    }

    @Test func withoutWarmUpOrCoolDownItIsOneRepeatBlock() {
        let workout = Workout.quick(name: "Bare", exercises: ["Burpee"], workSeconds: 20, restSeconds: 10, rounds: 8)
        #expect(workout.blocks == [.repeating(RepeatBlock(rounds: 8, workSeconds: 20, restSeconds: 10, exercises: ["Burpee"]))])
        // 8 * 20 + 7 * 10
        #expect(workout.totalSeconds == 230)
    }
}

/// The hand-computed total time and step count of one starter template.
struct TemplateTotal: Sendable {
    let name: String
    let seconds: Int
    let steps: Int
}

@Suite struct StarterTemplateTests {
    @Test func namesAreWeekOneToEightThenEasyDay() {
        #expect(StarterTemplates.all.map(\.name) == [
            "Week 1", "Week 2", "Week 3", "Week 4", "Week 5", "Week 6", "Week 7", "Week 8", "Easy day",
        ])
        #expect(StarterTemplates.weekCount == 8)
        #expect(StarterTemplates.week(0) == nil)
        #expect(StarterTemplates.week(9) == nil)
    }

    // Hand-computed. Warm-up 60+30+60+60+120 = 330. Cool-down 120+60+60+60+30 = 330.
    // Intervals are rounds * work + (rounds - 1) * rest:
    //   weeks 1-2: 6*30 + 5*90  = 630  -> 1290      weeks 3-4: 8*30 + 7*60   = 660 -> 1320
    //   week 5:   10*30 + 9*45  = 705  -> 1365      week 6:   10*40 + 9*40   = 760 -> 1420
    //   week 7:   12*40 + 11*30 = 810  -> 1470      week 8:   12*45 + 11*30  = 870 -> 1530
    //   easy day: 330 + 1200 + 330 = 1860
    // Steps: 5 warm-up + (2 * rounds - 1) + 5 cool-down.
    @Test(arguments: [
        TemplateTotal(name: "Week 1", seconds: 1290, steps: 21),
        TemplateTotal(name: "Week 2", seconds: 1290, steps: 21),
        TemplateTotal(name: "Week 3", seconds: 1320, steps: 25),
        TemplateTotal(name: "Week 4", seconds: 1320, steps: 25),
        TemplateTotal(name: "Week 5", seconds: 1365, steps: 29),
        TemplateTotal(name: "Week 6", seconds: 1420, steps: 29),
        TemplateTotal(name: "Week 7", seconds: 1470, steps: 33),
        TemplateTotal(name: "Week 8", seconds: 1530, steps: 33),
        TemplateTotal(name: "Easy day", seconds: 1860, steps: 11),
    ])
    func totalTimeAndStepCount(_ expected: TemplateTotal) throws {
        let name = expected.name
        let workout = try #require(StarterTemplates.all.first { $0.name == name })
        let plan = workout.expanded()
        #expect(plan.totalSeconds == expected.seconds)
        #expect(plan.steps.count == expected.steps)
        #expect(workout.validate() == [])
    }

    @Test func warmUpAndCoolDownAreAsWritten() throws {
        let plan = try #require(StarterTemplates.week(1)).expanded()
        #expect(plan.steps.prefix(5).map(\.name) == ["March in place", "Arm circles", "Slow chair squats", "Hip swings", "Brisk march with knee lifts"])
        #expect(plan.steps.prefix(5).map(\.seconds) == [60, 30, 60, 60, 120])
        #expect(plan.steps.prefix(5).allSatisfy { $0.kind == .warmUp })
        #expect(plan.steps.suffix(5).map(\.name) == ["Slow walk", "Calf stretch", "Quad stretch", "Hamstring stretch", "Chest stretch"])
        #expect(plan.steps.suffix(5).map(\.seconds) == [120, 60, 60, 60, 30])
        #expect(plan.steps.suffix(5).allSatisfy { $0.kind == .coolDown })
    }

    @Test func weekOneRotatesTheFirstSixMoves() throws {
        let plan = try #require(StarterTemplates.week(1)).expanded()
        let work = plan.steps.filter { $0.kind == .work }
        #expect(work.map(\.name) == ["Fast march", "Chair squat", "Step-up", "Counter push-up", "Side steps", "Punches"])
        #expect(work.allSatisfy { $0.seconds == 30 })
        let rests = plan.steps.filter { $0.kind == .rest }
        #expect(rests.count == 5)
        #expect(rests.allSatisfy { $0.seconds == 90 })
    }

    @Test func weekEightWrapsAfterTheEighthMove() throws {
        let plan = try #require(StarterTemplates.week(8)).expanded()
        let work = plan.steps.filter { $0.kind == .work }
        #expect(work.map(\.name) == [
            "Fast march", "Chair squat", "Step-up", "Counter push-up", "Side steps", "Punches", "Glute bridge", "Counter plank",
            "Fast march", "Chair squat", "Step-up", "Counter push-up",
        ])
        #expect(work.allSatisfy { $0.seconds == 45 })
        #expect(work.last?.round == 12)
        #expect(work.last?.roundCount == 12)
    }

    @Test func easyDayIsWarmUpAWalkAndCoolDown() {
        let plan = StarterTemplates.easyDay.expanded()
        #expect(plan.steps[5].name == "Easy walk")
        #expect(plan.steps[5].seconds == 1200)
        #expect(plan.steps[5].kind == .work)
        #expect(plan.steps[5].startOffset == 330)
        #expect(plan.steps[5].round == nil)
    }
}

@Suite struct CueTextTests {
    private func step(_ name: String, _ kind: StepKind) throws -> TimedStep {
        let plan = Workout(name: "Cue", blocks: [.step(WorkoutStep(name: name, seconds: 10, kind: kind))]).expanded()
        return try #require(plan.steps.first)
    }

    @Test func workIsGoAndTheName() throws {
        let squat = try step("Chair squat", .work)
        let row = try step("TRX row", .work)
        let burpees = try step("burpees", .work)
        #expect(CueText.spoken(for: squat) == "Go, chair squat")
        #expect(CueText.spoken(for: row) == "Go, TRX row")
        #expect(CueText.spoken(for: burpees) == "Go, burpees")
    }

    @Test func restIsEasy() throws {
        let rest = try step("Rest", .rest)
        #expect(CueText.spoken(for: rest) == "Easy")
    }

    @Test func warmUpAndCoolDownSayTheName() throws {
        let warmUp = try step("Arm circles", .warmUp)
        let coolDown = try step("Calf stretch", .coolDown)
        #expect(CueText.spoken(for: warmUp) == "Arm circles")
        #expect(CueText.spoken(for: coolDown) == "Calf stretch")
    }

    @Test func eventsHaveText() throws {
        let punches = try step("Punches", .work)
        #expect(CueText.spoken(for: EngineEvent.Kind.stepStarted(punches)) == "Go, punches")
        #expect(CueText.spoken(for: EngineEvent.Kind.countdown(secondsLeft: 3, stepIndex: 0)) == "3")
        #expect(CueText.spoken(for: EngineEvent.Kind.workoutFinished) == "Workout complete")
    }

    @Test func aTemplateWorkStepIsAnnouncedByName() throws {
        let plan = try #require(StarterTemplates.week(1)).expanded()
        #expect(CueText.spoken(for: plan.steps[7]) == "Go, chair squat")
        #expect(CueText.spoken(for: plan.steps[6]) == "Easy")
    }
}
