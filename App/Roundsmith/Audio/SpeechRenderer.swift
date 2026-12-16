import AVFoundation
import OSLog
import os

/// What happens while one phrase is rendered.
nonisolated enum SpeechEvent: Sendable {
    /// Converted samples: mono, at the rate asked for.
    case samples([Float])
    /// The synthesizer handed over its zero-length last buffer.
    case ended
    /// The synthesizer's delegate said the utterance finished or was cancelled.
    case finished
    /// No ending came in time.
    case timedOut
    case failed(String)
}

/// Receives one utterance's buffers on the synthesizer's thread and converts them.
///
/// `nonisolated`, because the synthesizer calls it off the main thread. The converter is kept inside a lock:
/// buffers arrive on the synthesizer's thread, and the final flush comes from the main actor.
nonisolated final class UtteranceCapture: Sendable {
    private nonisolated struct State {
        var converter: AVAudioConverter?
        var sourceFormat: String?
        var done = false
    }

    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())
    private let sampleRate: Double
    private let continuation: AsyncStream<SpeechEvent>.Continuation

    init(sampleRate: Double, continuation: AsyncStream<SpeechEvent>.Continuation) {
        self.sampleRate = sampleRate
        self.continuation = continuation
    }

    /// The callback for `AVSpeechSynthesizer.write`. Made here so that it is not main-actor isolated.
    func callback() -> @Sendable (AVAudioBuffer) -> Void {
        { buffer in self.receive(buffer) }
    }

    /// The format the synthesizer delivered, e.g. "22050 Hz Int16".
    var sourceFormat: String? {
        state.withLockUnchecked { $0.sourceFormat }
    }

    /// Ends the utterance: returns what the converter still held. Buffers that arrive later are ignored.
    func finish() -> [Float] {
        let outcome: Outcome = state.withLockUnchecked { state in
            guard !state.done else { return .samples([]) }
            state.done = true
            guard let converter = state.converter else { return .samples([]) }
            return Self.convert(nil, with: converter)
        }
        if case .samples(let rest) = outcome { return rest }
        return []
    }

    private nonisolated enum Outcome {
        case samples([Float])
        case ignored
        case failed(String)
    }

    private func receive(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else {
            continuation.yield(.failed("the voice gave a buffer that is not PCM"))
            return
        }
        guard pcm.frameLength > 0 else {
            continuation.yield(.ended)
            return
        }
        let rate = sampleRate
        let outcome: Outcome = state.withLockUnchecked { state in
            guard !state.done else { return .ignored }
            if state.converter == nil {
                // The voice decides the format (often 22050 Hz Int16). Convert from whatever it is.
                guard let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                      let converter = AVAudioConverter(from: pcm.format, to: target) else {
                    return .failed("no converter from \(Self.describe(pcm.format))")
                }
                state.converter = converter
                state.sourceFormat = Self.describe(pcm.format)
            }
            guard let converter = state.converter else { return .ignored }
            return Self.convert(pcm, with: converter)
        }
        switch outcome {
        case .samples(let samples):
            continuation.yield(.samples(samples))
        case .failed(let why):
            continuation.yield(.failed(why))
        case .ignored:
            break
        }
    }

    /// Runs the converter over one input buffer, or with no input to flush it at the end of the stream.
    private static func convert(_ input: AVAudioPCMBuffer?, with converter: AVAudioConverter) -> Outcome {
        let ratio = converter.outputFormat.sampleRate / max(converter.inputFormat.sampleRate, 1)
        let capacity = AVAudioFrameCount(Double(input?.frameLength ?? 0) * ratio) + 4_096
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else {
            return .failed("no output buffer")
        }
        // nonisolated(unsafe): the converter calls the input block synchronously inside `convert`, on this
        // thread, while the lock is held. The buffer never leaves this call.
        nonisolated(unsafe) let source = input
        let handedOver = OSAllocatedUnfairLock(initialState: false)
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            let already = handedOver.withLock { given -> Bool in
                let was = given
                given = true
                return was
            }
            guard !already, let source else {
                inputStatus.pointee = source == nil ? .endOfStream : .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return source
        }
        if status == .error {
            return .failed(conversionError?.localizedDescription ?? "conversion failed")
        }
        guard let channels = output.floatChannelData else { return .failed("no float samples") }
        return .samples(Array(UnsafeBufferPointer(start: channels[0], count: Int(output.frameLength))))
    }

    private static func describe(_ format: AVAudioFormat) -> String {
        let kind: String
        switch format.commonFormat {
        case .pcmFormatInt16: kind = "Int16"
        case .pcmFormatInt32: kind = "Int32"
        case .pcmFormatFloat32: kind = "Float32"
        case .pcmFormatFloat64: kind = "Float64"
        default: kind = "other"
        }
        return "\(Int(format.sampleRate)) Hz \(kind)"
    }
}

