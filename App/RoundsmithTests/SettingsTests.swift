import Foundation
import Testing
import WorkoutCore
@testable import Roundsmith

@MainActor
final class FakeVoices: VoiceListing {
    var listed: [VoiceSection] = []
    var onPhone: Set<String> = []
    var reads = 0

    func sections() -> [VoiceSection] {
        reads += 1
        return listed
    }

    func option(for identifier: String) -> VoiceOption? {
        onPhone.contains(identifier) ? VoiceOption(id: identifier, name: "Voice \(identifier)", detail: "English") : nil
    }
}

@MainActor
final class FakePreview: VoicePreviewing {
    enum Call: Equatable {
        case play(String?)
        case stop
    }

    var calls: [Call] = []

    func play(voiceIdentifier: String?) { calls.append(.play(voiceIdentifier)) }
    func stop() { calls.append(.stop) }
}

@MainActor
struct SettingsViewModelTests {
    let store = MemorySettingsStore()
    let voices = FakeVoices()
    let preview = FakePreview()
    let haptics = FakeHaptics()

    private func makeModel() -> SettingsViewModel {
        SettingsViewModel(store: store, voices: voices, preview: preview, haptics: haptics)
    }

    @Test func aNewInstallHasEverythingOnAndTheAutomaticVoice() {
        let model = makeModel()
        #expect(model.settings == CueSettings(voice: true, beeps: true, haptics: true, voiceIdentifier: nil))
        #expect(model.chosenVoice == nil)
        #expect(!model.chosenVoiceMissing)
    }

    @Test func theScreenOpensWithWhatWasStored() {
        let stored = CueSettings(voice: false, beeps: true, haptics: false, voiceIdentifier: "voice.a")
        store.save(stored)
        #expect(makeModel().settings == stored)
    }

    @Test func everySwitchIsWrittenAtOnce() {
        let model = makeModel()
        model.voice = false
        #expect(store.load() == CueSettings(voice: false))
        model.beeps = false
        #expect(store.load() == CueSettings(voice: false, beeps: false))
        model.hapticsOn = false
        #expect(store.load() == CueSettings(voice: false, beeps: false, haptics: false))
        model.voice = true
        model.beeps = true
        model.hapticsOn = true
        #expect(store.load() == CueSettings())
        // What the next player is given is what the screen shows.
        #expect(store.load() == model.settings)
    }

    @Test func switchingTapsOnGivesOneTapAndSwitchingThemOffGivesNone() {
        let model = makeModel()
        model.hapticsOn = false
        #expect(haptics.played.isEmpty)
        model.hapticsOn = true
        #expect(haptics.played == [.stepStart])
        // Setting the value it already has does nothing.
        model.hapticsOn = true
        #expect(haptics.played == [.stepStart])
    }

    @Test func theSoundNoteFollowsTheTwoSoundSwitches() {
        let model = makeModel()
        #expect(model.soundNote == SettingsViewModel.bothNote)
        model.beeps = false
        #expect(model.soundNote == SettingsViewModel.voiceOnlyNote)
        model.voice = false
        #expect(model.soundNote == "\(SettingsViewModel.silentNote) \(SettingsViewModel.silentTapsNote)")
        #expect(model.soundNote.contains("nothing can cue you while the screen is locked"))
        model.hapticsOn = false
        #expect(model.soundNote == SettingsViewModel.silentNote)
        model.beeps = true
        #expect(model.soundNote == SettingsViewModel.beepsOnlyNote)
    }

    @Test func choosingAVoiceWritesItAndStopsASample() {
        voices.onPhone = ["voice.a", "voice.b"]
        let model = makeModel()
        model.chooseVoice("voice.a")
        #expect(store.load().voiceIdentifier == "voice.a")
        #expect(model.chosenVoice == "voice.a")
        #expect(preview.calls == [.stop])
        model.chooseVoice(nil)
        #expect(store.load().voiceIdentifier == nil)
        #expect(preview.calls == [.stop, .stop])
        // Choosing what is chosen already does nothing.
        model.chooseVoice(nil)
        #expect(preview.calls == [.stop, .stop])
    }

    @Test func theSampleUsesTheChosenVoiceAndIsSilentWhileTheVoiceIsOff() {
        voices.onPhone = ["voice.a"]
        let model = makeModel()
        model.playSample()
        #expect(preview.calls == [.play(nil)])
        model.chooseVoice("voice.a")
        model.playSample()
        #expect(preview.calls == [.play(nil), .stop, .play("voice.a")])

        // Switching the voice off stops a sample, and no sample starts while it is off.
        model.voice = false
        #expect(preview.calls.last == .stop)
        let before = preview.calls.count
        model.playSample()
        #expect(preview.calls.count == before)
        model.stopSample()
        #expect(preview.calls.count == before + 1)
        #expect(preview.calls.last == .stop)
    }

