import Foundation
import Testing
import WorkoutCore
@testable import Roundsmith

/// `SettingsStore` against a throwaway preferences domain, removed when each test ends: nothing is read
/// from or written to the test app's own preferences.
@MainActor
struct SettingsStoreTests {
    /// Runs `body` with an empty domain of its own and removes the domain afterwards, pass or fail.
    private func withThrowawayDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "SettingsStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func aFreshInstallHasVoiceBeepsAndHapticsOnAndTheAutomaticVoice() throws {
        try withThrowawayDefaults { defaults in
            let loaded = SettingsStore(defaults: defaults).load()
            #expect(loaded == CueSettings(voice: true, beeps: true, haptics: true, voiceIdentifier: nil))
        }
    }

    @Test func whatIsSavedIsThereAfterARelaunch() throws {
        try withThrowawayDefaults { defaults in
            let chosen = CueSettings(voice: false, beeps: true, haptics: false, voiceIdentifier: "voice.a")
            SettingsStore(defaults: defaults).save(chosen)
            // A new store over the same domain is what the next launch makes.
            let loaded = SettingsStore(defaults: defaults).load()
            #expect(loaded == chosen)
        }
    }

    @Test func everythingOffIsKeptAsOffNotAsAbsent() throws {
        try withThrowawayDefaults { defaults in
            SettingsStore(defaults: defaults).save(CueSettings(voice: false, beeps: false, haptics: false))
            let voice = defaults.object(forKey: "settings.voice") as? Bool
            let beeps = defaults.object(forKey: "settings.beeps") as? Bool
            let haptics = defaults.object(forKey: "settings.haptics") as? Bool
            #expect(voice == false)
            #expect(beeps == false)
            #expect(haptics == false)
            let loaded = SettingsStore(defaults: defaults).load()
            #expect(loaded == CueSettings(voice: false, beeps: false, haptics: false))
        }
    }

    @Test func goingBackToTheAutomaticVoiceRemovesTheStoredOne() throws {
        try withThrowawayDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            store.save(CueSettings(voiceIdentifier: "voice.a"))
            let stored = defaults.object(forKey: "settings.voiceIdentifier") as? String
            #expect(stored == "voice.a")
            store.save(CueSettings(voiceIdentifier: nil))
            let removed = defaults.object(forKey: "settings.voiceIdentifier") == nil
            #expect(removed)
            let loaded = store.load()
            #expect(loaded.voiceIdentifier == nil)
        }
    }

    /// The key names are what phones already hold: renaming one loses the user's choice.
    @Test func theKeysAreTheOnesPhonesHold() {
        #expect(SettingsStore.Key.voice == "settings.voice")
        #expect(SettingsStore.Key.beeps == "settings.beeps")
        #expect(SettingsStore.Key.haptics == "settings.haptics")
        #expect(SettingsStore.Key.voiceIdentifier == "settings.voiceIdentifier")
    }

    @Test func aValueOfTheWrongTypeReadsAsTheDefaultAndSpoilsNothingElse() throws {
        try withThrowawayDefaults { defaults in
            defaults.set("yes", forKey: "settings.voice")
            defaults.set(false, forKey: "settings.beeps")
            defaults.set(Date(timeIntervalSince1970: 0), forKey: "settings.haptics")
            defaults.set(42, forKey: "settings.voiceIdentifier")
            let loaded = SettingsStore(defaults: defaults).load()
            #expect(loaded == CueSettings(voice: true, beeps: false, haptics: true, voiceIdentifier: nil))
        }
    }

    @Test func anEmptyVoiceIdentifierIsTheAutomaticVoice() throws {
        try withThrowawayDefaults { defaults in
            defaults.set("", forKey: "settings.voiceIdentifier")
            let loaded = SettingsStore(defaults: defaults).load()
            #expect(loaded.voiceIdentifier == nil)
        }
    }

    @Test func loadReadsThePreferencesEachTime() throws {
        try withThrowawayDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            let before = store.load()
            #expect(before.voice)
            defaults.set(false, forKey: "settings.voice")
            let after = store.load()
            #expect(!after.voice)
        }
    }

    // MARK: Which store the app uses

    @Test func aUITestLaunchKeepsSettingsInMemory() {
        let memory = AppServices.makeSettings(arguments: ["app", "-RoundsmithMemoryStore"])
        let empty = AppServices.makeSettings(arguments: ["app", "-RoundsmithEmptyStore"])
        #expect(memory is MemorySettingsStore)
        #expect(empty is MemorySettingsStore)
    }

    @Test func anOrdinaryLaunchKeepsSettingsInThePreferences() {
        let store = AppServices.makeSettings(arguments: ["app"])
        #expect(store is SettingsStore)
    }
}
