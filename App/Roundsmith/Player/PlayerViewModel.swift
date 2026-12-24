import Foundation
import Observation
import WorkoutCore

/// Runs one workout: owns the timer engine, and turns its events into sound, taps and the screen-awake switch.
///
/// Time is never counted here. `tick()` only asks the engine to catch up to the clock and reads its state
/// again, so it can be called at any rate, or not at all while the app is in the background.
///
/// Sound for the workout's timeline is scheduled ahead on the audio clock (`reschedule`), so events that
/// come back from the engine never start timeline audio; they give haptics (when fresh) and move the
/// screen. The one sound that is started here is the cue of the step a command lands on.
///
/// With voice and beeps both off in the settings a run has no cue. Then nothing here prepares, begins or
/// schedules audio: no session is activated and nothing keeps the app alive behind a locked screen. The
/// workout keeps its place by the clock and the screen says that sound is off.
@MainActor
@Observable
final class PlayerViewModel {
    /// An event older than this gives no haptic: it was missed, not happening.
    static let cueFreshness: TimeInterval = 0.5
    /// The audio layer is told to give up this long after the workout's end, if nothing ended it before.
    static let releaseGrace: TimeInterval = 8
    /// How many events are scheduled as sound at once. A longer workout is scheduled again when these ran out.
    static let eventLimit = 4_000
    /// Start is offered after this long even if the voice is still rendering.
    static let readyTimeout: Duration = .seconds(2)
    /// A cue may be sounding this long after a step began (a spoken name runs up to about 3 s). A voice
    /// that arrives late is not brought in during that time, because making the schedule again stops
    /// whatever is sounding. Capped by the step's own length.
    static let quietStartGuard: TimeInterval = 3
    /// How often a late voice waits for a quiet moment before it is brought in regardless, so a workout
    /// of very short steps still gets its voice.
    static let quietWaits = 3
    /// A wait shorter than this is not worth a sleep: the moment is quiet enough.
    static let quietSlack: TimeInterval = 0.05
    static let soundOffLine = "Sound is off in Settings"
    static let voiceUnavailableLine = "Voice unavailable: beeps mark each step"
    static let voiceMissingLine = "Your chosen voice is not on this phone. Using the phone's voice."

    private(set) var state: EngineState
    private(set) var soundStatus = SoundStatus()
    /// True once the voice is rendered, or the wait for it ran out. A run without sound has nothing to
    /// wait for and is ready from the first moment.
    private(set) var isReady: Bool
    /// True when a call, Siri or the system paused the workout.
    private(set) var interrupted = false
    let title: String
    /// The steps this player runs. They do not change while it is open.
    let plan: ExpandedWorkout

    @ObservationIgnored private var engine: WorkoutEngine
    @ObservationIgnored private let clock: any WorkoutClock
    @ObservationIgnored private let audio: any CuePlaying
    @ObservationIgnored private let haptics: any HapticPlaying
    @ObservationIgnored private let screen: any ScreenAwakeControlling
    @ObservationIgnored private let settings: CueSettings
    /// Skip or back was pressed while paused, so the step on screen has not been announced. Set there;
    /// cleared by resume (which announces it) and when the workout finishes.
    @ObservationIgnored private var cueOwed = false
    @ObservationIgnored private var sceneActive = true
    /// How a late voice waits. The app passes a real sleep; tests pass one they wake themselves.
    @ObservationIgnored private let sleep: @MainActor @Sendable (TimeInterval) async throws -> Void
    /// The wait of a voice that arrived after Start, for a quiet moment. Set by `rescheduleWhenQuiet`;
    /// cancelled by pause, an interruption, the finish, leaving and by every reschedule (which brings
    /// the voice in itself).
    @ObservationIgnored private var lateVoice: Task<Void, Never>?
    /// Raised whenever `lateVoice` is set or cancelled. A wait that wakes with an older value does nothing.
    @ObservationIgnored private var lateVoiceGeneration = 0

    /// False when voice and beeps are both off: the run has no cue and starts no audio.
    private var sound: Bool {
        settings.hasSound
    }

    /// The line about sound under the timings, when there is something to say.
    var soundLine: String? {
        guard sound else { return Self.soundOffLine }
        if let problem = soundStatus.problem { return problem }
        return soundStatus.voiceIncomplete ? Self.voiceUnavailableLine : nil
    }

    /// Said when the voice chosen in Settings is gone from the phone and another one speaks.
    var voiceLine: String? {
        sound && settings.voice && soundStatus.chosenVoiceMissing ? Self.voiceMissingLine : nil
    }

