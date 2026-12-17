import Foundation
import WorkoutCore

/// Where the settings are kept. The settings screen writes here on every change, and each player reads
/// here once, when it opens.
@MainActor
protocol SettingsStoring: AnyObject {
    func load() -> CueSettings
    func save(_ settings: CueSettings)
}

/// Settings kept in memory only: they last until the app is closed.
@MainActor
final class MemorySettingsStore: SettingsStoring {
    private var settings: CueSettings

    init(_ settings: CueSettings = CueSettings()) {
        self.settings = settings
    }

    func load() -> CueSettings {
        settings
    }

    func save(_ settings: CueSettings) {
        self.settings = settings
    }
}
