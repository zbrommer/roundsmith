import Foundation

/// Runs an expanded workout against an injected clock.
///
/// A value type: a view model (or a Watch app, or a Live Activity) owns one, calls the commands, and reads
/// `state`. The only stored time is the workout's end date while running, or the time remaining while
/// paused. Nothing counts ticks, so `state` is right at any clock time, however long the app was suspended.
///
/// Every command first catches up to the clock, then acts, and returns the events that happened: the ones
/// that came due since the last call, then the one the command caused. A command that does not apply in
/// the current phase changes nothing. Rules: `docs/architecture.md`.
public struct WorkoutEngine: Sendable {
    /// `back()` within this many seconds of a step's start goes to the previous step; later it restarts the step.
    public static let backWindow: TimeInterval = 3

    /// A countdown tick is an event at each of the last `countdownFrom` whole seconds of a step.
    public static let countdownFrom = 3

    public private(set) var snapshot: EngineSnapshot
    public let clock: any WorkoutClock

    public init(plan: ExpandedWorkout, clock: any WorkoutClock = SystemClock()) {
        self.snapshot = EngineSnapshot(plan: plan, phase: .idle, eventCursor: nil)
        self.clock = clock
    }

    public init(workout: Workout, clock: any WorkoutClock = SystemClock()) {
        self.init(plan: workout.expanded(), clock: clock)
    }

    /// Restores an engine from a saved snapshot. Call `advance()` next to catch up to the clock.
    public init(snapshot: EngineSnapshot, clock: any WorkoutClock = SystemClock()) {
        self.snapshot = snapshot
        self.clock = clock
    }

    // MARK: State

    /// The state at the clock's current time.
    public var state: EngineState {
        state(at: clock.now)
    }

    /// The state at any time. Pure: it does not change the engine.
    public func state(at now: Date) -> EngineState {
        let steps = snapshot.plan.steps
        let status: EngineStatus
        switch snapshot.phase {
        case .idle:
            return EngineState(
                status: .idle,
                currentStep: steps.first,
                nextStep: steps.count > 1 ? steps[1] : nil,
                stepRemaining: TimeInterval(steps.first?.seconds ?? 0),
                workoutRemaining: total,
                progress: 0
            )
        case .finished:
            return finishedState
        case .running(let endDate):
            if now >= endDate { return finishedState }
            status = .running
        case .paused:
            status = .paused
        }
        let position = workoutPosition(at: now)
        guard let index = stepIndex(at: position) else { return finishedState }
        let step = steps[index]
        return EngineState(
            status: status,
            currentStep: step,
            nextStep: index + 1 < steps.count ? steps[index + 1] : nil,
            stepRemaining: TimeInterval(step.endOffset) - position,
            workoutRemaining: total - position,
            progress: position / total
        )
    }

    // MARK: Commands

    /// Starts an idle engine. A workout with no steps finishes at once.
    @discardableResult
    public mutating func start() -> [EngineEvent] {
        guard case .idle = snapshot.phase else { return [] }
        let now = clock.now
        snapshot.eventCursor = now
        guard let first = snapshot.plan.steps.first else {
            snapshot.phase = .finished
            return [EngineEvent(at: now, kind: .workoutFinished)]
        }
        snapshot.phase = .running(endDate: now.addingTimeInterval(total))
        return [EngineEvent(at: now, kind: .stepStarted(first))]
    }

    /// Pauses a running engine and stores the time remaining.
    @discardableResult
    public mutating func pause() -> [EngineEvent] {
        let now = clock.now
        let events = settle(at: now)
        guard case .running(let endDate) = snapshot.phase else { return events }
        snapshot.phase = .paused(remaining: endDate.timeIntervalSince(now))
        return events
    }

    /// Resumes a paused engine with a new end date. Returns no events.
    @discardableResult
    public mutating func resume() -> [EngineEvent] {
        guard case .paused(let remaining) = snapshot.phase else { return [] }
        let now = clock.now
        snapshot.phase = .running(endDate: now.addingTimeInterval(min(max(remaining, 0), total)))
        snapshot.eventCursor = now
        return []
    }

    /// Goes to the start of the next step, running or paused. On the last step it finishes the workout.
    @discardableResult
    public mutating func skip() -> [EngineEvent] {
        let now = clock.now
        var events = settle(at: now)
        guard let current = currentStep(at: now) else { return events }
        events += jump(to: current.step.endOffset, at: now)
        return events
    }

    /// Restarts the current step, running or paused. Pressed within `backWindow` seconds of the step's
    /// start, it goes to the start of the previous step instead (the first step always restarts).
    @discardableResult
    public mutating func back() -> [EngineEvent] {
        let now = clock.now
        var events = settle(at: now)
        guard let current = currentStep(at: now) else { return events }
        let steps = snapshot.plan.steps
        let elapsed = current.position - TimeInterval(current.step.startOffset)
        let goToPrevious = elapsed < Self.backWindow && current.step.index > 0
        let target = goToPrevious ? steps[current.step.index - 1] : current.step
        events += jump(to: target.startOffset, at: now)
        return events
    }

