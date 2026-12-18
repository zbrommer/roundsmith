import Foundation
import WorkoutCore

/// Where the settings are kept. The settings screen writes here on every change, and each player reads
/// here once, when it opens. The app uses `SettingsStore` (kept between launches).
@MainActor
protocol SettingsStoring: AnyObject {
    func load() -> CueSettings
    func save(_ settings: CueSettings)
}

#if DEBUG
/// Settings kept in memory only, for unit tests and for UI tests (a Debug build started with
/// `-RoundsmithMemoryStore` or `-RoundsmithEmptyStore`), so no test sees what another left in the
/// Simulator's preferences. A Release build has no such type and always uses `SettingsStore`.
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
#endif
