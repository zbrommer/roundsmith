import AVFoundation

/// One voice the settings screen offers, as plain values: no view or view model names a speech type.
nonisolated struct VoiceOption: Sendable, Equatable, Identifiable {
    /// The voice's identifier, as the system names it. This is what is stored.
    let id: String
    let name: String
    /// "English (United Kingdom)", with "Enhanced" or "Premium" added for a better-quality voice.
    let detail: String
}

/// The voices of one language, under that language's name.
nonisolated struct VoiceSection: Sendable, Equatable, Identifiable {
    /// The language code, "en".
    let id: String
    /// "English"
    let title: String
    let voices: [VoiceOption]
}

/// A voice as the phone lists it, before the catalogue sorts and filters.
nonisolated struct VoiceInfo: Sendable, Equatable {
    nonisolated enum Quality: Int, Sendable {
        case standard = 0
        case enhanced = 1
        case premium = 2
    }

    let id: String
    let name: String
    /// "en-GB"
    let language: String
    let quality: Quality
    /// A sound-effect voice (Bells, Boing): left out of the list.
    var isNovelty = false
    /// A voice made from the user's own speech. The app never asks for these: left out of the list.
    var isPersonal = false
}

/// What the settings screen asks about voices.
@MainActor
protocol VoiceListing: AnyObject {
    /// The voices to choose from, by language, English first.
    func sections() -> [VoiceSection]
    /// The voice with this identifier when it is on the phone, whether the list shows it or not; nil when
    /// the phone does not have it.
    func option(for identifier: String) -> VoiceOption?
}

/// The voice a run or a sample speaks with.
nonisolated struct ResolvedVoice: Sendable, Equatable {
    /// The identifier of the voice that will speak; nil when the phone gave none (the system's own
    /// default then speaks).
    let identifier: String?
    /// True when a voice was chosen and is not on this phone any more, so another one speaks.
    let chosenIsMissing: Bool
}

/// The one place that decides which voice speaks. The workout's renderer and the settings sample both ask
/// here, so a sample always sounds like the workout will.
@MainActor
enum VoiceResolver {
    /// The chosen voice when it is on the phone. Otherwise "Automatic": the phone's preferred English voice.
    static func resolve(_ chosen: String?) -> ResolvedVoice {
        if let chosen, AVSpeechSynthesisVoice(identifier: chosen) != nil {
            return ResolvedVoice(identifier: chosen, chosenIsMissing: false)
        }
        let code = englishLanguageCode(current: AVSpeechSynthesisVoice.currentLanguageCode(),
                                       preferred: Locale.preferredLanguages)
        let automatic = AVSpeechSynthesisVoice(language: code) ?? AVSpeechSynthesisVoice(language: "en-US")
        return ResolvedVoice(identifier: automatic?.identifier, chosenIsMissing: chosen != nil)
    }

    /// The voice for an utterance; nil lets the system use its default.
    static func voice(for resolved: ResolvedVoice) -> AVSpeechSynthesisVoice? {
        resolved.identifier.flatMap { AVSpeechSynthesisVoice(identifier: $0) }
    }

    /// The language code to speak in: the phone's current language when it is English, else the first
    /// English entry in the preferred languages, else American English.
    nonisolated static func englishLanguageCode(current: String, preferred: [String]) -> String {
        ([current] + preferred).first { $0.lowercased().hasPrefix("en") } ?? "en-US"
    }
}

/// The voices on the phone, for the settings screen.
@MainActor
final class VoiceCatalog: VoiceListing {
    func sections() -> [VoiceSection] {
        let voices = AVSpeechSynthesisVoice.speechVoices().map { voice in
            VoiceInfo(id: voice.identifier, name: voice.name, language: voice.language,
                      quality: Self.quality(of: voice),
                      isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
                      isPersonal: voice.voiceTraits.contains(.isPersonalVoice))
        }
        let locale = Locale.current
        return Self.sections(
            from: voices,
            preferredLanguages: Locale.preferredLanguages,
            languageName: { locale.localizedString(forLanguageCode: $0) ?? $0 },
            regionName: { locale.localizedString(forIdentifier: $0) ?? $0 }
        )
    }

    func option(for identifier: String) -> VoiceOption? {
        guard let voice = AVSpeechSynthesisVoice(identifier: identifier) else { return nil }
        let region = Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language
        return VoiceOption(id: identifier, name: voice.name, detail: Self.detail(region: region, quality: Self.quality(of: voice)))
    }

    private static func quality(of voice: AVSpeechSynthesisVoice) -> VoiceInfo.Quality {
        switch voice.quality {
        case .premium: .premium
        case .enhanced: .enhanced
        default: .standard
        }
    }

    /// "en" for "en-GB" and for "en_GB".
    nonisolated static func languageCode(of language: String) -> String {
        let code = language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? language
        return code.lowercased()
    }

    /// The list the screen shows: English voices (the app's own words are English) and the voices of the
    /// phone's languages (exercise names are the user's words), without sound-effect and personal voices.
    /// One section per language, English first, then in the order of the phone's languages. In a section:
    /// by region, then the better quality first, then by name.
    nonisolated static func sections(
        from voices: [VoiceInfo],
        preferredLanguages: [String],
        languageName: (String) -> String,
        regionName: (String) -> String
    ) -> [VoiceSection] {
        var order = ["en"]
        for language in preferredLanguages {
            let code = languageCode(of: language)
            if !code.isEmpty, !order.contains(code) {
                order.append(code)
            }
        }
        var sections: [VoiceSection] = []
        for code in order {
            let offered = voices
                .filter { !$0.isNovelty && !$0.isPersonal && languageCode(of: $0.language) == code }
                .sorted { first, second in
                    if first.language != second.language { return first.language < second.language }
                    if first.quality != second.quality { return first.quality.rawValue > second.quality.rawValue }
                    if first.name != second.name { return first.name < second.name }
                    return first.id < second.id
                }
            guard !offered.isEmpty else { continue }
            let options = offered.map { voice in
                VoiceOption(id: voice.id, name: voice.name, detail: detail(region: regionName(voice.language), quality: voice.quality))
            }
            sections.append(VoiceSection(id: code, title: languageName(code), voices: options))
        }
        return sections
    }

    /// "English (United Kingdom)", with " · Enhanced" or " · Premium" for a better-quality voice.
    nonisolated static func detail(region: String, quality: VoiceInfo.Quality) -> String {
        switch quality {
        case .premium: "\(region) · Premium"
        case .enhanced: "\(region) · Enhanced"
        case .standard: region
        }
    }
}
