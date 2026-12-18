import Foundation
import Observation
import WorkoutCore

/// The settings screen: voice, beeps and haptics on or off, and which voice speaks. Every change is
/// written to the store at once. A workout reads the settings when its player opens, so a change applies
/// to the next workout started.
@MainActor
@Observable
final class SettingsViewModel {
    static let appliesNote = "Changes apply to the next workout you start."
    static let silentNote = "With voice and beeps off, a workout is silent. Keep the phone unlocked to follow it: nothing can cue you while the screen is locked."
    static let silentTapsNote = "Taps still mark each step while the screen is on."
    static let beepsOnlyNote = "A beep marks each step. The last three seconds are beeped too."
    static let voiceOnlyNote = "Step names are spoken. The last three seconds and the finish make no sound."
    static let bothNote = "Step names are spoken, and beeps count down the last three seconds."
    static let hapticsNote = "A tap on each of the last three seconds and at each step, while the screen is on."
    static let missingVoiceTitle = "Voice no longer on this phone"
    static let missingVoiceNote = "The voice you chose is not on this phone any more. The phone's own voice speaks until you choose another."
    static let unlistedVoiceNote = "Chosen earlier, not in the lists below"
    static let automaticTitle = "Automatic"
    static let automaticNote = "The phone's English voice"
    static let moreVoicesNote = "More voices can be downloaded in the phone's Settings app, under Accessibility."

    private(set) var settings: CueSettings
    /// The voices to choose from, by language. Read when the screen appears and when the app comes back
    /// to the front, since voices are added and removed in the phone's own Settings.
    private(set) var sections: [VoiceSection] = []
    /// True when a voice is chosen and the phone no longer has it. Decided by asking for that voice by
    /// its identifier, not by its absence from the list: a voice the list leaves out still speaks.
    private(set) var chosenVoiceMissing = false
    /// The chosen voice when the phone has it and the list leaves it out (its language is no longer one of
    /// the phone's, or it is a sound-effect voice). The screen shows it as its own selected row, so the
    /// voice that will speak is always the one marked.
    private(set) var chosenVoiceUnlisted: VoiceOption?

    @ObservationIgnored private let store: any SettingsStoring
    @ObservationIgnored private let voices: any VoiceListing
    @ObservationIgnored private let preview: any VoicePreviewing
    @ObservationIgnored private let haptics: any HapticPlaying

    init(store: any SettingsStoring, voices: any VoiceListing, preview: any VoicePreviewing, haptics: any HapticPlaying) {
        self.store = store
        self.voices = voices
        self.preview = preview
        self.haptics = haptics
        settings = store.load()
    }

    // MARK: Switches

    var voice: Bool {
        get { settings.voice }
        set {
            guard newValue != settings.voice else { return }
            settings.voice = newValue
            if !newValue {
                preview.stop()
            }
            store.save(settings)
        }
    }

    var beeps: Bool {
        get { settings.beeps }
        set {
            guard newValue != settings.beeps else { return }
            settings.beeps = newValue
            store.save(settings)
        }
    }

    /// Switching taps on gives one, so the switch is felt.
    var hapticsOn: Bool {
        get { settings.haptics }
        set {
            guard newValue != settings.haptics else { return }
            settings.haptics = newValue
            store.save(settings)
            if newValue {
                haptics.play(.stepStart)
            }
        }
    }

    /// What a workout will sound like with the two sound switches as they are.
    var soundNote: String {
        switch (settings.voice, settings.beeps) {
        case (true, true): Self.bothNote
        case (true, false): Self.voiceOnlyNote
        case (false, true): Self.beepsOnlyNote
        case (false, false): settings.haptics ? "\(Self.silentNote) \(Self.silentTapsNote)" : Self.silentNote
        }
    }

    // MARK: Voice

    /// The identifier of the chosen voice; nil is "Automatic".
    var chosenVoice: String? {
        settings.voiceIdentifier
    }

    /// Chooses a voice (nil is "Automatic") and writes it.
    func chooseVoice(_ identifier: String?) {
        guard identifier != settings.voiceIdentifier else { return }
        preview.stop()
        settings.voiceIdentifier = identifier
        store.save(settings)
        checkChosenVoice()
    }

    /// Reads the phone's voices again. The stored choice is never changed here: a voice that is missing
    /// today may be downloaded again tomorrow.
    func refreshVoices() {
        sections = voices.sections()
        checkChosenVoice()
    }

    /// Speaks the sample with the chosen voice. Does nothing while the voice is switched off.
    func playSample() {
        guard settings.voice else { return }
        preview.play(voiceIdentifier: settings.voiceIdentifier)
    }

    /// The screen closed or the app is no longer in front: a sample stops.
    func stopSample() {
        preview.stop()
    }

    private func checkChosenVoice() {
        guard let identifier = settings.voiceIdentifier else {
            chosenVoiceMissing = false
            chosenVoiceUnlisted = nil
            return
        }
        let onPhone = voices.option(for: identifier)
        let listed = sections.contains { section in section.voices.contains { $0.id == identifier } }
        chosenVoiceMissing = onPhone == nil
        chosenVoiceUnlisted = listed ? nil : onPhone
    }
}
