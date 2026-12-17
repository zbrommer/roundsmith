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

    @Test func exercisesAreRowsAndEmptyRowsAreLeftOut() {
        var form = QuickForm(exercises: ["  Squat ", "", "Push-up", "   ", "Lunge, left"])
        #expect(form.exercises.names == ["Squat", "Push-up", "Lunge, left"])
        #expect(form.exercises.rows.count == 3)
        form.exercises.add()
        #expect(form.exercises.rows.count == 4)
        #expect(form.exercises.names == ["Squat", "Push-up", "Lunge, left"])
        #expect(form.roundCount == 3)
    }

    @Test func buildsTheWorkoutWithOneRoundPerExercise() {
        let form = QuickForm(name: " Legs ", exercises: ["Squat", "Lunge", "Bridge"], workSeconds: 40, restSeconds: 20)
        #expect(form.roundCount == 3)
        #expect(form.workout == Workout(name: "Legs", blocks: [
            .repeating(RepeatBlock(rounds: 3, workSeconds: 40, restSeconds: 20, exercises: ["Squat", "Lunge", "Bridge"])),
        ]))
        #expect(form.issues.isEmpty)
        #expect(form.messages.isEmpty)
        #expect(form.workout.totalSeconds == 160)
    }

    @Test func usesTheRoundsSetAndAddsWarmUpAndCoolDown() {
        let form = QuickForm(
            name: "Mix", exercises: ["A", "B"], workSeconds: 75, restSeconds: 0,
            rounds: 6, warmUpSeconds: 300, coolDownSeconds: 90
        )
        #expect(form.workout == Workout(name: "Mix", blocks: [
            .step(WorkoutStep(name: "Warm-up", seconds: 300, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 6, workSeconds: 75, restSeconds: 0, exercises: ["A", "B"])),
            .step(WorkoutStep(name: "Cool-down", seconds: 90, kind: .coolDown)),
        ]))
        #expect(form.issues.isEmpty)
    }

    @Test func anUntouchedFormAsksOnlyForAnExercise() {
        let form = QuickForm()
        #expect(form.roundCount == 1)
        #expect(form.workout.blocks == [.repeating(RepeatBlock(rounds: 1, workSeconds: 30, restSeconds: 30, exercises: []))])
        #expect(form.messages == ["Add at least one exercise."])
    }

    @Test func saysWhatIsWrongOnceEach() {
        let form = QuickForm(name: "  ", exercises: ["A"], workSeconds: 0, restSeconds: 30, rounds: 0)
        #expect(form.messages == [
            "Give the workout a name.",
            "Set at least 1 round.",
            "Set a work time longer than 0 seconds.",
        ])
    }

    @Test func reportsATimeThatIsTooLongAndTooManyRounds() {
        let form = QuickForm(exercises: ["A"], workSeconds: 90_000, rounds: 1000)
        #expect(form.messages == ["Use at most 999 rounds.", "A single step can be at most 24 hours."])
    }
}

@Suite struct ExerciseListTests {
    @Test func thereIsAlwaysARowToTypeIn() {
        var list = ExerciseList()
        #expect(list.rows.map(\.name) == [""])
        #expect(list.names.isEmpty)
        let only = list.rows[0].id
        #expect(!list.canDelete(only))

        list.setName("Plank", for: only)
        #expect(list.name(of: only) == "Plank")
        #expect(list.canDelete(only))
        // Deleting the only row empties it; a row is still there.
        list.delete(only)
        #expect(list.rows.map(\.name) == [""])
        list.delete(atOffsets: IndexSet(integer: 0))
        #expect(list.rows.count == 1)
        // An unknown id changes nothing.
        list.setName("Ghost", for: UUID())
        #expect(list.names.isEmpty)
        #expect(!list.canDelete(UUID()))
    }

