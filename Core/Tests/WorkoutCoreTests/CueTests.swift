import Foundation
import Testing
@testable import WorkoutCore

// Timeline of `shortWorkout()` (7 s): 0 X 0-5 (work) | 1 Y 5-7 (rest)

@Suite struct CuePlanTests {
    private func events() -> [EngineEvent] {
        let clock = ManualClock(t0)
        var engine = WorkoutEngine(workout: shortWorkout(), clock: clock)
        return engine.start() + engine.upcomingEvents()
    }

    @Test func everythingOnGivesSpeechBeepsAndTheFinishPair() throws {
        let cues = CuePlan.cues(for: events(), settings: CueSettings())
        #expect(cues.count == 8)
        #expect(Array(cues.prefix(7)) == [
            Cue(at: after(0), sound: .speech("Go, x"), maxDuration: 5),
            Cue(at: after(2), sound: .countdownBeep(secondsLeft: 3)),
            Cue(at: after(3), sound: .countdownBeep(secondsLeft: 2)),
            Cue(at: after(4), sound: .countdownBeep(secondsLeft: 1)),
            Cue(at: after(5), sound: .speech("Easy"), maxDuration: 2),
            Cue(at: after(6), sound: .countdownBeep(secondsLeft: 1)),
            Cue(at: after(7), sound: .finishTones),
        ])
        let line = try #require(cues.last)
        #expect(line.sound == .speech("Workout complete"))
        #expect(abs(line.at.timeIntervalSince(after(7 + CuePlan.finishSpeechDelay))) < 0.000_001)
    }

    @Test func voiceOffTurnsStepNamesIntoStepBeeps() {
        let cues = CuePlan.cues(for: events(), settings: CueSettings(voice: false))
        #expect(cues.map(\.sound) == [
            .stepBeep,
            .countdownBeep(secondsLeft: 3), .countdownBeep(secondsLeft: 2), .countdownBeep(secondsLeft: 1),
            .stepBeep,
            .countdownBeep(secondsLeft: 1),
            .finishTones,
        ])
    }

    @Test func beepsOffLeavesOnlySpeechAndTheFinishLineIsNotDelayed() {
        let cues = CuePlan.cues(for: events(), settings: CueSettings(beeps: false))
        #expect(cues.map(\.sound) == [.speech("Go, x"), .speech("Easy"), .speech("Workout complete")])
        #expect(cues.last?.at == after(7))
    }

    @Test func voiceAndBeepsOffGiveNoCues() {
        #expect(CuePlan.cues(for: events(), settings: CueSettings(voice: false, beeps: false)).isEmpty)
    }

    @Test func phrasesAreDistinctInFirstUseOrderWithTheFinishLine() {
        let plan = sampleWorkout().expanded()
        #expect(CuePlan.phrases(for: plan, settings: CueSettings()) == ["Warm", "Go, a", "Easy", "Go, b", "Cool", "Workout complete"])
        #expect(CuePlan.phrases(for: plan, settings: CueSettings(voice: false)).isEmpty)
    }

    @Test func theCountdownAndTheStepNameAreOneDuckWindow() {
        // Beeps at 2, 3 and 4, a name at 5 that lasts 1.2 s.
        let spans = [
            CueSpan(start: 2, duration: 0.12), CueSpan(start: 3, duration: 0.12),
            CueSpan(start: 4, duration: 0.2), CueSpan(start: 5, duration: 1.2),
        ]
        let windows = CuePlan.duckWindows(for: spans, lead: 0.35, tail: 0.25, joinGap: 1.5)
        #expect(windows.count == 1)
        #expect(abs(windows[0].start - 1.65) < 1e-9)
        #expect(abs(windows[0].end - 6.45) < 1e-9)
    }

    @Test func distantCuesAreSeparateWindowsInTimeOrder() {
        let spans = [CueSpan(start: 60, duration: 1), CueSpan(start: 0, duration: 1)]
        let windows = CuePlan.duckWindows(for: spans, lead: 0.35, tail: 0.25, joinGap: 1.5)
        #expect(windows.count == 2)
        let edges = windows.flatMap { [$0.start, $0.end] }
        for (edge, expected) in zip(edges, [-0.35, 1.25, 59.65, 61.25]) {
            #expect(abs(edge - expected) < 1e-9)
        }
    }

    @Test func noSpansGiveNoWindows() {
        #expect(CuePlan.duckWindows(for: []).isEmpty)
    }
}

