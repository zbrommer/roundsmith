import AVFoundation
import OSLog
import WorkoutCore

nonisolated enum CueAudioError: Error {
    case noOutput
}

/// The audio session, and the one `AVAudioEngine` that plays cues. The only file that names `AVAudioSession`.
///
/// Rules it keeps (`docs/architecture.md`, Audio):
/// - The session is `.playback` and always mixes with other audio. Other audio is turned down only while a
///   group of cues plays (`.duckOthers` added, then removed) and is never stopped.
/// - The session is active, and the engine runs, only between `begin()` and `end()`: while a workout is
///   running. The running engine is what keeps the app alive with the screen locked, so nothing may leave it
///   running after the workout: `end()` always stops it, and every schedule arms a deadline.
/// - A failure is a visible state (`status.problem`) and a log line. The workout goes on without sound.
@MainActor
final class CueAudioEngine: CuePlaying {
    var onSignal: ((CueAudioSignal) -> Void)?
    private(set) var status = SoundStatus()

    var isPlayingOut: Bool {
        active && (graph?.pendingCues ?? 0) > 0
    }

    private let session = AVAudioSession.sharedInstance()
    private let speech = SpeechRenderer()
    private var engine: AVAudioEngine?
    private var graph: CueGraph?
    private var speechSamples: [String: [Float]] = [:]
    /// The voice that spoke `speechSamples`: the identifier of the voice actually used, not the one asked
    /// for. Nil while no samples are held. Set when a pass's result is stored; cleared with the samples.
    private var speechVoiceKey: String?
    /// True between a successful activation and the release (or an interruption).
    private var active = false
    /// True while the session's options include `.duckOthers`.
    private var ducked = false
    private var deadline: Task<Void, Never>?
    /// Raised by every `prepare`. A rendering pass that is no longer the newest stops and its result is dropped.
    private var prepareGeneration = 0
    /// The newest rendering pass. The next one waits for it: the one synthesizer renders one pass at a time.
    private var rendering: Task<SpeechRendering, Never>?
    private var observers: [any NSObjectProtocol] = []
    private let log = Logger(subsystem: "com.roundsmith.app", category: "audio")

    init() {
        observe()
    }

    // MARK: CuePlaying

    func prepare(phrases: [String], settings: CueSettings) async {
        prepareGeneration += 1
        let mine = prepareGeneration
        guard settings.voice, !phrases.isEmpty else {
            dropSpeech()
            status.voice = nil
            status.voiceIncomplete = false
            status.chosenVoiceMissing = false
            return
        }
        let resolved = VoiceResolver.resolve(settings.voiceIdentifier)
        let key = resolved.identifier ?? Self.systemVoiceKey
        // Samples of another voice must not be spoken while this pass renders (a Start before it ends
        // would say "Easy" in the old voice). Samples of the same voice stay until they are replaced.
        if speechVoiceKey != key {
            dropSpeech()
        }
        if status.chosenVoiceMissing != resolved.chosenIsMissing {
            status.chosenVoiceMissing = resolved.chosenIsMissing
            if resolved.chosenIsMissing {
                log.notice("the chosen voice is not on this phone; the phone's own voice speaks")
            }
            onSignal?(.statusChanged)
        }
        // A player that was closed while its voice rendered leaves a pass behind. It stops at its next
        // phrase (it is no longer wanted); this pass starts only after it, and a pass that was replaced
        // while it ran changes nothing.
        let previous = rendering
        let pass = Task {
            _ = await previous?.value
            return await self.speech.render(phrases, voice: resolved,
                                            sampleRate: CueGraph.sampleRate,
                                            isWanted: { self.prepareGeneration == mine })
        }
        rendering = pass
        let result = await pass.value
        guard mine == prepareGeneration else { return }
        speechSamples = result.samples
        speechVoiceKey = result.samples.isEmpty ? nil : key
        graph?.setSpeech(result.samples)
        status.voice = result.summary
        status.voiceIncomplete = result.samples.count < result.requested
        onSignal?(.statusChanged)
    }

    /// The key for samples spoken by the system's default voice, when the phone named no voice.
    private static let systemVoiceKey = "system-default"

    private func dropSpeech() {
        speechSamples = [:]
        speechVoiceKey = nil
        graph?.setSpeech([:])
    }

