import Foundation
import Testing
@testable import WorkoutCore

/// Version 1 of the saved form, with every block type, every step kind and a tip, exactly as a phone that
/// ran the first build with saved workouts holds it. These bytes never change: every later version of the
/// model must still read them.
let frozenVersion1JSON = #"{"blocks":[{"kind":"warmUp","name":"March","seconds":60,"tip":"Stand tall","type":"step"},"#
    + #"{"exercises":["Squat","Push-up"],"restSeconds":15,"rounds":4,"type":"repeat","workSeconds":30},"#
    + #"{"kind":"work","name":"Plank","seconds":45,"type":"step"},"#
    + #"{"kind":"rest","name":"Breathe","seconds":20,"type":"step"},"#
    + #"{"kind":"coolDown","name":"Walk","seconds":90,"type":"step"}],"name":"Frozen","version":1}"#

let frozenVersion1Workout = Workout(name: "Frozen", blocks: [
    .step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp, tip: "Stand tall")),
    .repeating(RepeatBlock(rounds: 4, workSeconds: 30, restSeconds: 15, exercises: ["Squat", "Push-up"])),
    .step(WorkoutStep(name: "Plank", seconds: 45, kind: .work)),
    .step(WorkoutStep(name: "Breathe", seconds: 20, kind: .rest)),
    .step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown)),
])

@Suite struct WorkoutJSONTests {
    @Test func readsTheFrozenVersion1Bytes() throws {
        let workout = try WorkoutJSON.workout(from: Data(frozenVersion1JSON.utf8))
        #expect(workout == frozenVersion1Workout)
    }

    @Test func writesTheFrozenVersion1BytesWhileTheModelIsVersion1() throws {
        // When the model version is raised, this test changes with it; the one above never does.
        let data = try WorkoutJSON.data(for: frozenVersion1Workout)
        #expect(String(decoding: data, as: UTF8.self) == frozenVersion1JSON)
    }

    @Test func readsTheVersionWithoutTheRest() {
        #expect(WorkoutJSON.version(in: Data(frozenVersion1JSON.utf8)) == 1)
        #expect(WorkoutJSON.version(in: Data(#"{"version": 7, "anything": [1, 2]}"#.utf8)) == 7)
        #expect(WorkoutJSON.version(in: Data(#"{"name": "No version"}"#.utf8)) == 1)
    }

    @Test func givesNoVersionForBytesThatAreNotAnObject() {
        #expect(WorkoutJSON.version(in: Data("not json".utf8)) == nil)
        #expect(WorkoutJSON.version(in: Data()) == nil)
        #expect(WorkoutJSON.version(in: Data("[1, 2]".utf8)) == nil)
        #expect(WorkoutJSON.version(in: Data(#"{"version": "two"}"#.utf8)) == nil)
    }

    @Test func refusesDamagedBytes() {
        #expect(throws: (any Error).self) {
            try WorkoutJSON.workout(from: Data("not json".utf8))
        }
    }
}

@Suite struct ListOrderTests {
    let letters = ["a", "b", "c", "d"]

    @Test(arguments: [
        ([0], 2, "bacd"),
        ([0], 4, "bcda"),
        ([0], 1, "abcd"),
        ([0], 0, "abcd"),
        ([2], 0, "cabd"),
        ([3], 1, "adbc"),
        ([1], 3, "acbd"),
        ([0, 2], 4, "bdac"),
        ([1, 3], 0, "bdac"),
        ([0, 1], 3, "cabd"),
        ([2], 99, "abdc"),
        ([2], -5, "cabd"),
        ([7], 0, "abcd"),
    ] as [([Int], Int, String)])
    func movesLikeAList(_ row: ([Int], Int, String)) {
        let moved = letters.moving(fromOffsets: IndexSet(row.0), toOffset: row.1)
        #expect(moved.joined() == row.2)
    }

    @Test func movesOnePlaceUpAndDown() {
        #expect(letters.movingUp(2).joined() == "acbd")
        #expect(letters.movingDown(1).joined() == "acbd")
        #expect(letters.movingUp(0) == letters)
        #expect(letters.movingDown(3) == letters)
        #expect(letters.movingUp(9) == letters)
        #expect(letters.movingDown(-1) == letters)
    }

    @Test func namesACopy() {
        #expect(Workout.copyName(of: "Week 1", among: ["Week 1", "Week 2"]) == "Week 1 copy")
        #expect(Workout.copyName(of: "Week 1", among: ["Week 1", "Week 1 copy"]) == "Week 1 copy 2")
        #expect(Workout.copyName(of: "Week 1", among: ["Week 1 copy", " Week 1 copy 2 "]) == "Week 1 copy 3")
        #expect(Workout.copyName(of: " Legs ", among: []) == "Legs copy")
    }

