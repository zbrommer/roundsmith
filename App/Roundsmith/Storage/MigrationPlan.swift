import SwiftData

/// How a store written by an older schema becomes the current one. There is one schema so far, so there
/// are no stages; the plan is named from the first build so every store is a versioned one.
nonisolated enum RoundsmithMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [RoundsmithSchemaV1.self]
    }

    static var stages: [MigrationStage] {
        []
    }
}

/// The current schema and its models. A new schema version changes these three lines.
typealias CurrentSchema = RoundsmithSchemaV1
typealias SavedWorkout = RoundsmithSchemaV1.SavedWorkout
typealias StoreInfo = RoundsmithSchemaV1.StoreInfo
