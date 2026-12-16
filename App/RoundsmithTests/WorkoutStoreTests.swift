import Foundation
import SwiftData
import Testing
import WorkoutCore
@testable import Roundsmith

/// The time the store is told it is.
final class TestNow {
    var date = Date(timeIntervalSinceReferenceDate: 5_000)
}

/// Makes the store's save fail when asked to.
final class SaveSwitch {
    var fails = false
}

struct Boom: Error {}

/// Version 1 of the saved form, as in Core's `frozenVersion1JSON`. These bytes never change.
let frozenPayload = Data((#"{"blocks":[{"kind":"warmUp","name":"March","seconds":60,"tip":"Stand tall","type":"step"},"#
    + #"{"exercises":["Squat","Push-up"],"restSeconds":15,"rounds":4,"type":"repeat","workSeconds":30},"#
    + #"{"kind":"work","name":"Plank","seconds":45,"type":"step"},"#
    + #"{"kind":"rest","name":"Breathe","seconds":20,"type":"step"},"#
    + #"{"kind":"coolDown","name":"Walk","seconds":90,"type":"step"}],"name":"Frozen","version":1}"#).utf8)

let frozenWorkout = Workout(name: "Frozen", blocks: [
    .step(WorkoutStep(name: "March", seconds: 60, kind: .warmUp, tip: "Stand tall")),
    .repeating(RepeatBlock(rounds: 4, workSeconds: 30, restSeconds: 15, exercises: ["Squat", "Push-up"])),
    .step(WorkoutStep(name: "Plank", seconds: 45, kind: .work)),
    .step(WorkoutStep(name: "Breathe", seconds: 20, kind: .rest)),
    .step(WorkoutStep(name: "Walk", seconds: 90, kind: .coolDown)),
])

func simple(_ name: String, seconds: Int = 30) -> Workout {
    Workout(name: name, blocks: [.step(WorkoutStep(name: "Go", seconds: seconds, kind: .work))])
}

/// A store in memory under a name no other test uses.
@MainActor
func memoryLocation() -> StoreLocation {
    .memory(name: "test-\(UUID().uuidString)")
}

/// The raw rows, in the store's own order.
@MainActor
func rawRows(_ context: ModelContext) throws -> [SavedWorkout] {
    try context.fetch(FetchDescriptor<SavedWorkout>()).sorted {
        ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString)
    }
}

@MainActor
func markers(_ context: ModelContext) throws -> [StoreInfo] {
    try context.fetch(FetchDescriptor<StoreInfo>())
}

/// Puts a row straight into the store, as an older or newer build (or a fault) could have left it.
@MainActor
@discardableResult
func insertRaw(
    _ context: ModelContext, name: String, sortOrder: Int, createdAt: Date = Date(timeIntervalSinceReferenceDate: 100),
    id: UUID = UUID(), payload: Data, payloadVersion: Int = 1
) throws -> UUID {
    context.insert(SavedWorkout(id: id, name: name, sortOrder: sortOrder, createdAt: createdAt, updatedAt: createdAt,
                                payload: payload, payloadVersion: payloadVersion))
    try context.save()
    return id
}

@Suite(.serialized)
@MainActor
struct WorkoutStoreTests {
    let now = TestNow()
    let container: ModelContainer
    let context: ModelContext
    let store: SwiftDataWorkoutStore

    init() throws {
        container = try StoreFactory.container(at: memoryLocation())
        context = container.mainContext
        let now = self.now
        store = SwiftDataWorkoutStore(container: container, now: { now.date })
    }

    private func names() throws -> [String] {
        try store.all().map(\.name)
    }

    // MARK: Add, update, duplicate, delete, move

    @Test func addPutsTheWorkoutAtTheTopAndReadsItBack() throws {
        let first = try store.add(simple("A"))
        now.date += 60
        let second = try store.add(simple("B", seconds: 45))

        let all = try store.all()
        #expect(all.map(\.id) == [second, first])
        let contents: [StoredWorkout.Content] = [.workout(simple("B", seconds: 45)), .workout(simple("A"))]
        #expect(all.map(\.content) == contents)
        let rows = try rawRows(context)
        #expect(rows.map(\.sortOrder) == [0, 1])
        #expect(rows.map(\.name) == ["B", "A"])
        #expect(rows[0].createdAt == Date(timeIntervalSinceReferenceDate: 5_060))
        #expect(rows[1].createdAt == Date(timeIntervalSinceReferenceDate: 5_000))
        #expect(rows.allSatisfy { $0.payloadVersion == WorkoutModel.modelVersion })
    }

    @Test func updateKeepsTheIdAndTheCreationDate() throws {
        let id = try store.add(simple("A"))
        try store.add(simple("B"))
        now.date += 600
        try store.update(id, to: simple("A2", seconds: 99))

        let all = try store.all()
        #expect(all.map(\.name) == ["B", "A2"])
        #expect(all[1].id == id)
        #expect(all[1].content == .workout(simple("A2", seconds: 99)))
        let row = try #require(try rawRows(context).first(where: { $0.id == id }))
        #expect(row.createdAt == Date(timeIntervalSinceReferenceDate: 5_000))
        #expect(row.updatedAt == Date(timeIntervalSinceReferenceDate: 5_600))
    }

    @Test func updateOfAMissingRowThrows() throws {
        #expect(throws: WorkoutStoreError.missing) {
            try store.update(UUID(), to: simple("X"))
        }
        #expect(throws: WorkoutStoreError.missing) {
            try store.delete(UUID())
        }
        #expect(throws: WorkoutStoreError.missing) {
            try store.duplicate(UUID())
        }
    }

    @Test func duplicateGoesDirectlyBelowWithACopyName() throws {
        try store.add(simple("B"))
        let a = try store.add(simple("A", seconds: 77))
        let copy = try store.duplicate(a)
        #expect(try names() == ["A", "A copy", "B"])
        #expect(copy != a)
        let second = try store.duplicate(a)
        #expect(try names() == ["A", "A copy 2", "A copy", "B"])
        let all = try store.all()
        #expect(all[1].id == second)
        #expect(all[1].content == .workout(simple("A copy 2", seconds: 77)))
        #expect(try rawRows(context).map(\.sortOrder) == [0, 1, 2, 3])
    }

    @Test func deleteRemovesOneRowAndRenumbers() throws {
        try store.add(simple("C"))
        let b = try store.add(simple("B"))
        try store.add(simple("A"))
        try store.delete(b)
        #expect(try names() == ["A", "C"])
        #expect(try rawRows(context).map(\.sortOrder) == [0, 1])
    }

    @Test func moveIsSaved() throws {
        for name in ["D", "C", "B", "A"] {
            try store.add(workout(name))
        }
        try store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(try names() == ["B", "C", "A", "D"])
        // It was written, not only held: nothing is waiting in the context.
        #expect(!context.hasChanges)
        #expect(try rawRows(context).map(\.name) == ["B", "C", "A", "D"])
        #expect(try rawRows(context).map(\.sortOrder) == [0, 1, 2, 3])
    }

    // MARK: Order

    @Test func rowsThatShareASortOrderComeBackInOneFixedOrder() throws {
        let early = Date(timeIntervalSinceReferenceDate: 10)
        let late = Date(timeIntervalSinceReferenceDate: 20)
        let low = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let high = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        // Inserted in the opposite of the order they must come back in.
        try insertRaw(context, name: "late", sortOrder: 5, createdAt: late, payload: try WorkoutJSON.data(for: simple("late")))
        try insertRaw(context, name: "high", sortOrder: 5, createdAt: early, id: high, payload: try WorkoutJSON.data(for: simple("high")))
        try insertRaw(context, name: "low", sortOrder: 5, createdAt: early, id: low, payload: try WorkoutJSON.data(for: simple("low")))
        try insertRaw(context, name: "first", sortOrder: 1, createdAt: late, payload: try WorkoutJSON.data(for: simple("first")))

        #expect(try names() == ["first", "low", "high", "late"])
        #expect(try names() == ["first", "low", "high", "late"])

        // A change renumbers from that order.
        try store.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        #expect(try names() == ["late", "first", "low", "high"])
        #expect(try rawRows(context).map(\.sortOrder) == [0, 1, 2, 3])
    }

    // MARK: Seeding

    @Test func aNewStoreGetsTheStartersAndTheMarkerOnce() throws {
        try store.seedIfNeeded()
        #expect(try names() == ["Week 1", "Week 2", "Week 3", "Week 4", "Week 5", "Week 6", "Week 7", "Week 8", "Easy day"])
        let starters: [StoredWorkout.Content] = StarterTemplates.all.map { StoredWorkout.Content.workout($0) }
        #expect(try store.all().map(\.content) == starters)
        #expect(Set(try store.all().map(\.id)).count == 9)
        #expect(try markers(context).map(\.seedVersion) == [1])

        try store.seedIfNeeded()
        #expect(try names().count == 9)
        #expect(try markers(context).count == 1)
    }

    @Test func aDeletedStarterIsNotAddedAgain() throws {
        try store.seedIfNeeded()
        let week3 = try #require(try store.all().first(where: { $0.name == "Week 3" }))
        try store.delete(week3.id)
        try store.seedIfNeeded()
        #expect(try names() == ["Week 1", "Week 2", "Week 4", "Week 5", "Week 6", "Week 7", "Week 8", "Easy day"])

        for row in try store.all() {
            try store.delete(row.id)
        }
        try store.seedIfNeeded()
        #expect(try names().isEmpty)
    }

    @Test func noMarkerButRowsWritesOnlyTheMarker() throws {
        try store.add(simple("Mine"))
        #expect(try markers(context).isEmpty)
        try store.seedIfNeeded()
        #expect(try names() == ["Mine"])
        #expect(try markers(context).count == 1)
    }

    @Test func aMarkerThatCannotBeReadIsAnErrorNotAnEmptyStore() throws {
        // A second store on the same container, whose look for the marker fails.
        let broken = SwiftDataWorkoutStore(container: container, markerCount: { throw Boom() })
        #expect(throws: Boom.self) {
            try broken.seedIfNeeded()
        }
        #expect(try names().isEmpty)
        #expect(try markers(context).isEmpty)
        #expect(throws: Boom.self) {
            try broken.addStarters()
        }
        #expect(try names().isEmpty)
    }

    @Test func aSeedThatCannotBeSavedLeavesNothingBehind() throws {
        // A second store on the same container, whose save fails.
        let failing = SwiftDataWorkoutStore(container: container, save: { throw Boom() })
        #expect(throws: WorkoutStoreError.self) {
            try failing.seedIfNeeded()
        }
        #expect(try names().isEmpty)
        #expect(try markers(context).isEmpty)
        // The next launch tries again and succeeds.
        try store.seedIfNeeded()
        #expect(try names().count == 9)
        #expect(try markers(context).count == 1)
    }

    @Test func addStartersPutsThemAtTheTopAndWritesTheMarkerWhenAbsent() throws {
        try store.add(simple("Mine"))
        try store.addStarters()
        let all = try names()
        #expect(all.count == 10)
        #expect(all.first == "Week 1")
        #expect(all.last == "Mine")
        #expect(try markers(context).count == 1)

        try store.addStarters()
        #expect(try names().count == 19)
        #expect(try markers(context).count == 1)
        #expect(Set(try store.all().map(\.id)).count == 19)
        #expect(try rawRows(context).map(\.sortOrder) == Array(0..<19))
    }

    // MARK: Rows that cannot be read

    @Test func unreadableRowsAreListedKeptAndNeverRewritten() throws {
        let garbage = Data("not a workout".utf8)
        let future = Data(#"{"version": 3, "name": "Inside", "blocks": [], "extra": true}"#.utf8)
        let broken = try insertRaw(context, name: "Broken", sortOrder: 0, payload: garbage)
        let column = try insertRaw(context, name: "Column", sortOrder: 1, payload: frozenPayload, payloadVersion: 2)
        let inside = try insertRaw(context, name: "Inside", sortOrder: 2, payload: future)

        var all = try store.all()
        #expect(all.map(\.name) == ["Broken", "Column", "Inside"])
        let contents: [StoredWorkout.Content] = [.unreadable(.damaged), .unreadable(.newerVersion(2)), .unreadable(.newerVersion(3))]
        #expect(all.map(\.content) == contents)
        #expect(all.allSatisfy { $0.workout == nil })

        // Other rows come, move and go around them.
        let mine = try store.add(simple("Mine"))
        try store.move(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        try store.duplicate(mine)
        try store.delete(mine)
        all = try store.all()
        #expect(all.map(\.name) == ["Broken", "Column", "Inside", "Mine copy"])

        for id in [broken, column, inside] {
            #expect(throws: WorkoutStoreError.unreadable) {
                try store.update(id, to: simple("Overwritten"))
            }
            #expect(throws: WorkoutStoreError.unreadable) {
                try store.duplicate(id)
            }
        }

        let rows = try rawRows(context)
        #expect(rows.first(where: { $0.id == broken })?.payload == garbage)
        #expect(rows.first(where: { $0.id == column })?.payload == frozenPayload)
        #expect(rows.first(where: { $0.id == column })?.payloadVersion == 2)
        #expect(rows.first(where: { $0.id == inside })?.payload == future)
        #expect(rows.map(\.name) == ["Broken", "Column", "Inside", "Mine copy"])

        // Only the user's delete removes one.
        try store.delete(broken)
        #expect(try names() == ["Column", "Inside", "Mine copy"])
    }

    @Test func theFrozenVersion1BytesAreReadFromARow() throws {
        try insertRaw(context, name: "Frozen", sortOrder: 0, payload: frozenPayload)
        let contents: [StoredWorkout.Content] = [.workout(frozenWorkout)]
        #expect(try store.all().map(\.content) == contents)
    }

    @Test func readTellsNewerFromDamaged() throws {
        #expect(StoredWorkout.read(payload: frozenPayload, payloadVersion: 1) == .workout(frozenWorkout))
        #expect(StoredWorkout.read(payload: frozenPayload, payloadVersion: 0) == .workout(frozenWorkout))
        #expect(StoredWorkout.read(payload: frozenPayload, payloadVersion: 4) == .unreadable(.newerVersion(4)))
        #expect(StoredWorkout.read(payload: Data(#"{"version": 9}"#.utf8), payloadVersion: 1) == .unreadable(.newerVersion(9)))
        #expect(StoredWorkout.read(payload: Data(), payloadVersion: 1) == .unreadable(.damaged))
        #expect(StoredWorkout.read(payload: Data(#"{"version": 1, "name": "No blocks"}"#.utf8), payloadVersion: 1) == .unreadable(.damaged))
    }

    // MARK: A save that fails

    @Test func aFailedSaveThrowsAndChangesNothing() throws {
        let saves = SaveSwitch()
        let own = context
        // A second store on the same container, whose save can be switched to fail.
        let store = SwiftDataWorkoutStore(container: container, save: {
            if saves.fails {
                throw Boom()
            }
            try own.save()
        })
        let b = try store.add(simple("B"))
        let a = try store.add(simple("A"))
        let before = try store.all()
        #expect(before.map(\.name) == ["A", "B"])

        saves.fails = true
        #expect(throws: WorkoutStoreError.self) { try store.add(simple("C")) }
        #expect(try store.all() == before)
        #expect(throws: WorkoutStoreError.self) { try store.delete(a) }
        #expect(try store.all() == before)
        #expect(throws: WorkoutStoreError.self) { try store.update(b, to: simple("B2", seconds: 5)) }
        #expect(try store.all() == before)
        #expect(throws: WorkoutStoreError.self) { try store.duplicate(a) }
        #expect(try store.all() == before)
        #expect(throws: WorkoutStoreError.self) { try store.move(fromOffsets: IndexSet(integer: 0), toOffset: 2) }
        #expect(try store.all() == before)
        #expect(throws: WorkoutStoreError.self) { try store.addStarters() }
        #expect(try store.all() == before)
        #expect(try rawRows(own).map(\.sortOrder) == [0, 1])
        #expect(try markers(own).isEmpty)

        // The store works again once saving does.
        saves.fails = false
        try store.add(simple("C"))
        #expect(try store.all().map(\.name) == ["C", "A", "B"])
    }
}

