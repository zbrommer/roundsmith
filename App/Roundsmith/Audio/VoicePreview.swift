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

    /// The app passes nothing. A test passes a synthesizer it watches; it is told the same.
    init(synthesizer: AVSpeechSynthesizer = AVSpeechSynthesizer()) {
        self.synthesizer = synthesizer
        synthesizer.usesApplicationAudioSession = false
    }

    func play(voiceIdentifier: String?) {
        stop()
        let utterance = AVSpeechUtterance(string: Self.sample)
        utterance.voice = VoiceResolver.voice(for: VoiceResolver.resolve(voiceIdentifier))
        synthesizer.speak(utterance)
    }

    /// Stops whatever is spoken or queued. Always asked, not only while `isSpeaking`: that flag is still
    /// false just after `speak`, so a quick second Play would queue the sample twice, and a Done right after
    /// Play would leave it speaking with Settings closed. Stopping when nothing is queued does nothing.
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
