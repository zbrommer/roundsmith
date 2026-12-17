import Foundation
import WorkoutCore

/// What the audio layer tells the player's view model.
nonisolated enum CueAudioSignal: Sendable, Equatable {
    /// A call, Siri or a media-services reset silenced the app. The session is no longer active.
    case interrupted
    /// The audio route changed and the engine was restarted; the schedule is gone and must be made again.
    case routeChanged
    /// Every scheduled cue has played.
    case drained
    /// The release deadline of the current schedule passed.
    case deadline
    /// `status` changed.
    case statusChanged
}

/// What the player shows about sound.
nonisolated struct SoundStatus: Sendable, Equatable {
    /// Why there is no sound, when there is none.
    var problem: String?
    /// How the spoken phrases rendered, e.g. "Voice: 14/14 phrases, 22050 Hz Int16".
    var voice: String?
    /// Some phrase could not be rendered; a beep stands in for it.
    var voiceIncomplete = false
    /// The voice chosen in Settings is not on this phone any more; the phone's own voice speaks instead.
    var chosenVoiceMissing = false
}

/// The audio layer as the view model sees it. The real one is `CueAudioEngine`; tests use a fake.
///
/// `begin()` and `end()` bracket the time a workout is running: between them the app holds an active audio
/// session and is kept alive in the background. Paused, finished or left, the view model has called `end()`.
@MainActor
protocol CuePlaying: AnyObject {
    var onSignal: ((CueAudioSignal) -> Void)? { get set }
    var status: SoundStatus { get }
    /// True while scheduled cues have not finished playing.
    var isPlayingOut: Bool { get }

    /// Renders the spoken phrases ahead of time. Needs no audio session.
    func prepare(phrases: [String], settings: CueSettings) async
    /// Activates the session and starts the engine. Does nothing when already begun.
    func begin()
    /// Replaces everything scheduled: `immediate` plays now, each of `cues` at its time. `deadline` is when
    /// the layer sends `.deadline` unless a newer schedule or `end()` came first.
    func schedule(_ cues: [Cue], immediate: Cue?, now: Date, deadline: Date?)
    /// Stops everything and releases the session. Safe to call at any time, any number of times.
    func end()
}