    func begin() {
        guard !active else { return }
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            active = true
            ducked = false
            try startEngine()
            setProblem(nil)
        } catch {
            fail("Sound off: the audio could not start", error)
        }
    }

    func schedule(_ cues: [Cue], immediate: Cue?, now: Date, deadline date: Date?) {
        deadline?.cancel()
        deadline = nil
        guard active, let engine, let graph else { return }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                fail("Sound off: the audio engine stopped", error)
                return
            }
        }
        let startsDucked = graph.schedule(cues, immediate: immediate, now: now, latency: session.outputLatency)
        setDucked(startsDucked)
        armDeadline(date, now: now, generation: graph.generation)
    }

    func end() {
        deadline?.cancel()
        deadline = nil
        // Order matters: silence first, then give other audio its volume back, then release the session.
        graph?.clear()
        engine?.stop()
        guard active else { return }
        setDucked(false)
        active = false
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            // Nothing of ours is playing any more, so the session is as good as released. Not a sound
            // problem for the user; it is logged so a pattern would show.
            let busy = (error as NSError).code == AVAudioSession.ErrorCode.isBusy.rawValue
            log.notice("session not deactivated (busy: \(busy, privacy: .public)): \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Engine

    private func startEngine() throws {
        if engine == nil {
            let fresh = AVAudioEngine()
            let output = fresh.outputNode.outputFormat(forBus: 0)
            guard output.sampleRate > 0, output.channelCount > 0 else { throw CueAudioError.noOutput }
            let graph = try CueGraph(engine: fresh)
            graph.setSpeech(speechSamples)
            graph.onMarker = { [weak self] marker in
                self?.setDucked(marker == .duck)
            }
            graph.onDrained = { [weak self] in
                self?.onSignal?(.drained)
            }
            engine = fresh
            self.graph = graph
        }
        guard let engine, !engine.isRunning else { return }
        engine.prepare()
        try engine.start()
    }

    /// Turns other apps' audio down or back up by changing the options of the active session.
    private func setDucked(_ on: Bool) {
        guard active, ducked != on else { return }
        do {
            if on {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
            } else {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            ducked = on
        } catch {
            log.error("ducking not changed to \(on, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Sends `.deadline` at `date` unless a newer schedule or `end()` came first. It is the backstop that
    /// releases the session when the cue callbacks never arrive.
    private func armDeadline(_ date: Date?, now: Date, generation: Int) {
        guard let date else { return }
        let wait = max(date.timeIntervalSince(now), 0)
        deadline = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(wait))
            } catch {
                return
            }
            guard let self, self.active, self.graph?.generation == generation else { return }
            self.onSignal?(.deadline)
        }
    }

    private func setProblem(_ problem: String?) {
        guard status.problem != problem else { return }
        status.problem = problem
        onSignal?(.statusChanged)
    }

    private func fail(_ message: String, _ error: any Error) {
        log.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
        end()
        setProblem(message)
    }

    // MARK: Notifications

    /// Observers run on the main queue. Each closure is `@Sendable` and not main-actor isolated: it reads what
    /// it needs from the notification, then enters the main actor, which is safe because it is on the main queue.
    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { @Sendable [weak self] note in
            // 1 is "began". Read as a number: the enum for it is deprecated from iOS 27.
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == 1
            MainActor.assumeIsolated {
                if began { self?.silencedBySystem(rebuild: false) }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                self?.silencedBySystem(rebuild: true)
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { @Sendable [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            // Our own duck toggle posts `categoryChange`; only a device coming or going matters here.
            let deviceChanged = reason == .newDeviceAvailable || reason == .oldDeviceUnavailable
            MainActor.assumeIsolated {
                if deviceChanged { self?.restartIfStopped() }
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                self?.restartIfStopped()
            }
        })
    }

    /// A call, Siri or an alarm took the audio (or the media services restarted). The system has already
    /// deactivated the session, so this only stops our side and tells the view model, which pauses the workout.
    private func silencedBySystem(rebuild: Bool) {
        deadline?.cancel()
        deadline = nil
        graph?.clear()
        engine?.stop()
        if rebuild {
            engine = nil
            graph = nil
        }
        guard active else { return }
        active = false
        ducked = false
        onSignal?(.interrupted)
    }

    /// After a route change the engine has usually stopped itself and dropped its schedule. Start it again
    /// and ask for a new schedule. Nothing to do when no workout is running or the engine kept running.
    private func restartIfStopped() {
        guard active, let engine, !engine.isRunning else { return }
        do {
            try engine.start()
            onSignal?(.routeChanged)
        } catch {
            fail("Sound off: the audio engine did not restart", error)
        }
    }
}
