import Foundation
import OSLog
import SwiftData
import WorkoutCore

/// The saved workouts in SwiftData. One context, on the main actor.
///
/// Every change ends in one save. When the save fails the context is rolled back, so what is in memory is
/// what is on disk, and the call throws. Nothing here removes a row except `delete`, and nothing rewrites
/// the bytes of a row that cannot be read.
@MainActor
final class SwiftDataWorkoutStore: WorkoutStoring {
    /// The starter set this build copies in. A later build with more starters raises it.
    static let seedVersion = 1

    private let container: ModelContainer
    private let context: ModelContext
    private let now: () -> Date
    private let save: () throws -> Void
    private let markerCount: () throws -> Int
    private let log = Logger(subsystem: "com.roundsmith.app", category: "storage")

    /// `save` and `markerCount` are the context's own unless a test replaces them to make them fail.
    init(
        container: ModelContainer,
        now: @escaping () -> Date = { Date() },
        save: (() throws -> Void)? = nil,
        markerCount: (() throws -> Int)? = nil
    ) {
        let context = container.mainContext
        context.autosaveEnabled = false
        self.container = container
        self.context = context
        self.now = now
        self.save = save ?? { try context.save() }
        self.markerCount = markerCount ?? { try context.fetchCount(FetchDescriptor<StoreInfo>()) }
    }

    // MARK: Reading

    func all() throws -> [StoredWorkout] {
        try rows().map { row in
            let content = StoredWorkout.read(payload: row.payload, payloadVersion: row.payloadVersion)
            if case .unreadable(let reason) = content {
                log.error("Row \(row.id.uuidString, privacy: .public) cannot be read: \(String(describing: reason), privacy: .public)")
            }
            return StoredWorkout(id: row.id, name: row.name, content: content)
        }
    }

    /// Every row in list order. Rows that share a sort order (which no change here produces) still come
    /// back in one fixed order: by creation date, then by id.
    private func rows() throws -> [SavedWorkout] {
        try context.fetch(FetchDescriptor<SavedWorkout>()).sorted { first, second in
            (first.sortOrder, first.createdAt, first.id.uuidString) < (second.sortOrder, second.createdAt, second.id.uuidString)
        }
    }

    // MARK: Changing

    @discardableResult
    func add(_ workout: Workout) throws -> UUID {
        let existing = try rows()
        let row = try makeRow(workout)
        context.insert(row)
        try commit([row] + existing)
        return row.id
    }

    func update(_ id: UUID, to workout: Workout) throws {
        let existing = try rows()
        guard let row = existing.first(where: { $0.id == id }) else {
            throw WorkoutStoreError.missing
        }
        guard case .workout = StoredWorkout.read(payload: row.payload, payloadVersion: row.payloadVersion) else {
            throw WorkoutStoreError.unreadable
        }
        let payload = try WorkoutJSON.data(for: workout)
        row.payload = payload
        row.payloadVersion = WorkoutModel.modelVersion
        row.name = workout.name
        row.updatedAt = now()
        try commit(existing)
    }

    @discardableResult
    func duplicate(_ id: UUID) throws -> UUID {
        let existing = try rows()
        guard let index = existing.firstIndex(where: { $0.id == id }) else {
            throw WorkoutStoreError.missing
        }
        let source = existing[index]
        guard case .workout(var workout) = StoredWorkout.read(payload: source.payload, payloadVersion: source.payloadVersion) else {
            throw WorkoutStoreError.unreadable
        }
        workout.name = Workout.copyName(of: workout.name, among: existing.map { $0.name })
        let row = try makeRow(workout)
        context.insert(row)
        var ordered = existing
        ordered.insert(row, at: index + 1)
        try commit(ordered)
        return row.id
    }

    func delete(_ id: UUID) throws {
        let existing = try rows()
        guard let row = existing.first(where: { $0.id == id }) else {
            throw WorkoutStoreError.missing
        }
        context.delete(row)
        try commit(existing.filter { $0.id != id })
    }

    func move(fromOffsets offsets: IndexSet, toOffset: Int) throws {
        try commit(try rows().moving(fromOffsets: offsets, toOffset: toOffset))
    }

    func addStarters() throws {
        let existing = try rows()
        let needsMarker = try markerCount() == 0
        let starters = try StarterTemplates.all.map { try makeRow($0) }
        for row in starters {
            context.insert(row)
        }
        if needsMarker {
            context.insert(StoreInfo(seedVersion: Self.seedVersion, seededAt: now()))
        }
        try commit(starters + existing)
    }

    // MARK: Seeding

    /// Copies the starter workouts into a new store, once.
    ///
    /// - A marker row exists: nothing happens, whatever the list holds. A starter the user deleted stays deleted.
    /// - No marker and no workouts: the starters and the marker are written in one save.
    /// - No marker but workouts exist: only the marker is written. Nothing is added to a list that has rows.
    /// - The marker cannot be read: this throws. An error is never taken for "no marker".
    func seedIfNeeded(starters: [Workout] = StarterTemplates.all) throws {
        guard try markerCount() == 0 else { return }
        var ordered = try rows()
        if ordered.isEmpty {
            ordered = try starters.map { try makeRow($0) }
            for row in ordered {
                context.insert(row)
            }
        }
        context.insert(StoreInfo(seedVersion: Self.seedVersion, seededAt: now()))
        try commit(ordered)
    }

    // MARK: Parts

    /// A new row for the workout, with a fresh id. Its place in the list is set by `commit`.
    private func makeRow(_ workout: Workout) throws -> SavedWorkout {
        let date = now()
        return SavedWorkout(
            id: UUID(),
            name: workout.name,
            sortOrder: 0,
            createdAt: date,
            updatedAt: date,
            payload: try WorkoutJSON.data(for: workout),
            payloadVersion: WorkoutModel.modelVersion
        )
    }

    /// Numbers the rows 0, 1, 2 in the order given and saves. On a failed save everything pending is
    /// rolled back and the error is thrown.
    private func commit(_ ordered: [SavedWorkout]) throws {
        for (index, row) in ordered.enumerated() where row.sortOrder != index {
            row.sortOrder = index
        }
        do {
            try save()
        } catch {
            context.rollback()
            log.error("Save failed, rolled back: \(String(describing: error), privacy: .public)")
            throw WorkoutStoreError.saveFailed(error.localizedDescription)
        }
    }
}
