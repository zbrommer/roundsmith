import Foundation
import Observation
import WorkoutCore

/// The quick generate form. `QuickForm` (WorkoutCore) turns what was entered into a workout and says what is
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
    /// True once the form's workout has gone to the builder ("Edit steps"). Nothing is saved from here
    /// after that: the builder saves it.
    private(set) var isHandedOver = false

    /// True once the form has ended, by a save or by the hand-over. Its buttons are then off.
    var hasEnded: Bool {
        isSaved || isHandedOver
    }

    @ObservationIgnored private let store: any WorkoutStoring

    init(store: any WorkoutStoring) {
        self.store = store
    }

    /// True while closing the form would lose something: it says more than a new form does and has not
    /// ended by a save or a hand-over.
    var isDirty: Bool {
        !hasEnded && form.hasEntries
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

    /// Saves the workout at the top of the list and returns it. Returns nil, and saves nothing, when the
    /// form has problems (they are then shown), when the store refuses (`errorMessage` says why), or when
    /// this form has already ended (saved, or handed to the builder).
    func save() -> Workout? {
        guard !hasEnded else { return nil }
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

    /// "Edit steps": the workout as typed, checked or not, for the builder to take over. Saves nothing.
    /// Returns nil when the form has already ended, so a workout is never both saved here and opened
    /// there as unsaved.
    func handOver() -> Workout? {
        guard !hasEnded else { return nil }
        isHandedOver = true
        return form.workout
    }
}