/// The store on disk, the factory, and what the app opens at launch.
@Suite(.serialized)
@MainActor
struct StoreFactoryTests {
    /// A folder of its own under the temporary directory; the test removes it when it ends.
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("roundsmith-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func fileSize(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    /// Writes a store with schema version 1 at `url` and returns what it holds. The container is released
    /// when this returns.
    private func writeVersion1Store(at url: URL) throws -> (all: [StoredWorkout], payloads: [Data]) {
        let container = try StoreFactory.container(at: .disk(url))
        let store = SwiftDataWorkoutStore(container: container)
        try store.seedIfNeeded()
        try store.add(frozenWorkout)
        return (try store.all(), try rawRows(container.mainContext).map(\.payload))
    }

    @Test func aStoreWrittenToDiskReopensThroughTheMigrationPlanWithTheSameRows() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(StoreFactory.fileName)

        let written = try writeVersion1Store(at: url)
        #expect(written.all.count == 10)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try fileSize(url) > 0)

        let container = try StoreFactory.container(at: .disk(url))
        let store = SwiftDataWorkoutStore(container: container)
        #expect(try store.all() == written.all)
        #expect(try rawRows(container.mainContext).map(\.payload) == written.payloads)
        #expect(try markers(container.mainContext).map(\.seedVersion) == [1])
        // Opening it again seeds nothing.
        try store.seedIfNeeded()
        #expect(try store.all() == written.all)
    }

