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

    private(set) var state: EngineState
    private(set) var soundStatus = SoundStatus()
    /// True once the voice is rendered, or the wait for it ran out.
    private(set) var isReady = false
    /// True when a call, Siri or the system paused the workout.
    private(set) var interrupted = false
    let title: String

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

    init(
        workout: Workout,
        clock: any WorkoutClock = AnchoredClock(),
        audio: any CuePlaying,
        haptics: any HapticPlaying,
        screen: any ScreenAwakeControlling,
        settings: CueSettings = CueSettings()
    ) {
        let engine = WorkoutEngine(workout: workout, clock: clock)
        self.engine = engine
        self.state = engine.state
        self.title = engine.snapshot.plan.name
        self.clock = clock
        self.audio = audio
        self.haptics = haptics
        self.screen = screen
        self.settings = settings
        audio.onSignal = { [weak self] signal in
            self?.audioSignal(signal)
        }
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
        // Started before the voice was ready: what is scheduled has beeps for names. Schedule again.
        if engine.state.status == .running {
            reschedule()
        }
        publish()
    }

    func start() {
        guard engine.state.status == .idle else { return }
        interrupted = false
        let events = engine.start()
        if engine.state.status == .running {
            audio.begin()
            screen.setAwake(sceneActive)
        }
        afterJump(events)
    }

    func pause() {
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
        audio.begin()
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
        let now = clock.now
        let current = engine.state(at: now)
        guard current.status == .running else {
            if current.status == .finished {
                audio.end()
            }
            return
        }
        let cues = CuePlan.cues(for: engine.upcomingEvents(limit: Self.eventLimit), settings: settings)
        let first = immediate.flatMap { CuePlan.cues(for: [$0], settings: settings).first }
        audio.schedule(cues, immediate: first, now: now,
                       deadline: now.addingTimeInterval(current.workoutRemaining + Self.releaseGrace))
    }

    private func audioSignal(_ signal: CueAudioSignal) {
        switch signal {
        case .interrupted:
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
        if soundStatus != audio.status {
            soundStatus = audio.status
        }
    }
}
