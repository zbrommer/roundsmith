import Foundation
import OSLog
import WorkoutCore

/// The settings as the app keeps them between launches: four keys in the app's own preferences
/// (`UserDefaults.standard`), which only this app can read. The privacy manifest declares this use with
/// reason CA92.1, and tools/check.py allows `UserDefaults` in this file (and its test) only.
///
/// Each setting is its own key, not one encoded value: there is nothing to fail to decode, and one odd
/// value cannot take the others with it. An absent key is the default (voice, beeps and haptics on, the
/// Automatic voice), so a fresh install is never silent. A key holding the wrong type reads as the default
/// and writes one log line. Nothing is cached: `load()` reads the keys each time.
@MainActor
final class SettingsStore: SettingsStoring {
    /// The key names. They must never change: a build that reads other keys loses what the user chose.
    enum Key {
        static let voice = "settings.voice"
        static let beeps = "settings.beeps"
        static let haptics = "settings.haptics"
        static let voiceIdentifier = "settings.voiceIdentifier"
    }

    private let defaults: UserDefaults
    private let log = Logger(subsystem: "com.roundsmith.app", category: "settings")

    /// The app passes nothing and gets the app's own preferences. The tests pass a throwaway domain.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> CueSettings {
        CueSettings(
            voice: flag(Key.voice),
            beeps: flag(Key.beeps),
            haptics: flag(Key.haptics),
            voiceIdentifier: voiceIdentifier()
        )
    }

    func save(_ settings: CueSettings) {
        defaults.set(settings.voice, forKey: Key.voice)
        defaults.set(settings.beeps, forKey: Key.beeps)
        defaults.set(settings.haptics, forKey: Key.haptics)
        if let identifier = settings.voiceIdentifier {
            defaults.set(identifier, forKey: Key.voiceIdentifier)
        } else {
            defaults.removeObject(forKey: Key.voiceIdentifier)
        }
    }

    /// On when the key is absent. Read as an object, not with `bool(forKey:)`, which reads an absent key
    /// as off and would make a fresh install silent.
    private func flag(_ key: String) -> Bool {
        guard let value = defaults.object(forKey: key) else { return true }
        if let on = value as? Bool {
            return on
        }
        log.error("Setting \(key, privacy: .public) holds a value that is not a switch; using on")
        return true
    }

    /// Nil (Automatic) when the key is absent or holds no text.
    private func voiceIdentifier() -> String? {
        guard let value = defaults.object(forKey: Key.voiceIdentifier) else { return nil }
        if let identifier = value as? String, !identifier.isEmpty {
            return identifier
        }
        log.error("Setting \(Key.voiceIdentifier, privacy: .public) holds no voice; using Automatic")
        return nil
    }
}