    @Test func countsTheStepsThatRun() {
        #expect(sampleWorkout().stepCount == 7)
        #expect(Workout(name: "Empty", blocks: []).stepCount == 0)
    }
}

@Suite struct QuickFormTests {
    @Test func everyProblemHasItsOwnSentence() {
        let messages = ValidationIssue.Problem.allCases.map(\.message)
        #expect(messages.allSatisfy { !$0.isEmpty })
        #expect(Set(messages).count == ValidationIssue.Problem.allCases.count)
        #expect(ValidationIssue(.noExercises, blockIndex: 0).message == "Add at least one exercise.")
    }

    @Test func keepsOnlyDigits() {
        #expect(QuickForm.digits("1a2 3") == "123")
        #expect(QuickForm.digits("-5") == "5")
        #expect(QuickForm.digits("1.5") == "15")
        #expect(QuickForm.digits("") == "")
        // Digits of other scripts count, written as 0 to 9: Arabic-Indic, Persian, Devanagari.
        #expect(QuickForm.digits("\u{0663}\u{0660}") == "30")
        #expect(QuickForm.digits("\u{06F4}\u{06F5}") == "45")
        #expect(QuickForm.digits("\u{0967}\u{0968}") == "12")
        #expect(QuickForm.number("\u{0664}\u{0665}") == 45)
        // A fraction or a circled number is not a digit.
        #expect(QuickForm.digits("\u{00BD}\u{2468}") == "")
    }

    @Test func readsANumberField() {
        #expect(QuickForm.number("") == 0)
        #expect(QuickForm.number("45") == 45)
        #expect(QuickForm.number("007") == 7)
        #expect(QuickForm.number("999999999999999999999999") == QuickForm.fieldLimit)
        #expect(QuickForm.number("5000000") == QuickForm.fieldLimit)
    }

    @Test func aSecondsFieldAccepts90() {
        #expect(QuickForm.seconds(minutes: "", seconds: "90") == 90)
        #expect(QuickForm.seconds(minutes: "1", seconds: "30") == 90)
        #expect(QuickForm.seconds(minutes: "2", seconds: "") == 120)
        #expect(QuickForm.seconds(minutes: "", seconds: "") == 0)
    }

    @Test func splitsExercisesByLine() {
        let form = QuickForm(exercisesText: "  Squat \n\nPush-up\r\n   \nLunge, left")
        #expect(form.exercises == ["Squat", "Push-up", "Lunge, left"])
    }

    @Test func buildsTheWorkoutWithOneRoundPerExercise() {
        let form = QuickForm(name: " Legs ", exercisesText: "Squat\nLunge\nBridge", workSeconds: "40", restSeconds: "20")
        #expect(form.roundCount == 3)
        #expect(form.workout == Workout(name: "Legs", blocks: [
            .repeating(RepeatBlock(rounds: 3, workSeconds: 40, restSeconds: 20, exercises: ["Squat", "Lunge", "Bridge"])),
        ]))
        #expect(form.issues.isEmpty)
        #expect(form.messages.isEmpty)
        #expect(form.workout.totalSeconds == 160)
    }

    @Test func usesTheRoundsTypedAndAddsWarmUpAndCoolDown() {
        let form = QuickForm(
            name: "Mix", exercisesText: "A\nB", workMinutes: "1", workSeconds: "15", restMinutes: "", restSeconds: "0",
            rounds: "6", warmUpMinutes: "5", coolDownMinutes: "2"
        )
        #expect(form.workout == Workout(name: "Mix", blocks: [
            .step(WorkoutStep(name: "Warm-up", seconds: 300, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 6, workSeconds: 75, restSeconds: 0, exercises: ["A", "B"])),
            .step(WorkoutStep(name: "Cool-down", seconds: 120, kind: .coolDown)),
        ]))
        #expect(form.issues.isEmpty)
    }

    @Test func anUntouchedFormAsksOnlyForAnExercise() {
        let form = QuickForm()
        #expect(form.roundCount == 1)
        #expect(form.messages == ["Add at least one exercise."])
    }

    @Test func saysWhatIsWrongOnceEach() {
        let form = QuickForm(name: "  ", exercisesText: "A", workSeconds: "0", restSeconds: "30", rounds: "0")
        #expect(form.messages == [
            "Give the workout a name.",
            "Set at least 1 round.",
            "Set a work time longer than 0 seconds.",
        ])
    }

    @Test func reportsATimeThatIsTooLongAndTooManyRounds() {
        let form = QuickForm(exercisesText: "A", workMinutes: "999999999999", rounds: "1000")
        #expect(form.messages == ["Use at most 999 rounds.", "A single step can be at most 24 hours."])
    }
}
