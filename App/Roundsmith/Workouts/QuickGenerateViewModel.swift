import Foundation
import Observation
import WorkoutCore

/// The quick generate form. `QuickForm` (WorkoutCore) turns what was typed into a workout and says what is
/// wrong with it; this adds when the problems are shown and the save.
@MainActor
@Observable
final class QuickGenerateViewModel {
    var form = QuickForm()
    /// False until Save is pressed with something wrong, so a new form does not open with complaints.
    private(set) var showsIssues = false
    var errorMessage: String?
    /// True once the workout has been saved. A second press (a double tap, or a tap while the sheet is
    /// closing) then saves nothing.
    private(set) var isSaved = false

    @ObservationIgnored private let store: any WorkoutStoring

    init(store: any WorkoutStoring) {
        self.store = store
    }

    /// The problems to show: none until a save was refused, then live.
    var messages: [String] {
        showsIssues ? form.messages : []
    }

    /// "8 rounds · 9:30 total"
    var summary: String {
        let rounds = form.roundCount
        return "\(rounds) \(rounds == 1 ? "round" : "rounds") · \(TimeText.clock(form.workout.totalSeconds)) total"
    }

    /// What the rounds field shows while it is empty: one round per exercise.
    var roundsPlaceholder: String {
        String(max(form.exercises.count, 1))
    }

    /// Saves the workout at the top of the list and returns it. Returns nil, and saves nothing, when the
    /// form has problems (they are then shown), when the store refuses (`errorMessage` says why), or when
    /// this form has already been saved.
    func save() -> Workout? {
        guard !isSaved else { return nil }
        let workout = form.workout
        guard workout.isValid else {
            showsIssues = true
            return nil
        }
        do {
            try store.add(workout)
            isSaved = true
            return workout
        } catch {
            errorMessage = WorkoutListViewModel.text(for: error)
            return nil
        }
    }
}
