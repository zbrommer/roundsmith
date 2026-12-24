import Foundation
import Testing
import WorkoutCore
@testable import Roundsmith

// These tests run inside the app, so `Bundle.main` is the built app and its Info.plist.
@MainActor
struct AppSetupTests {
    @Test func theOnlyBackgroundModeIsAudio() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        #expect(modes == ["audio"])
    }

    @Test func theInfoPlistFileKeptTheGeneratedKeys() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Roundsmith")
        #expect(Bundle.main.bundleIdentifier == "com.roundsmith.app")
    }

    @Test func clockTextIsMinutesAndTwoDigitSeconds() {
        #expect(TimeText.clock(65) == "1:05")
        #expect(TimeText.clock(7) == "0:07")
        #expect(TimeText.clock(720) == "12:00")
        #expect(TimeText.clock(-3) == "0:00")
    }

    @Test func theCountdownIsSecondsAloneInTheLastMinute() {
        #expect(TimeText.countdown(90) == "1:30")
        #expect(TimeText.countdown(60) == "1:00")
        #expect(TimeText.countdown(59) == "59")
        #expect(TimeText.countdown(7) == "7")
        #expect(TimeText.countdown(0) == "0")
        #expect(TimeText.countdown(-3) == "0")
    }

    @Test func everyStepKindHasItsOwnWord() {
        let words = Set(StepKind.allCases.map { StepPalette.label(for: $0) })
        #expect(words == ["WARM-UP", "WORK", "REST", "COOL-DOWN"])
    }

    @Test func theVoiceLanguageIsEnglish() {
        #expect(VoiceResolver.englishLanguageCode(current: "en-GB", preferred: ["de-DE"]) == "en-GB")
        #expect(VoiceResolver.englishLanguageCode(current: "de-DE", preferred: ["fr-FR", "en-AU", "en-US"]) == "en-AU")
        #expect(VoiceResolver.englishLanguageCode(current: "de-DE", preferred: ["fr-FR"]) == "en-US")
    }

    @Test func theSpeechSummaryCountsPhrasesAndNamesTheFormat() {
        var rendering = SpeechRendering(samples: ["a": [0], "b": [0]], requested: 3, sourceFormat: "22050 Hz Int16")
        #expect(rendering.summary == "Voice: 2/3 phrases, 22050 Hz Int16")
        rendering.problem = "the voice did not answer in time"
        #expect(rendering.summary == "Voice: 2/3 phrases, 22050 Hz Int16 (the voice did not answer in time)")
    }
}
