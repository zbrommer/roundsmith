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
                StoreErrorView(title: title, detail: detail)
            }
        }
    }
}

/// What the app holds for its whole life: the audio, haptics and screen services, and the saved workouts
/// (or why they could not be opened). The store is opened and seeded here, before any view exists.
@MainActor
final class AppRoot {
    enum Launch {
        case ready(WorkoutListViewModel)
        case failed(title: String, detail: String)
    }

    let services = AppServices()
    let state: Launch

    init(opening: StoreOpening = StoreFactory.openForLaunch()) {
        switch opening {
        case .ready(let store):
            state = .ready(WorkoutListViewModel(store: store))
        case .failed(let title, let detail):
            state = .failed(title: title, detail: detail)
        }
    }
}