    @Test func addGivesTheEmptyLastRowOrANewOne() {
        var list = ExerciseList(["Squat"])
        let added = list.add()
        #expect(list.rows.map(\.name) == ["Squat", ""])
        #expect(list.rows[1].id == added)
        // The last row is still empty: no second empty row.
        #expect(list.add() == added)
        #expect(list.rows.count == 2)
    }

    @Test func rowsMoveAndGoByIdentity() {
        var list = ExerciseList(["A", "B", "C"])
        let ids = list.rows.map(\.id)
        list.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(list.names == ["C", "A", "B"])
        #expect(list.rows.map(\.id) == [ids[2], ids[0], ids[1]])
        #expect(list.index(of: ids[2]) == 0)
        list.delete(ids[0])
        #expect(list.names == ["C", "B"])
        list.delete(atOffsets: IndexSet([1, 7]))
        #expect(list.names == ["C"])
    }

    @Test func returnGoesToANewRowBelow() {
        var list = ExerciseList(["Squat"])
        let first = list.rows[0].id
        #expect(list.breakLines(in: first) == .stay)

        list.setName("Squat\n", for: first)
        let after = list.breakLines(in: first)
        #expect(list.rows.map(\.name) == ["Squat", ""])
        #expect(after == .focus(list.rows[1].id))

        // Return on a row in the middle puts the new row directly below it.
        var three = ExerciseList(["A", "B", "C"])
        three.setName("A\n", for: three.rows[0].id)
        #expect(three.breakLines(in: three.rows[0].id) == .focus(three.rows[1].id))
        #expect(three.rows.map(\.name) == ["A", "", "B", "C"])
        // The row below is empty already: the keyboard goes there and no row is added.
        three.setName("A\n", for: three.rows[0].id)
        #expect(three.breakLines(in: three.rows[0].id) == .focus(three.rows[1].id))
        #expect(three.rows.map(\.name) == ["A", "", "B", "C"])
        // Return on an empty row that is not the last goes to the row below.
        three.setName("\n", for: three.rows[1].id)
        #expect(three.breakLines(in: three.rows[1].id) == .focus(three.rows[2].id))
        #expect(three.rows.map(\.name) == ["A", "", "B", "C"])
    }

    @Test func returnOnTheEmptyLastRowClosesTheKeyboard() {
        var list = ExerciseList(["Squat"])
        let last = list.add()
        list.setName("\n", for: last)
        #expect(list.breakLines(in: last) == .closeKeyboard)
        #expect(list.rows.map(\.name) == ["Squat", ""])
        #expect(list.names == ["Squat"])

        var empty = ExerciseList()
        empty.setName(" \r\n", for: empty.rows[0].id)
        #expect(empty.breakLines(in: empty.rows[0].id) == .closeKeyboard)
        #expect(empty.rows.map(\.name) == [""])
    }

    @Test func aPasteOfSeveralLinesBecomesRows() {
        var list = ExerciseList(["Warm", "Cool"])
        let first = list.rows[0].id
        list.setName("  Squat \n\nPush-up\r\n   \nLunge, left\n", for: first)
        // Before the lines are broken up, each already counts as a name.
        #expect(list.names == ["Squat", "Push-up", "Lunge, left", "Cool"])
        let after = list.breakLines(in: first)
        #expect(list.rows.map(\.name) == ["Squat", "Push-up", "Lunge, left", "Cool"])
        #expect(list.rows[0].id == first)
        #expect(after == .stay)

        // A paste into an empty row: the first line with text stays in that row.
        var empty = ExerciseList()
        let only = empty.rows[0].id
        empty.setName("\nA\nB", for: only)
        #expect(empty.breakLines(in: only) == .stay)
        #expect(empty.rows.map(\.name) == ["A", "B"])
        #expect(empty.rows[0].id == only)
        // An unknown id changes nothing.
        #expect(empty.breakLines(in: UUID()) == .stay)
    }
}