    @Test func aStoreOpenedReadOnlyKeepsItsRows() throws {
        // `allowsSave: false` is documented only as "not writable", so this does not rest on a throw:
        // whatever a write attempt does, the rows written before are all still there, unchanged.
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(StoreFactory.fileName)
        let written = try writeVersion1Store(at: url)

        do {
            let readOnly = SwiftDataWorkoutStore(container: try StoreFactory.container(at: .disk(url), allowsSave: false))
            #expect(try readOnly.all() == written.all)
            _ = try? readOnly.add(simple("Late"))
        }

        let again = SwiftDataWorkoutStore(container: try StoreFactory.container(at: .disk(url)))
        let ids = Set(written.all.map(\.id))
        #expect(try again.all().filter { ids.contains($0.id) } == written.all)
    }

    @Test func theStoreFileIsRoundsmithStoreInApplicationSupport() throws {
        #expect(StoreFactory.fileName == "Roundsmith.store")
        let url = try StoreFactory.productionURL()
        #expect(url.lastPathComponent == "Roundsmith.store")
        #expect(url.deletingLastPathComponent().lastPathComponent == "Application Support")
    }

    @Test func noStoreHasACloudKitContainer() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try StoreFactory.container(at: .disk(folder.appendingPathComponent(StoreFactory.fileName)))
        let memory = try StoreFactory.container(at: memoryLocation())
        #expect(disk.configurations.count == 1)
        #expect(memory.configurations.count == 1)
        #expect(disk.configurations.allSatisfy { $0.cloudKitContainerIdentifier == nil })
        #expect(memory.configurations.allSatisfy { $0.cloudKitContainerIdentifier == nil })
    }

    @Test func openSeedsBeforeItHandsTheStoreOut() throws {
        guard case .ready(let store) = StoreFactory.open(memoryLocation()) else {
            Issue.record("the store did not open")
            return
        }
        #expect(try store.all().count == 9)
    }

    @Test func aStoreThatCannotBePreparedIsTheSetUpScreen() throws {
        let opening = StoreFactory.open(memoryLocation(), prepare: { _ in throw WorkoutStoreError.saveFailed("the disk is full") })
        guard case .failed(let title, let detail) = opening else {
            Issue.record("a failed seed was reported as ready")
            return
        }
        #expect(title == "Roundsmith could not set up your workouts")
        #expect(detail == "Could not save: the disk is full")
    }

    @Test func aStoreThatCannotBeOpenedIsTheErrorScreenAndTheFileIsLeftAlone() throws {
        // A file that is not a store, where the store should be.
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(StoreFactory.fileName)
        let notAStore = Data(repeating: 0x41, count: 4_096)
        try notAStore.write(to: url)

        guard case .failed(let title, _) = StoreFactory.open(.disk(url)) else {
            Issue.record("a file that is not a store was opened as one")
            return
        }
        #expect(title == "Your workouts could not be opened")
        #expect(try Data(contentsOf: url) == notAStore)
    }

    @Test func theEmptyTestStoreIsMarkedAndHasNoWorkouts() throws {
        guard case .ready(let store) = StoreFactory.openForLaunch(arguments: ["app", "-RoundsmithEmptyStore"]) else {
            Issue.record("the store did not open")
            return
        }
        #expect(try store.all().isEmpty)
        try store.seedIfNeeded()
        #expect(try store.all().isEmpty)
    }

    @Test func theMemoryTestStoreIsSeeded() throws {
        guard case .ready(let store) = StoreFactory.openForLaunch(arguments: ["app", "-RoundsmithMemoryStore"]) else {
            Issue.record("the store did not open")
            return
        }
        #expect(try store.all().count == 9)
    }
}
