import Foundation

/// Where the engine is, as stored. Each case carries exactly the value that case needs.
public enum EnginePhase: Codable, Sendable, Equatable {
    /// Built but not started.
    case idle
    /// Running. `endDate` is when the whole workout ends; every time left is computed from it.
    case running(endDate: Date)
    /// Paused with `remaining` seconds of the whole workout left.
    case paused(remaining: TimeInterval)
    /// Ended, by running out or by `finish()`. Final.
    case finished
}

/// Everything the engine knows, as one Codable value. Save it to restore a workout after a relaunch.
///
/// It holds the expanded workout itself, so a restore does not depend on the saved workout still existing.
/// The app writes and reads it; it is not an import format and has no version. A snapshot that no longer
/// decodes is discarded by the app.
public struct EngineSnapshot: Codable, Sendable, Equatable {
    public internal(set) var plan: ExpandedWorkout
    public internal(set) var phase: EnginePhase
    /// Events up to and including this time have been handed out. It moves when events are handed out
    /// and on start, resume, skip, back and finish.
    public internal(set) var eventCursor: Date?
}

public enum EngineStatus: String, Codable, Sendable, Equatable {
    case idle
    case running
    case paused
    case finished
}

/// What a player shows at one moment.
public struct EngineState: Sendable, Equatable {
    public let status: EngineStatus
    /// Nil when finished or when the workout has no steps.
    public let currentStep: TimedStep?
    public let nextStep: TimedStep?
    /// Seconds left in the current step.
    public let stepRemaining: TimeInterval
    /// Seconds left in the whole workout.
    public let workoutRemaining: TimeInterval
    /// 0 at the start to 1 at the end of the whole workout.
    public let progress: Double

    /// Round X of Y, when the current step is in a repeat block.
    public var round: Int? { currentStep?.round }
    public var roundCount: Int? { currentStep?.roundCount }

    /// Whole seconds to show for the step: rounded up, so a 30-second step starts at 30 and shows 1 during
    /// its last second, in step with the countdown ticks.
    public var stepSecondsLeft: Int { Int(stepRemaining.rounded(.up)) }
    public var workoutSecondsLeft: Int { Int(workoutRemaining.rounded(.up)) }
}

/// Something that happened, or will happen, at a known time.
public struct EngineEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// A step began.
        case stepStarted(TimedStep)
        /// `secondsLeft` (3, 2 or 1) seconds remain in step `stepIndex`.
        case countdown(secondsLeft: Int, stepIndex: Int)
        /// The workout ended.
        case workoutFinished
    }

    public let at: Date
    public let kind: Kind

    public init(at: Date, kind: Kind) {
        self.at = at
        self.kind = kind
    }
}
