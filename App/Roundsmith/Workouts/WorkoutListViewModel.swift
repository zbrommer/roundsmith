import Foundation
import Observation
import WorkoutCore

/// The list of saved workouts. It holds values read from the store and reads them again after every
/// change, so what is on screen is what is saved. A change that fails leaves the list as it was and
/// sets `errorMessage`; a list that cannot be read sets `loadError`.
@MainActor
@Observable
final class WorkoutListViewModel {
    private(set) var rows: [StoredWorkout] = []
    /// What went wrong with the last change. The view shows it and sets it back to nil.
    var errorMessage: String?
    /// Why the list could not be read, while that is so. The view then shows this with a way to try
    /// again, never the "no workouts" screen: the workouts are still saved, only not readable right now.
    private(set) var loadError: String?

    @ObservationIgnored private let store: any WorkoutStoring

    init(store: any WorkoutStoring) {
        self.store = store
        reload()
    }

    func reload() {
        do {
            rows = try store.all()
            loadError = nil
        } catch {
            loadError = Self.text(for: error)
        }
    }

    // MARK: Changes

    func duplicate(_ id: UUID) {
        change { try store.duplicate(id) }
    }

    func delete(_ id: UUID) {
        change { try store.delete(id) }
    }

    func move(fromOffsets offsets: IndexSet, toOffset: Int) {
        change { try store.move(fromOffsets: offsets, toOffset: toOffset) }
    }

    func moveUp(_ id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }), index > 0 else { return }
        move(fromOffsets: IndexSet(integer: index), toOffset: index - 1)
    }

    func moveDown(_ id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }), index < rows.count - 1 else { return }
        move(fromOffsets: IndexSet(integer: index), toOffset: index + 2)
    }

    func canMoveUp(_ id: UUID) -> Bool {
        rows.first?.id != id && rows.contains { $0.id == id }
    }

    func canMoveDown(_ id: UUID) -> Bool {
        rows.last?.id != id && rows.contains { $0.id == id }
    }

    func addStarters() {
        change { try store.addStarters() }
    }

    /// A quick generate form that saves into the same store.
    func makeQuickGenerate() -> QuickGenerateViewModel {
        QuickGenerateViewModel(store: store)
    }

    /// A builder for a new workout: empty, or starting from `workout` (unsaved work from the quick form).
    func makeBuilder(starting workout: Workout? = nil) -> BuilderViewModel {
        BuilderViewModel(store: store, starting: workout)
    }

    /// A builder that changes this row, or nil for a row whose workout cannot be read.
    func makeBuilder(editing row: StoredWorkout) -> BuilderViewModel? {
        guard let workout = row.workout else { return nil }
        return BuilderViewModel(store: store, editing: row.id, workout: workout)
    }

    private func change(_ body: () throws -> Void) {
        do {
            try body()
        } catch {
            errorMessage = Self.text(for: error)
        }
        reload()
    }

    // MARK: Words

    /// The line under a workout's name: "6 rounds, 30 s work, 90 s rest" when its rounds are one repeat
    /// block, otherwise how many steps it has.
    static func detail(of plan: ExpandedWorkout) -> String {
        let repeats = plan.outline.filter { plan.steps[$0.id].round != nil }
        if repeats.count == 1, let rounds = repeats.first, let timing = rounds.detail {
            return "\(rounds.title), \(timing)"
        }
        return stepCount(of: plan)
    }

    /// "31 steps"
    static func stepCount(of plan: ExpandedWorkout) -> String {
        "\(plan.steps.count) \(plan.steps.count == 1 ? "step" : "steps")"
    }

    /// The sentence a row shows in place of its time when its workout cannot be read.
    static func explanation(of reason: StoredWorkout.Unreadable) -> String {
        switch reason {
        case .newerVersion: "Made by a newer version of Roundsmith. Update the app to open it."
        case .damaged: "This workout's data cannot be read."
        }
    }

    static func deleteTitle(for row: StoredWorkout) -> String {
        "Delete \u{201C}\(row.name)\u{201D}?"
    }

    /// What the delete confirmation adds. For a workout from a newer version it says what would be lost.
    static func deleteMessage(for row: StoredWorkout) -> String {
        if case .unreadable(.newerVersion) = row.content {
            return "This workout was made by a newer version of Roundsmith. Updating the app would open it. Deleting it cannot be undone."
        }
        return "This cannot be undone."
    }

    static func text(for error: any Error) -> String {
        (error as? WorkoutStoreError)?.description ?? error.localizedDescription
    }
}
