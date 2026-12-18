import Foundation
import OSLog
import SwiftData

/// Where a store keeps its rows.
nonisolated enum StoreLocation: Equatable, Sendable {
    /// A file. The app's own store is `StoreFactory.productionURL()`.
    case disk(URL)
    /// Memory only, gone with the process. The name keeps two such stores apart.
    case memory(name: String)
}

/// What opening the store gave: the store, seeded and ready, or the screen that says why not.
enum StoreOpening {
    case ready(SwiftDataWorkoutStore)
    case failed(title: String, detail: String)
}

/// The one place a store is made. tools/check.py refuses the container and configuration types anywhere
/// else, so every store in the app and in its tests is local to the phone: no CloudKit, no app group.
/// (The app has no entitlements, which is what really rules iCloud out; this is the second lock.)
///
/// The file keeps iOS's default protection class. Complete protection would cut the app off from its
/// workouts while the phone is locked, which is when a workout is running.
///
/// Nothing here, or anywhere in the app, deletes, moves or replaces a store file.
enum StoreFactory {
    static let fileName = "Roundsmith.store"
    static let openFailedTitle = "Your workouts could not be opened"
    static let setUpFailedTitle = "Roundsmith could not set up your workouts"

    #if DEBUG
    /// UI tests: a seeded store in memory, so no test sees what another left behind.
    static let memoryStoreArgument = "-RoundsmithMemoryStore"
    /// UI tests: a store in memory that is already marked as seeded and has no workouts.
    static let emptyStoreArgument = "-RoundsmithEmptyStore"
    #endif

    /// `Application Support/Roundsmith.store`. This path must never change: a build that looks elsewhere
    /// shows the user an empty list.
    static func productionURL() throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return folder.appendingPathComponent(fileName)
    }

    /// A container for the current schema, opened through the migration plan.
    static func container(at location: StoreLocation, allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        switch location {
        case .disk(let url):
            let configuration = ModelConfiguration("Roundsmith", schema: schema, url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
            return try ModelContainer(for: schema, migrationPlan: RoundsmithMigrationPlan.self, configurations: configuration)
        case .memory(let name):
            let configuration = ModelConfiguration(name, schema: schema, isStoredInMemoryOnly: true, allowsSave: allowsSave, groupContainer: .none, cloudKitDatabase: .none)
            return try ModelContainer(for: schema, migrationPlan: RoundsmithMigrationPlan.self, configurations: configuration)
        }
    }

    /// Opens the store and prepares it (seeds a new one) before anything else can use it. Both steps run
    /// here, on the main actor, and are finished when this returns. A store that does not open, or cannot
    /// be prepared, is left exactly as it is on disk.
    static func open(
        _ location: StoreLocation,
        prepare: (SwiftDataWorkoutStore) throws -> Void = { try $0.seedIfNeeded() }
    ) -> StoreOpening {
        let log = Logger(subsystem: "com.roundsmith.app", category: "storage")
        let store: SwiftDataWorkoutStore
        do {
            store = SwiftDataWorkoutStore(container: try container(at: location))
        } catch {
            log.error("The store did not open: \(String(describing: error), privacy: .public)")
            return .failed(title: openFailedTitle, detail: detail(of: error))
        }
        do {
            try prepare(store)
        } catch {
            log.error("The store could not be prepared: \(String(describing: error), privacy: .public)")
            return .failed(title: setUpFailedTitle, detail: detail(of: error))
        }
        return .ready(store)
    }

    /// The store the app runs on: the file in Application Support. A Debug build started by a UI test
    /// with one of the two launch arguments gets a store in memory instead.
    static func openForLaunch(arguments: [String] = ProcessInfo.processInfo.arguments) -> StoreOpening {
        #if DEBUG
        if arguments.contains(emptyStoreArgument) {
            return Self.open(.memory(name: "ui-empty-\(UUID().uuidString)"), prepare: { try $0.seedIfNeeded(starters: []) })
        }
        if arguments.contains(memoryStoreArgument) {
            return Self.open(.memory(name: "ui-\(UUID().uuidString)"))
        }
        #endif
        do {
            return Self.open(.disk(try productionURL()))
        } catch {
            return .failed(title: openFailedTitle, detail: detail(of: error))
        }
    }

    private static func detail(of error: any Error) -> String {
        (error as? WorkoutStoreError)?.description ?? error.localizedDescription
    }
}
