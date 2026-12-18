#if DEBUG
import Foundation
import WorkoutCore

/// Audio that does nothing, for UI tests: the CI Mac has no audio device. Compiled only into Debug builds
/// and chosen only by the launch argument `-RoundsmithSilentAudio`; a Release build has no such switch.
@MainActor
final class SilentCueAudio: CuePlaying {
    static let launchArgument = "-RoundsmithSilentAudio"

    var onSignal: ((CueAudioSignal) -> Void)?
    let status = SoundStatus(problem: "Sound off: silent test audio")
    let isPlayingOut = false

    func prepare(phrases: [String], settings: CueSettings) async {}
    func begin() {}
    func schedule(_ cues: [Cue], immediate: Cue?, now: Date, deadline: Date?) {}
    func end() {}
}

/// A sample that says nothing, for UI tests, chosen by the same launch argument.
@MainActor
final class SilentVoicePreview: VoicePreviewing {
    func play(voiceIdentifier: String?) {}
    func stop() {}
}
#endif