    init(
        workout: Workout,
        clock: any WorkoutClock = AnchoredClock(),
        audio: any CuePlaying,
        haptics: any HapticPlaying,
        screen: any ScreenAwakeControlling,
        settings: CueSettings = CueSettings(),
        sleep: @escaping @MainActor @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        let engine = WorkoutEngine(workout: workout, clock: clock)
        self.engine = engine
        self.state = engine.state
        self.title = engine.snapshot.plan.name
        self.plan = engine.snapshot.plan
        self.clock = clock
        self.audio = audio
        self.haptics = haptics
        self.screen = screen
        self.settings = settings
        self.sleep = sleep
        isReady = !settings.hasSound
        audio.onSignal = { [weak self] signal in
            self?.audioSignal(signal)
        }
    }

    /// How much of the current step is left at this moment, from 1 to 0. Read from the engine and the
    /// clock, not from `state`, so a view that draws more often than `tick()` runs still moves evenly. It is
    /// 0 when the step in `state` is over and the next tick has not shown the new one yet: the new step's
    /// full level must not appear in the old step's colour.
    func stepFraction() -> Double {
        let now = engine.state(at: clock.now)
        guard let step = now.currentStep, step.seconds > 0, step.index == state.currentStep?.index else { return 0 }
        return min(max(now.stepRemaining / Double(step.seconds), 0), 1)
    }

    // MARK: Commands

    /// Renders the voice. Start is offered when this returns, or after `readyTimeout`, whichever is first.
    func prepare() async {
        guard !isReady else { return }
        let phrases = CuePlan.phrases(for: engine.snapshot.plan, settings: settings)
        let timeout = Task { [weak self] in
            do {
                try await Task.sleep(for: PlayerViewModel.readyTimeout)
            } catch {
                return
            }
            self?.isReady = true
        }
        await audio.prepare(phrases: phrases, settings: settings)
        timeout.cancel()
        isReady = true
        // Started before the voice was ready: what is scheduled has beeps for names. Schedule again,
        // at a moment when no cue is sounding.
        if engine.state.status == .running {
            rescheduleWhenQuiet(waitsLeft: Self.quietWaits)
        }
        publish()
    }

    func start() {
        guard engine.state.status == .idle else { return }
        interrupted = false
        let events = engine.start()
        if engine.state.status == .running {
            if sound {
                audio.begin()
            }
            screen.setAwake(sceneActive)
        }
        afterJump(events)
    }

    func pause() {
        cancelLateVoice()
        let events = engine.pause()
        handle(events)
        if engine.state.status == .paused {
            audio.end()
            screen.setAwake(false)
        }
        publish()
    }

    func resume() {
        guard engine.state.status == .paused else { return }
        interrupted = false
        engine.resume()
        if sound {
            audio.begin()
        }
        var owed: EngineEvent?
        if cueOwed, let step = engine.state.currentStep {
            owed = EngineEvent(at: clock.now, kind: .stepStarted(step))
        }
        cueOwed = false
        reschedule(immediate: owed)
        screen.setAwake(sceneActive)
        publish()
    }

    func skip() {
        afterJump(engine.skip())
    }

    func back() {
        afterJump(engine.back())
    }

    /// The user ends the workout or leaves the player: everything stops now, with no finish sound.
    func leave() {
        cancelLateVoice()
        engine.finish()
        cueOwed = false
        audio.end()
        screen.setAwake(false)
        publish()
    }

    /// Catches up to the clock and re-reads the state. Carries no time; call it as often as the screen needs.
    func tick() {
        handle(engine.advance())
        publish()
    }

    /// The scene became active or stopped being active. Coming back, one tick catches up however long it was.
    func sceneChanged(active: Bool) {
        sceneActive = active
        if active {
            tick()
            if engine.state.status == .finished, !audio.isPlayingOut {
                audio.end()
            }
        }
        screen.setAwake(active && engine.state.status == .running)
    }

    // MARK: Events

    /// After start, skip or back. The command's own event is the last one it returned: the step it landed
    /// on (announced now), or the finish. Anything before it came due on the timeline.
    private func afterJump(_ events: [EngineEvent]) {
        var landed: EngineEvent?
        if let last = events.last, case .stepStarted = last.kind {
            landed = last
        }
        handle(landed == nil ? events : Array(events.dropLast()))
        let status = engine.state.status
        if let landed {
            if settings.haptics, sceneActive {
                haptics.play(.stepStart)
            }
            if status == .running {
                reschedule(immediate: landed)
            } else if status == .paused {
                cueOwed = true
            }
        }
        if status == .finished {
            // Skipped past the last step, or nothing to run: what was scheduled must not play on.
            audio.end()
        }
        publish()
    }

