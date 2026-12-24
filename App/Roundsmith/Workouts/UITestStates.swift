#if DEBUG
import Foundation
import UIKit
import WorkoutCore

/// States a UI test asks for with a launch argument, so the screens that show them can be driven and
/// photographed: errors, and dark. Debug builds only: this file compiles to nothing in a Release build,
/// and the states are put in front of the views (at `AppRoot` and at the `WorkoutStoring` seam), never
/// into the store.
@MainActor
enum UITestStates {
    /// The launch ends on the store error screen, as when the store file does not open.
    static let storeErrorArgument = "-RoundsmithStoreError"
    /// The store opens, and reading the list fails until "Try again" has been pressed once.
    static let unreadableListArgument = "-RoundsmithUnreadableList"
    /// The list starts with two rows that cannot be read: one damaged, one from a newer version.
    static let unreadableRowsArgument = "-RoundsmithUnreadableRows"

    /// The app is dark whatever the phone is. The Simulator stops following a test that turns the whole
    /// phone dark once it has run for a while.
    static let darkArgument = "-RoundsmithDark"

    static let storeErrorDetail = "The file is not a Roundsmith store (staged for a test)."
    static let damagedName = "Old favourite"
    static let newerName = "From a newer version"

    /// Turns the app's windows dark when the launch asked for it. Screens without a look of their own
    /// follow the window, as they follow the phone.
    static func applyLook(arguments: [String]) {
        guard arguments.contains(darkArgument) else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = .dark
            }
        }
    }

    /// The store a view model gets instead of `base`, or nil when no argument asks for one.
    static func store(over base: any WorkoutStoring, arguments: [String]) -> (any WorkoutStoring)? {
        if arguments.contains(unreadableListArgument) {
            return StagedStore(base: base, failsFirstRead: true, extra: [])
        }
        if arguments.contains(unreadableRowsArgument) {
            return StagedStore(base: base, failsFirstRead: false, extra: [
                StoredWorkout(id: UUID(), name: damagedName, content: .unreadable(.damaged)),
                StoredWorkout(id: UUID(), name: newerName, content: .unreadable(.newerVersion(WorkoutModel.modelVersion + 1))),
            ])
        }
        return nil
    }
}

nonisolated struct StagedReadError: Error, LocalizedError {
    var errorDescription: String? { "The list could not be fetched (staged for a test)." }
}

/// The real store with staged trouble in front of it. The extra rows are held here, at the top of the
/// list; they behave as unreadable rows do (no copy, no change; delete removes them) and everything else
/// goes to the real store.
@MainActor
final class StagedStore: WorkoutStoring {
    private let base: any WorkoutStoring
    private var failsNextRead: Bool
    private var extra: [StoredWorkout]

    init(base: any WorkoutStoring, failsFirstRead: Bool, extra: [StoredWorkout]) {
        self.base = base
        failsNextRead = failsFirstRead
        self.extra = extra
    }

    func all() throws -> [StoredWorkout] {
        if failsNextRead {
            failsNextRead = false
            throw StagedReadError()
        }
        return extra + (try base.all())
    }

    @discardableResult
    func add(_ workout: Workout) throws -> UUID {
        try base.add(workout)
    }

    func update(_ id: UUID, to workout: Workout) throws {
        guard !isExtra(id) else { throw WorkoutStoreError.unreadable }
        try base.update(id, to: workout)
    }

    @discardableResult
    func duplicate(_ id: UUID) throws -> UUID {
        guard !isExtra(id) else { throw WorkoutStoreError.unreadable }
        return try base.duplicate(id)
    }

    func delete(_ id: UUID) throws {
        if isExtra(id) {
            extra.removeAll { $0.id == id }
        } else {
            try base.delete(id)
        }
    }

    /// A move among the extra rows reorders them here; a move among the real rows goes to the real store.
    /// A move across the two groups is not staged and does nothing.
    func move(fromOffsets offsets: IndexSet, toOffset: Int) throws {
        let count = extra.count
        if offsets.allSatisfy({ $0 < count }), toOffset <= count {
            extra = extra.moving(fromOffsets: offsets, toOffset: toOffset)
        } else if offsets.allSatisfy({ $0 >= count }), toOffset >= count {
            try base.move(fromOffsets: IndexSet(offsets.map { $0 - count }), toOffset: toOffset - count)
        }
    }

    func addStarters() throws {
        try base.addStarters()
    }

    private func isExtra(_ id: UUID) -> Bool {
        extra.contains { $0.id == id }
    }
}
#endif
