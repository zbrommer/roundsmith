import Observation
import SwiftUI

@main
struct RoundsmithApp: App {
    @State private var root = AppRoot()

    var body: some Scene {
        WindowGroup {
            switch root.state {
            case .ready(let list):
                WorkoutListView(model: list, services: root.services)
            case .failed(let title, let detail):
                StoreErrorView(title: title, detail: detail) {
                    root.retry()
                }
            }
        }
    }
}

/// What the app holds for its whole life: the audio, haptics and screen services, and the saved workouts
/// (or why they could not be opened). The store is opened and seeded here, before any view exists.
@MainActor
@Observable
final class AppRoot {
    enum Launch {
        case ready(WorkoutListViewModel)
        case failed(title: String, detail: String)
    }

    @ObservationIgnored let services = AppServices()
    private(set) var state: Launch

    @ObservationIgnored private let open: () -> StoreOpening

    init(open: @escaping () -> StoreOpening = { StoreFactory.openForLaunch() }) {
        self.open = open
        state = Self.launch(open())
    }

    /// Opens the store again after a failure. Opening changes nothing on disk, so trying again is safe.
    /// Once the store is open this does nothing.
    func retry() {
        guard case .failed = state else { return }
        state = Self.launch(open())
    }

    private static func launch(_ opening: StoreOpening) -> Launch {
        switch opening {
        case .ready(let store):
            .ready(WorkoutListViewModel(store: store))
        case .failed(let title, let detail):
            .failed(title: title, detail: detail)
        }
    }
}