@Suite struct ToneSynthTests {
    private let rate = 44_100.0

    @Test func aToneHasItsLengthStaysInRangeAndStartsAndEndsAtZero() {
        let tone = ToneSynth.tone(frequency: 880, seconds: 0.12, sampleRate: rate)
        #expect(tone.count == 5_292)
        #expect(tone.first == 0)
        #expect(tone.last == 0)
        let peak = tone.map { abs($0) }.max() ?? 0
        #expect(peak > 0.5)
        #expect(peak <= 0.6)
    }

    @Test func everyBeepHasSamplesAndSpeechHasNone() throws {
        let finish = try #require(ToneSynth.samples(for: .finishTones, sampleRate: rate))
        #expect(finish.count == 30_870)
        let last = try #require(ToneSynth.samples(for: .countdownBeep(secondsLeft: 1), sampleRate: rate))
        let earlier = try #require(ToneSynth.samples(for: .countdownBeep(secondsLeft: 3), sampleRate: rate))
        #expect(last.count > earlier.count)
        #expect(ToneSynth.samples(for: .stepBeep, sampleRate: rate)?.isEmpty == false)
        #expect(ToneSynth.samples(for: .speech("Easy"), sampleRate: rate) == nil)
    }

    @Test func cutShortensToTheLimitAndFadesToZero() {
        let loud = [Float](repeating: 1, count: 1_000)
        let cut = ToneSynth.cut(loud, toSeconds: 0.5, sampleRate: 1_000, fadeSeconds: 0.1)
        #expect(cut.count == 500)
        #expect(cut.last == 0)
        #expect(cut[399] == 1)
        #expect(cut[450] > 0)
        #expect(cut[450] < 1)
    }

    @Test func cutLeavesSamplesThatFitUnchanged() {
        let samples: [Float] = [0.1, 0.2, 0.3]
        #expect(ToneSynth.cut(samples, toSeconds: 1, sampleRate: 1_000) == samples)
    }
}

@Suite struct AnchoredClockTests {
    /// A monotonic reading the test moves by hand. `@unchecked Sendable`: the one value is read and written
    /// only while `lock` is held.
    private final class Reading: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ContinuousClock.Instant

        init(_ value: ContinuousClock.Instant) { self.value = value }

        var now: ContinuousClock.Instant {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func advance(by duration: Duration) {
            lock.lock()
            defer { lock.unlock() }
            value = value.advanced(by: duration)
        }
    }

    @Test func nowIsTheWallTimeAtCreationPlusTheTimeThatPassed() {
        let reading = Reading(ContinuousClock.now)
        let clock = AnchoredClock(wall: t0, monotonic: { reading.now })
        #expect(clock.now == t0)
        reading.advance(by: .milliseconds(5_500))
        #expect(abs(clock.now.timeIntervalSince(after(5.5))) < 1e-6)
    }

    @Test func anEngineOnItMovesOnlyWithTheMonotonicReading() {
        let reading = Reading(ContinuousClock.now)
        let clock = AnchoredClock(wall: t0, monotonic: { reading.now })
        var engine = WorkoutEngine(workout: sampleWorkout(), clock: clock)
        engine.start()
        reading.advance(by: .seconds(12))
        // 12 s in: step "A" (10-30) with 18 s left, whatever the phone's wall clock says now.
        #expect(engine.state.currentStep?.name == "A")
        #expect(abs(engine.state.stepRemaining - 18) < 1e-6)
    }
}
