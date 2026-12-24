import Foundation
import Testing
import WorkoutCore
@testable import Roundsmith

/// A store that reads fine and refuses every change.
@MainActor
final class RefusingStore: WorkoutStoring {
    let rows: [StoredWorkout]
    var allFails = false

    init(rows: [StoredWorkout]) {
        self.rows = rows
    }

    func all() throws -> [StoredWorkout] {
        if allFails {
            throw WorkoutStoreError.saveFailed("cannot read")
        }
        return rows
    }

    func add(_ workout: Workout) throws -> UUID { throw WorkoutStoreError.saveFailed("the disk is full") }
    func update(_ id: UUID, to workout: Workout) throws { throw WorkoutStoreError.saveFailed("the disk is full") }
    func duplicate(_ id: UUID) throws -> UUID { throw WorkoutStoreError.unreadable }
    func delete(_ id: UUID) throws { throw WorkoutStoreError.missing }
    func move(fromOffsets offsets: IndexSet, toOffset: Int) throws { throw WorkoutStoreError.saveFailed("the disk is full") }
    func addStarters() throws { throw WorkoutStoreError.saveFailed("the disk is full") }
}

@Suite(.serialized)
@MainActor
struct WorkoutListViewModelTests {
    let store: SwiftDataWorkoutStore
    let model: WorkoutListViewModel

    init() throws {
        store = SwiftDataWorkoutStore(container: try StoreFactory.container(at: memoryLocation()))
        for name in ["C", "B", "A"] {
            try store.add(simple(name))
        }
        model = WorkoutListViewModel(store: store)
    }

    private var names: [String] {
        model.rows.map(\.name)
    }

    private func id(_ name: String) throws -> UUID {
        try #require(model.rows.first(where: { $0.name == name })).id
    }

    @Test func loadsTheRowsInOrder() {
        #expect(names == ["A", "B", "C"])
        #expect(model.errorMessage == nil)
    }

    @Test func duplicateAndDeleteShowAtOnceAndAreSaved() throws {
        model.duplicate(try id("A"))
        #expect(names == ["A", "A copy", "B", "C"])
        model.delete(try id("B"))
        #expect(names == ["A", "A copy", "C"])
        #expect(try store.all() == model.rows)
        #expect(model.errorMessage == nil)
    }

    @Test func moveUpAndDownMoveOnePlace() throws {
        model.moveDown(try id("A"))
        #expect(names == ["B", "A", "C"])
        model.moveUp(try id("C"))
        #expect(names == ["B", "C", "A"])
        // The ends stay where they are.
        model.moveUp(try id("B"))
        model.moveDown(try id("A"))
        #expect(names == ["B", "C", "A"])
        #expect(try store.all().map(\.name) == ["B", "C", "A"])
        #expect(model.errorMessage == nil)
    }

    @Test func theEndsCannotMoveFurther() throws {
        #expect(!model.canMoveUp(try id("A")))
        #expect(model.canMoveDown(try id("A")))
        #expect(model.canMoveUp(try id("B")))
        #expect(model.canMoveDown(try id("B")))
        #expect(model.canMoveUp(try id("C")))
        #expect(!model.canMoveDown(try id("C")))
        #expect(!model.canMoveUp(UUID()))
        #expect(!model.canMoveDown(UUID()))
    }

    @Test func aDragMovesTheRow() {
        model.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(names == ["C", "A", "B"])
    }

    @Test func deletingEverythingLeavesAnEmptyListAndStartersComeBackOnRequest() throws {
        for row in model.rows {
            model.delete(row.id)
        }
        #expect(model.rows.isEmpty)
        model.addStarters()
        #expect(names.count == 9)
        #expect(names.first == "Week 1")
    }

    @Test func aRefusedChangeSaysWhyAndLeavesTheList() {
        let rows = [
            StoredWorkout(id: UUID(), name: "One", content: .workout(simple("One"))),
            StoredWorkout(id: UUID(), name: "Two", content: .unreadable(.damaged)),
        ]
        let refusing = RefusingStore(rows: rows)
        let model = WorkoutListViewModel(store: refusing)
        #expect(model.rows == rows)

        model.delete(rows[0].id)
        #expect(model.errorMessage == "That workout is no longer in the list.")
        #expect(model.rows == rows)

        model.errorMessage = nil
        model.duplicate(rows[1].id)
        #expect(model.errorMessage == "That workout cannot be read, so it cannot be changed or copied.")

        model.errorMessage = nil
        model.moveDown(rows[0].id)
        #expect(model.errorMessage == "Could not save: the disk is full")
        #expect(model.rows == rows)

        model.errorMessage = nil
        model.addStarters()
        #expect(model.errorMessage == "Could not save: the disk is full")

        // A list that cannot be read keeps what it showed and says so.
        model.errorMessage = nil
        refusing.allFails = true
        model.reload()
        #expect(model.loadError == "Could not save: cannot read")
        #expect(model.errorMessage == nil)
        #expect(model.rows == rows)
        refusing.allFails = false
        model.reload()
        #expect(model.loadError == nil)
    }

