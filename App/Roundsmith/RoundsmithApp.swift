import Foundation
import Observation
import SwiftUI

@main
struct RoundsmithApp: App {
    @State private var root = AppRoot()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch root.state {
                case .ready(let list):
                    WorkoutListView(model: list, services: root.services)
                case .failed(let title, let detail):
                    StoreErrorView(title: title, detail: detail) {
                        root.retry()
                    }
                }
            }
            .tint(Theme.text.color)
        }
        // A store that did not open is tried again each time the app comes to the front: the first try
        // may have run before the phone was unlocked, when the file could not be read yet.
        .onChange(of: scenePhase) { _, phase in
            root.sceneChanged(to: phase)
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

    @ObservationIgnored private let openStore: () -> StoreOpening

    @ObservationIgnored private let arguments: [String]

    /// `arguments` matter in a Debug build only: a UI test uses them to ask for an error state or for dark
    /// (`UITestStates`). A Release build never reads them.
    init(
        open openStore: @escaping () -> StoreOpening = { StoreFactory.openForLaunch() },
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.openStore = openStore
        self.arguments = arguments
        state = Self.launch(openStore(), arguments: arguments)
    }

    /// Opens the store again after a failure. Opening changes nothing on disk, so trying again is safe.
    /// Once the store is open this does nothing.
    func retry() {
        guard case .failed = state else { return }
        state = Self.launch(openStore(), arguments: arguments)
    }

    /// The app came to the front, went to the back or became inactive. Coming to the front tries a store
    /// that did not open once more; nothing else does anything.
    func sceneChanged(to phase: ScenePhase) {
        if phase == .active {
            #if DEBUG
            UITestStates.applyLook(arguments: arguments)
            #endif
            retry()
        }
    }

    private static func launch(_ opening: StoreOpening, arguments: [String]) -> Launch {
        #if DEBUG
        if arguments.contains(UITestStates.storeErrorArgument) {
            return .failed(title: StoreFactory.openFailedTitle, detail: UITestStates.storeErrorDetail)
        }
        #endif
        switch opening {
        case .ready(let store):
            #if DEBUG
            if let staged = UITestStates.store(over: store, arguments: arguments) {
                return .ready(WorkoutListViewModel(store: staged))
            }
            #endif
            return .ready(WorkoutListViewModel(store: store))
        case .failed(let title, let detail):
            return .failed(title: title, detail: detail)
        }
    }
}
