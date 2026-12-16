import AVFoundation
import OSLog
import WorkoutCore

/// Makes a completion handler for `AVAudioPlayerNode.scheduleBuffer`.
///
/// The player node calls its handlers on an audio thread. The app target is main-actor isolated by default,
/// and a closure written in main-actor code and called on another thread traps at run time. So the handler
/// is made here, in a `nonisolated` function, as a `@Sendable` closure that touches nothing and only hops to
/// the main actor to run `body`.
nonisolated func audioThreadHop(
    _ body: @escaping @MainActor @Sendable () -> Void
) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
    { _ in
        Task { @MainActor in body() }
    }
}

nonisolated enum CueGraphError: Error {
    case noFormat
}

/// The player nodes, the buffers and the scheduler. It is given an `AVAudioEngine` and never names the audio
/// session, so a test runs the real graph in offline manual rendering mode.
///
/// `AVAudioPlayerNode` reports misuse by raising an Objective-C exception, which Swift cannot catch. Three
/// rules keep that from happening: `play()` is called only when `engine.isRunning`; every buffer is made by
/// `makeBuffer` in the nodes' one format and checked before it is scheduled; and a cue that is due now is
/// scheduled with no time at all, never with a past or negative sample time.
@MainActor
final class CueGraph {
    nonisolated enum Marker: Sendable, Equatable {
        case duck
        case unduck
    }

    static let sampleRate: Double = 44_100
    /// A cue due sooner than this is played at once.
    static let immediateWindow: TimeInterval = 0.05
    /// A cue due longer ago than this is not played at all.
    static let staleAfter: TimeInterval = 0.5
    /// Length of the silent buffers whose completion turns ducking on and off.
    static let markerSeconds: TimeInterval = 0.02
    /// A spoken cue ends this long before its limit, so the next cue on the same node starts on time.
    static let cutMargin: TimeInterval = 0.05

    /// Called at the start and end of each duck window.
    var onMarker: ((Marker) -> Void)?
    /// Called when the last scheduled cue has played.
    var onDrained: (() -> Void)?

    /// Raised by every `schedule` and `clear`. A callback that carries an older value is dropped:
    /// `stop()` fires the callbacks of every buffer still waiting, and they must not count.
    private(set) var generation = 0
    /// Cues of the current schedule that have not finished playing.
    private(set) var pendingCues = 0

    private let engine: AVAudioEngine
    private let format: AVAudioFormat
    private let callbackType: AVAudioPlayerNodeCompletionCallbackType
    private let tones = AVAudioPlayerNode()
    private let voice = AVAudioPlayerNode()
    private let markers = AVAudioPlayerNode()
    private var speech: [String: [Float]] = [:]
    private var buffers: [BufferKey: AVAudioPCMBuffer] = [:]
    private var markerBuffer: AVAudioPCMBuffer?
    private let log = Logger(subsystem: "com.roundsmith.app", category: "audio")

    private nonisolated struct BufferKey: Hashable {
        let sound: CueSound
        let limit: TimeInterval?
    }