    @Test func aListThatCannotBeReadAtLaunchIsAnErrorNotAnEmptyList() {
        let refusing = RefusingStore(rows: [StoredWorkout(id: UUID(), name: "One", content: .workout(simple("One")))])
        refusing.allFails = true
        let model = WorkoutListViewModel(store: refusing)
        #expect(model.rows.isEmpty)
        #expect(model.loadError == "Could not save: cannot read")

        refusing.allFails = false
        model.reload()
        #expect(model.loadError == nil)
        #expect(model.rows.map(\.name) == ["One"])
    }

    @Test func theWordsUnderARow() {
        #expect(WorkoutListViewModel.detail(of: StarterTemplates.all[0].expanded()) == "6 rounds, 30 s work, 90 s rest")
        #expect(WorkoutListViewModel.detail(of: simple("One", seconds: 5).expanded()) == "1 step")
        #expect(WorkoutListViewModel.detail(of: StarterTemplates.easyDay.expanded()) == "11 steps")
        // Two repeat blocks: neither speaks for the whole workout.
        let block = WorkoutBlock.repeating(RepeatBlock(rounds: 2, workSeconds: 20, restSeconds: 10, exercises: ["A"]))
        #expect(WorkoutListViewModel.detail(of: Workout(name: "Two", blocks: [block, block]).expanded()) == "6 steps")
        #expect(WorkoutListViewModel.explanation(of: .newerVersion(2)) == "Made by a newer version of Roundsmith. Update the app to open it.")
        #expect(WorkoutListViewModel.explanation(of: .damaged) == "This workout's data cannot be read.")
    }

    @Test func theDeleteConfirmationSaysWhatUpdatingWouldDo() {
        let plain = StoredWorkout(id: UUID(), name: "Week 1", content: .workout(simple("Week 1")))
        let newer = StoredWorkout(id: UUID(), name: "Future", content: .unreadable(.newerVersion(2)))
        let damaged = StoredWorkout(id: UUID(), name: "Broken", content: .unreadable(.damaged))
        #expect(WorkoutListViewModel.deleteTitle(for: plain) == "Delete \u{201C}Week 1\u{201D}?")
        #expect(WorkoutListViewModel.deleteMessage(for: plain) == "This cannot be undone.")
        #expect(WorkoutListViewModel.deleteMessage(for: damaged) == "This cannot be undone.")
        #expect(WorkoutListViewModel.deleteMessage(for: newer).contains("Updating the app would open it"))
    }
}

@Suite(.serialized)
@MainActor
struct QuickGenerateViewModelTests {
    let store: SwiftDataWorkoutStore
    let model: QuickGenerateViewModel

    init() throws {
        store = SwiftDataWorkoutStore(container: try StoreFactory.container(at: memoryLocation()))
        try store.add(simple("Old"))
        model = QuickGenerateViewModel(store: store)
    }

    @Test func aNewFormShowsNoProblemsUntilASaveIsRefused() throws {
        #expect(model.messages.isEmpty)
        #expect(model.save() == nil)
        #expect(model.showsIssues)
        #expect(model.messages == ["Add at least one exercise."])
        #expect(try store.all().map(\.name) == ["Old"])

        // From then on the problems follow the form.
        model.form.exercises = ExerciseList(["Squat"])
        #expect(model.messages.isEmpty)
        model.form.name = ""
        #expect(model.messages == ["Give the workout a name."])
    }

    @Test func aValidFormIsSavedAtTheTopAndReturned() throws {
        model.form.name = "Legs"
        model.form.exercises = ExerciseList(["Squat", "Lunge", "Bridge"])
        model.form.workSeconds = 40
        model.form.restSeconds = 20
        let expected = Workout(name: "Legs", blocks: [
            .repeating(RepeatBlock(rounds: 3, workSeconds: 40, restSeconds: 20, exercises: ["Squat", "Lunge", "Bridge"])),
        ])
        #expect(model.summary == "3 rounds · 2:40 total")

        #expect(model.save() == expected)
        let all = try store.all()
        #expect(all.map(\.name) == ["Legs", "Old"])
        #expect(all[0].content == .workout(expected))
        #expect(model.errorMessage == nil)
        #expect(!model.showsIssues)

        // A second press saves nothing more.
        #expect(model.isSaved)
        #expect(model.save() == nil)
        #expect(try store.all().map(\.name) == ["Legs", "Old"])
    }

    @Test func theSummaryCountsOneRound() {
        #expect(model.summary == "1 round · 0:30 total")
        // Rounds follow the exercises until a number is set; a warm-up and a cool-down count in the total.
        model.form.exercises = ExerciseList(["Squat", "Lunge"])
        #expect(model.summary == "2 rounds · 1:30 total")
        model.form.rounds = 4
        model.form.warmUpSeconds = 90
        model.form.coolDownSeconds = 60
        #expect(model.summary == "4 rounds · 6:00 total")
    }