/// The synthesizer's delegate. `nonisolated`, because the synthesizer may call it off the main thread; it
/// only passes "finished" on to whoever is listening, and only for the utterance being rendered: a late
/// callback for an earlier utterance must not end the next one.
nonisolated final class SpeechFinishRelay: NSObject, AVSpeechSynthesizerDelegate, Sendable {
    private nonisolated struct Listener: Sendable {
        let utterance: ObjectIdentifier
        let continuation: AsyncStream<SpeechEvent>.Continuation
    }

    private let listener = OSAllocatedUnfairLock<Listener?>(initialState: nil)

    func attach(_ continuation: AsyncStream<SpeechEvent>.Continuation, for utterance: AVSpeechUtterance) {
        let next = Listener(utterance: ObjectIdentifier(utterance), continuation: continuation)
        listener.withLock { $0 = next }
    }

    func detach() {
        listener.withLock { $0 = nil }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finished(ObjectIdentifier(utterance))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finished(ObjectIdentifier(utterance))
    }

    private func finished(_ utterance: ObjectIdentifier) {
        let current = listener.withLock { $0 }
        if let current, current.utterance == utterance {
            current.continuation.yield(.finished)
        }
    }
}

/// What a rendering pass produced.
nonisolated struct SpeechRendering: Sendable {
    var samples: [String: [Float]] = [:]
    var requested = 0
    var sourceFormat: String?
    var problem: String?

    /// "Voice: 14/14 phrases, 22050 Hz Int16", with the problem added when there was one.
    var summary: String {
        var text = "Voice: \(samples.count)/\(requested) phrases"
        if let sourceFormat { text += ", \(sourceFormat)" }
        if let problem { text += " (\(problem))" }
        return text
    }
}

/// Renders phrases to samples with `AVSpeechSynthesizer.write`, so that speech is scheduled on the audio
/// engine like a beep and nothing is spoken live. One synthesizer, kept for the app's life, one utterance
/// at a time.
@MainActor
final class SpeechRenderer {
    static let utteranceTimeout: Duration = .seconds(3)

    private let synthesizer = AVSpeechSynthesizer()
    private let relay = SpeechFinishRelay()
    private let log = Logger(subsystem: "com.roundsmith.app", category: "speech")

    init() {
        synthesizer.delegate = relay
    }

    /// The language code to speak in: the phone's current language when it is English, else the first
    /// English entry in the preferred languages, else American English.
    nonisolated static func englishLanguageCode(current: String, preferred: [String]) -> String {
        ([current] + preferred).first { $0.lowercased().hasPrefix("en") } ?? "en-US"
    }

    /// - Parameter isWanted: asked before each phrase; false stops the pass (a newer one replaced it).
    func render(
        _ phrases: [String],
        voiceIdentifier: String?,
        sampleRate: Double,
        isWanted: () -> Bool = { true }
    ) async -> SpeechRendering {
        var rendering = SpeechRendering(requested: phrases.count)
        guard !phrases.isEmpty else { return rendering }
        let voice = Self.voice(identifier: voiceIdentifier)
        for phrase in phrases {
            guard isWanted() else {
                rendering.problem = "replaced by a newer workout"
                break
            }
            let result = await renderOne(phrase, voice: voice, sampleRate: sampleRate)
            if rendering.sourceFormat == nil { rendering.sourceFormat = result.sourceFormat }
            if let problem = result.problem {
                rendering.problem = problem
                log.error("phrase not rendered: \(problem, privacy: .public)")
                if result.timedOut { break }
                continue
            }
            if result.samples.isEmpty {
                rendering.problem = "a phrase came back empty"
                continue
            }
            rendering.samples[phrase] = result.samples
        }
        log.notice("\(rendering.summary, privacy: .public)")
        return rendering
    }

    private static func voice(identifier: String?) -> AVSpeechSynthesisVoice? {
        if let identifier, let chosen = AVSpeechSynthesisVoice(identifier: identifier) { return chosen }
        let code = englishLanguageCode(current: AVSpeechSynthesisVoice.currentLanguageCode(),
                                       preferred: Locale.preferredLanguages)
        return AVSpeechSynthesisVoice(language: code) ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    private struct One {
        var samples: [Float] = []
        var sourceFormat: String?
        var problem: String?
        var timedOut = false
    }

    /// Renders one phrase. It ends on the first of: the zero-length last buffer, the delegate's "finished",
    /// or the timeout. Whichever it is, the converter is flushed once and later buffers are ignored.
    private func renderOne(_ phrase: String, voice: AVSpeechSynthesisVoice?, sampleRate: Double) async -> One {
        let (stream, continuation) = AsyncStream<SpeechEvent>.makeStream()
        let capture = UtteranceCapture(sampleRate: sampleRate, continuation: continuation)
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = voice
        relay.attach(continuation, for: utterance)
        let timeout = Task {
            do {
                try await Task.sleep(for: Self.utteranceTimeout)
            } catch {
                return
            }
            continuation.yield(.timedOut)
        }
        synthesizer.write(utterance, toBufferCallback: capture.callback())

        var one = One()
        events: for await event in stream {
            switch event {
            case .samples(let chunk):
                one.samples += chunk
            case .ended, .finished:
                break events
            case .timedOut:
                one.problem = "the voice did not answer in time"
                one.timedOut = true
                break events
            case .failed(let why):
                one.problem = why
                break events
            }
        }
        timeout.cancel()
        relay.detach()
        one.samples += capture.finish()
        one.sourceFormat = capture.sourceFormat
        continuation.finish()
        if one.problem != nil {
            synthesizer.stopSpeaking(at: .immediate)
        }
        return one
    }
}
