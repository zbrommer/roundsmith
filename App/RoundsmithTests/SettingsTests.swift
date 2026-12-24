import Foundation
import SwiftUI
import Testing
import UIKit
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
    @Test func inkReadsOnEveryStepColourAndOnItsPaleOne() {
        for kind in StepKind.allCases {
            // 4.5 to 1 is what text needs. The text crosses both colours as the level sinks.
            let full = StepPalette.rgb(for: kind).contrast(with: StepPalette.ink)
            let pale = StepPalette.pale(for: kind).contrast(with: StepPalette.ink)
            #expect(full >= 4.5, "ink on \(kind) is \(full) to 1")
            #expect(pale >= 4.5, "ink on pale \(kind) is \(pale) to 1")
        }
    }

    @Test func thePausedScreenReads() {
        for ground in [StepPalette.ink, StepPalette.pausedLevel] {
            #expect(StepPalette.white.contrast(with: ground) >= 4.5)
            for kind in StepKind.allCases {
                // The countdown and the Resume button in the step's colour: large, so 3 to 1 is enough.
                #expect(StepPalette.rgb(for: kind).contrast(with: ground) >= 3)
            }
        }
    }

    @Test func theRunningStepStandsOutInTheStrip() {
        func contrast(of ink: StepPalette.RGB, on ground: StepPalette.RGB) -> Double {
            let share = WorkoutStrip.Progress.toCome
            let next = StepPalette.RGB(red: ink.red * share + ground.red * (1 - share),
                                       green: ink.green * share + ground.green * (1 - share),
                                       blue: ink.blue * share + ground.blue * (1 - share))
            return ink.contrast(with: next)
        }
        for kind in StepKind.allCases {
            for ground in [StepPalette.rgb(for: kind), StepPalette.pale(for: kind)] {
                #expect(contrast(of: StepPalette.ink, on: ground) >= 3, "the strip on \(kind)")
            }
        }
        for ground in [StepPalette.ink, StepPalette.pausedLevel] {
            #expect(contrast(of: StepPalette.white, on: ground) >= 3, "the strip on the paused screen")
        }
        // What is done is fainter than what is to come.
        #expect(WorkoutStrip.Progress.done < WorkoutStrip.Progress.toCome / 2)
    }

    @Test func theContrastOfKnownColoursIsRight() {
        #expect(abs(StepPalette.RGB(0x000000).contrast(with: StepPalette.white) - 21) < 0.001)
        #expect(abs(StepPalette.white.contrast(with: StepPalette.white) - 1) < 0.001)
        // Mid grey #777777 is about 4.48 to 1 against white, whichever of the two is asked.
        #expect(abs(StepPalette.RGB(0x777777).contrast(with: StepPalette.white) - 4.48) < 0.01)
        #expect(abs(StepPalette.white.contrast(with: StepPalette.RGB(0x777777)) - 4.48) < 0.01)
        #expect(StepPalette.RGB(0xFF0033) == StepPalette.RGB(red: 1, green: 0, blue: 0.2))
    }
}

@MainActor
struct ThemeContrastTests {
    @Test func everyTextReadsInLightAndInDark() {
        // Text on its ground, 4.5 to 1 each.
        let pairs: [(String, Theme.Pair, Theme.Pair)] = [
            ("text", Theme.text, Theme.ground), ("text on a field", Theme.text, Theme.surface),
            ("quiet", Theme.quiet, Theme.ground), ("quiet on a field", Theme.quiet, Theme.surface),
            ("problem", Theme.problem, Theme.ground),
            ("main button", Theme.buttonText, Theme.button),
            ("rounds tile", Theme.Pair(light: StepPalette.white, dark: StepPalette.white), Theme.slate),
        ]
        for (name, text, ground) in pairs {
            #expect(text.light.contrast(with: ground.light) >= 4.5, "\(name), light")
            #expect(text.dark.contrast(with: ground.dark) >= 4.5, "\(name), dark")
        }
        // A switch that is on, against the screen: 3 to 1 for a shape.
        #expect(Theme.switchOn.light.contrast(with: Theme.ground.light) >= 3)
        #expect(Theme.switchOn.dark.contrast(with: Theme.ground.dark) >= 3)
    }