    /// Ends the workout now, from any phase. Final.
    @discardableResult
    public mutating func finish() -> [EngineEvent] {
        let now = clock.now
        var events = settle(at: now)
        if case .finished = snapshot.phase { return events }
        snapshot.phase = .finished
        snapshot.eventCursor = now
        events.append(EngineEvent(at: now, kind: .workoutFinished))
        return events
    }

    /// Catches up to the clock and returns every event since the last call, oldest first. After a long
    /// suspension this can span several steps or reach the finish; each event carries the time it was due.
    @discardableResult
    public mutating func advance() -> [EngineEvent] {
        settle(at: clock.now)
    }

    /// The events still to come from now to the end of the workout, oldest first, while running. Empty in
    /// every other phase. The audio layer schedules cues from this, and asks again after resume, skip or back.
    public func upcomingEvents(limit: Int? = nil) -> [EngineEvent] {
        guard case .running(let endDate) = snapshot.phase else { return [] }
        let events = timelineEvents(endDate: endDate, after: clock.now, through: endDate)
        guard let limit else { return events }
        return Array(events.prefix(max(limit, 0)))
    }

    // MARK: Internals

    private var total: TimeInterval {
        TimeInterval(snapshot.plan.totalSeconds)
    }

    private var finishedState: EngineState {
        EngineState(status: .finished, currentStep: nil, nextStep: nil, stepRemaining: 0, workoutRemaining: 0, progress: 1)
    }

    /// Seconds into the workout at `now`, from 0 to the total.
    private func workoutPosition(at now: Date) -> TimeInterval {
        let raw: TimeInterval
        switch snapshot.phase {
        case .idle:
            raw = 0
        case .running(let endDate):
            raw = total - endDate.timeIntervalSince(now)
        case .paused(let remaining):
            raw = total - remaining
        case .finished:
            raw = total
        }
        return min(max(raw, 0), total)
    }

    /// The step that contains `position`: its start is at or before it and its end is after it.
    private func stepIndex(at position: TimeInterval) -> Int? {
        snapshot.plan.steps.firstIndex { position < TimeInterval($0.endOffset) }
    }

    /// The current step and position while running or paused; nil when idle or finished.
    private func currentStep(at now: Date) -> (step: TimedStep, position: TimeInterval)? {
        switch snapshot.phase {
        case .idle, .finished:
            return nil
        case .running, .paused:
            let position = workoutPosition(at: now)
            guard let index = stepIndex(at: position) else { return nil }
            return (snapshot.plan.steps[index], position)
        }
    }

    /// While running: hands out the events due since the cursor and finishes when the end date has passed.
    /// The finish is itself an event due at the end date, so a phase change always comes with an event.
    private mutating func settle(at now: Date) -> [EngineEvent] {
        guard case .running(let endDate) = snapshot.phase else { return [] }
        let cursor = snapshot.eventCursor ?? now
        let events = timelineEvents(endDate: endDate, after: cursor, through: now)
        // The cursor moves only when events are handed out, so the snapshot is unchanged between events
        // and an owner that saves it on change does not save on every display tick.
        if snapshot.eventCursor == nil || !events.isEmpty {
            snapshot.eventCursor = max(cursor, now)
        }
        if now >= endDate {
            snapshot.phase = .finished
        }
        return events
    }

    /// Moves to `offset` seconds into the workout, keeping the phase (running or paused).
    private mutating func jump(to offset: Int, at now: Date) -> [EngineEvent] {
        let position = TimeInterval(offset)
        guard let index = stepIndex(at: position) else {
            snapshot.phase = .finished
            snapshot.eventCursor = now
            return [EngineEvent(at: now, kind: .workoutFinished)]
        }
        switch snapshot.phase {
        case .running:
            snapshot.phase = .running(endDate: now.addingTimeInterval(total - position))
        case .paused:
            snapshot.phase = .paused(remaining: total - position)
        case .idle, .finished:
            return []
        }
        snapshot.eventCursor = now
        return [EngineEvent(at: now, kind: .stepStarted(snapshot.plan.steps[index]))]
    }

    /// The events of a run that ends at `endDate`, due after `after` and at or before `through`.
    /// Each event's time is the end date minus whole seconds, so the finish is due exactly at the end date.
    private func timelineEvents(endDate: Date, after: Date, through: Date) -> [EngineEvent] {
        guard through > after else { return [] }
        let totalSeconds = snapshot.plan.totalSeconds
        var events: [EngineEvent] = []

        func add(_ offset: Int, _ kind: EngineEvent.Kind) {
            let date = endDate.addingTimeInterval(-TimeInterval(totalSeconds - offset))
            if date > after && date <= through {
                events.append(EngineEvent(at: date, kind: kind))
            }
        }

        for step in snapshot.plan.steps {
            add(step.startOffset, .stepStarted(step))
            for secondsLeft in stride(from: Self.countdownFrom, through: 1, by: -1) where step.seconds > secondsLeft {
                add(step.endOffset - secondsLeft, .countdown(secondsLeft: secondsLeft, stepIndex: step.index))
            }
        }
        add(totalSeconds, .workoutFinished)
        return events
    }
}