    /// - Parameter callbackType: `.dataPlayedBack` on a device; a test that renders offline passes
    ///   `.dataRendered`, because nothing is played back there.
    init(engine: AVAudioEngine, callbackType: AVAudioPlayerNodeCompletionCallbackType = .dataPlayedBack) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1) else {
            throw CueGraphError.noFormat
        }
        self.engine = engine
        self.format = format
        self.callbackType = callbackType
        for node in [tones, voice, markers] {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        markerBuffer = makeBuffer(ToneSynth.silence(seconds: Self.markerSeconds, sampleRate: Self.sampleRate))
    }

    /// The rendered phrases, as mono samples at `sampleRate`. A phrase that is missing sounds as the step beep.
    func setSpeech(_ samples: [String: [Float]]) {
        speech = samples
        buffers = buffers.filter { key, _ in
            if case .speech = key.sound { return false }
            return true
        }
    }

    /// Drops everything scheduled and schedules `immediate` (now) and `cues` (each at its time).
    ///
    /// - Parameters:
    ///   - now: the time on the cues' clock at this moment.
    ///   - latency: the output latency; cues are placed this much early so they are heard on time.
    /// - Returns: whether other audio should be ducked from this moment (a cue plays right away).
    @discardableResult
    func schedule(_ cues: [Cue], immediate: Cue?, now: Date, latency: TimeInterval) -> Bool {
        generation += 1
        let current = generation
        pendingCues = 0
        stopNodes()
        guard engine.isRunning else {
            log.error("schedule: the engine is not running; nothing scheduled")
            return false
        }
        for node in [tones, voice, markers] {
            node.play()
        }
        let zero = playerZero()
        var spans: [CueSpan] = []

        if let immediate, let buffer = buffer(for: immediate) {
            place(buffer, on: node(for: immediate.sound), at: nil, generation: current)
            spans.append(CueSpan(start: 0, duration: seconds(of: buffer)))
        }
        for cue in cues {
            let due = cue.at.timeIntervalSince(now)
            guard due > -Self.staleAfter, let buffer = buffer(for: cue) else { continue }
            let offset = due - latency
            place(buffer, on: node(for: cue.sound), at: time(zero: zero, offset: offset), generation: current)
            spans.append(CueSpan(start: max(offset, 0), duration: seconds(of: buffer)))
        }

        var startsDucked = false
        for window in CuePlan.duckWindows(for: spans) {
            if window.start - Self.markerSeconds <= Self.immediateWindow {
                startsDucked = true
            } else {
                placeMarker(.duck, zero: zero, offset: window.start - Self.markerSeconds, generation: current)
            }
            placeMarker(.unduck, zero: zero, offset: window.end, generation: current)
        }
        return startsDucked
    }

    /// Drops everything scheduled. Callbacks of the dropped buffers are ignored.
    func clear() {
        generation += 1
        pendingCues = 0
        stopNodes()
    }

    // MARK: Internals

    private func stopNodes() {
        for node in [tones, voice, markers] {
            node.stop()
        }
    }

    private func node(for sound: CueSound) -> AVAudioPlayerNode {
        if case .speech = sound { return voice }
        return tones
    }

    /// Where the players' own timeline is right now, in samples. `stop()` then `play()` restarts that
    /// timeline at 0, so this is 0 or, when the node can already say, a few samples past it.
    private func playerZero() -> AVAudioFramePosition {
        guard let render = tones.lastRenderTime, render.isSampleTimeValid,
              let player = tones.playerTime(forNodeTime: render), player.isSampleTimeValid else { return 0 }
        let limit = AVAudioFramePosition(Self.sampleRate * 0.1)
        return (0...limit).contains(player.sampleTime) ? player.sampleTime : 0
    }

    /// The player time `offset` seconds from now, or nil (play at once) when that is now or already past.
    private func time(zero: AVAudioFramePosition, offset: TimeInterval) -> AVAudioTime? {
        guard offset > Self.immediateWindow else { return nil }
        let frames = AVAudioFramePosition((offset * Self.sampleRate).rounded())
        return AVAudioTime(sampleTime: zero + frames, atRate: Self.sampleRate)
    }

    private func place(_ buffer: AVAudioPCMBuffer, on node: AVAudioPlayerNode, at when: AVAudioTime?, generation current: Int) {
        guard isSchedulable(buffer) else { return }
        pendingCues += 1
        node.scheduleBuffer(buffer, at: when, options: [], completionCallbackType: callbackType,
                            completionHandler: audioThreadHop { [weak self] in
                                self?.cueDone(generation: current)
                            })
    }

    private func placeMarker(_ marker: Marker, zero: AVAudioFramePosition, offset: TimeInterval, generation current: Int) {
        guard let markerBuffer, isSchedulable(markerBuffer) else { return }
        markers.scheduleBuffer(markerBuffer, at: time(zero: zero, offset: offset), options: [],
                               completionCallbackType: callbackType,
                               completionHandler: audioThreadHop { [weak self] in
                                   self?.markerDone(marker, generation: current)
                               })
    }

    private func cueDone(generation finished: Int) {
        guard finished == generation else { return }
        pendingCues -= 1
        if pendingCues == 0 {
            onDrained?()
        }
    }

    private func markerDone(_ marker: Marker, generation finished: Int) {
        guard finished == generation else { return }
        onMarker?(marker)
    }

    private func isSchedulable(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard buffer.format == format, buffer.frameLength > 0 else {
            log.error("a buffer in the wrong format or with no frames was not scheduled")
            return false
        }
        return true
    }

    private func seconds(of buffer: AVAudioPCMBuffer) -> TimeInterval {
        TimeInterval(buffer.frameLength) / Self.sampleRate
    }

    /// The buffer for a cue, shared between every cue with the same sound and limit.
    private func buffer(for cue: Cue) -> AVAudioPCMBuffer? {
        let key = BufferKey(sound: cue.sound, limit: cue.maxDuration)
        if let cached = buffers[key] { return cached }
        var samples: [Float]
        switch cue.sound {
        case .speech(let text):
            samples = speech[text] ?? ToneSynth.samples(for: .stepBeep, sampleRate: Self.sampleRate) ?? []
        case .countdownBeep, .stepBeep, .finishTones:
            samples = ToneSynth.samples(for: cue.sound, sampleRate: Self.sampleRate) ?? []
        }
        if let limit = cue.maxDuration {
            samples = ToneSynth.cut(samples, toSeconds: max(limit - Self.cutMargin, Self.cutMargin), sampleRate: Self.sampleRate)
        }
        guard let buffer = makeBuffer(samples) else { return nil }
        buffers[key] = buffer
        return buffer
    }

    /// The one place a buffer is made: mono Float32 at `sampleRate`, the format every node is connected with.
    private func makeBuffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channels[0].update(from: base, count: samples.count)
            }
        }
        return buffer
    }
}
