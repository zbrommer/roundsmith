import AVFoundation

/// Plays a sample of a voice for the settings screen.
@MainActor
protocol VoicePreviewing: AnyObject {
    /// Speaks the sample with this voice (nil is "Automatic"), in place of a sample still being spoken.
    func play(voiceIdentifier: String?)
    func stop()
}

/// The sample is the one thing the app speaks live, and the only place that does.
///
/// The app's own audio session belongs to a running workout and is never touched here: the synthesizer
/// is told not to use it, so the system speaks the sample in a session of its own and does the mixing
/// with other audio itself. tools/check.py holds this file to that line.
@MainActor
final class VoicePreview: VoicePreviewing {
    /// What a work step sounds like.
    static let sample = "Go, chair squat"

    private let synthesizer: AVSpeechSynthesizer

    init() {
        synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = false
    }

    func play(voiceIdentifier: String?) {
        stop()
        let utterance = AVSpeechUtterance(string: Self.sample)
        utterance.voice = VoiceResolver.voice(for: VoiceResolver.resolve(voiceIdentifier))
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }
}