    /// Events that came due on the timeline. Their sound was scheduled ahead, so none is started here.
    private func handle(_ events: [EngineEvent]) {
        let now = clock.now
        for event in events {
            let fresh = sceneActive && now.timeIntervalSince(event.at) <= Self.cueFreshness
            switch event.kind {
            case .stepStarted:
                if fresh, settings.haptics { haptics.play(.stepStart) }
            case .countdown:
                if fresh, settings.haptics { haptics.play(.tick) }
            case .workoutFinished:
                cueOwed = false
                cancelLateVoice()
                screen.setAwake(false)
                if fresh, settings.haptics { haptics.play(.finish) }
                // The finish sound may still be playing; `.drained` or the deadline ends audio after it.
                if !audio.isPlayingOut {
                    audio.end()
                }
            }
        }
    }

    /// Schedules the sound of everything still to come. Finished means there is nothing to come: end audio.
    private func reschedule(immediate: EngineEvent? = nil) {
        // Whatever is scheduled now is scheduled with the voice the layer holds: a late voice waiting
        // for its moment has nothing left to do.
        cancelLateVoice()
        let now = clock.now
        let current = engine.state(at: now)
        guard current.status == .running else {
            if current.status == .finished {
                audio.end()
            }
            return
        }
        // No cue exists with voice and beeps off: nothing is scheduled.
        guard sound else { return }
        let cues = CuePlan.cues(for: engine.upcomingEvents(limit: Self.eventLimit), settings: settings)
        let first = immediate.flatMap { CuePlan.cues(for: [$0], settings: settings).first }
        audio.schedule(cues, immediate: first, now: now,
                       deadline: now.addingTimeInterval(current.workoutRemaining + Self.releaseGrace))
    }

    /// Brings in a voice that finished rendering after Start. Making the schedule again stops whatever
    /// is sounding, so this waits until no cue is: `CuePlan.waitForQuiet` says how long. After the wait
    /// it asks again (the clock, the step and the phase may all have moved), at most `waitsLeft` times.
    /// The wait only picks the moment: the cues' times come from the engine and the clock as always.
    private func rescheduleWhenQuiet(waitsLeft: Int) {
        cancelLateVoice()
        let current = engine.state(at: clock.now)
        guard current.status == .running else { return }
        var wait: TimeInterval = 0
        if let step = current.currentStep {
            let length = TimeInterval(step.seconds)
            wait = CuePlan.waitForQuiet(elapsed: length - current.stepRemaining, remaining: current.stepRemaining,
                                        startGuard: min(Self.quietStartGuard, length))
        }
        guard wait > Self.quietSlack, waitsLeft > 0 else {
            reschedule()
            return
        }
        let mine = lateVoiceGeneration
        let sleep = self.sleep
        lateVoice = Task { [weak self] in
            do {
                try await sleep(wait)
            } catch {
                return
            }
            // Pause, an interruption, the finish, leaving or another reschedule came first.
            guard let self, self.lateVoiceGeneration == mine else { return }
            // No display tick runs in the background, so catch up here.
            self.tick()
            guard self.lateVoiceGeneration == mine, self.engine.state.status == .running else { return }
            self.rescheduleWhenQuiet(waitsLeft: waitsLeft - 1)
        }
    }

    private func cancelLateVoice() {
        lateVoice?.cancel()
        lateVoice = nil
        lateVoiceGeneration += 1
    }

    private func audioSignal(_ signal: CueAudioSignal) {
        switch signal {
        case .interrupted:
            cancelLateVoice()
            handle(engine.pause())
            if engine.state.status == .paused {
                interrupted = true
            }
            audio.end()
            screen.setAwake(false)
            publish()
        case .routeChanged:
            tick()
            reschedule()
        case .drained, .deadline:
            // No display tick runs in the background, so catch up here. Finished: release the session.
            // Still running (a very long workout, or the deadline came early): schedule what is left.
            tick()
            reschedule()
        case .statusChanged:
            publish()
        }
    }

    private func publish() {
        let current = engine.state
        if current != state {
            state = current
        }
        // The audio layer is shared by every player and keeps what the last run with sound left in its
        // status. A run without sound never asked it for anything, so it shows none of that.
        if sound, soundStatus != audio.status {
            soundStatus = audio.status
        }
    }
}