    @Test func aChosenVoiceThatIsGoneIsReportedAndTheChoiceIsKept() {
        store.save(CueSettings(voiceIdentifier: "voice.gone"))
        voices.listed = [VoiceSection(id: "en", title: "English", voices: [VoiceOption(id: "voice.a", name: "A", detail: "English")])]
        voices.onPhone = ["voice.a"]
        let model = makeModel()
        model.refreshVoices()
        #expect(model.sections == voices.listed)
        #expect(model.chosenVoiceMissing)
        // The stored choice is not cleared: the voice may be downloaded again.
        #expect(store.load().voiceIdentifier == "voice.gone")

        // It is back: the next read of the voices says so.
        voices.onPhone = ["voice.a", "voice.gone"]
        model.refreshVoices()
        #expect(!model.chosenVoiceMissing)

        // Gone again, and another voice is chosen: nothing is missing any more.
        voices.onPhone = ["voice.a"]
        model.refreshVoices()
        #expect(model.chosenVoiceMissing)
        model.chooseVoice("voice.a")
        #expect(!model.chosenVoiceMissing)
        #expect(store.load().voiceIdentifier == "voice.a")
    }

    @Test func aVoiceTheListLeavesOutIsNotMissingWhileThePhoneHasIt() {
        // A sound-effect voice, say: the list leaves it out, the phone still has it, the player speaks with it.
        store.save(CueSettings(voiceIdentifier: "voice.unlisted"))
        voices.listed = [VoiceSection(id: "en", title: "English", voices: [VoiceOption(id: "voice.a", name: "A", detail: "English")])]
        voices.onPhone = ["voice.a", "voice.unlisted"]
        let model = makeModel()
        model.refreshVoices()
        #expect(!model.chosenVoiceMissing)
    }

    @Test func aChosenVoiceTheListLeavesOutIsShownAsTheSelectedRow() {
        // French chosen, then French taken out of the phone's languages: the voice still speaks, so the
        // screen must still mark it.
        store.save(CueSettings(voiceIdentifier: "voice.french"))
        voices.listed = [VoiceSection(id: "en", title: "English", voices: [VoiceOption(id: "voice.a", name: "A", detail: "English")])]
        voices.onPhone = ["voice.a", "voice.french"]
        let model = makeModel()
        model.refreshVoices()
        #expect(model.chosenVoiceUnlisted == VoiceOption(id: "voice.french", name: "Voice voice.french", detail: "English"))

        // Chosen from the list, or Automatic: the list marks it, no extra row.
        model.chooseVoice("voice.a")
        #expect(model.chosenVoiceUnlisted == nil)
        model.chooseVoice(nil)
        #expect(model.chosenVoiceUnlisted == nil)
    }

    @Test func aVoiceThatIsGoneIsMissingNotUnlisted() {
        store.save(CueSettings(voiceIdentifier: "voice.gone"))
        voices.listed = [VoiceSection(id: "en", title: "English", voices: [VoiceOption(id: "voice.a", name: "A", detail: "English")])]
        voices.onPhone = ["voice.a"]
        let model = makeModel()
        model.refreshVoices()
        #expect(model.chosenVoiceMissing)
        #expect(model.chosenVoiceUnlisted == nil)
    }

    @Test func aListedChosenVoiceHasNoExtraRow() {
        store.save(CueSettings(voiceIdentifier: "voice.a"))
        voices.listed = [VoiceSection(id: "en", title: "English", voices: [VoiceOption(id: "voice.a", name: "A", detail: "English")])]
        voices.onPhone = ["voice.a"]
        let model = makeModel()
        model.refreshVoices()
        #expect(model.chosenVoiceUnlisted == nil)
        #expect(!model.chosenVoiceMissing)
    }

    @Test func automaticIsNeverMissing() {
        let model = makeModel()
        model.refreshVoices()
        #expect(!model.chosenVoiceMissing)
        #expect(voices.reads == 1)
    }
}

struct VoiceCatalogTests {
    private func info(_ id: String, _ name: String, _ language: String, _ quality: VoiceInfo.Quality = .standard,
                      novelty: Bool = false, personal: Bool = false) -> VoiceInfo {
        VoiceInfo(id: id, name: name, language: language, quality: quality, isNovelty: novelty, isPersonal: personal)
    }

    private func sections(_ voices: [VoiceInfo], preferred: [String]) -> [VoiceSection] {
        VoiceCatalog.sections(from: voices, preferredLanguages: preferred,
                              languageName: { "lang:\($0)" }, regionName: { "region:\($0)" })
    }