    /// The ring of an open tile against the tile it is drawn on, 3 to 1 for a shape.
    @Test func theOpenTileIsMarkedInLightAndInDark() {
        func shown(_ colour: Color, _ style: UIUserInterfaceStyle) -> StepPalette.RGB {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            UIColor(colour).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&red, green: &green, blue: &blue, alpha: nil)
            return StepPalette.RGB(red: Double(red), green: Double(green), blue: Double(blue))
        }
        let tiles = RoundTiles(work: .constant(30), rest: .constant(30), rounds: .constant(3), exerciseCount: 1,
                               id: "test", open: .constant(nil)).tiles
        #expect(tiles.count == 3)
        for tile in tiles {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let contrast = shown(tile.mark, style).contrast(with: shown(tile.ground, style))
                #expect(contrast >= 3, "\(tile.title) is marked at \(contrast) to 1")
            }
        }
    }

    @Test func aColourFollowsThePhone() {
        let colour = UIColor(Theme.ground.color)
        var white: CGFloat = 0
        colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getWhite(&white, alpha: nil)
        #expect(white > 0.99)
        colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getWhite(&white, alpha: nil)
        #expect(white < 0.2)
    }
}

@MainActor
struct BigNumberTests {
    @Test func aCountdownKeepsEveryDigitInItsPlace() {
        let font = FigureFont.font(size: 100)
        let cells = FigureFont.cells(of: "00", in: font)
        for seconds in 10...59 {
            #expect(FigureFont.cells(of: "\(seconds)", in: font) == cells, "\(seconds) is set differently")
        }
        // No digit is wider than its cell, and the colon keeps a width of its own.
        for digit in 0...9 {
            #expect(FigureFont.width(of: "\(digit)", in: font) <= cells[0])
        }
        #expect(FigureFont.cells(of: "1:30", in: font)[1] < cells[0])
    }

    /// The figures are drawn, not worked out again: the ink of a digit has to end up in the middle of the
    /// line box moved by `nudge`.
    @Test func theFiguresSitInTheMiddle() throws {
        let font = FigureFont.font(size: 200)
        let box = CGSize(width: 200, height: font.lineHeight.rounded(.up))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: box, format: format).image { _ in
            NSAttributedString(string: "1", attributes: [.font: font, .foregroundColor: UIColor.black]).draw(at: .zero)
        }
        // Drawn again into a canvas of known layout, one byte of ink for each pixel, the top row first.
        let pixels = try #require(picture.cgImage)
        let width = pixels.width
        let canvas = try #require(CGContext(data: nil, width: width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: pixels.height))
        let bytes = try #require(canvas.data).assumingMemoryBound(to: UInt8.self)
        let inked = (0..<pixels.height).filter { row in
            (0..<width).contains { bytes[(row * width + $0) * 4 + 3] > 127 }
        }
        let top = try #require(inked.first)
        let bottom = try #require(inked.last)
        #expect(bottom - top > 100, "the digit is \(bottom - top) high")
        let middleOfDigit = CGFloat(top + bottom + 1) / 2
        #expect(abs(middleOfDigit + FigureFont.nudge(for: font) - font.lineHeight / 2) < 4)
    }

    @Test func theFiguresAreTheNarrowCut() {
        let wide = UIFont.systemFont(ofSize: 100, weight: .black)
        #expect(FigureFont.width(of: "00", in: FigureFont.font(size: 100)) < FigureFont.width(of: "00", in: wide))
    }

    @Test func theSizeFillsTheRoomAndStaysInIt() {
        for (text, steady, room) in [("00", true, CGSize(width: 354, height: 420)), ("1:30", true, CGSize(width: 354, height: 420)),
                                     ("00", true, CGSize(width: 380, height: 150)), ("100:00", false, CGSize(width: 330, height: 400))] {
            let font = FigureFont.font(size: FigureFont.size(fitting: text, steady: steady, in: room))
            let width = steady ? FigureFont.cells(of: text, in: font).reduce(0, +) : FigureFont.width(of: text, in: font)
            let used = max(width / room.width, font.capHeight / room.height)
            #expect(used <= 1 && used > 0.9, "\(text) in \(room) uses \(used) of it")
        }
        #expect(FigureFont.size(fitting: "00", in: .zero) == 1)
    }
}
