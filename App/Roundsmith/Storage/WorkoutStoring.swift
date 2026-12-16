import Foundation
import WorkoutCore

/// A saved workout as views and view models see it: a value, never a storage object.
nonisolated struct StoredWorkout: Identifiable, Equatable, Sendable {
    /// Why a row's workout cannot be shown.
    nonisolated enum Unreadable: Equatable, Sendable {
        /// Saved by a build whose workout model is newer than this build reads.
        case newerVersion(Int)
        /// The bytes are not a workout this build can read.
        case damaged
    }

    nonisolated enum Content: Equatable, Sendable {
        case workout(Workout)
        case unreadable(Unreadable)
    }

    let id: UUID
    /// The row's own name. For a readable row it equals the workout's name.
    let name: String
    let content: Content

    /// The workout, or nil for a row that cannot be read.
    var workout: Workout? {
        if case .workout(let workout) = content {
            return workout
        }
        return nil
    }

    /// What the saved bytes hold. A version above this build's, in the row's column or in the bytes
    /// themselves, is "newer"; anything else that does not decode is "damaged".
    static func read(payload: Data, payloadVersion: Int) -> Content {
        let version = max(payloadVersion, WorkoutJSON.version(in: payload) ?? 0)
        if version > WorkoutModel.modelVersion {
            return .unreadable(.newerVersion(version))
        }
        do {
            return .workout(try WorkoutJSON.workout(from: payload))
        } catch {
            return .unreadable(.damaged)
        }
    }
}

nonisolated enum WorkoutStoreError: Error, Equatable, CustomStringConvertible {
    /// No row has this id (it was deleted).
    case missing
    /// The row's workout cannot be read, so it cannot be changed or copied.
    case unreadable
    /// The change was not written; the store is as it was before.
    case saveFailed(String)

    var description: String {
        switch self {
        case .missing: "That workout is no longer in the list."
        case .unreadable: "That workout cannot be read, so it cannot be changed or copied."
        case .saveFailed(let reason): "Could not save: \(reason)"
        }
    }
}

/// The saved workouts. Every change is written before the call returns; a call that throws changed nothing.
@MainActor
protocol WorkoutStoring: AnyObject {
    /// Every row in list order, unreadable rows included.
    func all() throws -> [StoredWorkout]
    /// Adds the workout at the top of the list.
    @discardableResult func add(_ workout: Workout) throws -> UUID
    func update(_ id: UUID, to workout: Workout) throws
    /// Adds a copy directly below the original, named "<name> copy".
    @discardableResult func duplicate(_ id: UUID) throws -> UUID
    func delete(_ id: UUID) throws
    func move(fromOffsets offsets: IndexSet, toOffset: Int) throws
    /// Adds the starter workouts at the top of the list. The user's own act, so it may add them again.
    func addStarters() throws
}
