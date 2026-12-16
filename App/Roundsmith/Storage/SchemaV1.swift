import Foundation
import SwiftData

// FROZEN. This file is the shape of the store on every phone that ran a build with saved workouts.
// tools/check.py pins its SHA-256, so any edit here turns the check red. To change what is stored, add
// SchemaV2.swift and a stage in MigrationPlan.swift, with a test that opens a store written by this
// schema. docs/architecture.md, "Storage", says why.

/// Version 1 of the store: one row per saved workout, and one row that says the starters were copied in.
nonisolated enum RoundsmithSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version {
        Schema.Version(1, 0, 0)
    }

    static var models: [any PersistentModel.Type] {
        [SavedWorkout.self, StoreInfo.self]
    }

    /// One saved workout. `payload` is the workout in WorkoutCore's JSON form and is the truth; `name` is
    /// a copy of the workout's name, kept so a row whose payload cannot be read still has one to show.
    @Model
    nonisolated final class SavedWorkout {
        var id: UUID
        var name: String = ""
        var sortOrder: Int = 0
        var createdAt: Date
        var updatedAt: Date
        var payload: Data
        var payloadVersion: Int = 1

        init(id: UUID, name: String, sortOrder: Int, createdAt: Date, updatedAt: Date, payload: Data, payloadVersion: Int) {
            self.id = id
            self.name = name
            self.sortOrder = sortOrder
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.payload = payload
            self.payloadVersion = payloadVersion
        }
    }

    /// One row, written in the same save as the starter workouts. While it exists nothing is seeded again.
    @Model
    nonisolated final class StoreInfo {
        var seedVersion: Int = 0
        var seededAt: Date

        init(seedVersion: Int, seededAt: Date) {
            self.seedVersion = seedVersion
            self.seededAt = seededAt
        }
    }
}