    @Test func englishComesFirstThenThePhonesLanguagesInTheirOrder() {
        let voices = [
            info("fr1", "Amelie", "fr-CA"), info("de1", "Anna", "de-DE"), info("en1", "Samantha", "en-US"),
            info("ja1", "Kyoko", "ja-JP"),
        ]
        let result = sections(voices, preferred: ["de-DE", "fr-FR", "en-GB"])
        #expect(result.map(\.id) == ["en", "de", "fr"])
        #expect(result.map(\.title) == ["lang:en", "lang:de", "lang:fr"])
        // Japanese is not one of the phone's languages: not offered.
        #expect(!result.flatMap(\.voices).contains { $0.id == "ja1" })
    }

    @Test func englishIsOfferedEvenWhenItIsNotAPhoneLanguage() {
        let result = sections([info("en1", "Samantha", "en-US"), info("de1", "Anna", "de-DE")], preferred: ["de-DE"])
        #expect(result.map(\.id) == ["en", "de"])
    }

    @Test func soundEffectAndPersonalVoicesAreLeftOut() {
        let voices = [
            info("en1", "Samantha", "en-US"), info("en2", "Bells", "en-US", novelty: true),
            info("en3", "My voice", "en-US", personal: true),
        ]
        #expect(sections(voices, preferred: ["en-US"]).flatMap(\.voices).map(\.id) == ["en1"])
    }

    @Test func aSectionIsSortedByRegionThenQualityThenName() {
        let voices = [
            info("us-b", "Samantha", "en-US"), info("gb-a", "Daniel", "en-GB"), info("us-a", "Alex", "en-US"),
            info("us-p", "Zoe", "en-US", .premium), info("us-e", "Evan", "en-US", .enhanced),
        ]
        let english = sections(voices, preferred: [])
        #expect(english.count == 1)
        #expect(english[0].voices.map(\.id) == ["gb-a", "us-p", "us-e", "us-a", "us-b"])
        #expect(english[0].voices.map(\.detail) == [
            "region:en-GB", "region:en-US · Premium", "region:en-US · Enhanced", "region:en-US", "region:en-US",
        ])
        #expect(english[0].voices[0].name == "Daniel")
    }

    @Test func aLanguageWithNoVoiceGetsNoSection() {
        #expect(sections([info("de1", "Anna", "de-DE")], preferred: ["de-DE", "fr-FR"]).map(\.id) == ["de"])
        #expect(sections([], preferred: ["en-US"]).isEmpty)
    }

    @Test func languageCodesAreReadFromBothSpellings() {
        #expect(VoiceCatalog.languageCode(of: "en-GB") == "en")
        #expect(VoiceCatalog.languageCode(of: "en_GB") == "en")
        #expect(VoiceCatalog.languageCode(of: "EN") == "en")
    }
}

@MainActor
struct PaletteContrastTests {
    @Test func whiteReadsOnEveryStepColour() {
        for kind in StepKind.allCases.map(Optional.some) + [nil] {
            let colour = StepPalette.rgb(for: kind)
            // 4.5 to 1 is what text needs.
            #expect(colour.contrastWithWhite >= 4.5, "white on \(String(describing: kind)) is \(colour.contrastWithWhite) to 1")
            // The close button's cross sits on a darker circle, on the dimmed paused screen too. A glyph
            // needs 3 to 1; these are well above it.
            let backed = colour.under(black: StepPalette.closeButtonBacking)
            let paused = colour.under(black: StepPalette.pausedDimming).under(black: StepPalette.closeButtonBacking)
            #expect(backed.contrastWithWhite >= 4.5)
            #expect(backed.contrastWithWhite > colour.contrastWithWhite)
            #expect(paused.contrastWithWhite > backed.contrastWithWhite)
        }
    }

    @Test func theContrastOfKnownColoursIsRight() {
        #expect(abs(StepPalette.RGB(red: 0, green: 0, blue: 0).contrastWithWhite - 21) < 0.001)
        #expect(abs(StepPalette.RGB(red: 1, green: 1, blue: 1).contrastWithWhite - 1) < 0.001)
        // Mid grey #777777 is about 4.48 to 1 against white.
        let grey = StepPalette.RGB(red: 119.0 / 255, green: 119.0 / 255, blue: 119.0 / 255)
        #expect(abs(grey.contrastWithWhite - 4.48) < 0.01)
        #expect(StepPalette.RGB(red: 0.5, green: 0.4, blue: 0.2).under(black: 0.5) == StepPalette.RGB(red: 0.25, green: 0.2, blue: 0.1))
    }
}