@Suite struct WheelTests {
    @Test func aTimeIsMinutesAndSecondsOnTheWheels() {
        let cases: [(Int, Int, Int)] = [(0, 0, 0), (7, 0, 7), (45, 0, 45), (60, 1, 0), (90, 1, 30), (1200, 20, 0), (3599, 59, 59), (-5, 0, 0)]
        for (total, minutes, seconds) in cases {
            #expect(TimeWheel.minutes(of: total) == minutes, "minutes of \(total)")
            #expect(TimeWheel.seconds(of: total) == seconds, "seconds of \(total)")
            #expect(TimeWheel.total(minutes: minutes, seconds: seconds) == max(total, 0))
            #expect(TimeWheel.minuteChoices(showing: total) == Array(0...59))
        }
        #expect(TimeWheel.total(minutes: -1, seconds: -1) == 0)
    }

    @Test func aTimeAboveTheWheelsIsShownAsItIs() {
        // 90 minutes and 5 seconds: the minutes wheel gets a 90 at its end.
        let total = 90 * 60 + 5
        let choices = TimeWheel.minuteChoices(showing: total)
        #expect(choices == Array(0...59) + [90])
        #expect(TimeWheel.minutes(of: total) == 90)
        #expect(TimeWheel.seconds(of: total) == 5)
        #expect(TimeWheel.total(minutes: 90, seconds: 5) == total)
        // The longest step the model allows.
        #expect(TimeWheel.minuteChoices(showing: WorkoutModel.maxStepSeconds).last == 1440)
        // An hour exactly is the first time the wheels do not hold.
        #expect(TimeWheel.minuteChoices(showing: 3600).last == 60)
        // Turned down to 30 minutes, the wheel keeps the 90 it came from, so it can be turned back.
        #expect(TimeWheel.minuteChoices(showing: 30 * 60 + 5, keeping: 90) == choices)
        #expect(TimeWheel.minuteChoices(showing: total, keeping: 90) == choices)
        #expect(TimeWheel.minuteChoices(showing: 600, keeping: 12) == Array(0...59))
        #expect(TimeWheel.minuteChoices(showing: 61 * 60, keeping: 90) == Array(0...59) + [61, 90])
    }

    @Test func aTimeReadsInWords() {
        #expect(TimeWheel.text(0) == "0 sec")
        #expect(TimeWheel.text(30) == "30 sec")
        #expect(TimeWheel.text(300) == "5 min")
        #expect(TimeWheel.text(90) == "1 min 30 sec")
        #expect(TimeWheel.text(5405) == "90 min 5 sec")
        #expect(TimeWheel.text(-3) == "0 sec")
    }

    @Test func roundsAreOnePerExerciseOrANumber() {
        let choices = RoundsWheel.choices(showing: nil)
        #expect(choices.count == 100)
        #expect(choices.first == .some(nil))
        #expect(choices[1] == 1)
        #expect(choices.last == .some(99))
        #expect(RoundsWheel.choices(showing: 42) == choices)
        // A stored number the wheel does not offer is one more entry.
        #expect(RoundsWheel.choices(showing: 250).last == .some(250))
        #expect(RoundsWheel.choices(showing: 250).count == 101)
        #expect(RoundsWheel.choices(showing: 0).last == .some(0))
        // Turned to 5 or to "one per exercise", the wheel keeps the 250 it came from.
        #expect(RoundsWheel.choices(showing: 5, keeping: 250) == RoundsWheel.choices(showing: 250))
        #expect(RoundsWheel.choices(showing: nil, keeping: 250).last == .some(250))
        #expect(RoundsWheel.choices(showing: 5, keeping: 7) == choices)

        #expect(RoundsWheel.title(nil) == "One per exercise")
        #expect(RoundsWheel.title(1) == "1 round")
        #expect(RoundsWheel.title(4) == "4 rounds")
        #expect(RoundsWheel.text(4, exercises: 2) == "4")
        #expect(RoundsWheel.text(nil, exercises: 3) == "3 · one per exercise")
        #expect(RoundsWheel.text(nil, exercises: 0) == "1 · one per exercise")
    }
}