    @Test func closingAsksOnlyWhileThereIsSomethingToLose() throws {
        #expect(!model.isDirty)
        // An empty row added and a wheel left where it was: nothing entered yet.
        model.form.exercises.add()
        #expect(!model.isDirty)

        model.form.exercises = ExerciseList(["Squat"])
        #expect(model.isDirty)
        model.form.exercises = ExerciseList([])
        #expect(!model.isDirty)
        model.form.restSeconds = 45
        #expect(model.isDirty)

        // Saved: nothing is lost by closing.
        model.form.exercises = ExerciseList(["Squat"])
        #expect(model.save() != nil)
        #expect(!model.isDirty)
    }

    @Test func aFormHandedToTheBuilderHasNothingLeftToLose() {
        model.form.exercises = ExerciseList(["Squat"])
        #expect(model.isDirty)
        #expect(model.handOver() != nil)
        #expect(!model.isDirty)
    }

    @Test func aStoreThatRefusesSaysWhyAndReturnsNothing() {
        let model = QuickGenerateViewModel(store: RefusingStore(rows: []))
        model.form.exercises = ExerciseList(["Squat"])
        #expect(model.save() == nil)
        #expect(model.errorMessage == "Could not save: the disk is full")
        #expect(!model.showsIssues)
        #expect(!model.isSaved)
    }
}

@Suite(.serialized)
@MainActor
struct AppRootTests {
    @Test func aStoreThatFailedToOpenIsTriedAgainOnRequest() {
        var answers: [StoreOpening] = [
            .failed(title: "Your workouts could not be opened", detail: "busy"),
            .failed(title: "Your workouts could not be opened", detail: "still busy"),
            StoreFactory.open(memoryLocation()),
        ]
        var opens = 0
        let root = AppRoot(open: {
            opens += 1
            return answers.removeFirst()
        })
        guard case .failed(_, let first) = root.state else {
            Issue.record("a failed open was shown as the list")
            return
        }
        #expect(first == "busy")

        root.retry()
        guard case .failed(_, let second) = root.state else {
            Issue.record("a second failed open was shown as the list")
            return
        }
        #expect(second == "still busy")

        root.retry()
        guard case .ready(let list) = root.state else {
            Issue.record("the store opened and the error screen stayed")
            return
        }
        #expect(list.rows.count == 9)

        // Once open, the store is not opened a second time.
        root.retry()
        #expect(opens == 3)
    }

    // The error states a UI test stages with a launch argument (Debug builds only).

    @Test func theStoreErrorArgumentEndsOnTheErrorScreen() {
        let root = AppRoot(open: { StoreFactory.open(memoryLocation()) }, arguments: ["app", UITestStates.storeErrorArgument])
        guard case .failed(let title, _) = root.state else {
            Issue.record("the staged store error was shown as the list")
            return
        }
        #expect(title == StoreFactory.openFailedTitle)
    }

    @Test func theUnreadableListArgumentFailsTheFirstReadOnly() {
        let root = AppRoot(open: { StoreFactory.open(memoryLocation()) }, arguments: ["app", UITestStates.unreadableListArgument])
        guard case .ready(let list) = root.state else {
            Issue.record("the store did not open")
            return
        }
        #expect(list.loadError != nil)
        #expect(list.rows.isEmpty)
        list.reload()
        #expect(list.loadError == nil)
        #expect(list.rows.count == 9)
    }

    @Test func theUnreadableRowsArgumentPutsTwoRowsInFrontOfTheStore() throws {
        let opening = StoreFactory.open(memoryLocation())
        guard case .ready(let store) = opening else {
            Issue.record("the store did not open")
            return
        }
        let root = AppRoot(open: { opening }, arguments: ["app", UITestStates.unreadableRowsArgument])
        guard case .ready(let list) = root.state else {
            Issue.record("the store did not open")
            return
        }
        #expect(list.rows.count == 11)
        #expect(list.rows.prefix(2).map(\.name) == [UITestStates.damagedName, UITestStates.newerName])
        #expect(list.rows.prefix(2).allSatisfy { $0.workout == nil })

        // The staged rows live in front of the store, never in it; deleting one leaves the store alone.
        #expect(try store.all().count == 9)
        list.duplicate(list.rows[0].id)
        #expect(list.errorMessage != nil)
        list.delete(list.rows[0].id)
        #expect(list.rows.count == 10)
        #expect(list.rows[0].name == UITestStates.newerName)
        #expect(try store.all().count == 9)

        // A real row does not move in among the staged rows, and still moves in the real store.
        let first = list.rows[1].id
        list.moveUp(first)
        #expect(list.rows[1].id == first)
        list.moveDown(first)
        #expect(list.rows[2].id == first)
        #expect(try store.all()[1].id == first)
    }

    @Test func withoutAnArgumentTheStoreIsNotWrapped() {
        let root = AppRoot(open: { StoreFactory.open(memoryLocation()) }, arguments: ["app"])
        guard case .ready(let list) = root.state else {
            Issue.record("the store did not open")
            return
        }
        #expect(list.rows.count == 9)
        #expect(list.rows.allSatisfy { $0.workout != nil })
    }
}
