import AVFoundation
import Foundation
import Testing
import WorkoutCore
@testable import Roundsmith

/// The real graph and scheduler, rendered offline: no audio device, no session. Each test renders samples
/// and looks at where sound starts and where there is silence.
@MainActor
struct CueGraphTests {
    let rate = CueGraph.sampleRate
    let now = Date(timeIntervalSinceReferenceDate: 5_000)
    /// How far a cue may be from its frame: two render blocks.
    let tolerance = 2_048

    private func makeGraph(start: Bool = true) throws -> (AVAudioEngine, CueGraph) {
        let engine = AVAudioEngine()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1_024)
        let graph = try CueGraph(engine: engine, callbackType: .dataRendered)
        if start {
            try engine.start()
        }
        return (engine, graph)
    }

    private func render(_ engine: AVAudioEngine, seconds: Double) throws -> [Float] {
        let wanted = Int(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                                   frameCapacity: engine.manualRenderingMaximumFrameCount))
        var samples: [Float] = []
        samples.reserveCapacity(wanted)
        while samples.count < wanted {
            let count = min(buffer.frameCapacity, AVAudioFrameCount(wanted - samples.count))
            let status = try engine.renderOffline(count, to: buffer)
            try #require(status == .success)
            let channel = try #require(buffer.floatChannelData)
            samples.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
        }
        return samples
    }

    private func frame(_ seconds: Double) -> Int {
        Int(seconds * rate)
    }

    /// The first frame at or after `start` that is clearly not silence.
    private func onset(in samples: [Float], from start: Int = 0) -> Int? {
        samples[start...].firstIndex { abs($0) > 0.01 }
    }

    private func peak(_ samples: [Float], _ from: Double, _ to: Double) -> Float {
        samples[frame(from)..<frame(to)].map { abs($0) }.max() ?? 0
    }

    /// Lets the callbacks that hopped to the main actor run.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(300))
    }

    @Test func cuesSoundAtTheirFramesWithSilenceBetween() throws {
        let (engine, graph) = try makeGraph()
        let ducked = graph.schedule(
            [
                Cue(at: now.addingTimeInterval(1), sound: .countdownBeep(secondsLeft: 3)),
                Cue(at: now.addingTimeInterval(2), sound: .finishTones),
            ],
            immediate: Cue(at: now, sound: .stepBeep),
            now: now,
            latency: 0
        )
        let samples = try render(engine, seconds: 3.2)

        #expect(ducked)
        // The immediate cue (0.24 s) starts at once.
        let first = try #require(onset(in: samples))
        #expect(first < tolerance)
        #expect(peak(samples, 0.4, 0.9) < 0.0001)
        // The beep at 1 s (0.12 s long).
        let second = try #require(onset(in: samples, from: frame(0.5)))
        #expect(abs(second - frame(1)) <= tolerance)
        #expect(peak(samples, 1.3, 1.9) < 0.0001)
        // The finish tones at 2 s (0.7 s long).
        let third = try #require(onset(in: samples, from: frame(1.5)))
        #expect(abs(third - frame(2)) <= tolerance)
        #expect(peak(samples, 2.1, 2.6) > 0.3)
        #expect(peak(samples, 2.9, 3.2) < 0.0001)
    }

    @Test func latencyMovesACueEarlier() throws {
        let (engine, graph) = try makeGraph()
        graph.schedule([Cue(at: now.addingTimeInterval(1), sound: .countdownBeep(secondsLeft: 3))],
                       immediate: nil, now: now, latency: 0.25)
        let samples = try render(engine, seconds: 1.5)
        let first = try #require(onset(in: samples))
        #expect(abs(first - frame(0.75)) <= tolerance)
    }

    @Test func aRescheduleKeepsItsImmediateCueDropsTheOldPlanAndIgnoresStaleCallbacks() async throws {
        let (engine, graph) = try makeGraph()
        var markers: [CueGraph.Marker] = []
        var drained = 0
        graph.onMarker = { markers.append($0) }
        graph.onDrained = { drained += 1 }

        // Plan 1: a beep at 1 s, which will never play.
        graph.schedule([Cue(at: now.addingTimeInterval(1), sound: .countdownBeep(secondsLeft: 3))],
                       immediate: nil, now: now, latency: 0)
        _ = try render(engine, seconds: 0.5)

        // Plan 2, half a second later: a cue now and the finish tones a second after.
        let later = now.addingTimeInterval(0.5)
        let ducked = graph.schedule([Cue(at: later.addingTimeInterval(1), sound: .finishTones)],
                                    immediate: Cue(at: later, sound: .stepBeep), now: later, latency: 0)
        // Stopping the nodes fired plan 1's callbacks. They carry the old generation and must change nothing.
        try await settle()
        #expect(ducked)
        #expect(graph.pendingCues == 2)
        #expect(markers.isEmpty)
        #expect(drained == 0)

        let samples = try render(engine, seconds: 2.5)
        // The immediate cue survived its own reschedule.
        let first = try #require(onset(in: samples))
        #expect(first < tolerance)
        // Plan 1's beep was due 0.5 s into this render; it is gone.
        #expect(peak(samples, 0.3, 0.9) < 0.0001)
        let second = try #require(onset(in: samples, from: frame(0.3)))
        #expect(abs(second - frame(1)) <= tolerance)

        try await settle()
        // Both cues played: drained once, and the one duck window ended once.
        #expect(graph.pendingCues == 0)
        #expect(drained == 1)
        #expect(markers == [.unduck])
    }

    @Test func aDistantCueGetsADuckMarkerBeforeItAndAnUnduckAfter() async throws {
        let (engine, graph) = try makeGraph()
        var markers: [CueGraph.Marker] = []
        graph.onMarker = { markers.append($0) }
        let ducked = graph.schedule([Cue(at: now.addingTimeInterval(1.5), sound: .countdownBeep(secondsLeft: 1))],
                                    immediate: nil, now: now, latency: 0)
        #expect(!ducked)

        _ = try render(engine, seconds: 1.0)
        try await settle()
        #expect(markers.isEmpty)

        _ = try render(engine, seconds: 0.45)
        try await settle()
        // 1.45 s in: the window opened at 1.15 s, the beep has not sounded yet.
        #expect(markers == [.duck])

        _ = try render(engine, seconds: 1.0)
        try await settle()
        #expect(markers == [.duck, .unduck])
    }

    @Test func aPhraseLongerThanItsLimitIsCutAndFaded() throws {
        let (engine, graph) = try makeGraph()
        graph.setSpeech(["long": ToneSynth.tone(frequency: 440, seconds: 2, sampleRate: rate)])
        graph.schedule([], immediate: Cue(at: now, sound: .speech("long"), maxDuration: 0.5), now: now, latency: 0)
        let samples = try render(engine, seconds: 1.5)

        #expect(peak(samples, 0.1, 0.3) > 0.3)
        // Cut at 0.45 s (the limit less the margin); nothing after it.
        #expect(peak(samples, 0.55, 1.5) < 0.0001)
    }

    @Test func aPhraseThatWasNotRenderedSoundsAsABeep() throws {
        let (engine, graph) = try makeGraph()
        graph.schedule([], immediate: Cue(at: now, sound: .speech("never rendered")), now: now, latency: 0)
        let samples = try render(engine, seconds: 0.5)
        let first = try #require(onset(in: samples))
        #expect(first < tolerance)
    }

    @Test func schedulingOnAStoppedEngineSchedulesNothingAndDoesNotTrap() throws {
        let (_, graph) = try makeGraph(start: false)
        let ducked = graph.schedule([Cue(at: now.addingTimeInterval(1), sound: .finishTones)],
                                    immediate: Cue(at: now, sound: .stepBeep), now: now, latency: 0)
        #expect(!ducked)
        #expect(graph.pendingCues == 0)
    }

    @Test func aCueDueLongAgoIsNotPlayed() throws {
        let (engine, graph) = try makeGraph()
        graph.schedule([Cue(at: now.addingTimeInterval(-5), sound: .finishTones)], immediate: nil, now: now, latency: 0)
        #expect(graph.pendingCues == 0)
        let samples = try render(engine, seconds: 0.5)
        #expect(peak(samples, 0, 0.5) < 0.0001)
    }
}
