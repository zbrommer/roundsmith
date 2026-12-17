import Foundation

/// Which cues the player gives. The settings screen (a later card) edits and stores this; until then the
/// player uses `CueSettings()`, everything on.
public struct CueSettings: Codable, Sendable, Equatable {
    /// Speak step names and the finish line.
    public var voice: Bool
    /// Beep the last three seconds of a step, and play the finish sound.
    public var beeps: Bool
    /// Tap on the last three seconds and at each step change.
    public var haptics: Bool
    /// The voice to speak with, as the system names it. Nil means the phone's preferred English voice.
    public var voiceIdentifier: String?

    public init(voice: Bool = true, beeps: Bool = true, haptics: Bool = true, voiceIdentifier: String? = nil) {
        self.voice = voice
        self.beeps = beeps
        self.haptics = haptics
        self.voiceIdentifier = voiceIdentifier
    }

    /// True when a run can make a sound at all. With voice and beeps both off no cue exists, so the
    /// player starts no audio and nothing keeps the app alive behind a locked screen.
    public var hasSound: Bool {
        voice || beeps
    }
}

/// What a cue sounds like. The audio layer turns each into samples.
public enum CueSound: Sendable, Hashable {
    /// Spoken words.
    case speech(String)
    /// The beep for one of the last three seconds of a step.
    case countdownBeep(secondsLeft: Int)
    /// The two-tone beep that marks a step change when there is no voice.
    case stepBeep
    /// The rising tones at the end of the workout.
    case finishTones
}

/// One sound at one time.
public struct Cue: Sendable, Equatable {
    public let at: Date
    public let sound: CueSound
    /// The longest this cue may sound, in seconds; nil for no limit. A spoken step name is limited to the
    /// length of its step, so a long name on a very short step cannot run into the next cue.
    public let maxDuration: TimeInterval?

    public init(at: Date, sound: CueSound, maxDuration: TimeInterval? = nil) {
        self.at = at
        self.sound = sound
        self.maxDuration = maxDuration
    }
}

/// A sound's place on a timeline, in seconds from any fixed zero.
public struct CueSpan: Sendable, Equatable {
    public let start: TimeInterval
    public let duration: TimeInterval

    public init(start: TimeInterval, duration: TimeInterval) {
        self.start = start
        self.duration = duration
    }
}

/// A stretch of time during which other apps' audio is turned down, in the same seconds as the spans.
public struct DuckWindow: Sendable, Equatable {
    public let start: TimeInterval
    public let end: TimeInterval

    public init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }
}

/// Turns engine events into cues. Pure: the audio layer schedules what this returns.
public enum CuePlan {
    /// The finish line is spoken this long after the finish tones start, so the two do not overlap.
    public static let finishSpeechDelay: TimeInterval = 0.8

    /// The cues for `events`, in the events' order. An event can give no cue (a switch is off), one, or
    /// two (the finish: tones, then the spoken line).
    public static func cues(for events: [EngineEvent], settings: CueSettings) -> [Cue] {
        var cues: [Cue] = []
        for event in events {
            switch event.kind {
            case .stepStarted(let step):
                if settings.voice {
                    cues.append(Cue(at: event.at, sound: .speech(CueText.spoken(for: step)),
                                    maxDuration: TimeInterval(step.seconds)))
                } else if settings.beeps {
                    cues.append(Cue(at: event.at, sound: .stepBeep))
                }
            case .countdown(let secondsLeft, _):
                if settings.beeps {
                    cues.append(Cue(at: event.at, sound: .countdownBeep(secondsLeft: secondsLeft)))
                }
            case .workoutFinished:
                if settings.beeps {
                    cues.append(Cue(at: event.at, sound: .finishTones))
                }
                if settings.voice {
                    let delay = settings.beeps ? finishSpeechDelay : 0
                    cues.append(Cue(at: event.at.addingTimeInterval(delay), sound: .speech(CueText.workoutFinished)))
                }
            }
        }
        return cues
    }

    /// Every distinct phrase a run of `plan` can speak, in first-use order, for rendering ahead of time.
    /// Empty when the voice is off.
    public static func phrases(for plan: ExpandedWorkout, settings: CueSettings) -> [String] {
        guard settings.voice else { return [] }
        var seen = Set<String>()
        var phrases: [String] = []
        for text in plan.steps.map({ CueText.spoken(for: $0) }) + [CueText.workoutFinished] where seen.insert(text).inserted {
            phrases.append(text)
        }
        return phrases
    }

    /// How long to wait, from a moment inside a step, until no cue is sounding: 0 when none is now.
    ///
    /// The player asks this when the voice finished rendering after Start: making the schedule again stops
    /// whatever is sounding, so it waits for a quiet moment first. A cue may be sounding for `startGuard`
    /// seconds after the step began (its name, or the beep that stands in for it) and during the last
    /// `endGuard` seconds (the three countdown beeps, then the next step's cue).
    ///
    /// A step shorter than the two guards together has no quiet moment. Then, and whenever the quiet part
    /// of this step is already over, the answer is the time to the step's end plus `startGuard`: the first
    /// moment that can be quiet in the next step. The next step's length is not known here, so the caller
    /// asks again after waiting, and gives up asking after a few rounds.
    ///
    /// - Parameters:
    ///   - elapsed: seconds since the current step began.
    ///   - remaining: seconds until the current step ends.
    public static func waitForQuiet(
        elapsed: TimeInterval,
        remaining: TimeInterval,
        startGuard: TimeInterval = 3.0,
        endGuard: TimeInterval = 3.1
    ) -> TimeInterval {
        let sinceStart = max(elapsed, 0)
        let left = max(remaining, 0)
        let untilQuiet = max(startGuard - sinceStart, 0)
        if left - untilQuiet > endGuard {
            return untilQuiet
        }
        return left + startGuard
    }

    /// The windows during which other audio is turned down: from `lead` seconds before a sound to `tail`
    /// seconds after it, with windows closer together than `joinGap` merged into one. The three countdown
    /// beeps and the step name that follows become one window. Windows come back in time order and are
    /// more than `joinGap` apart.
    public static func duckWindows(
        for spans: [CueSpan],
        lead: TimeInterval = 0.35,
        tail: TimeInterval = 0.25,
        joinGap: TimeInterval = 1.5
    ) -> [DuckWindow] {
        var windows: [DuckWindow] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            let start = span.start - lead
            let end = span.start + max(span.duration, 0) + tail
            if let last = windows.last, start <= last.end + joinGap {
                windows[windows.count - 1] = DuckWindow(start: last.start, end: max(last.end, end))
            } else {
                windows.append(DuckWindow(start: start, end: end))
            }
        }
        return windows
    }
}
